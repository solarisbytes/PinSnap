import Foundation
import Security

nonisolated enum AppBinaryIdentity {
    static func current() -> String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "unknown"
        let build = info?["CFBundleVersion"] as? String ?? "unknown"
        return makeIdentity(cdhash: currentCDHash(), shortVersion: version, build: build)
    }

    static func makeIdentity(cdhash: String?, shortVersion: String, build: String) -> String {
        if let cdhash, !cdhash.isEmpty {
            return "cdhash:\(cdhash)"
        }
        return "version:\(shortVersion)(\(build))"
    }

    private static func currentCDHash() -> String? {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return nil }
        var information: CFDictionary?
        let flags = SecCSFlags(rawValue: UInt32(kSecCSSigningInformation))
        guard SecCodeCopySigningInformation(staticCode, flags, &information) == errSecSuccess,
              let dictionary = information as? [String: Any],
              let unique = dictionary[kSecCodeInfoUnique as String] as? Data
        else { return nil }
        return unique.map { String(format: "%02x", $0) }.joined()
    }
}
