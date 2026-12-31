import AppKit
import Carbon.HIToolbox
import CoreGraphics
import Foundation
@testable import PinSnap
import Testing

@MainActor
struct MagnifierAndPreferencesTests {
    private func makePixelStripImage() throws -> CGImage {
        let width = 8
        let height = 8
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for row in 0 ..< height {
            for col in 0 ..< width {
                let idx = (row * width + col) * 4
                pixels[idx] = UInt8(col * 32)
                pixels[idx + 1] = UInt8(row * 32)
                pixels[idx + 2] = 0xAA
                pixels[idx + 3] = 255
            }
        }
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let ctx = try #require(CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ))
        return try #require(ctx.makeImage())
    }

    @Test(
        "MagnifierSampling supports 2x Retina single-pixel steps and clamps boundaries without overshoot"
    )
    func retinaPixelNudgeAndClamp() {
        // 8x8 px displayed in 4x4 pt (2x Retina)
        let base = MagnifierSampling.resolveSample(
            cursorLocalPoint: CGPoint(x: 0.1, y: 3.9),
            offsetX: 0,
            offsetY: 0,
            screenSize: CGSize(width: 4, height: 4),
            imagePixelSize: CGSize(width: 8, height: 8)
        )
        #expect(base.pixelX == 0 && base.pixelY == 0)

        let nudgedRight = MagnifierSampling.resolveSample(
            cursorLocalPoint: CGPoint(x: 0.1, y: 3.9),
            offsetX: 1,
            offsetY: 0,
            screenSize: CGSize(width: 4, height: 4),
            imagePixelSize: CGSize(width: 8, height: 8)
        )
        #expect(nudgedRight.pixelX == 1 && nudgedRight.pixelY == 0)
        #expect(nudgedRight.effectiveOffsetX == 1)

        let overEdge = MagnifierSampling.resolveSample(
            cursorLocalPoint: CGPoint(x: 0.1, y: 3.9),
            offsetX: -5,
            offsetY: 99,
            screenSize: CGSize(width: 4, height: 4),
            imagePixelSize: CGSize(width: 8, height: 8)
        )
        #expect(overEdge.pixelX == 0 && overEdge.pixelY == 7)
        #expect(overEdge.effectiveOffsetX == 0 && overEdge.effectiveOffsetY == 7)
    }

    @Test(
        "SelectionView supports Shift+C cycling, WASD single-pixel nudge, and exact C copy results"
    )
    func selectionViewColorFormatAndWASDConsistency() throws {
        let suite = "PinSnapTests.ColorPrefs.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = CapturePreferencesStore(defaults: defaults)

        let image = try makePixelStripImage()
        let view = SelectionView(
            image: image,
            screenSize: CGSize(width: 4, height: 4),
            magnifierEnabled: true,
            preferencesStore: store
        )
        view.lastMagnifierCursorPoint = CGPoint(x: 0.1, y: 3.9) // (0, 0)
        view.refreshMagnifier(at: CGPoint(x: 0.1, y: 3.9))

        var picked: [String] = []
        view.onPickColor = { picked.append($0) }

        // Shift+C: hexUpper -> hexLower
        view.cycleColorFormat()
        #expect(view.activeColorFormat == .hexLower)
        #expect(store.load().colorFormat == .hexLower)
        #expect(view.magnifierView.colorFormat == .hexLower)

        // WASD right 1 physical pixel, down 1 physical pixel -> (1, 1)
        view.nudgeMagnifier(dx: 1, dy: 0)
        view.nudgeMagnifier(dx: 0, dy: 1)
        #expect(view.magnifierView.samplePixelX == 1)
        #expect(view.magnifierView.samplePixelY == 1)

        view.handleColorPickKey()
        let expectedColor = try #require(ColorConversion.sRGBPixelColor(in: image, x: 1, y: 1))
        #expect(picked.last == expectedColor.formatted(as: .hexLower))
        #expect(picked.last == view.magnifierView.currentFormattedColor)
    }

