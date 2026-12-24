import AppKit
@testable import PinSnap
import Testing

@MainActor
struct ExactSizeInputTests {
    private func makeView(
        screenSize: CGSize = CGSize(width: 300, height: 200),
        pixelSize: CGSize = CGSize(width: 600, height: 400)
    ) throws -> SelectionView {
        let context = try #require(
            CGContext(
                data: nil,
                width: Int(pixelSize.width),
                height: Int(pixelSize.height),
                bitsPerComponent: 8,
                bytesPerRow: Int(pixelSize.width) * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        )
        let image = try #require(context.makeImage())
        let view = SelectionView(image: image, screenSize: screenSize, magnifierEnabled: false)
        view.selectionRect = CGRect(x: 60, y: 50, width: 50, height: 40)
        return view
    }

    @Test("精确尺寸输入条使用内联控件并预填当前像素尺寸，不创建模态窗口")
    func beginExactSizeInputPrefillsPixelValues() throws {
        let view = try makeView()
        view.toolbarView.isHidden = false

        view.beginExactSizeInput()

        #expect(view.isEditingExactSize)
        #expect(view.exactSizeWidthField?.stringValue == "100")
        #expect(view.exactSizeHeightField?.stringValue == "80")
        #expect(view.toolbarView.isHidden)
        #expect(view.window == nil)
    }

    @Test("px 单位下提交精确尺寸按像素比例换算为选区尺寸并恢复工具栏")
    func commitExactSizeInputAppliesPixelSize() throws {
        let view = try makeView()
        view.beginExactSizeInput()
        view.exactSizeWidthField?.stringValue = "200"
        view.exactSizeHeightField?.stringValue = "100"

        let committed = view.commitExactSizeInput()

        #expect(committed)
        #expect(!view.isEditingExactSize)
        #expect(view.exactSizeEditorView == nil)
        #expect(!view.toolbarView.isHidden)
        let rect = try #require(view.selectionRect)
        // 200x100 px 在 2x 缩放下对应 100x50 pt，选区中心保持不变
        #expect(abs(rect.width - 100) < 0.01)
        #expect(abs(rect.height - 50) < 0.01)
        #expect(abs(rect.midX - 85) < 0.01)
        #expect(abs(rect.midY - 70) < 0.01)
    }

    @Test("pt 单位下输入条预填并应用 point 尺寸")
    func exactSizeUsesPointUnitWhenSelected() throws {
        let view = try makeView()
        view.sizeUnit = .pt

        view.beginExactSizeInput()
        #expect(view.exactSizeWidthField?.stringValue == "50")
        #expect(view.exactSizeHeightField?.stringValue == "40")

        view.exactSizeWidthField?.stringValue = "120"
        view.exactSizeHeightField?.stringValue = "90"
        #expect(view.commitExactSizeInput())

        let rect = try #require(view.selectionRect)
        #expect(abs(rect.width - 120) < 0.01)
        #expect(abs(rect.height - 90) < 0.01)
    }

    @Test("非法尺寸不修改选区并保留输入条，取消后恢复原工具栏")
    func invalidInputKeepsEditorOpenAndCancelRestores() throws {
        let view = try makeView()
        view.beginExactSizeInput()
        view.exactSizeWidthField?.stringValue = "abc"
        view.exactSizeHeightField?.stringValue = "100"

        #expect(!view.commitExactSizeInput())
        #expect(view.isEditingExactSize)
        #expect(view.selectionRect == CGRect(x: 60, y: 50, width: 50, height: 40))

        view.exactSizeWidthField?.stringValue = "0"
        #expect(!view.commitExactSizeInput())
        #expect(view.isEditingExactSize)

        view.cancelExactSizeInput()
        #expect(!view.isEditingExactSize)
        #expect(!view.toolbarView.isHidden)
        #expect(view.selectionRect == CGRect(x: 60, y: 50, width: 50, height: 40))
    }

    @Test("无有效选区时不打开输入条，cleanup 清理未关闭的输入条")
    func cleanupAndMissingSelectionHandling() throws {
        let view = try makeView()
        view.selectionRect = nil
        view.beginExactSizeInput()
        #expect(!view.isEditingExactSize)

        view.selectionRect = CGRect(x: 60, y: 50, width: 50, height: 40)
        view.beginExactSizeInput()
        #expect(view.isEditingExactSize)
        view.cleanup()
        #expect(!view.isEditingExactSize)
        #expect(view.exactSizeWidthField == nil)
    }
}
