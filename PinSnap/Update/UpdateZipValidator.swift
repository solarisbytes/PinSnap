import Foundation

nonisolated struct ZipEntryInfo: Sendable {
    let name: String
    let localHeaderOffset: UInt32
    let flags: UInt16
    let compressionMethod: UInt16
    let compressedSize: UInt32
    let uncompressedSize: UInt32
}

nonisolated enum UpdateZipValidator {
    static let maxEntryCount = 50000
    private static let maxCentralDirectoryByteCount = 32 * 1024 * 1024
    private static let maxEOCDSearchByteCount = 65557

    static func validate(zipURL: URL, maxExtractedBytes: UInt64) throws {
        let handle = try FileHandle(forReadingFrom: zipURL)
        defer { try? handle.close() }

        let fileSize = try handle.seekToEnd()
        guard fileSize >= 22 else { throw UpdateInstallError.invalidArchive }
        let tailSize = min(fileSize, UInt64(maxEOCDSearchByteCount))
        try handle.seek(toOffset: fileSize - tailSize)
        let tail = try handle.read(upToCount: Int(tailSize)) ?? Data()

        var eocdOffset: Int?
        for offset in stride(from: tail.count - 22, through: 0, by: -1) {
            guard uint32(tail, offset) == 0x0605_4B50 else { continue }
            let commentLength = Int(uint16(tail, offset + 20))
            if offset + 22 + commentLength == tail.count {
                eocdOffset = offset
                break
            }
        }
        guard let eocdOffset else { throw UpdateInstallError.invalidArchive }

        let diskNumber = uint16(tail, eocdOffset + 4)
        let centralDisk = uint16(tail, eocdOffset + 6)
        let diskEntries = uint16(tail, eocdOffset + 8)
        let totalEntries = uint16(tail, eocdOffset + 10)
        let centralSize = uint32(tail, eocdOffset + 12)
        let centralOffset = uint32(tail, eocdOffset + 16)
        guard diskNumber == 0, centralDisk == 0, diskEntries == totalEntries,
              totalEntries > 0, Int(totalEntries) <= maxEntryCount,
              centralSize != 0xFFFF_FFFF, centralOffset != 0xFFFF_FFFF,
              Int(centralSize) > 0, Int(centralSize) <= maxCentralDirectoryByteCount,
              UInt64(centralOffset) + UInt64(centralSize) <= fileSize
        else { throw UpdateInstallError.unsupportedArchive }

        try handle.seek(toOffset: UInt64(centralOffset))
        let centralData = try handle.read(upToCount: Int(centralSize)) ?? Data()
        guard centralData.count == Int(centralSize) else { throw UpdateInstallError.invalidArchive }
        let entries = try validateCentralDirectory(centralData, maxExtractedBytes: maxExtractedBytes)
        try validateLocalHeaders(in: handle, fileSize: fileSize, entries: entries)
    }

    @discardableResult
    static func validateCentralDirectory(
        _ data: Data,
        maxExtractedBytes: UInt64
    ) throws -> [ZipEntryInfo] {
        var cursor = 0
        var totalBytes: UInt64 = 0
        var result: [ZipEntryInfo] = []

        while cursor < data.count {
            guard result.count < maxEntryCount else { throw UpdateInstallError.archiveTooLarge }
            guard cursor + 46 <= data.count, uint32(data, cursor) == 0x0201_4B50 else {
                throw UpdateInstallError.invalidArchive
            }

            let flags = uint16(data, cursor + 8)
            let method = uint16(data, cursor + 10)
            let compressedSize = uint32(data, cursor + 20)
            let uncompressedSize = uint32(data, cursor + 24)
            let nameLength = Int(uint16(data, cursor + 28))
            let extraLength = Int(uint16(data, cursor + 30))
            let commentLength = Int(uint16(data, cursor + 32))
            let diskStart = uint16(data, cursor + 34)
            let nameStart = cursor + 46
            let nextCursor = nameStart + nameLength + extraLength + commentLength

            guard flags & 0x0001 == 0, diskStart == 0, nameLength > 0, nextCursor <= data.count else {
                throw UpdateInstallError.unsupportedArchive
            }
            let nameData = Data(data[(data.startIndex + nameStart) ..< (data.startIndex + nameStart + nameLength)])
            guard let name = String(data: nameData, encoding: .utf8), isSafeBundlePath(name) else {
                throw UpdateInstallError.invalidArchive
            }
            let (sum, overflow) = totalBytes.addingReportingOverflow(UInt64(uncompressedSize))
            guard !overflow, sum <= maxExtractedBytes else { throw UpdateInstallError.archiveTooLarge }
            totalBytes = sum
            result.append(
                ZipEntryInfo(
                    name: name,
                    localHeaderOffset: uint32(data, cursor + 42),
                    flags: flags,
                    compressionMethod: method,
                    compressedSize: compressedSize,
                    uncompressedSize: uncompressedSize
                )
            )
            cursor = nextCursor
        }
        guard !result.isEmpty, cursor == data.count else { throw UpdateInstallError.invalidArchive }
        return result
    }

    private static func validateLocalHeaders(
        in handle: FileHandle,
        fileSize: UInt64,
        entries: [ZipEntryInfo]
    ) throws {
        for entry in entries {
            let offset = UInt64(entry.localHeaderOffset)
            guard offset + 30 <= fileSize else { throw UpdateInstallError.invalidArchive }
            try handle.seek(toOffset: offset)
            guard let header = try handle.read(upToCount: 30), header.count == 30,
                  uint32(header, 0) == 0x0403_4B50
            else { throw UpdateInstallError.invalidArchive }

            let nameLength = Int(uint16(header, 26))
            let localFlags = uint16(header, 6)
            let localMethod = uint16(header, 8)
            let localCompressed = uint32(header, 18)
            let localUncompressed = uint32(header, 22)
            guard nameLength > 0, localFlags == entry.flags, localMethod == entry.compressionMethod,
                  offset + 30 + UInt64(nameLength) <= fileSize
            else { throw UpdateInstallError.invalidArchive }
            if localFlags & 0x0008 == 0 {
                guard localCompressed == entry.compressedSize, localUncompressed == entry.uncompressedSize else {
                    throw UpdateInstallError.invalidArchive
                }
            }
            let localName = try handle.read(upToCount: nameLength) ?? Data()
            guard localName.count == nameLength, localName == Data(entry.name.utf8) else {
                throw UpdateInstallError.invalidArchive
            }
        }
    }

    private static func isSafeBundlePath(_ name: String) -> Bool {
        guard !name.hasPrefix("/"), !name.contains("\\"), !name.contains("\0") else { return false }
        let components = name.split(separator: "/", omittingEmptySubsequences: true)
        guard components.first == "PinSnap.app", !components.contains("..") else { return false }
        return name == "PinSnap.app" || name.hasPrefix("PinSnap.app/")
    }

    private static func uint16(_ data: Data, _ offset: Int) -> UInt16 {
        let index = data.startIndex + offset
        guard offset >= 0, index + 1 < data.endIndex else { return 0 }
        return UInt16(data[index]) | (UInt16(data[index + 1]) << 8)
    }

    private static func uint32(_ data: Data, _ offset: Int) -> UInt32 {
        let index = data.startIndex + offset
        guard offset >= 0, index + 3 < data.endIndex else { return 0 }
        return UInt32(data[index])
            | (UInt32(data[index + 1]) << 8)
            | (UInt32(data[index + 2]) << 16)
            | (UInt32(data[index + 3]) << 24)
    }
}
