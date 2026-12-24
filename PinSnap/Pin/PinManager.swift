import AppKit

@MainActor
final class PinManager {
    private(set) var items: [PinItem] = []

    @discardableResult
    func addPin(image: CGImage, frame: CGRect) -> PinItem {
        let window = PinWindow(image: image, frame: frame)
        let item = PinItem(content: .image(image), window: window)
        items.append(item)
        window.orderFront(nil)
        return item
    }

    func closeAll() {
        let current = items
        items.removeAll()
        for item in current {
            item.window.orderOut(nil)
            item.window.close()
        }
    }

    /// 恢复所有贴图接收鼠标事件；返回实际恢复的贴图数量（幂等）。
    @discardableResult
    func restoreAllMouseEvents() -> Int {
        var restoredCount = 0
        for item in items where item.window.ignoresMouseEvents {
            item.window.ignoresMouseEvents = false
            restoredCount += 1
        }
        return restoredCount
    }
}