    @Test("CapturePreferencesStore persists, tolerates invalid values, and resetting defaults preserves color format")
    func preferencesPersistenceValidationAndReset() throws {
        let suite = "PinSnapTests.CapturePrefs.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = CapturePreferencesStore(defaults: defaults)

        var custom = CapturePreferences.default
        custom.colorFormat = .hsl
        custom.annotationColor = .blue
        custom.lineWidth = 7
        custom.fontSize = 26
        custom.opacity = 0.65
        custom.highlighterOpacity = 0.35
        custom.lineStyle = .dashed
        custom.arrowStyle = .double
        custom.shapeFilled = true
        custom.textBackgroundEnabled = true
        custom.textStrokeEnabled = true
        custom.magnifierShape = .square
        custom.magnifierFactor = 3.0
        custom.magnifierConnectorEnabled = false
        custom.exportStyleEnabled = true
        custom.sizeUnit = .pt
        store.save(custom)

        #expect(store.load() == custom)

        // Invalid values safely fall back or clamp
        defaults.set("invalid", forKey: "capture.colorFormat")
        defaults.set(-10.0, forKey: "annotation.defaultLineWidth")
        defaults.set(99.0, forKey: "annotation.defaultOpacity")
        let recovered = store.load()
        #expect(recovered.colorFormat == .hexUpper)
        #expect(recovered.lineWidth == 4)
        #expect(recovered.opacity == 1.0)

        custom.colorFormat = .hsv
        store.save(custom)
        let afterReset = store.resetAnnotationDefaults()
        #expect(afterReset.colorFormat == .hsv)
        #expect(afterReset.annotationColor == .red)
        #expect(afterReset.sizeUnit == .px)
        #expect(afterReset.shapeFilled == false)
        #expect(afterReset.exportStyleEnabled == false)
    }
}

@MainActor
struct MagnifierReplayAndLayoutTests {
    private func makeSolidImage(red: UInt8, green: UInt8, blue: UInt8) throws -> CGImage {
        let width = 40
        let height = 40
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for index in stride(from: 0, to: pixels.count, by: 4) {
            pixels[index] = red
            pixels[index + 1] = green
            pixels[index + 2] = blue
            pixels[index + 3] = 255
        }
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let ctx = try #require(CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ))
        return try #require(ctx.makeImage())
    }

    @Test(
        "Magnifier readout and target image sync immediately on history replay enter/switch/exit without mouse movement"
    )
    func magnifierRefreshesAcrossHistoryReplayTransitions() throws {
        let greenLive = try makeSolidImage(red: 0, green: 255, blue: 0)
        let redHistory = try makeSolidImage(red: 255, green: 0, blue: 0)
        let blueHistory = try makeSolidImage(red: 0, green: 0, blue: 255)
        let historyStore = CaptureHistoryStore()
        historyStore.record(CaptureHistoryEntry(
            croppedBaseImage: redHistory,
            localSelectionRect: CGRect(x: 0, y: 0, width: 40, height: 40),
            globalSelectionRect: .zero
        ))
        historyStore.record(CaptureHistoryEntry(
            croppedBaseImage: blueHistory,
            localSelectionRect: CGRect(x: 50, y: 50, width: 30, height: 30),
            globalSelectionRect: .zero
        ))

        let view = SelectionView(
            image: greenLive,
            screenSize: CGSize(width: 100, height: 100),
            magnifierEnabled: true,
            historyStore: historyStore
        )
        // A previously hidden magnifier stays hidden after switching history replay
        view.stepHistoryBackward()
        #expect(view.magnifierView.isHidden)
        view.stepHistoryForward()

        view.lastMagnifierCursorPoint = CGPoint(x: 20, y: 20)
        view.refreshMagnifier(at: CGPoint(x: 20, y: 20))
        #expect(!view.magnifierView.isHidden)
        #expect(view.magnifierView.currentFormattedColor == "#00FF00")

        view.stepHistoryBackward() // Newest: blue
        #expect(view.magnifierView.currentFormattedColor == "#0000FF")
        view.stepHistoryBackward() // Older: red
        #expect(view.magnifierView.currentFormattedColor == "#FF0000")
        view.stepHistoryForward() // Back to blue
        #expect(view.magnifierView.currentFormattedColor == "#0000FF")
        view.stepHistoryForward() // Exit replay, back to live green
        #expect(!view.isReplayingHistory)
        #expect(view.magnifierView.currentFormattedColor == "#00FF00")
        #expect(!view.magnifierView.isHidden)
    }

    @Test(
        "Temporary export style in history replay is not written to global prefs when changing format or unit"
    )
    func replayDoesNotPollutePersistedExportStylePreference() throws {
        let suite = "PinSnapTests.ReplayPrefs.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let prefsStore = CapturePreferencesStore(defaults: defaults)
        prefsStore.save(CapturePreferences.default)

        let historyStore = CaptureHistoryStore()
        let entryImage = try makeSolidImage(red: 10, green: 20, blue: 30)
        let liveImage = try makeSolidImage(red: 200, green: 200, blue: 200)
        historyStore.record(CaptureHistoryEntry(
            croppedBaseImage: entryImage,
            localSelectionRect: CGRect(x: 10, y: 10, width: 40, height: 40),
            globalSelectionRect: .zero,
            exportStyle: .cardPreset
        ))
        let view = SelectionView(
            image: liveImage,
            screenSize: CGSize(width: 100, height: 100),
            preferencesStore: prefsStore,
            historyStore: historyStore
        )

        view.stepHistoryBackward()
        #expect(view.activeExportStyle == .cardPreset)
        view.cycleColorFormat()
        view.toggleSizeUnit()
        #expect(prefsStore.load().colorFormat == .hexLower)
        #expect(prefsStore.load().sizeUnit == .pt)
        #expect(!prefsStore.load().exportStyleEnabled)

        view.stepHistoryForward()
        #expect(!view.isReplayingHistory)
        #expect(view.activeExportStyle == .none)
        #expect(!prefsStore.load().exportStyleEnabled)
    }

