import Foundation
import Security

nonisolated enum UpdateBundleVerifier {
    static func verify(
        at appURL: URL,
        expectedBundleID: String,
        expectedVersion: AppVersion
    ) throws {
        guard isRealDirectory(appURL), try !isSymbolicLink(appURL) else {
            throw UpdateInstallError.invalidAppBundle
        }
        let plistURL = appURL.appendingPathComponent("Contents/Info.plist")
        guard let plistData = try? Data(contentsOf: plistURL),
              let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any],
              plist["CFBundleIdentifier"] as? String == expectedBundleID,
              let versionString = plist["CFBundleShortVersionString"] as? String,
              let version = AppVersion(parsing: versionString), version == expectedVersion,
              let executable = plist["CFBundleExecutable"] as? String,
              !executable.isEmpty, !executable.contains("/"), !executable.contains("\\")
        else { throw UpdateInstallError.invalidAppBundle }

        let executableURL = appURL.appendingPathComponent("Contents/MacOS/\(executable)")
        guard FileManager.default.isExecutableFile(atPath: executableURL.path) else {
            throw UpdateInstallError.invalidAppBundle
        }
        try verifySignature(at: appURL)
    }

    static func rejectEscapingSymlinks(in appURL: URL) throws {
        let rootPath = appURL.resolvingSymlinksInPath().standardizedFileURL.path
        let allowedPrefix = rootPath + "/"
        try walkItems(in: appURL, depth: 0) { itemURL in
            guard try isSymbolicLink(itemURL) else { return }
            let resolved = itemURL.resolvingSymlinksInPath().standardizedFileURL.path
            guard resolved == rootPath || resolved.hasPrefix(allowedPrefix) else {
                throw UpdateInstallError.invalidAppBundle
            }
        }
    }

    static func validateExtractedByteBudget(in appURL: URL, maxBytes: UInt64) throws {
        var totalBytes: UInt64 = 0
        try walkItems(in: appURL, depth: 0) { itemURL in
            guard try !isSymbolicLink(itemURL) else { return }
            let values = try itemURL.resourceValues(forKeys: [.isDirectoryKey])
            guard values.isDirectory != true else { return }
            let attributes = try FileManager.default.attributesOfItem(atPath: itemURL.path)
            let fileSize = (attributes[.size] as? NSNumber)?.uint64Value ?? 0
            let (sum, overflow) = totalBytes.addingReportingOverflow(fileSize)
            guard !overflow, sum <= maxBytes else { throw UpdateInstallError.archiveTooLarge }
            totalBytes = sum
        }
    }

    static func isRealDirectory(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
    }

    private static func walkItems(in directory: URL, depth: Int, visit: (URL) throws -> Void) throws {
        guard depth <= 64 else { throw UpdateInstallError.invalidAppBundle }
        let children = try FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: []
        )
        for child in children {
            try visit(child)
            let values = try child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            if values.isDirectory == true, values.isSymbolicLink != true {
                try walkItems(in: child, depth: depth + 1, visit: visit)
            }
        }
    }

    private static func isSymbolicLink(_ url: URL) throws -> Bool {
        try url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink ?? false
    }

    private static func verifySignature(at appURL: URL) throws {
        var staticCode: SecStaticCode?
        guard SecStaticCodeCreateWithPath(appURL as CFURL, [], &staticCode) == errSecSuccess, let staticCode else {
            throw UpdateInstallError.signatureInvalid
        }
        let flags = SecCSFlags(
            rawValue: UInt32(kSecCSCheckAllArchitectures) | UInt32(kSecCSCheckNestedCode)
        )
        guard SecStaticCodeCheckValidity(staticCode, flags, nil) == errSecSuccess else {
            throw UpdateInstallError.signatureInvalid
        }
    }
}
