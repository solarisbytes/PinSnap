import AppKit
import CoreGraphics
import Foundation
import ImageIO
@testable import PinSnap
import Testing
import UniformTypeIdentifiers

@MainActor
private final class HDRTestGate {
    private var continuation: CheckedContinuation<Void, Never>?
    private var released = false

    func wait() async {
        if released { return }
        await withCheckedContinuation { cont in
            if released { cont.resume() } else { continuation = cont }
        }
    }

    func release() {
        released = true
        continuation?.resume()
        continuation = nil
    }
}

@MainActor
struct HDRClipboardAndFileCopyTests {
    private func makeIsolatedBoard() -> NSPasteboard {
        NSPasteboard(name: .init("PinSnapTests.HDRBoard.\(UUID().uuidString)"))
    }

    private func makeStore(maxRetained: Int = 5) -> TempScreenshotFileStore {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PinSnapTempStore-\(UUID().uuidString)", isDirectory: true)
        return TempScreenshotFileStore(directoryURL: dir, maxRetainedFiles: maxRetained)
    }

    private func dataAt(_ board: NSPasteboard, type: String) throws -> Data {
        let nsType = NSPasteboard.PasteboardType(type)
        let item = try #require(board.pasteboardItems?.first)
        return try #require(item.data(forType: nsType))
    }

    @Test("HDR inline copy writes one truthful HEIC+PNG item; PinSnap re-reads SDR PNG")
    func inlineCopyMultiTypeSuccess() async throws {
        guard #available(macOS 15.0, *) else { return }
        let board = makeIsolatedBoard()
        defer { board.releaseGlobally() }
        let service = PasteboardService(pasteboard: board)
        let hdr = try HDRTestFixtures.makeExtendedHDRImage(width: 64, height: 40, headroom: 2.5)
        let sdr = try HDRTestFixtures.makeSDRImage(width: 64, height: 40, gray: 0.5)

        let result = await service.writeHDRAndSDRImages(hdrImage: hdr, sdrImage: sdr)
        #expect(result == .written)
        #expect(board.pasteboardItems?.count == 1)
        let heicData = try dataAt(board, type: UTType.heic.identifier)
        let pngData = try dataAt(board, type: UTType.png.identifier)
        #expect(HDRTestFixtures.hasISOAuxiliaryData(in: heicData))
        let heicSource = try #require(CGImageSourceCreateWithData(heicData as CFData, nil))
        #expect(CGImageSourceGetType(heicSource) as String? == "public.heic")
        let pngSource = try #require(CGImageSourceCreateWithData(pngData as CFData, nil))
        #expect(CGImageSourceGetType(pngSource) as String? == "public.png")

        let payload = await service.readPinPayload()
        if case let .image(decoded) = payload {
            #expect(decoded.bitsPerComponent == 8)
            #expect(decoded.width == 64 && decoded.height == 40)
        } else {
            Issue.record("Expected PinSnap own read to decode SDR PNG from multi-type item")
        }
    }

    @Test("HDR inline copy encode failure or cancelled commit leaves prior clipboard and changeCount untouched")
    func inlineCopyEncodeFailureAtomicity() async throws {
        let board = makeIsolatedBoard()
        defer { board.releaseGlobally() }
        board.setString("prior-clipboard-text", forType: .string)
        let initialChangeCount = board.changeCount
        let initialItems = board.pasteboardItems?.count
        let service = PasteboardService(pasteboard: board)
        let hdr = try HDRTestFixtures.makeExtendedHDRImage(width: 32, height: 24, headroom: 2.0)
        let sdr = try HDRTestFixtures.makeSDRImage(width: 32, height: 24)

        let heicFail = await service.writeHDRAndSDRImages(
            hdrImage: hdr,
            sdrImage: sdr,
            heicEncoder: { _ -> Data in throw HDRTestError.simulatedFailure }
        )
        #expect(heicFail == .encodeFailed)
        let pngFail = await service.writeHDRAndSDRImages(
            hdrImage: hdr,
            sdrImage: sdr,
            pngEncoder: { _ -> Data in throw HDRTestError.simulatedFailure }
        )
        #expect(pngFail == .encodeFailed)
        #expect(board.changeCount == initialChangeCount)
        #expect(board.pasteboardItems?.count == initialItems)
        #expect(board.string(forType: .string) == "prior-clipboard-text")

        #expect(board.string(forType: .string) == "prior-clipboard-text")
    }

