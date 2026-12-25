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

    @Test("Exact size input bar uses inline controls, prefills current pixel size, and creates no modal window")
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

    @Test("Submitting exact size in px converts to selection size by pixel scale and restores the toolbar")
    func commitExactSizeInputAppliesPixelSize() throws {
        let view = try makeView()
        view.beginExactSizeInput()
        view.exactSizeWidthField?.stringValue = "200"
        view.exactSizeHeightField?.stringValue = "100"

        #expect(view.commitExactSizeInput())
        #expect(!view.isEditingExactSize)
        #expect(view.exactSizeEditorView == nil)
        #expect(!view.toolbarView.isHidden)
        let rect = try #require(view.selectionRect)
        // 200x100 px at 2x scale corresponds to 100x50 pt, keeping the selection center unchanged
        #expect(abs(rect.width - 100) < 0.01)
        #expect(abs(rect.height - 50) < 0.01)
        #expect(abs(rect.midX - 85) < 0.01)
        #expect(abs(rect.midY - 70) < 0.01)
    }

    @Test("In pt units the input bar prefills and applies point dimensions")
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

    @Test(
        "Invalid size leaves the selection unchanged and keeps the input bar; cancelling restores the original toolbar"
    )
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

    @Test("Input bar does not open without a valid selection and cleanup removes an unclosed bar")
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
