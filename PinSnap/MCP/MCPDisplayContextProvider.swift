import AppKit
import CoreGraphics
import Foundation

struct MCPScreenContext: Sendable {
    let snapshots: [CaptureScreenSnapshot]
    let primaryMaxY: CGFloat
    let windowNumbers: [Int]
}

@MainActor
protocol ScreenSnapshotProviding: Sendable {
    func currentContext() -> MCPScreenContext
}

struct SystemScreenSnapshotProvider: ScreenSnapshotProviding {
    func currentContext() -> MCPScreenContext {
        let screens = NSScreen.screens
        var snapshots: [CaptureScreenSnapshot] = []
        for screen in screens {
            if let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
                snapshots.append(CaptureScreenSnapshot(
                    frame: screen.frame,
                    scale: screen.backingScaleFactor,
                    displayID: number.uint32Value
                ))
            }
        }
        let primary = screens.first(where: { $0.frame.minX == 0 && $0.frame.minY == 0 }) ?? screens.first
        let windowNumbers = NSApp.windows.map(\.windowNumber).filter { $0 > 0 }
        return MCPScreenContext(
            snapshots: snapshots,
            primaryMaxY: primary?.frame.maxY ?? 0,
            windowNumbers: windowNumbers
        )
    }
}

@MainActor
protocol ScreenSessionStateProviding: Sendable {
    var isSessionActive: Bool { get }
}

/// Tracks session active/resign and screen lock state; physical lock key behavior is M0-unverified.
@MainActor
final class MCPSessionStateMonitor: ScreenSessionStateProviding {
    private(set) var sessionActiveFlag = true
    var onBecameInactive: (() -> Void)?
    private var observers: [NSObjectProtocol] = []

    var isSessionActive: Bool {
        sessionActiveFlag && !isScreenLocked
    }

    var isScreenLocked: Bool {
        guard let dictionary = CGSessionCopyCurrentDictionary() as? [String: Any],
              let value = dictionary["CGSSessionScreenIsLocked"] as? NSNumber
        else { return false }
        return value.boolValue
    }

    func startObserving() {
        stopObserving()
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        observers.append(workspaceCenter.addObserver(
            forName: NSWorkspace.sessionDidResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.sessionActiveFlag = false
                self?.onBecameInactive?()
            }
        })
        observers.append(workspaceCenter.addObserver(
            forName: NSWorkspace.sessionDidBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.sessionActiveFlag = true }
        })
        let distributed = DistributedNotificationCenter.default()
        for name in ["com.apple.screenIsLocked", "com.apple.screenIsUnlocked"] {
            observers.append(distributed.addObserver(
                forName: Notification.Name(name),
                object: nil,
                queue: .main
            ) { [weak self] note in
                let locked = note.name.rawValue == "com.apple.screenIsLocked"
                Task { @MainActor in
                    if locked { self?.onBecameInactive?() }
                }
            })
        }
    }

    func stopObserving() {
        for observer in observers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            DistributedNotificationCenter.default().removeObserver(observer)
        }
        observers.removeAll()
    }
}