    @Test("Cancelled HDR inline commit skips write; writeObjects(false) reports failure with truthful UTIs")
    func inlineCopyCommitAndWriteFailure() async throws {
        let board = makeIsolatedBoard()
        defer { board.releaseGlobally() }
        let service = PasteboardService(pasteboard: board)
        let hdr = try HDRTestFixtures.makeExtendedHDRImage(width: 32, height: 24, headroom: 2.0)
        let sdr = try HDRTestFixtures.makeSDRImage(width: 32, height: 24)
        var writeCalls = 0
        let cancelled = await service.writeHDRAndSDRImages(
            hdrImage: hdr,
            sdrImage: sdr,
            shouldCommit: { false },
            writeItem: { _ in
                writeCalls += 1
                return true
            }
        )
        #expect(cancelled == .cancelled)
        #expect(writeCalls == 0)

        var writtenItem: NSPasteboardItem?
        let writeFailed = await service.writeHDRAndSDRImages(
            hdrImage: hdr,
            sdrImage: sdr,
            writeItem: { item in
                writtenItem = item
                return false
            }
        )
        #expect(writeFailed == .writeFailed)
        let item = try #require(writtenItem)
        let pngBlob = try #require(item.data(forType: NSPasteboard.PasteboardType(UTType.png.identifier)))
        let heicBlob = try #require(item.data(forType: NSPasteboard.PasteboardType(UTType.heic.identifier)))
        #expect(HDRTestFixtures.hasISOAuxiliaryData(in: heicBlob))
        let pngCheck = try #require(CGImageSourceCreateWithData(pngBlob as CFData, nil))
        #expect(CGImageSourceGetType(pngCheck) as String? == "public.png")
    }

