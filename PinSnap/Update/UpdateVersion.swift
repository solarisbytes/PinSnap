import Foundation

/// 语义化版本（SemVer）：支持 `v` 前缀解析、预发布与构建元数据，按规范比较优先级。
struct AppVersion: Equatable, Sendable {
    let major: Int
    let minor: Int
    let patch: Int
    let prerelease: [String]

    init?(parsing rawValue: String) {
        var body = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if let first = body.first, first == "v" || first == "V" {
            body = String(body.dropFirst())
        }
        guard let withoutBuild = Self.strippingBuildMetadata(from: body),
              let parts = Self.splitCoreAndPrerelease(from: withoutBuild) else { return nil }
        let tokens = parts.core.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard tokens.count == 3, tokens.allSatisfy(Self.isDigits),
              let majorValue = Int(tokens[0]), let minorValue = Int(tokens[1]), let patchValue = Int(tokens[2])
        else { return nil }

        major = majorValue
        minor = minorValue
        patch = patchValue
        prerelease = parts.prerelease
    }

    private static func strippingBuildMetadata(from body: String) -> String? {
        let split = body.split(separator: "+", omittingEmptySubsequences: false)
        guard split.count <= 2, !split[0].isEmpty else { return nil }
        if split.count == 2 {
            let identifiers = split[1].split(separator: ".", omittingEmptySubsequences: false).map(String.init)
            guard !identifiers.isEmpty, identifiers.allSatisfy(Self.isValidIdentifier) else { return nil }
        }
        return String(split[0])
    }

    private static func splitCoreAndPrerelease(from versionCorePart: String) -> (core: String, prerelease: [String])? {
        guard let dashIndex = versionCorePart.firstIndex(of: "-") else {
            return (versionCorePart, [])
        }
        let preText = String(versionCorePart[versionCorePart.index(after: dashIndex)...])
        let identifiers = preText.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard !identifiers.isEmpty, identifiers.allSatisfy(Self.isValidIdentifier) else { return nil }
        return (String(versionCorePart[..<dashIndex]), identifiers)
    }

    var coreString: String { "\(major).\(minor).\(patch)" }

    var normalizedString: String {
        prerelease.isEmpty ? coreString : coreString + "-" + prerelease.joined(separator: ".")
    }

    private static func isDigits(_ text: String) -> Bool {
        !text.isEmpty && text.allSatisfy { $0 >= "0" && $0 <= "9" }
    }

    private static func isValidIdentifier(_ text: String) -> Bool {
        !text.isEmpty && text.allSatisfy { character in
            (character >= "0" && character <= "9")
                || (character >= "a" && character <= "z")
                || (character >= "A" && character <= "Z")
                || character == "-"
        }
    }

    private static func compareNumericIdentifier(_ lhs: String, _ rhs: String) -> Bool {
        let leftTrimmed = lhs.drop(while: { $0 == "0" })
        let rightTrimmed = rhs.drop(while: { $0 == "0" })
        if leftTrimmed.count != rightTrimmed.count { return leftTrimmed.count < rightTrimmed.count }
        return leftTrimmed < rightTrimmed
    }
}

extension AppVersion: Comparable {
    static func < (lhs: AppVersion, rhs: AppVersion) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        if lhs.patch != rhs.patch { return lhs.patch < rhs.patch }

        if lhs.prerelease.isEmpty || rhs.prerelease.isEmpty {
            return !lhs.prerelease.isEmpty && rhs.prerelease.isEmpty
        }
        for (left, right) in zip(lhs.prerelease, rhs.prerelease) where left != right {
            let leftNumeric = isDigits(left)
            let rightNumeric = isDigits(right)
            if leftNumeric, rightNumeric {
                return compareNumericIdentifier(left, right)
            }
            if leftNumeric != rightNumeric { return leftNumeric }
            return left < right
        }
        return lhs.prerelease.count < rhs.prerelease.count
    }
}

/// 发布流水线生成的 update.json 原始结构。
struct ReleaseUpdateManifest: Codable, Equatable, Sendable {
    let version: String
    let tag: String?
    let downloadURL: String
    let releaseNotesURL: String
    let notes: String?
    let sha256: String?
    let minimumSystemVersion: String?
}

struct ValidatedReleaseUpdate: Equatable, Sendable {
    let version: AppVersion
    let displayVersion: String
    let tag: String?
    let downloadURL: URL
    let releaseNotesURL: URL
    let notes: String
    let sha256: String?
    let minimumSystemVersion: String?

    func isSystemCompatible(_ osVersion: OperatingSystemVersion) -> Bool {
        Self.isSystemVersion(osVersion, atLeastMinimum: minimumSystemVersion)
    }

