import Foundation

struct MCPPreferences: Equatable, Sendable {
    static let defaultPort = 43789
    static let validPortRange = 1024 ... 65535

    var enabled: Bool = false
    var port: Int = MCPPreferences.defaultPort

    static func normalizedPort(_ value: Int) -> Int {
        validPortRange.contains(value) ? value : defaultPort
    }

    func normalized() -> MCPPreferences {
        MCPPreferences(enabled: enabled, port: Self.normalizedPort(port))
    }
}

/// Non-secret MCP UserDefaults store. Bearer tokens are never stored here (Keychain only).
struct MCPPreferencesStore {
    private enum Key {
        static let enabled = "mcpServerEnabled"
        static let port = "mcpServerPort"
    }

    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load() -> MCPPreferences {
        let enabled = defaults.object(forKey: Key.enabled) as? Bool ?? false
        let rawPort = defaults.object(forKey: Key.port) as? Int ?? MCPPreferences.defaultPort
        return MCPPreferences(enabled: enabled, port: MCPPreferences.normalizedPort(rawPort))
    }

    func save(_ preferences: MCPPreferences) {
        let normalized = preferences.normalized()
        defaults.set(normalized.enabled, forKey: Key.enabled)
        defaults.set(normalized.port, forKey: Key.port)
    }
}
