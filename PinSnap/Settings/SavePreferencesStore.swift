import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum ImageExportFormat: String, CaseIterable, Equatable, Sendable, Identifiable {
    case png
    case jpeg
    case heic
    case webp

    var id: String { rawValue }

    var fileExtension: String {
        switch self {
        case .png: "png"
        case .jpeg: "jpg"
        case .heic: "heic"
        case .webp: "webp"
        }
    }

    var utType: UTType {
        switch self {
        case .png: .png
        case .jpeg: .jpeg
        case .heic: .heic
        case .webp: .webP
        }
    }

    var displayTitle: String {
        switch self {
        case .png: "PNG"
        case .jpeg: "JPEG"
        case .heic: "HEIC"
        case .webp: "WebP"
        }
    }

    var supportsQuality: Bool {
        self != .png
    }

    nonisolated static func isSupported(
        _ format: ImageExportFormat,
        availableTypeIdentifiers: Set<String>? = nil
    ) -> Bool {
        if format == .png { return true }
        let available = availableTypeIdentifiers ?? currentDestinationTypeIdentifiers()
        return available.contains(format.utType.identifier)
    }

    nonisolated static var supportedFormats: [ImageExportFormat] {
        let available = currentDestinationTypeIdentifiers()
        return allCases.filter { isSupported($0, availableTypeIdentifiers: available) }
    }

    private nonisolated static func currentDestinationTypeIdentifiers() -> Set<String> {
        let raw = (CGImageDestinationCopyTypeIdentifiers() as? [String]) ?? []
        return Set(raw)
    }
}

enum SaveFileNameTemplate {
    static let defaultTemplate = "PinSnap_{yyyy}-{MM}-{dd}_{HH}.{mm}.{ss}"
    static let maxBaseNameLength = 160
    static let maxCounterAttempts = 10000

    static func renderBaseName(
        template: String,
        date: Date = Date(),
        counter: Int? = nil,
        timeZone: TimeZone = .current
    ) -> String {
        let calendar = makeCalendar(timeZone: timeZone)
        let components = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let rawSource = template.trimmingCharacters(in: .whitespacesAndNewlines)
        let source = rawSource.isEmpty ? defaultTemplate : rawSource

        var rendered = source
            .replacingOccurrences(of: "{yyyy}", with: String(format: "%04d", components.year ?? 1970))
            .replacingOccurrences(of: "{MM}", with: String(format: "%02d", components.month ?? 1))
            .replacingOccurrences(of: "{dd}", with: String(format: "%02d", components.day ?? 1))
            .replacingOccurrences(of: "{HH}", with: String(format: "%02d", components.hour ?? 0))
            .replacingOccurrences(of: "{mm}", with: String(format: "%02d", components.minute ?? 0))
            .replacingOccurrences(of: "{ss}", with: String(format: "%02d", components.second ?? 0))

        if let counter {
            rendered = rendered.replacingOccurrences(of: "{counter}", with: "\(counter)")
        } else {
            rendered = rendered.replacingOccurrences(of: "{counter}", with: "")
        }

        let sanitized = sanitizeBaseName(rendered)
        if !sanitized.isEmpty {
            return sanitized
        }
        return renderBaseName(template: defaultTemplate, date: date, counter: counter, timeZone: timeZone)
    }