    static func isSystemVersion(_ current: OperatingSystemVersion, atLeastMinimum minimum: String?) -> Bool {
        guard let minimum, !minimum.isEmpty else { return true }
        let parts = minimum.split(separator: ".", omittingEmptySubsequences: false)
        guard (1 ... 3).contains(parts.count) else { return false }
        let currentNumbers = [current.majorVersion, current.minorVersion, current.patchVersion]
        var requiredNumbers: [Int] = []
        for part in parts {
            guard !part.isEmpty, part.allSatisfy(\.isASCII), part.allSatisfy(\.isNumber),
                  let value = Int(part), value >= 0
            else { return false }
            requiredNumbers.append(value)
        }
        while requiredNumbers.count < 3 { requiredNumbers.append(0) }
        for index in 0 ..< 3 where currentNumbers[index] != requiredNumbers[index] {
            return currentNumbers[index] > requiredNumbers[index]
        }
        return true
    }
}

enum UpdateValidationError: LocalizedError, Equatable {
    case manifestTooLarge
    case malformedJSON
    case invalidVersion(String)
    case untrustedDownloadURL
    case invalidSHA256

    var errorDescription: String? {
        switch self {
        case .manifestTooLarge: L10n.tr("update.validation.manifestTooLarge")
        case .malformedJSON: L10n.tr("update.validation.malformedJSON")
        case .invalidVersion: L10n.tr("update.validation.invalidVersion")
        case .untrustedDownloadURL: L10n.tr("update.validation.untrustedURL")
        case .invalidSHA256: L10n.tr("update.validation.invalidSHA256")
        }
    }
}

enum UpdateManifestValidator {
    static let maxManifestByteCount = 1_048_576
    private static let maxNotesCharacterCount = 16384

    static func decodeAndValidate(data: Data, repositorySlug: String) throws -> ValidatedReleaseUpdate {
        guard data.count <= maxManifestByteCount else {
            throw UpdateValidationError.manifestTooLarge
        }
        guard let manifest = try? JSONDecoder().decode(ReleaseUpdateManifest.self, from: data) else {
            throw UpdateValidationError.malformedJSON
        }
        guard let version = AppVersion(parsing: manifest.version) else {
            throw UpdateValidationError.invalidVersion(String(manifest.version.prefix(32)))
        }
        let expectedPrefix = "https://github.com/\(repositorySlug)/releases/"
        guard let downloadURL = validatedGitHubReleaseURL(
                  manifest.downloadURL,
                  expectedPrefix: expectedPrefix,
                  repositorySlug: repositorySlug
              ),
              let releaseNotesURL = validatedGitHubReleaseURL(
                  manifest.releaseNotesURL,
                  expectedPrefix: expectedPrefix,
                  repositorySlug: repositorySlug
              )
        else {
            throw UpdateValidationError.untrustedDownloadURL
        }
        if let sha256 = manifest.sha256, !isValidSHA256(sha256) {
            throw UpdateValidationError.invalidSHA256
        }
        let boundedNotes = String((manifest.notes ?? "").prefix(maxNotesCharacterCount))
        return ValidatedReleaseUpdate(
            version: version,
            displayVersion: version.normalizedString,
            tag: manifest.tag,
            downloadURL: downloadURL,
            releaseNotesURL: releaseNotesURL,
            notes: boundedNotes,
            sha256: manifest.sha256?.lowercased(),
            minimumSystemVersion: manifest.minimumSystemVersion
        )
    }

    private static func validatedGitHubReleaseURL(
        _ raw: String,
        expectedPrefix: String,
        repositorySlug: String
    ) -> URL? {
        guard !raw.contains("\\"),
              let components = URLComponents(string: raw),
              components.scheme?.lowercased() == "https",
              components.host?.lowercased() == "github.com",
              components.port == nil,
              components.user == nil,
              components.password == nil,
              raw.hasPrefix(expectedPrefix)
        else { return nil }

        let encodedPathLower = components.percentEncodedPath.lowercased()
        guard !encodedPathLower.contains("%2e"),
              !encodedPathLower.contains("%2f"),
              !encodedPathLower.contains("%5c")
        else { return nil }

        let rawSegments = components.path.split(separator: "/", omittingEmptySubsequences: false)
        guard !rawSegments.contains(where: { $0 == "." || $0 == ".." }), let url = components.url else { return nil }
        let expectedPathPrefix = "/\(repositorySlug)/releases/"
        let standardizedPath = url.standardized.path
        guard standardizedPath.hasPrefix(expectedPathPrefix),
              standardizedPath.count > expectedPathPrefix.count
        else { return nil }
        return url
    }

    private static func isValidSHA256(_ text: String) -> Bool {
        text.count == 64 && text.allSatisfy(\.isHexDigit)
    }
}
