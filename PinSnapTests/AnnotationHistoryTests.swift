import CoreGraphics
@testable import PinSnap
import Testing

struct AnnotationHistoryTests {
    @Test("AnnotationHistory 支持 append、undo、redo 与分支清空")
    func undoRedoFlow() {
        var history = AnnotationHistory()
        #expect(!history.canUndo)
        #expect(!history.canRedo)

        let rectItem = AnnotationItem(kind: .rectangle(rect: CGRect(x: 10, y: 10, width: 50, height: 50)))
        let textItem = AnnotationItem(kind: .text(origin: CGPoint(x: 20, y: 20), content: "Hi", fontSize: 16))
        let mosaicItem = AnnotationItem(kind: .mosaic(rect: CGRect(x: 0, y: 0, width: 30, height: 30)))

        history.append(rectItem)
        history.append(textItem)
        #expect(history.annotations.count == 2)
        #expect(history.canUndo)

        let didUndo = history.undo()
        #expect(didUndo)
        #expect(history.annotations == [rectItem])
        #expect(history.canRedo)

        let didRedo = history.redo()
        #expect(didRedo)
        #expect(history.annotations == [rectItem, textItem])

        history.undo()
        history.append(mosaicItem)
        #expect(!history.canRedo)
        #expect(history.annotations == [rectItem, mosaicItem])

        history.reset()
        #expect(history.annotations.isEmpty)
        #expect(!history.canUndo)
        #expect(!history.canRedo)
        let emptyUndo = history.undo()
        let emptyRedo = history.redo()
        #expect(!emptyUndo)
        #expect(!emptyRedo)

        // clear() 可撤销与重做，空状态下 clear 不压栈
        history.clear()
        #expect(!history.canUndo)
        history.append(rectItem)
        history.clear()
        #expect(history.annotations.isEmpty)
        let undoClear = history.undo()
        #expect(undoClear)
        #expect(history.annotations == [rectItem])
        let redoClear = history.redo()
        #expect(redoClear)
        #expect(history.annotations.isEmpty)

        // undoStack 超过上限时裁剪最早快照
        history.reset()
        for index in 0 ..< (AnnotationHistory.maxUndoDepth + 25) {
            history.append(AnnotationItem(kind: .rectangle(rect: CGRect(x: index, y: 0, width: 10, height: 10))))
        }
        #expect(history.undoCount == AnnotationHistory.maxUndoDepth)
    }

    @MainActor
    @Test("ToolbarView.preferredFrame 下方不足时放到上方并 clamp 在屏幕内")
    func toolbarPlacement() {
        let bounds = CGRect(x: 0, y: 0, width: 1000, height: 600)
        let toolbarSize = CGSize(width: 400, height: 40)

        let bottomSelection = CGRect(x: 300, y: 10, width: 200, height: 100)
        let placedAbove = ToolbarView.preferredFrame(
            toolbarSize: toolbarSize,
            forSelection: bottomSelection,
            in: bounds
        )
        #expect(placedAbove.minY >= bottomSelection.maxY)
        #expect(bounds.contains(placedAbove))
    }

    @MainActor
    @Test("CaptureSession.finish(.copy/.pin) 在清理标注栈前允许 onFinish 渲染标注")
    func finishExportsAnnotationsBeforeCleanup() {
        var pixels = [UInt8](repeating: 255, count: 100 * 100 * 4)
        guard let context = CGContext(
            data: &pixels,
            width: 100,
            height: 100,
            bitsPerComponent: 8,
            bytesPerRow: 100 * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ), let image = context.makeImage() else {
            Issue.record("无法创建测试图像")
            return
        }

        let session = CaptureSession(screenFrame: CGRect(x: 0, y: 0, width: 100, height: 100), image: image)
        session.selectionView.selectionRect = CGRect(x: 10, y: 10, width: 80, height: 80)
        session.selectionView.history.append(AnnotationItem(
            kind: .rectangle(rect: CGRect(x: 20, y: 20, width: 40, height: 40)),
            color: .red,
            lineWidth: 4
        ))

        var capturedCountDuringFinish = -1
        session.onFinish = { finishedSession, _ in
            capturedCountDuringFinish = finishedSession.selectionView.annotations.count
        }
        session.finish(reason: .copy)

        #expect(capturedCountDuringFinish == 1)
        #expect(session.selectionView.annotations.isEmpty)
    }

    @MainActor
    @Test("commitActiveTextIfNeeded 在移除文本框前提交文本")
    func commitActiveTextPreservesContent() {
        var pixels = [UInt8](repeating: 255, count: 200 * 200 * 4)
        guard let context = CGContext(
            data: &pixels,
            width: 200,
            height: 200,
            bitsPerComponent: 8,
            bytesPerRow: 200 * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ), let image = context.makeImage() else {
            Issue.record("无法创建测试图像")
            return
        }

        let view = SelectionView(image: image, screenSize: CGSize(width: 200, height: 200))
        view.beginTextInput(at: CGPoint(x: 40, y: 80))
        view.activeTextField?.stringValue = "PinSnap Test"
        view.commitActiveTextIfNeeded()

        #expect(view.activeTextField == nil)
        #expect(view.annotations.count == 1)
        if case let .text(_, content, _) = view.annotations.first?.kind {
            #expect(content == "PinSnap Test")
        } else {
            Issue.record("期望提交为文本标注")
        }
    }
}
