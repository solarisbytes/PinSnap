import Foundation
import os
import Security

enum MCPTokenStoreError: Error, Equatable, Sendable {
    case keychain(OSStatus)
    case invalidData
    case randomGenerationFailed(OSStatus)
}

protocol MCPTokenStoring: Sendable {
    func load() throws -> String?
    func save(token: String) throws
    func delete() throws
}

/// Production Keychain store: 256-bit random bearer token in a fixed generic-password item with
/// WhenUnlockedThisDeviceOnly accessibility. Only OSStatus codes are ever surfaced in errors.
struct KeychainTokenStore: MCPTokenStoring {
    static let service = "io.github.solarisbytes.PinSnap.mcp"
    static let account = "mcp-bearer-token"

    private var itemIdentity: [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: Self.service,
            kSecAttrAccount: Self.account
        ]
    }

    func load() throws -> String? {
        var query = itemIdentity
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw MCPTokenStoreError.keychain(status) }
        guard let data = item as? Data, let token = String(data: data, encoding: .utf8), !token.isEmpty else {
            throw MCPTokenStoreError.invalidData
        }
        return token
    }

    func save(token: String) throws {
        let data = Data(token.utf8)
        let identity = itemIdentity
        let updateStatus = SecItemUpdate(
            identity as CFDictionary,
            [kSecValueData: data] as CFDictionary
        )
        if updateStatus == errSecSuccess { return }
        if updateStatus != errSecItemNotFound { throw MCPTokenStoreError.keychain(updateStatus) }
        var addQuery = identity
        addQuery[kSecValueData] = data
        addQuery[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        addQuery[kSecAttrSynchronizable] = false
        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        guard addStatus == errSecSuccess else { throw MCPTokenStoreError.keychain(addStatus) }
    }

    func delete() throws {
        let status = SecItemDelete(itemIdentity as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw MCPTokenStoreError.keychain(status)
        }
    }
}

enum MCPAuth {
    static func randomBase64URL(byteCount: Int) throws -> String {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        let status = bytes.withUnsafeMutableBytes { buffer -> OSStatus in
            guard let baseAddress = buffer.baseAddress else { return errSecParam }
            return SecRandomCopyBytes(kSecRandomDefault, byteCount, baseAddress)
        }
        guard status == errSecSuccess else { throw MCPTokenStoreError.randomGenerationFailed(status) }
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func generateToken() throws -> String {
        try randomBase64URL(byteCount: 32)
    }

    static func generateSessionID() -> String {
        (try? randomBase64URL(byteCount: 16)) ?? UUID().uuidString.replacingOccurrences(of: "-", with: "")
    }

    /// Length precheck followed by XOR accumulation without early exit; pointers never escape withUnsafeBytes.
    static func constantTimeEquals(_ expected: String, _ provided: String) -> Bool {
        let lhs = Array(expected.utf8)
        let rhs = Array(provided.utf8)
        guard lhs.count == rhs.count else { return false }
        var difference: UInt8 = 0
        lhs.withUnsafeBytes { lhsBuffer in
            rhs.withUnsafeBytes { rhsBuffer in
                let left = lhsBuffer.bindMemory(to: UInt8.self)
                let right = rhsBuffer.bindMemory(to: UInt8.self)
                for index in 0 ..< lhs.count {
                    difference |= left[index] ^ right[index]
                }
            }
        }
        return difference == 0
    }

    /// Validates a Host header value against 127.0.0.1 / localhost and an optional matching port.
    static func isAllowedHostHeader(_ value: String, boundPort: UInt16) -> Bool {
        guard !value.contains("@"), !value.contains("["), !value.contains("]") else { return false }
        let parts = value.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count <= 2, let hostPart = parts.first, !hostPart.isEmpty else { return false }
        let host = hostPart.lowercased()
        guard host == "127.0.0.1" || host == "localhost" else { return false }
        guard parts.count == 2 else { return true }
        let portPart = parts[1]
        guard !portPart.isEmpty, portPart.allSatisfy({ $0.isASCII && $0.isNumber }),
              let port = UInt16(portPart)
        else { return false }
        return port == boundPort
    }

    static func parseBearerToken(_ authorizationValues: [String]) -> String? {
        guard authorizationValues.count == 1 else { return nil }
        let raw = authorizationValues[0]
        guard let spaceIndex = raw.firstIndex(of: " ") else { return nil }
        let scheme = raw[..<spaceIndex]
        guard scheme.lowercased() == "bearer" else { return nil }
        let tokenStart = raw.index(after: spaceIndex)
        guard tokenStart < raw.endIndex else { return nil }
        let token = String(raw[tokenStart...])
        guard !token.contains(where: \.isWhitespace) else { return nil }
        return token
    }

    static func isAllowedOrigin(_ originValues: [String], boundPort: UInt16) -> Bool {
        guard originValues.count <= 1 else { return false }
        guard let value = originValues.first else { return true }
        guard value != "null", !value.contains(","), !value.contains(where: \.isWhitespace),
              let components = URLComponents(string: value),
              let scheme = components.scheme, scheme.lowercased() == "http",
              let host = components.host?.lowercased(), host == "127.0.0.1" || host == "localhost",
              components.user == nil, components.password == nil,
              components.query == nil, components.fragment == nil,
              components.path.isEmpty || components.path == "/",
              components.port == nil || components.port == Int(boundPort)
        else { return false }
        return true
    }
}

/// Actor-independent in-memory token holder read on every request; updated only by server controller.
final class MCPTokenBox: Sendable {
    private let storage = OSAllocatedUnfairLock(initialState: "")

    func current() -> String {
        storage.withLock { $0 }
    }

    func update(_ token: String) {
        storage.withLock { $0 = token }
    }
}
