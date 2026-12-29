import Foundation

enum MCPSessionTTLPolicy: Sendable {
    case thirtyMinutes
    case noIdleExpiry
}

struct SessionRequestKey: Hashable, Sendable {
    let sessionID: String
    let requestID: JSONRPCRequestID
}

struct MCPSessionInfo: Sendable, Equatable {
    let id: String
    let negotiatedVersion: String
    var lastActivity: TimeInterval
}

struct InFlightTaskEntry: Sendable {
    let cancel: @Sendable () -> Void
    let runToken: UUID
}

enum MCPStartResult<T: Sendable>: Sendable {
    case started(Task<T, Never>)
    case duplicate
}

/// Stores MCP sessions (in memory only) and tracks in-flight task handles keyed by (sessionID, requestID).
actor MCPSessionRegistry {
    static let maxSessions = 64
    static let thirtyMinuteInterval: TimeInterval = 30 * 60

    private let policy: MCPSessionTTLPolicy
    private let clock: @Sendable () -> TimeInterval
    private let sessionIDGenerator: @Sendable () -> String
    private let runTokenGenerator: @Sendable () -> UUID

    private var sessions: [String: MCPSessionInfo] = [:]
    private var tasks: [SessionRequestKey: InFlightTaskEntry] = [:]

    init(
        policy: MCPSessionTTLPolicy = .noIdleExpiry,
        clock: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        sessionIDGenerator: @escaping @Sendable () -> String = { MCPAuth.generateSessionID() },
        runTokenGenerator: @escaping @Sendable () -> UUID = { UUID() }
    ) {
        self.policy = policy
        self.clock = clock
        self.sessionIDGenerator = sessionIDGenerator
        self.runTokenGenerator = runTokenGenerator
    }

    func createSession(negotiatedVersion: String) -> MCPSessionInfo? {
        let now = clock()
        purgeExpired(now: now)
        guard sessions.count < Self.maxSessions else { return nil }
        var candidate = sessionIDGenerator()
        var attempts = 0
        while sessions[candidate] != nil, attempts < 8 {
            candidate = sessionIDGenerator()
            attempts += 1
        }
        guard sessions[candidate] == nil else { return nil }
        let info = MCPSessionInfo(id: candidate, negotiatedVersion: negotiatedVersion, lastActivity: now)
        sessions[candidate] = info
        return info
    }

    /// Validates and touches a session. Expired sessions are removed lazily and never silently reused.
    func validateSession(_ id: String) -> MCPSessionInfo? {
        guard var info = sessions[id] else { return nil }
        if isExpired(info, now: clock()) {
            removeSessionAndTasks(id)
            return nil
        }
        info.lastActivity = clock()
        sessions[id] = info
        return info
    }

    func touchSession(_ id: String) {
        _ = validateSession(id)
    }

    func terminateSession(_ id: String) -> Bool {
        guard sessions[id] != nil else { return false }
        removeSessionAndTasks(id)
        return true
    }

    func removeAllSessions() {
        sessions.removeAll()
        cancelAllTasks()
    }

    func cancelAllTasks() {
        for key in tasks.keys {
            tasks[key]?.cancel()
        }
        tasks.removeAll()
    }

    func sessionCount() -> Int { sessions.count }
    func activeTaskCount() -> Int { tasks.count }
    func containsSession(_ id: String) -> Bool { sessions[id] != nil }
    func sessionInfo(_ id: String) -> MCPSessionInfo? { sessions[id] }

    func hasTask(for key: SessionRequestKey) -> Bool { tasks[key] != nil }
    func currentRunToken(for key: SessionRequestKey) -> UUID? { tasks[key]?.runToken }

    /// Cancels a single task handle; its own completion removes the table entry via runToken matching.
    func cancelTask(for key: SessionRequestKey) {
        tasks[key]?.cancel()
    }

    /// Atomic non-suspending registration: task creation and dictionary insertion happen with no await in between,
    /// so an immediately completing detached task's cleanup cannot run before its entry is stored.
    func startRegistered<T: Sendable>(
        key: SessionRequestKey,
        operation: @escaping @Sendable () async -> T
    ) -> MCPStartResult<T> {
        guard tasks[key] == nil else { return .duplicate }
        let token = runTokenGenerator()
        let task = Task.detached(priority: .userInitiated) { [weak self] in
            let value = await operation()
            await self?.complete(key: key, runToken: token)
            return value
        }
        tasks[key] = InFlightTaskEntry(cancel: { task.cancel() }, runToken: token)
        return .started(task)
    }

    /// Removes the entry only when runToken still matches, protecting newer attempts from stale cleanup.
    func complete(key: SessionRequestKey, runToken: UUID) {
        guard let entry = tasks[key], entry.runToken == runToken else { return }
        tasks.removeValue(forKey: key)
    }

    /// Test/support helper to remove an entry directly (e.g. session invalidate) while cancelling its handle.
    func removeTask(key: SessionRequestKey) {
        tasks[key]?.cancel()
        tasks.removeValue(forKey: key)
    }

    private func isExpired(_ info: MCPSessionInfo, now: TimeInterval) -> Bool {
        switch policy {
        case .thirtyMinutes:
            now - info.lastActivity >= Self.thirtyMinuteInterval
        case .noIdleExpiry:
            false
        }
    }

    private func purgeExpired(now: TimeInterval) {
        let expiredIDs = sessions.values.filter { isExpired($0, now: now) }.map(\.id)
        for id in expiredIDs {
            removeSessionAndTasks(id)
        }
    }

    private func removeSessionAndTasks(_ id: String) {
        sessions.removeValue(forKey: id)
        let matchingKeys = tasks.keys.filter { $0.sessionID == id }
        for key in matchingKeys {
            tasks[key]?.cancel()
            tasks.removeValue(forKey: key)
        }
    }
}
