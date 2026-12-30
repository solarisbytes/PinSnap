import AppKit

/// Tracks which privacy-sensitive system states currently require pin windows to be hidden.
struct PinPrivacyState: Equatable, Sendable {
    enum Condition: Hashable, Sendable {
        case sessionInactive
        case screenLocked
        case screensaverRunning
        case displayAsleep
        case systemSleeping
    }

    private(set) var activeConditions: Set<Condition> = []

    var isHidden: Bool { !activeConditions.isEmpty }

    /// Updates one condition and returns whether the overall hidden state changed.
    @discardableResult
    mutating func set(_ condition: Condition, active: Bool) -> Bool {
        let wasHidden = isHidden
        if active {
            activeConditions.insert(condition)
        } else {
            activeConditions.remove(condition)
        }
        return wasHidden != isHidden
    }
}

/// Transiently hides pin windows while the screen is locked, the screensaver runs, the display sleeps, or the user
/// session resigns, then restores them without changing the user's persisted visibility preference.
@MainActor
final class PinPrivacyCoordinator {
    private let pinManager: PinManager
    private var state = PinPrivacyState()
    private var observers: [NSObjectProtocol] = []

    private struct Observation {
        let name: Notification.Name
        let condition: PinPrivacyState.Condition
        let active: Bool
    }

    init(pinManager: PinManager) {
        self.pinManager = pinManager
    }

    private static let workspaceObservations = [
        Observation(
            name: NSWorkspace.sessionDidResignActiveNotification,
            condition: .sessionInactive,
            active: true
        ),
        Observation(
            name: NSWorkspace.sessionDidBecomeActiveNotification,
            condition: .sessionInactive,
            active: false
        ),
        Observation(name: NSWorkspace.screensDidSleepNotification, condition: .displayAsleep, active: true),
        Observation(name: NSWorkspace.screensDidWakeNotification, condition: .displayAsleep, active: false),
        Observation(name: NSWorkspace.willSleepNotification, condition: .systemSleeping, active: true),
        Observation(name: NSWorkspace.didWakeNotification, condition: .systemSleeping, active: false)
    ]

    private static let distributedObservations = [
        Observation(name: Notification.Name("com.apple.screenIsLocked"), condition: .screenLocked, active: true),
        Observation(
            name: Notification.Name("com.apple.screenIsUnlocked"),
            condition: .screenLocked,
            active: false
        ),
        Observation(
            name: Notification.Name("com.apple.screensaver.didstart"),
            condition: .screensaverRunning,
            active: true
        ),
        Observation(
            name: Notification.Name("com.apple.screensaver.didstop"),
            condition: .screensaverRunning,
            active: false
        )
    ]

    func startObserving() {
        stopObserving()
        observe(Self.workspaceObservations, in: NSWorkspace.shared.notificationCenter)
        observe(Self.distributedObservations, in: DistributedNotificationCenter.default())
    }

    private func observe(_ observations: [Observation], in center: NotificationCenter) {
        for observation in observations {
            observers.append(center.addObserver(
                forName: observation.name,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in self?.note(observation.condition, active: observation.active) }
            })
        }
    }

    func stopObserving() {
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        let distributed = DistributedNotificationCenter.default()
        for observer in observers {
            workspaceCenter.removeObserver(observer)
            distributed.removeObserver(observer)
        }
        observers.removeAll()
    }

    func note(_ condition: PinPrivacyState.Condition, active: Bool) {
        guard state.set(condition, active: active) else { return }
        if state.isHidden {
            pinManager.hidePinsForPrivacy()
        } else {
            pinManager.restorePinsAfterPrivacy()
        }
    }
}