    @Test(
        "After deselecting an annotation or switching tools, fill mode toolbar display matches newly drawn annotations"
    )
    func shapeFillToolbarStateMatchesNewAnnotation() throws {
        let view = try SelectionView(
            image: makeSolidImage(red: 255, green: 255, blue: 255),
            screenSize: CGSize(width: 40, height: 40)
        )
        view.selectionRect = CGRect(x: 0, y: 0, width: 40, height: 40)
        let filled = AnnotationItem(
            kind: .rectangle(rect: CGRect(x: 2, y: 2, width: 10, height: 10)),
            isFilled: true
        )
        view.history.append(filled)
        view.activeShapeFilled = false

        view.selectedAnnotationID = filled.id
        #expect(view.toolbarView.isShapeFilled)
        view.selectedAnnotationID = nil
        #expect(!view.toolbarView.isShapeFilled)

        view.activeShapeFilled = true
        let stroked = AnnotationItem(
            kind: .rectangle(rect: CGRect(x: 15, y: 15, width: 10, height: 10)),
            isFilled: false
        )
        view.history.append(stroked)
        view.selectedAnnotationID = stroked.id
        #expect(!view.toolbarView.isShapeFilled)
        view.toolbarView.onSelectTool?(.rectangle)
        #expect(view.activeShapeFilled)
        #expect(view.selectedAnnotationID == nil)
        #expect(view.toolbarView.isShapeFilled)

        let draft = view.makeAnnotationItem(
            tool: .rectangle,
            start: CGPoint(x: 5, y: 5),
            end: CGPoint(x: 20, y: 20),
            points: []
        )
        #expect(draft?.isFilled == view.toolbarView.isShapeFilled)
    }

    @Test("WASD hint is off with a selection; pressing W shows a brief hint without changing sampling offset")
    func wasdWithSelectionShowsHintWithoutNudging() throws {
        let view = try SelectionView(
            image: makeSolidImage(red: 255, green: 255, blue: 255),
            screenSize: CGSize(width: 40, height: 40)
        )
        view.selectionRect = CGRect(x: 0, y: 0, width: 40, height: 40)
        view.magnifierView.canNudgePixel = view.selectionRect == nil
        #expect(!view.magnifierView.readoutHintText.contains("WASD"))
        view.magnifierPixelOffsetX = 0
        let event = try #require(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "w",
            charactersIgnoringModifiers: "w",
            isARepeat: false,
            keyCode: UInt16(kVK_ANSI_W)
        ))
        view.keyDown(with: event)
        #expect(view.hintText?.contains("WASD") == true)
        #expect(view.magnifierPixelOffsetX == 0)
    }

    @Test("Longest readout and hint text for every magnifier color format stay within panel bounds")
    func magnifierPrimaryReadoutFitsPanelForAllFormats() throws {
        let colors: [SRGBColor] = [
            SRGBColor(red: 0, green: 1, blue: 0), // HSL(120°, 100%, 50%)
            .white, // RGB(255, 255, 255)
            SRGBColor(red: 1, green: 0, blue: 0) // HSV(0°, 100%, 100%)
        ]
        let innerRightEdge = MagnifierView.panelSize.width - 6
        for color in colors {
            let bytes = color.rgbBytes
            let image = try makeSolidImage(
                red: UInt8(bytes.red),
                green: UInt8(bytes.green),
                blue: UInt8(bytes.blue)
            )
            let magnifier = MagnifierView(image: image, screenSize: CGSize(width: 40, height: 40))
            magnifier.update(forLocalPoint: CGPoint(x: 10, y: 10), in: CGRect(x: 0, y: 0, width: 40, height: 40))
            for format in ColorFormat.allCases {
                magnifier.colorFormat = format
                let width = (magnifier.currentFormattedColor as NSString)
                    .size(withAttributes: [.font: MagnifierView.primaryReadoutFont]).width
                #expect(31 + width <= innerRightEdge, "\(format) readout too wide: \(magnifier.currentFormattedColor)")
            }
        }
        let blackImage = try makeSolidImage(red: 0, green: 0, blue: 0)
        for flag in [true, false] {
            let magnifier = MagnifierView(image: blackImage, screenSize: CGSize(width: 40, height: 40))
            magnifier.canNudgePixel = flag
            let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 9)]
            let hintWidth = (magnifier.readoutHintText as NSString).size(withAttributes: attrs).width
            #expect(10 + hintWidth <= MagnifierView.panelSize.width - 4)
        }
    }
}
