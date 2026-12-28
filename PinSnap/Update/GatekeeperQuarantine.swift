import Darwin
import Foundation

/// Reads (never modifies) the Gatekeeper quarantine state of an app bundle.
///
/// App Sandbox processes cannot set or remove `com.apple.quarantine` (the kernel denies it), and macOS
/// automatically flags files a sandboxed process writes. In-app updates therefore cannot rely on producing an
/// unflagged bundle; detection is only used to present unblock guidance to the user.
nonisolated enum GatekeeperQuarantine {
    private static let quarantineAttribute = "com.apple.quarantine"

    /// Returns `true` when the bundle or its main executable carries the quarantine attribute, `false` when the
    /// bundle is present and neither does, and `nil` when the state cannot be determined.
    static func isFlagged(_ appURL: URL) -> Bool? {
        isFlagged(appURL, xattrPresence: xattrPresence)
    }

    static func isFlagged(_ appURL: URL, xattrPresence: (String) -> Bool?) -> Bool? {
        guard FileManager.default.fileExists(atPath: appURL.path) else { return nil }
        let root = xattrPresence(appURL.path)
        let executableName = Bundle(url: appURL)?.object(forInfoDictionaryKey: "CFBundleExecutable") as? String
            ?? appURL.deletingPathExtension().lastPathComponent
        let executablePath = appURL
            .appendingPathComponent("Contents/MacOS", isDirectory: true)
            .appendingPathComponent(executableName)
            .path
        let executable = xattrPresence(executablePath)
        if root == true || executable == true { return true }
        if root == false || executable == false { return false }
        return nil
    }

    static func removalCommand(for appURL: URL) -> String {
        "xattr -dr \(quarantineAttribute) \(shellQuote(appURL.path))"
    }

    static func shellQuote(_ value: String) -> String {
        "'\(value.replacingOccurrences(of: "'", with: "'\\''"))'"
    }

    private static func xattrPresence(atPath path: String) -> Bool? {
        let size = getxattr(path, quarantineAttribute, nil, 0, 0, 0)
        if size >= 0 { return true }
        return errno == ENOATTR ? false : nil
    }
}
