import CoreGraphics
@testable import PinSnap
import Testing

@MainActor
struct SelectionCoordinateContextTests {
    private func makeImage(width: Int, height: Int) throws -> CGImage {
        let context = try #require(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        return try #require(context.makeImage())
    }

    @Test(
        "Single-screen Retina and negative-origin screens compute crop, step, scale, and global coordinates"
    )
    func singleScreenCoordinateContract() {
        let screen = CGRect(x: -1920, y: -300, width: 1512, height: 982)
        let imageSize = CGSize(width: 3024, height: 1964)
        let context = SelectionCoordinateContext(screenFrame: screen, imagePixelSize: imageSize)
        let local = CGRect(x: 10.25, y: 20.5, width: 100.2, height: 50.1)

        let expectedCrop = CoordinateConverter.pixelCropRect(
            forLocalAppKit: local,
            screenSize: screen.size,
            imagePixelSize: imageSize
        )
        #expect(context.pixelCropRect(for: local) == expectedCrop)
        #expect(context.pixelCropSize(for: local) == expectedCrop.size)
        #expect(context.pixelScale(for: local) == CGSize(width: 2, height: 2))
        #expect(context.pointDelta(forPixelDelta: 1, selection: local, selectionIsValid: true) == CGSize(
            width: 0.5,
            height: 0.5
        ))
        #expect(context.minSelectionPointSize() == CGSize(width: 1, height: 1))
        #expect(
            context.globalRect(fromPrimaryLocal: local)
                == CoordinateConverter.globalAppKitRect(fromLocal: local, screenFrame: screen)
        )
    }

    @Test("History replay context converts crop, scale, and pixel step from replay base image size and display rect")
    func replayCoordinateContract() throws {
        let baseImage = try makeImage(width: 80, height: 60)
        let entry = CaptureHistoryEntry(
            croppedBaseImage: baseImage,
            localSelectionRect: CGRect(x: 20, y: 20, width: 80, height: 60),
            globalSelectionRect: CGRect(x: 20, y: 20, width: 80, height: 60)
        )
        let baseRect = CGRect(x: 50, y: 40, width: 100, height: 80)
        let replay = CaptureHistoryReplayState(
            index: 0,
            entry: entry,
            baseRect: baseRect,
            liveDraft: LiveCaptureDraft(
                selectionRect: nil,
                history: AnnotationHistory(),
                selectedAnnotationID: nil,
                exportStyle: .none
            )
        )
        let context = SelectionCoordinateContext(
            screenFrame: CGRect(x: 0, y: 0, width: 200, height: 150),
            imagePixelSize: CGSize(width: 400, height: 300),
            replayState: replay
        )

        let fullReplaySelection = baseRect
        #expect(context.pixelCropSize(for: fullReplaySelection) == CGSize(width: 80, height: 60))
        #expect(context.pixelScale(for: fullReplaySelection) == CGSize(width: 0.8, height: 0.75))
        let step = context.pointDelta(forPixelDelta: 1, selection: fullReplaySelection, selectionIsValid: true)
        #expect(abs(step.width - 1.25) < 0.001)
        #expect(abs(step.height - 4.0 / 3.0) < 0.001)
        #expect(context.activeScreenSize == baseRect.size)
        #expect(context.activePixelSize == CGSize(width: 80, height: 60))
    }

    @Test("Cross-screen context computes step and exact-size ratio from the selection's actual pixel dimensions")
    func multiScreenCoordinateContract() throws {
        let leftImage = try makeImage(width: 100, height: 80)
        let rightImage = try makeImage(width: 200, height: 200)
        let left = DisplayCaptureTile(
            displayID: 1,
            frame: CGRect(x: -100, y: 20, width: 100, height: 80),
            scale: 1,
            image: leftImage
        )
        let right = DisplayCaptureTile(
            displayID: 2,
            frame: CGRect(x: 0, y: 0, width: 100, height: 100),
            scale: 2,
            image: rightImage
        )
        let layout = try #require(MultiScreenLayout(tiles: [left, right], primaryDisplayID: 2))
        let context = SelectionCoordinateContext(
            screenFrame: CGRect(x: 0, y: 0, width: 100, height: 100),
            imagePixelSize: CGSize(width: 200, height: 200),
            multiScreenLayout: layout
        )
        let primaryLocal = CGRect(x: -20, y: 20, width: 40, height: 40)
        let global = context.globalRect(fromPrimaryLocal: primaryLocal)
        #expect(global == layout.globalRect(fromPrimaryLocal: primaryLocal))
        let expectedPixels = layout.pixelDimensions(forGlobalRect: global)
        #expect(context.pixelCropSize(for: primaryLocal) == expectedPixels)
        let scale = context.pixelScale(for: primaryLocal)
        #expect(abs(scale.width - expectedPixels.width / primaryLocal.width) < 0.001)
        #expect(abs(scale.height - expectedPixels.height / primaryLocal.height) < 0.001)
        let step = context.pointDelta(forPixelDelta: 1, selection: primaryLocal, selectionIsValid: true)
        #expect(abs(step.width - primaryLocal.width / expectedPixels.width) < 0.001)
        #expect(abs(step.height - primaryLocal.height / expectedPixels.height) < 0.001)
        #expect(context.minSelectionPointSize() == CGSize(width: 1, height: 1))

        let secondaryLocal = CGRect(x: -80, y: 30, width: 40, height: 30)
        let secondaryMin = context.minSelectionPointSize(
            for: secondaryLocal,
            selectionIsValid: true
        )
        #expect(abs(secondaryMin.width - 2) < 0.001)
        #expect(abs(secondaryMin.height - 2) < 0.001)
    }
}
