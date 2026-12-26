import AppKit
import CoreGraphics
@testable import PinSnap
import Testing

@MainActor
private final class KeyableTestWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

@MainActor
struct ComponentAbstractionTests {
    private let screen = CGRect(x: -1440, y: 100, width: 1000, height: 700)

    @Test("FloatingPlacement below/above flips and honors horizontal alignment on negative-origin screens")
    func placementBelowOrAboveAndAlignment() {
        let size = CGSize(width: 200, height: 40)
        let bottomAnchor = CGRect(x: -1430, y: 108, width: 80, height: 20)
        let above = FloatingPlacement.frameBelowOrAbove(
            size: size,
            anchor: bottomAnchor,
            in: screen,
            alignment: .center
        )
        #expect(above.minY >= bottomAnchor.maxY)
        #expect(screen.contains(above))
        #expect(abs(above.midX - bottomAnchor.midX) < 0.01 || abs(above.minX - (screen.minX + 6)) < 0.01)

        let topAnchor = CGRect(x: -600, y: 750, width: 80, height: 30)
        let below = FloatingPlacement.frameBelowOrAbove(
            size: size,
            anchor: topAnchor,
            in: screen,
            alignment: .end
        )
        #expect(below.maxY <= topAnchor.minY)
        #expect(abs(below.maxX - topAnchor.maxX) < 0.01)
        #expect(screen.contains(below))
    }

    @Test("FloatingPlacement above-first and oversized clamps stay inside bounds")
    func placementAboveAndOversized() {
        let size = CGSize(width: 140, height: 26)
        let midAnchor = CGRect(x: -900, y: 400, width: 28, height: 26)
        let above = FloatingPlacement.frameAboveOrBelow(size: size, anchor: midAnchor, in: screen)
        #expect(above.minY > midAnchor.maxY)
        #expect(abs(above.midX - midAnchor.midX) < 0.01)

        let huge = FloatingPlacement.frameAboveOrBelow(
            size: CGSize(width: 300, height: 120),
            anchor: midAnchor,
            in: CGRect(x: 0, y: 0, width: 100, height: 80)
        )
        #expect(huge == CGRect(x: 6, y: 6, width: 88, height: 68))
    }

    @Test("FloatingPlacement beside right/left flips and clamps vertically")
    func placementBeside() {
        let size = CGSize(width: 240, height: 360)
        let leftAnchor = CGRect(x: 0, y: 100, width: 100, height: 200)
        let bounds = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let right = FloatingPlacement.frameBesideRightOrLeft(size: size, anchor: leftAnchor, in: bounds)
        #expect(right.minX == leftAnchor.maxX + 12)

        let rightAnchor = CGRect(x: 1300, y: 100, width: 100, height: 200)
        let left = FloatingPlacement.frameBesideRightOrLeft(size: size, anchor: rightAnchor, in: bounds)
        #expect(left.maxX <= rightAnchor.minX)
        #expect(bounds.contains(left))
    }

    @Test("SharedColorPanelCoordinator only lets the current owner dismiss and restores window level")
    func colorPanelOwnership() {
        let coordinator = SharedColorPanelCoordinator.shared
        let ownerA = ToolbarView(frame: .zero, mode: .capture)
        let ownerB = ToolbarView(frame: .zero, mode: .pinAnnotation)
        let originalLevel = NSColorPanel.shared.level

        coordinator.present(
            owner: ownerA,
            target: ownerA,
            action: #selector(ToolbarView.customColorPanelChanged(_:)),
            color: .red
        )
        #expect(coordinator.owner === ownerA)
        #expect(NSColorPanel.shared.level.rawValue > NSWindow.Level.screenSaver.rawValue)

        coordinator.dismissIfOwned(by: ownerB)
        #expect(coordinator.owner === ownerA)
        coordinator.closeUnownedPanel()
        #expect(NSColorPanel.shared.isVisible)

        coordinator.dismissIfOwned(by: ownerA)
        #expect(coordinator.owner == nil)
        #expect(NSColorPanel.shared.level == originalLevel)
        #expect(!NSColorPanel.shared.isVisible)
    }

