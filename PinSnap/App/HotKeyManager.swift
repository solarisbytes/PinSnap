import Carbon.HIToolbox
import OSLog

@MainActor
final class HotKeyManager {
    private let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "io.github.solarisbytes.PinSnap",
        category: "HotKey"
    )

    private var hotKeyRefs: [HotKeyAction: EventHotKeyRef] = [:]
    private var eventHandlerRef: EventHandlerRef?
    private(set) var isRunning = false

    var onAction: ((HotKeyAction) -> Void)?
    var shouldIgnoreEvent: (() -> Bool)?

    private static let signature: OSType = 0x5053_4E50 // 'PSNP'

    /// 启动事件监听并注册全部动作快捷键；返回注册失败的快捷键描述，便于上层提示冲突。
    @discardableResult
    func start(shortcuts: [HotKeyAction: HotKeyShortcut]) -> [String] {
        installEventHandlerIfNeeded()
        isRunning = true
        return register(shortcuts: shortcuts)
    }

    /// 录制快捷键期间临时注销全局热键，防止现有快捷键拦截按键。
    func suspend() {
        unregisterHotKeys()
    }

    /// 注销旧热键后注册新热键；失败时不残留半注册状态。
    @discardableResult
    func update(shortcuts: [HotKeyAction: HotKeyShortcut]) -> [String] {
        unregisterHotKeys()
        return register(shortcuts: shortcuts)
    }

    func stop() {
        unregisterHotKeys()
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
            self.eventHandlerRef = nil
        }
        isRunning = false
    }

    fileprivate func handleHotKey(actionID: UInt32) {
        guard let action = HotKeyAction.from(carbonID: actionID) else { return }
        if shouldIgnoreEvent?() == true {
            logger.info("前台应用在忽略列表中，已跳过热键动作: \(action.rawValue, privacy: .public)")
            return
        }
        onAction?(action)
    }

    private func installEventHandlerIfNeeded() {
        guard eventHandlerRef == nil else { return }
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let userData = Unmanaged.passUnretained(self).toOpaque()
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            hotKeyEventCallback,
            1,
            &eventType,
            userData,
            &eventHandlerRef
        )
        if status != noErr {
            logger.error("安装全局热键事件处理器失败: \(status, privacy: .public)")
        }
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
                logger.error("注册热键 \(action.rawValue, privacy: .public) 失败: \(status, privacy: .public)")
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

    // Carbon 应用事件处理器固定在主线程调用；以整数地址跨闭包传递避免指针发送告警。
    let userDataAddress = UInt(bitPattern: userData)
    MainActor.assumeIsolated {
        guard let pointer = UnsafeMutableRawPointer(bitPattern: userDataAddress) else { return }
        let manager = Unmanaged<HotKeyManager>.fromOpaque(pointer).takeUnretainedValue()
        manager.handleHotKey(actionID: hotKeyID.id)
    }
    return noErr
}
