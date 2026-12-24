import OSLog

enum PerformanceSignpost {
    private static let subsystem = Bundle.main.bundleIdentifier ?? "io.github.solarisbytes.PinSnap"
    private static let signposter = OSSignposter(
        subsystem: subsystem,
        category: "performance"
    )

    @discardableResult
    static func measure<T>(
        _ name: StaticString,
        operation: () throws -> T
    ) rethrows -> T {
        let state = signposter.beginInterval(name)
        defer {
            signposter.endInterval(name, state)
        }
        return try operation()
    }

    @discardableResult
    static func measureAsync<T: Sendable>(
        _ name: StaticString,
        operation: @Sendable () async throws -> T
    ) async rethrows -> T {
        let state = signposter.beginInterval(name)
        defer {
            signposter.endInterval(name, state)
        }
        return try await operation()
    }

    static func emitEvent(_ name: StaticString) {
        signposter.emitEvent(name)
    }
}