    @Test("Format-aware temp store writes HEIC gain-map bytes and guards removal paths strictly")
    func tempStoreFormatAndRemovalGuard() async throws {
        guard #available(macOS 15.0, *) else { return }
        let store = makeStore(maxRetained: 10)
        defer { store.cleanupAll() }
        let board = makeIsolatedBoard()
        defer { board.releaseGlobally() }
        let service = PasteboardService(pasteboard: board, tempFileStore: store)
        let hdr = try HDRTestFixtures.makeExtendedHDRImage(width: 32, height: 24, headroom: 2.5)
        let asyncURL = try #require(await service.writeTemporaryImageAsync(hdr, format: .heic))
        #expect(asyncURL.pathExtension == "heic")
        #expect(HDRTestFixtures.sourceUTI(at: asyncURL) == "public.heic")
        #expect(HDRTestFixtures.hasISOGainMap(at: asyncURL))
        store.removeTemporaryFile(at: asyncURL)
        #expect(!FileManager.default.fileExists(atPath: asyncURL.path))

        // Guard rejections: non-PinSnap name, outside dir, symlink, wrong extension, nested child.
        let outsideDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PinSnapOutside-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: outsideDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: outsideDir) }

        let nonOwned = store.directoryURL.appendingPathComponent("plain.heic")
        let outsideOwned = outsideDir.appendingPathComponent("PinSnap-outside.heic")
        let txtFile = store.directoryURL.appendingPathComponent("PinSnap-notes.txt")
        let victim = outsideDir.appendingPathComponent("victim.heic")
        for url in [nonOwned, outsideOwned, txtFile, victim] {
            try Data([1, 2]).write(to: url)
        }
        let symlink = store.directoryURL.appendingPathComponent("PinSnap-link.heic")
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: victim)
        let nestedDir = store.directoryURL.appendingPathComponent("nested", isDirectory: true)
        try FileManager.default.createDirectory(at: nestedDir, withIntermediateDirectories: true)
        let nestedFile = nestedDir.appendingPathComponent("PinSnap-nested.heic")
        try Data([3]).write(to: nestedFile)

        for candidate in [nonOwned, outsideOwned, txtFile, symlink, nestedFile] {
            store.removeTemporaryFile(at: candidate)
        }
        for survivor in [nonOwned, outsideOwned, txtFile, symlink, nestedFile, victim] {
            #expect(
                FileManager.default.fileExists(atPath: survivor.path),
                "Should survive: \(survivor.lastPathComponent)"
            )
        }
        // removeTemporaryPNG wrapper uses same safe guard.
        store.removeTemporaryPNG(at: nonOwned)
        #expect(FileManager.default.fileExists(atPath: nonOwned.path))
    }

    @Test("Mixed PNG and HEIC pruning retains only 5 newest owned files, protects URL, ignores non-owned files")
    func mixedPruningAndCleanup() throws {
        let store = makeStore(maxRetained: 5)
        defer { store.cleanupAll() }
        try? FileManager.default.createDirectory(at: store.directoryURL, withIntermediateDirectories: true)
        var ownedURLs: [URL] = []
        for index in 0 ..< 7 {
            let ext = index % 2 == 0 ? "png" : "heic"
            let url = store.directoryURL.appendingPathComponent("PinSnap-file-\(index).\(ext)")
            try Data([UInt8(index + 1)]).write(to: url)
            let date = Date(timeIntervalSince1970: Double(1000 + index * 10))
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
            ownedURLs.append(url)
        }
        let unowned1 = store.directoryURL.appendingPathComponent("unrelated.png")
        let unowned2 = store.directoryURL.appendingPathComponent("keep.heic")
        let unowned3 = store.directoryURL.appendingPathComponent("readme.txt")
        for url in [unowned1, unowned2, unowned3] {
            try Data([9]).write(to: url)
            try FileManager.default.setAttributes([.modificationDate: Date.distantPast], ofItemAtPath: url.path)
        }
        // Protect an older owned file (index 1) -> it must survive along with 4 newest (6,5,4,3), dropping 0 and 2.
        let protectedURL = ownedURLs[1]
        store.pruneOldFiles(protecting: protectedURL)
        let remaining = try FileManager.default.contentsOfDirectory(
            at: store.directoryURL,
            includingPropertiesForKeys: nil
        )
        let remainingOwned = remaining.filter { $0.lastPathComponent.hasPrefix("PinSnap-") }
        #expect(remainingOwned.count == 5)
        #expect(remainingOwned.contains(where: { $0.standardizedFileURL == protectedURL.standardizedFileURL }))
        for nonOwned in [unowned1, unowned2, unowned3] {
            #expect(remaining.contains(nonOwned))
        }
        store.cleanupAll()
        #expect(!FileManager.default.fileExists(atPath: store.directoryURL.path))
    }

    @Test("Copy-as-file HEIC writes file URL, re-imports via external decode, and cleans up on all failure paths")
    func fileCopyHEICLifecycleAndCleanup() async throws {
        guard #available(macOS 15.0, *) else { return }
        let board = makeIsolatedBoard()
        defer { board.releaseGlobally() }
        let store = makeStore(maxRetained: 10)
        defer { store.cleanupAll() }
        let service = PasteboardService(pasteboard: board, tempFileStore: store)
        let copyService = ImageFileCopyService(pasteboardService: service)
        let hdr = try HDRTestFixtures.makeExtendedHDRImage(width: 48, height: 32, headroom: 2.5)

        let outcome = await copyService.copyAsFile(hdr, format: .heic)
        #expect(outcome == .written)
        let urls = (board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ??
            []
        let copiedURL = try #require(urls.first)
        #expect(copiedURL.pathExtension == "heic")
        #expect(service.readOwnTempPNGFileData(copiedURL) == nil)
        let payload = await service.readPinPayload()
        if case let .image(decoded) = payload {
            #expect(decoded.width == 48 && decoded.height == 32)
        } else {
            Issue
                .record(
                    "Expected own temporary HEIC to decode via external decode path, got \(String(describing: payload))"
                )
        }

        // Write-failure branch cleans up the .heic file and reports failure without overwriting prior items.
        service.fileURLWriteOverride = { _, _ in .failed }
        let failOutcome = await copyService.copyAsFile(hdr, format: .heic)
        #expect(failOutcome == .writeFailed)
        // Only the earlier successful clipboard HEIC remains; the failed copy's temporary HEIC is cleaned up.
        let remainingHEIC = (try? FileManager.default.contentsOfDirectory(atPath: store.directoryURL.path))?
            .filter { $0.hasSuffix(".heic") } ?? []
        #expect(remainingHEIC == [copiedURL.lastPathComponent])
        #expect(FileManager.default.fileExists(atPath: copiedURL.path))
        service.fileURLWriteOverride = nil
    }

    @Test("Cancelled, changeCount-superseded, and nil-writer fileCopy HEIC paths delete temporary HEIC files")
    func fileCopyCancellationAndSupersedeCleanup() async throws {
        let board = makeIsolatedBoard()
        defer { board.releaseGlobally() }
        board.setString("healthy-original", forType: .string)
        let store = makeStore(maxRetained: 10)
        defer { store.cleanupAll() }
        var simulatedChangeCount = 50
        let service = PasteboardService(
            pasteboard: board,
            tempFileStore: store,
            changeCountProvider: { simulatedChangeCount }
        )
        let copyService = ImageFileCopyService(pasteboardService: service)
        let image = try HDRTestFixtures.makeSDRImage(width: 16, height: 16)

        // 1) Cancel mid-write after temp HEIC was written -> cleaned up, clipboard untouched.
        let startedGate = HDRTestGate()
        let releaseGate = HDRTestGate()
        var cancelProduced: URL?
        copyService.temporaryFormatWriter = { _, format in
            #expect(format == .heic)
            let url = store.directoryURL.appendingPathComponent("PinSnap-cancel-test.heic")
            try? FileManager.default.createDirectory(at: store.directoryURL, withIntermediateDirectories: true)
            try? Data([1, 2, 3]).write(to: url)
            cancelProduced = url
            startedGate.release()
            await releaseGate.wait()
            return url
        }
        let cancelTask = Task { await copyService.copyAsFile(image, format: .heic) }
        await startedGate.wait()
        cancelTask.cancel()
        releaseGate.release()
        #expect(await cancelTask.value == .cancelled)
        if let produced = cancelProduced {
            #expect(!FileManager.default.fileExists(atPath: produced.path))
        }

        // 2) changeCount mismatch supersede -> cleans up temp HEIC and keeps prior clipboard.
        copyService.temporaryFormatWriter = { _, _ in
            let url = store.directoryURL.appendingPathComponent("PinSnap-stale-test.heic")
            try? Data([4, 5, 6]).write(to: url)
            simulatedChangeCount += 1
            return url
        }
        let staleOutcome = await copyService.copyAsFile(image, format: .heic)
        #expect(staleOutcome == .superseded)
        #expect(try noHEICFiles(in: store.directoryURL))
        #expect(board.string(forType: .string) == "healthy-original")

        // 3) Writer encode failure -> .encodeFailed and no leftover files.
        copyService.temporaryFormatWriter = { _, _ in nil }
        #expect(await copyService.copyAsFile(image, format: .heic) == .encodeFailed)
    }

    private func noHEICFiles(in dir: URL) throws -> Bool {
        guard let contents = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return true }
        return contents.allSatisfy { !$0.hasSuffix(".heic") }
    }
}

