import Carbon.HIToolbox
import OSLog

@MainActor
final class HotKeyManager {
    private final class WeakBox {
        weak var manager: HotKeyManager?
        init(_ manager: HotKeyManager) { self.manager = manager }
    }

    private static var nextToken: UInt = 1
    private static var registry: [UInt: WeakBox] = [:]

    private let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "io.github.solarisbytes.PinSnap",
        category: "HotKey"
    )
    private let token: UInt

    private static let temporaryEscapeID: UInt32 = 10000
    private var hotKeyRefs: [HotKeyAction: EventHotKeyRef] = [:]
    private var currentShortcuts: [HotKeyAction: HotKeyShortcut] = [:]
    private(set) var lastUpdateRolledBackCleanly = true

    /// 测试注入注册表；生产环境为 nil 时使用 Carbon RegisterEventHotKey。
    var registerShortcutsOverride: (([HotKeyAction: HotKeyShortcut]) -> [String])?
    var unregisterHotKeysOverride: (() -> Void)?
    private var temporaryEscapeRef: EventHotKeyRef?
    private var onTemporaryEscape: (() -> Void)?
    private var eventHandlerRef: EventHandlerRef?
    private(set) var isRunning = false

    var onAction: ((HotKeyAction) -> Void)?
    var shouldIgnoreEvent: (() -> Bool)?

    private static let signature: OSType = 0x5053_4E50 // 'PSNP'

    init() {
        token = Self.nextToken
        Self.nextToken &+= 1
        if Self.nextToken == 0 { Self.nextToken = 1 }
    }

    fileprivate static func dispatch(token: UInt, actionID: UInt32) {
        guard let box = registry[token], let manager = box.manager else {
            registry.removeValue(forKey: token)
            return
        }
        manager.handleHotKey(actionID: actionID)
    }

    /// 启动事件监听并注册全部动作快捷键；返回注册失败的快捷键描述，便于上层提示冲突。
    @discardableResult
    func start(shortcuts: [HotKeyAction: HotKeyShortcut]) -> [String] {
        unregisterHotKeys()
        currentShortcuts = shortcuts
        guard installEventHandlerIfNeeded() else {
            isRunning = false
            return HotKeyAction.allCases.compactMap { action in
                shortcuts[action].map { "\(action.title)(\($0.displayString))" }
            }
        }
        isRunning = true
        return register(shortcuts: shortcuts)
    }

    /// 录制快捷键期间临时注销全局热键，防止现有快捷键拦截按键。
    func suspend() {
        unregisterTemporaryEscape()
        unregisterHotKeys()
    }

    /// 延时截图期间临时占用 Esc（Carbon 热键无需 Accessibility），用于跨应用取消倒计时。
    func registerTemporaryEscape(onEscape: @escaping () -> Void) -> Bool {
        unregisterTemporaryEscape()
        guard installEventHandlerIfNeeded() else { return false }
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            UInt32(kVK_Escape),
            0,
            EventHotKeyID(signature: Self.signature, id: Self.temporaryEscapeID),
            GetApplicationEventTarget(),
            0,
            &ref
        )
        guard status == noErr, let ref else {
            logger.error("Failed to temporarily register Escape hotkey: \(status, privacy: .public)")
            return false
        }
        temporaryEscapeRef = ref
        onTemporaryEscape = onEscape
        return true
    }

    func unregisterTemporaryEscape() {
        if let temporaryEscapeRef {
            UnregisterEventHotKey(temporaryEscapeRef)
            self.temporaryEscapeRef = nil
        }
        onTemporaryEscape = nil
    }

    /// 注销旧热键后注册新热键；`rollbackOnFailure` 为 true 时失败不残留半注册状态。
    @discardableResult
    func update(shortcuts: [HotKeyAction: HotKeyShortcut], rollbackOnFailure: Bool = true) -> [String] {
        lastUpdateRolledBackCleanly = true
        if let registerShortcutsOverride, let unregisterHotKeysOverride {
            unregisterHotKeysOverride()
            let failures = registerShortcutsOverride(shortcuts)
            if failures.isEmpty {
                currentShortcuts = shortcuts
            } else if rollbackOnFailure {
                unregisterHotKeysOverride()
                let rollbackFailures = registerShortcutsOverride(currentShortcuts)
                lastUpdateRolledBackCleanly = rollbackFailures.isEmpty
            }
            return failures
        }

        let previousShortcuts = currentShortcuts
        unregisterHotKeys()
        guard installEventHandlerIfNeeded() else {
            isRunning = false
            return HotKeyAction.allCases.compactMap { action in
                shortcuts[action].map { "\(action.title)(\($0.displayString))" }
            }
        }
        isRunning = true
        let failures = register(shortcuts: shortcuts)
        if failures.isEmpty {
            currentShortcuts = shortcuts
        } else if rollbackOnFailure {
            unregisterHotKeys()
            let rollbackFailures = register(shortcuts: previousShortcuts)
            lastUpdateRolledBackCleanly = rollbackFailures.isEmpty
            logger
                .error("New hotkey registration failed; rollback failures: \(rollbackFailures.count, privacy: .public)")
        }
        return failures
    }

    func stop() {
        unregisterTemporaryEscape()
        unregisterHotKeys()
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
            self.eventHandlerRef = nil
        }
        Self.registry.removeValue(forKey: token)
        isRunning = false
    }

    private func handleHotKey(actionID: UInt32) {
        if actionID == Self.temporaryEscapeID {
            onTemporaryEscape?()
            return
        }
        guard let action = HotKeyAction.from(carbonID: actionID) else { return }
        if shouldIgnoreEvent?() == true {
            logger.info("Frontmost app is in ignore list; skipped hotkey action: \(action.rawValue, privacy: .public)")
            return
        }
        onAction?(action)
    }

    private func installEventHandlerIfNeeded() -> Bool {
        if eventHandlerRef != nil {
            Self.registry[token] = WeakBox(self)
            return true
        }
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        Self.registry[token] = WeakBox(self)
        let userData = UnsafeMutableRawPointer(bitPattern: token)
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            hotKeyEventCallback,
            1,
            &eventType,
            userData,
            &eventHandlerRef
        )
        if status != noErr {
            Self.registry.removeValue(forKey: token)
            logger.error("Failed to install global hotkey event handler: \(status, privacy: .public)")
            return false
        }
        return true
    }

    private func register(shortcuts: [HotKeyAction: HotKeyShortcut]) -> [String] {
        var failures: [String] = []
        for action in HotKeyAction.allCases {
            guard let shortcut = shortcuts[action] else { continue }
            var ref: EventHotKeyRef?
            let status = registerHotKey(shortcut, actionID: action.carbonID, ref: &ref)
            if status == noErr, let ref {
                hotKeyRefs[action] = ref
            } else {
                failures.append("\(action.title)(\(shortcut.displayString))")
                logger
                    .error(
                        "Failed to register hotkey \(action.rawValue, privacy: .public): \(status, privacy: .public)"
                    )
            }
        }
        return failures
    }

    private func registerHotKey(
        _ shortcut: HotKeyShortcut,
        actionID: UInt32,
        ref: inout EventHotKeyRef?
    ) -> OSStatus {
        let hotKeyID = EventHotKeyID(signature: Self.signature, id: actionID)
        return RegisterEventHotKey(
            shortcut.keyCode,
            shortcut.carbonModifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &ref
        )
    }

    private func unregisterHotKeys() {
        for (_, ref) in hotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        hotKeyRefs.removeAll()
    }
}

private func hotKeyEventCallback(
    _: EventHandlerCallRef?,
    event: EventRef?,
    userData: UnsafeMutableRawPointer?
) -> OSStatus {
    guard let event, let userData else { return OSStatus(eventNotHandledErr) }
    var hotKeyID = EventHotKeyID()
    let status = GetEventParameter(
        event,
        EventParamName(kEventParamDirectObject),
        EventParamType(typeEventHotKeyID),
        nil,
        MemoryLayout<EventHotKeyID>.size,
        nil,
        &hotKeyID
    )
    guard status == noErr else { return status }
    guard hotKeyID.signature == 0x5053_4E50 else { return OSStatus(eventNotHandledErr) }

    // Carbon 应用事件处理器固定在主线程调用；以整数令牌跨闭包传递，通过弱引用表分发避免悬空指针。
    let token = UInt(bitPattern: userData)
    MainActor.assumeIsolated {
        HotKeyManager.dispatch(token: token, actionID: hotKeyID.id)
    }
    return noErr
}