    @Test("StepperPresetField normalizes text, stepper, and preset edits consistently")
    func stepperPresetFieldNormalization() {
        let field = StepperPresetField(
            labelText: "Radius",
            minValue: 0,
            maxValue: 20,
            initialValue: 4,
            presets: [0, 8],
            fallbackValue: 4
        )
        #expect(field.value == 4)
        field.value = 25
        #expect(field.textField.stringValue == "20")
        #expect(field.stepper.integerValue == 20)

        field.textField.stringValue = "8.6"
        #expect(field.value == 9)
        field.textField.stringValue = "not-a-number"
        #expect(field.value == 4)
        #expect(field.textField.accessibilityIdentifier() == "")

        let buttons = field.subviews
            .compactMap { $0 as? NSStackView }
            .flatMap(\.arrangedSubviews)
            .compactMap { $0 as? NSButton }
        #expect(buttons.map(\.title) == ["0", "8"])
        if let presetAction = buttons.first?.action, let firstButton = buttons.first {
            NSApp.sendAction(presetAction, to: firstButton.target, from: firstButton)
        }
        #expect(field.value == 0)
        #expect(field.stepper.integerValue == 0)
    }

    @Test("AnnotationSessionLogic select hit action and eraser segment sampling are deterministic")
    func sessionLogicHelpers() {
        let textItem = AnnotationItem(kind: .text(origin: CGPoint(x: 30, y: 30), content: "hi", fontSize: 18))
        let action = AnnotationSessionLogic.selectAction(
            at: CGPoint(x: 35, y: 35),
            clickCount: 2,
            selected: nil,
            items: [textItem]
        )
        guard case .editText = action else {
            Issue.record("Expected double-click on text to request editText")
            return
        }
        let miss = AnnotationSessionLogic.selectAction(
            at: CGPoint(x: 5, y: 5),
            clickCount: 1,
            selected: nil,
            items: [textItem]
        )
        guard case .none = miss else {
            Issue.record("Expected miss to return none")
            return
        }

        #expect(AnnotationSessionLogic.drawPoints(
            tool: .freehand,
            existing: [CGPoint(x: 0, y: 0)],
            next: CGPoint(x: 2, y: 2)
        ).count == 2)
        #expect(AnnotationSessionLogic.drawPoints(
            tool: .line,
            existing: [CGPoint(x: 0, y: 0)],
            next: CGPoint(x: 2, y: 2)
        ).count == 1)
    }

    @Test("Shared annotation session state bridge and toolbar bindings stay in sync across canvases")
    func sharedToolbarSessionParity() throws {
        var state = AnnotationToolState(tool: .rectangle)
        let prefs = CapturePreferences(
            annotationColor: .blue,
            lineWidth: 7,
            fontSize: 26,
            opacity: 0.5,
            highlighterOpacity: 0.6,
            lineStyle: .dashed,
            arrowStyle: .double,
            shapeFilled: true,
            textBackgroundEnabled: true,
            textStrokeEnabled: true,
            magnifierShape: .square,
            magnifierFactor: 3,
            magnifierConnectorEnabled: false
        )
        state.apply(stylePreferences: prefs)
        let merged = state.merged(stylePreferences: CapturePreferences())
        #expect(merged.annotationColor == .blue && merged.lineWidth == 7 && merged.magnifierFactor == 3)
        #expect(!merged.magnifierConnectorEnabled && merged.shapeFilled)

        let image = try #require(makeTestBitmap())
        let selection = SelectionView(image: image, screenSize: CGSize(width: 200, height: 200))
        let pinToolbar = ToolbarView(frame: .zero, mode: .pinAnnotation)
        let pin = PinAnnotationCanvasView(
            baseImage: image,
            logicalSize: CGSize(width: 200, height: 200),
            toolbarView: pinToolbar
        )
        defer {
            selection.cleanup()
            pin.cleanup()
        }

        selection.history.append(AnnotationItem(kind: .rectangle(rect: CGRect(x: 20, y: 20, width: 40, height: 30))))
        pin.history.append(AnnotationItem(kind: .rectangle(rect: CGRect(x: 20, y: 20, width: 40, height: 30))))
        selection.selectedAnnotationID = selection.history.annotations.first?.id
        pin.selectedAnnotationID = pin.history.annotations.first?.id

        selection.toolbarView.onSelectColor?(.green)
        pin.toolbarView.onSelectColor?(.green)
        #expect(selection.activeColor == .green && pin.activeColor == .green)
        #expect(selection.history.annotations.first?.color == .green)
        #expect(pin.history.annotations.first?.color == .green)

        selection.toolbarView.onUndo?()
        pin.toolbarView.onUndo?()
        #expect(selection.history.annotations.first?.color != .green)
        #expect(pin.history.annotations.first?.color != .green)
    }

    @Test("Cross-screen text input installs the field on and focuses the overlay host window, not the primary window")
    func crossScreenTextInputFocusesHostWindow() throws {
        let primaryWindow = KeyableTestWindow(
            contentRect: CGRect(x: 0, y: 0, width: 400, height: 300),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        let secondaryWindow = KeyableTestWindow(
            contentRect: CGRect(x: 400, y: 0, width: 300, height: 300),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        primaryWindow.isReleasedWhenClosed = false
        secondaryWindow.isReleasedWhenClosed = false
        defer {
            primaryWindow.orderOut(nil)
            primaryWindow.close()
            secondaryWindow.orderOut(nil)
            secondaryWindow.close()
        }

        let image = try #require(makeTestBitmap())
        let view = SelectionView(image: image, screenSize: CGSize(width: 400, height: 300))
        defer { view.cleanup() }
        primaryWindow.contentView?.addSubview(view)

        let secondaryHost = NSView(frame: CGRect(x: 0, y: 0, width: 300, height: 300))
        secondaryWindow.contentView?.addSubview(secondaryHost)
        view.overlayHostProvider = { _ in
            SelectionOverlayHost(
                view: secondaryHost,
                originInPrimaryLocal: CGPoint(x: -300, y: 0),
                bounds: secondaryHost.bounds
            )
        }

        view.beginTextInput(at: CGPoint(x: -80, y: 50))
        let field = try #require(view.activeTextField)
        #expect(field.superview === secondaryHost)
        #expect(field.window === secondaryWindow)
        let editor = try #require(secondaryWindow.firstResponder as? NSTextView)
        #expect(editor === field.currentEditor())

        field.stringValue = "Secondary text"
        view.commitActiveTextIfNeeded()
        #expect(view.annotations.contains { item in
            if case let .text(_, content, _) = item.kind { return content == "Secondary text" }
            return false
        })
    }

    @Test("New text origin preserves negative primary-local y on selection while pin clamps its bottom edge")
    func negativePrimaryLocalTextOriginPreserved() throws {
        let image = try #require(makeTestBitmap())
        let selection = SelectionView(image: image, screenSize: CGSize(width: 200, height: 200))
        defer { selection.cleanup() }
        selection.beginTextInput(at: CGPoint(x: -80, y: -60))
        selection.activeTextField?.stringValue = "Below primary"
        selection.commitActiveTextIfNeeded()

        guard case let .text(origin, _, _) = selection.annotations.last?.kind else {
            Issue.record("Expected a committed text annotation")
            return
        }
        #expect(origin.x == -80)
        #expect(origin.y < -60)

        let pin = PinAnnotationCanvasView(
            baseImage: image,
            logicalSize: CGSize(width: 200, height: 200),
            toolbarView: ToolbarView(frame: .zero, mode: .pinAnnotation)
        )
        defer { pin.cleanup() }
        pin.beginTextInput(at: CGPoint(x: 10, y: 4))
        pin.activeTextField?.stringValue = "Bottom edge"
        pin.commitActiveTextIfNeeded()
        guard case let .text(pinOrigin, _, _) = pin.annotations.last?.kind else {
            Issue.record("Expected a committed pin text annotation")
            return
        }
        #expect(pinOrigin.y == 0)
    }

    private func makeTestBitmap() -> CGImage? {
        let context = CGContext(
            data: nil,
            width: 200,
            height: 200,
            bitsPerComponent: 8,
            bytesPerRow: 200 * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
        return context?.makeImage()
    }
}