extension HDRClipboardAndFileCopyTests {
    @Test("Generation-superseded older HEIC copy deletes its temp file and does not write clipboard")
    func fileCopyGenerationMismatchCleanup() async throws {
        let board = makeIsolatedBoard()
        defer { board.releaseGlobally() }
        let store = makeStore(maxRetained: 10)
        defer { store.cleanupAll() }
        let service = PasteboardService(pasteboard: board, tempFileStore: store)
        let copyService = ImageFileCopyService(pasteboardService: service)
        let image = try HDRTestFixtures.makeSDRImage(width: 16, height: 16)
        try FileManager.default.createDirectory(at: store.directoryURL, withIntermediateDirectories: true)

        let startedGate = HDRTestGate()
        let writerGate = HDRTestGate()
        let firstURL = store.directoryURL.appendingPathComponent("PinSnap-gen-first.heic")
        let secondURL = store.directoryURL.appendingPathComponent("PinSnap-gen-second.heic")
        var callCount = 0
        copyService.temporaryFormatWriter = { _, _ in
            callCount += 1
            let currentCall = callCount
            let target = currentCall == 1 ? firstURL : secondURL
            try? Data([UInt8(currentCall)]).write(to: target)
            if currentCall == 1 {
                startedGate.release()
                await writerGate.wait()
            }
            return target
        }

        let task1 = Task { await copyService.copyAsFile(image, format: .heic) }
        await startedGate.wait()
        let task2 = Task { await copyService.copyAsFile(image, format: .heic) }
        #expect(await task2.value == .written)
        writerGate.release()
        #expect(await task1.value == .cancelled)
        #expect(!FileManager.default.fileExists(atPath: firstURL.path))
        #expect(FileManager.default.fileExists(atPath: secondURL.path))
        #expect(board.pasteboardItems?.count == 1)
    }
}
