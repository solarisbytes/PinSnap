import Darwin
import Foundation
import UniformTypeIdentifiers

enum CodeCardFileLoadError: Error, Equatable, Sendable {
    case notFileURL
    case symlinkRejected
    case notRegularFile
    case fileTooLarge
    case binaryFileRejected
    case invalidEncoding
    case unreadable

    var userMessage: String {
        switch self {
        case .notFileURL:
            L10n.tr("codeCard.fileError.notFileURL", fallback: "仅支持本地源码或文本文件")
        case .symlinkRejected:
            L10n.tr("codeCard.fileError.symlink", fallback: "安全限制：已拒绝读取符号链接文件")
        case .notRegularFile:
            L10n.tr("codeCard.fileError.notRegular", fallback: "仅支持常规文本文件")
        case .fileTooLarge:
            L10n.tr("codeCard.fileError.tooLarge", fallback: "文件超过 256 KB 大小上限，未载入")
        case .binaryFileRejected:
            L10n.tr("codeCard.fileError.binary", fallback: "检测到二进制文件，已拒绝载入")
        case .invalidEncoding:
            L10n.tr("codeCard.fileError.encoding", fallback: "仅支持 UTF-8 编码的文本文件")
        case .unreadable:
            L10n.tr("codeCard.fileError.unreadable", fallback: "无法读取文件，请确认文件存在且已授权访问")
        }
    }
}

struct LoadedCodeFile: Equatable, Sendable {
    let code: String
    let filename: String
    let detectedLanguage: CodeLanguage
}

enum CodeCardFileLoader {
    static let maxSourceFileBytes = 256 * 1024
    private static let binarySampleLimit = 8192
    private static let readChunkSize = 16 * 1024

    private static let rejectedImageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "webp", "heic", "heif", "tiff", "tif", "gif", "bmp", "icns"
    ]

    private static let supportedSourceExtensions: Set<String> = [
        "swift", "py", "js", "mjs", "cjs", "jsx", "ts", "mts", "cts", "tsx",
        "go", "rs", "sh", "bash", "zsh", "json", "jsonc", "html", "htm", "xml",
        "css", "scss", "less", "sql", "c", "h", "cc", "cpp", "cxx", "hpp",
        "m", "mm", "java", "kt", "rb", "php", "yaml", "yml", "toml",
        "md", "markdown", "txt", "diff", "patch", "env", "gitignore"
    ]

    private static let supportedDotfileNames: Set<String> = [
        ".env", ".gitignore", ".dockerignore", ".editorconfig",
        ".swiftformat", ".swiftlint.yml", "makefile", "dockerfile", "brewfile"
    ]

    static func isSupportedSourceFile(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        let fileName = url.lastPathComponent.lowercased()
        if supportedDotfileNames.contains(fileName) {
            return true
        }
        let ext = url.pathExtension.lowercased()
        if rejectedImageExtensions.contains(ext) {
            return false
        }
        if supportedSourceExtensions.contains(ext) {
            return true
        }
        if !ext.isEmpty, let utType = UTType(filenameExtension: ext) {
            if utType.conforms(to: .image) { return false }
            return utType.conforms(to: .sourceCode)
                || utType.conforms(to: .plainText)
                || utType.conforms(to: .json)
                || utType.conforms(to: .xml)
                || utType.conforms(to: .shellScript)
        }
        return false
    }

    static func loadSourceFile(
        at url: URL,
        maxBytes: Int = maxSourceFileBytes
    ) -> Result<LoadedCodeFile, CodeCardFileLoadError> {
        guard url.isFileURL else { return .failure(.notFileURL) }
        let accessing = url.startAccessingSecurityScopedResource()
        defer {
            if accessing {
                url.stopAccessingSecurityScopedResource()
            }
        }
        switch readBoundedRegularFile(at: url.path, maxBytes: maxBytes) {
        case let .success(data):
            return decodeLoadedFile(data: data, filename: url.lastPathComponent)
        case let .failure(error):
            return .failure(error)
        }
    }

    private static func readBoundedRegularFile(at path: String, maxBytes: Int) -> Result<Data, CodeCardFileLoadError> {
        let descriptor = path.withCString { cPath in
            Darwin.open(cPath, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        }
        if descriptor < 0 {
            return .failure(errno == ELOOP ? .symlinkRejected : .unreadable)
        }
        defer { Darwin.close(descriptor) }

        var info = stat()
        guard Darwin.fstat(descriptor, &info) == 0 else {
            return .failure(.unreadable)
        }
        guard (info.st_mode & S_IFMT) == S_IFREG else {
            return .failure(.notRegularFile)
        }
        if info.st_size < 0 || info.st_size > Int64(maxBytes) {
            return .failure(.fileTooLarge)
        }
        return readChunks(from: descriptor, maxBytes: maxBytes)
    }

    private static func readChunks(from descriptor: Int32, maxBytes: Int) -> Result<Data, CodeCardFileLoadError> {
        var buffer = [UInt8](repeating: 0, count: readChunkSize)
        var collected = Data()
        collected.reserveCapacity(min(maxBytes, readChunkSize))
        while true {
            let bytesRead = buffer.withUnsafeMutableBytes { rawBuffer in
                guard let base = rawBuffer.baseAddress else { return -1 }
                return Darwin.read(descriptor, base, rawBuffer.count)
            }
            if bytesRead < 0 {
                if errno == EINTR { continue }
                return .failure(.unreadable)
            }
            if bytesRead == 0 {
                return .success(collected)
            }
            if collected.count + bytesRead > maxBytes {
                return .failure(.fileTooLarge)
            }
            collected.append(contentsOf: buffer.prefix(bytesRead))
        }
    }

    private static func decodeLoadedFile(
        data: Data,
        filename: String
    ) -> Result<LoadedCodeFile, CodeCardFileLoadError> {
        if looksBinary(data) {
            return .failure(.binaryFileRejected)
        }
        guard var decoded = String(data: data, encoding: .utf8) else {
            return .failure(.invalidEncoding)
        }
        if decoded.hasPrefix("\u{FEFF}") {
            decoded.removeFirst()
        }
        let language = CodeLanguage.fromFileName(filename) ?? .auto
        return .success(LoadedCodeFile(code: decoded, filename: filename, detectedLanguage: language))
    }

    private static func looksBinary(_ data: Data) -> Bool {
        let sample = data.prefix(binarySampleLimit)
        guard !sample.isEmpty else { return false }
        var suspiciousCount = 0
        for byte in sample {
            if byte == 0x00 {
                return true
            }
            let isAllowedControl = byte == 0x09 || byte == 0x0A || byte == 0x0D || byte == 0x0C
            if byte < 0x20, !isAllowedControl {
                suspiciousCount += 1
            }
        }
        return suspiciousCount * 20 > sample.count
    }
}