    static func sanitizeBaseName(_ raw: String) -> String {
        let withoutControls = String(raw.unicodeScalars.filter { scalar in
            !CharacterSet.controlCharacters.contains(scalar)
                && scalar != "/"
                && scalar != "\\"
                && scalar != ":"
        })
        let collapsedTraversal = withoutControls.replacingOccurrences(of: "..", with: "")
        let trimmed = collapsedTraversal.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(["."]))
        let bounded = String(trimmed.prefix(maxBaseNameLength))
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(["."]))
        if bounded.isEmpty || bounded == "." || bounded == ".." {
            return ""
        }
        return bounded
    }

    static func fileName(
        template: String,
        date: Date = Date(),
        format: ImageExportFormat,
        counter: Int? = nil,
        timeZone: TimeZone = .current
    ) -> String {
        let base = renderBaseName(template: template, date: date, counter: counter, timeZone: timeZone)
        return "\(base).\(format.fileExtension)"
    }

    static func resolveUniqueURL(
        in directoryURL: URL,
        template: String,
        date: Date = Date(),
        format: ImageExportFormat,
        timeZone: TimeZone = .current,
        fileExists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }
    ) -> URL? {
        let standardizedDir = directoryURL.resolvingSymlinksInPath().standardizedFileURL
        let usesCounterToken = template.contains("{counter}")
        let firstCounter: Int? = usesCounterToken ? 1 : nil
        let firstCandidate = validatedChildURL(
            fileName(template: template, date: date, format: format, counter: firstCounter, timeZone: timeZone),
            in: standardizedDir
        )
        if let firstCandidate, !fileExists(firstCandidate) {
            return firstCandidate
        }

        for index in 2 ... maxCounterAttempts {
            let name: String
            if usesCounterToken {
                name = fileName(template: template, date: date, format: format, counter: index, timeZone: timeZone)
            } else {
                let base = renderBaseName(template: template, date: date, counter: nil, timeZone: timeZone)
                let suffix = "-\(index)"
                let truncated = String(base.prefix(max(1, maxBaseNameLength - suffix.count)))
                name = "\(truncated)\(suffix).\(format.fileExtension)"
            }
            if let candidate = validatedChildURL(name, in: standardizedDir), !fileExists(candidate) {
                return candidate
            }
        }
        return nil
    }

    private static func validatedChildURL(_ name: String, in directoryURL: URL) -> URL? {
        let candidate = directoryURL.appendingPathComponent(name, isDirectory: false)
            .standardizedFileURL
        guard candidate.deletingLastPathComponent().path == directoryURL.path else {
            return nil
        }
        return candidate
    }

    private static func makeCalendar(timeZone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }
}

struct SavePreferences: Equatable, Sendable {
    var defaultFormat: ImageExportFormat = .png
    var compressionQuality: Double = 0.9
    var fileNameTemplate: String = SaveFileNameTemplate.defaultTemplate
    var autoSaveEnabled: Bool = false
    var preferHDRHEIC: Bool = true
    var defaultDirectoryDisplayPath: String?

    static let `default` = SavePreferences()

    static func clampedQuality(_ value: Double) -> Double {
        guard value.isFinite else { return 0.9 }
        return min(max(value, 0.1), 1.0)
    }
}

enum DirectoryAuthorizationResolution {
    case authorized(url: URL, stopAccessing: () -> Void)
    case notConfigured
    case staleOrInvalid(String)
}

enum SaveDirectoryChange: Equatable {
    case unchanged
    case clear
    case set(URL)
}

enum SaveDirectoryError: LocalizedError {
    case invalidDirectory

    var errorDescription: String? {
        L10n.tr("save.error.invalidDirectoryChoice")
    }
}

@MainActor
final class SavePreferencesStore {
    private enum Key {
        static let defaultFormat = "save.defaultFormat"
        static let compressionQuality = "save.compressionQuality"
        static let fileNameTemplate = "save.fileNameTemplate"
        static let autoSaveEnabled = "save.autoSaveEnabled"
        static let preferHDRHEIC = "save.preferHDRHEIC"
        static let defaultDirectoryBookmark = "save.defaultDirectoryBookmark"
        static let defaultDirectoryDisplayPath = "save.defaultDirectoryDisplayPath"
    }

    typealias BookmarkCreator = (URL) throws -> Data
    typealias BookmarkResolver = (Data) throws -> (url: URL, isStale: Bool)
    typealias ScopedAccessStarter = (URL) -> Bool
    typealias ScopedAccessStopper = (URL) -> Void

    private let defaults: UserDefaults
    private let bookmarkCreator: BookmarkCreator
    private let bookmarkResolver: BookmarkResolver
    private let accessStarter: ScopedAccessStarter
    private let accessStopper: ScopedAccessStopper

    init(
        defaults: UserDefaults = .standard,
        bookmarkCreator: @escaping BookmarkCreator = { url in
            try url.bookmarkData(
                options: [.withSecurityScope],
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
        },
        bookmarkResolver: @escaping BookmarkResolver = { data in
            var isStale = false
            let url = try URL(
                resolvingBookmarkData: data,
                options: [.withSecurityScope],
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            )
            return (url, isStale)
        },
        accessStarter: @escaping ScopedAccessStarter = { $0.startAccessingSecurityScopedResource() },
        accessStopper: @escaping ScopedAccessStopper = { $0.stopAccessingSecurityScopedResource() }
    ) {
        self.defaults = defaults
        self.bookmarkCreator = bookmarkCreator
        self.bookmarkResolver = bookmarkResolver
        self.accessStarter = accessStarter
        self.accessStopper = accessStopper
    }

    var hasDefaultDirectoryBookmark: Bool {
        defaults.data(forKey: Key.defaultDirectoryBookmark) != nil
    }

    func load() -> SavePreferences {
        var prefs = SavePreferences.default
        if let rawFormat = defaults.string(forKey: Key.defaultFormat) {
            if let parsed = ImageExportFormat(rawValue: rawFormat), ImageExportFormat.isSupported(parsed) {
                prefs.defaultFormat = parsed
            }
        }
        if defaults.object(forKey: Key.compressionQuality) != nil {
            prefs.compressionQuality = SavePreferences.clampedQuality(defaults.double(forKey: Key.compressionQuality))
        }
        if let template = defaults.string(forKey: Key.fileNameTemplate) {
            let trimmed = template.trimmingCharacters(in: .whitespacesAndNewlines)
            prefs.fileNameTemplate = trimmed.isEmpty ? SaveFileNameTemplate.defaultTemplate : trimmed
        }
        if defaults.object(forKey: Key.autoSaveEnabled) != nil {
            prefs.autoSaveEnabled = defaults.bool(forKey: Key.autoSaveEnabled)
        }
        if defaults.object(forKey: Key.preferHDRHEIC) != nil {
            prefs.preferHDRHEIC = defaults.bool(forKey: Key.preferHDRHEIC)
        }
        prefs.defaultDirectoryDisplayPath = defaults.string(forKey: Key.defaultDirectoryDisplayPath)
        return prefs
    }

    func save(_ preferences: SavePreferences) {
        let format = ImageExportFormat.isSupported(preferences.defaultFormat) ? preferences.defaultFormat : .png
        defaults.set(format.rawValue, forKey: Key.defaultFormat)
        defaults.set(SavePreferences.clampedQuality(preferences.compressionQuality), forKey: Key.compressionQuality)
        let trimmed = preferences.fileNameTemplate.trimmingCharacters(in: .whitespacesAndNewlines)
        defaults.set(trimmed.isEmpty ? SaveFileNameTemplate.defaultTemplate : trimmed, forKey: Key.fileNameTemplate)
        defaults.set(preferences.autoSaveEnabled, forKey: Key.autoSaveEnabled)
        defaults.set(preferences.preferHDRHEIC, forKey: Key.preferHDRHEIC)
    }

    func makeDefaultDirectoryBookmarkData(for directoryURL: URL) throws -> Data {
        guard Self.isValidNonSymlinkDirectory(directoryURL) else {
            throw SaveDirectoryError.invalidDirectory
        }
        return try bookmarkCreator(directoryURL)
    }

    func savePreparedDefaultDirectoryBookmark(data: Data, displayPath: String) {
        defaults.set(data, forKey: Key.defaultDirectoryBookmark)
        defaults.set(displayPath, forKey: Key.defaultDirectoryDisplayPath)
    }

    func saveDefaultDirectoryBookmark(for directoryURL: URL) throws {
        let data = try makeDefaultDirectoryBookmarkData(for: directoryURL)
        savePreparedDefaultDirectoryBookmark(data: data, displayPath: directoryURL.path)
    }

    func clearDefaultDirectoryBookmark() {
        defaults.removeObject(forKey: Key.defaultDirectoryBookmark)
        defaults.removeObject(forKey: Key.defaultDirectoryDisplayPath)
    }

    func resolveAuthorizedDirectory() -> DirectoryAuthorizationResolution {
        guard let data = defaults.data(forKey: Key.defaultDirectoryBookmark) else {
            return .notConfigured
        }
        guard let resolved = try? bookmarkResolver(data) else {
            clearDefaultDirectoryBookmark()
            return .staleOrInvalid(L10n.tr("save.error.bookmarkStale"))
        }
        let url = resolved.url
        let started = accessStarter(url)
        guard started else {
            clearDefaultDirectoryBookmark()
            return .staleOrInvalid(L10n.tr("save.error.bookmarkAccessDenied"))
        }
        guard Self.isValidNonSymlinkDirectory(url) else {
            accessStopper(url)
            clearDefaultDirectoryBookmark()
            return .staleOrInvalid(L10n.tr("save.error.bookmarkMissing"))
        }
        if resolved.isStale, let refreshed = try? bookmarkCreator(url) {
            defaults.set(refreshed, forKey: Key.defaultDirectoryBookmark)
            defaults.set(url.path, forKey: Key.defaultDirectoryDisplayPath)
        }
        let stopper = accessStopper
        return .authorized(url: url, stopAccessing: { stopper(url) })
    }

    private static func isValidNonSymlinkDirectory(_ url: URL) -> Bool {
        guard url.isFileURL, let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]) else {
            return false
        }
        return values.isDirectory == true && values.isSymbolicLink != true
    }
}
