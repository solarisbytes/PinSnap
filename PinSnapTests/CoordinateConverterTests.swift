import CoreGraphics
@testable import PinSnap
import Testing

struct CoordinateConverterTests {
    @Test(
        "Quartz and AppKit conversions round-trip consistently on secondary screens with negative coordinates"
    )
    func quartzAppKitRoundTripWithNegativeOrigins() {
        let primaryMaxY: CGFloat = 1440
        let quartzRects = [
            CGRect(x: -1920, y: 500, width: 1920, height: 1080), // Left of main screen, y offset downward
            CGRect(x: 200, y: -900, width: 1200, height: 900), // Above main screen (negative Quartz y)
            CGRect(x: -2560, y: 1200, width: 2560, height: 1440) // Lower-left screen
        ]
        for quartz in quartzRects {
            let appKit = CoordinateConverter.appKitRect(fromQuartz: quartz, primaryMaxY: primaryMaxY)
            #expect(appKit.maxY == primaryMaxY - quartz.origin.y)
            let roundTrip = CoordinateConverter.quartzRect(fromAppKit: appKit, primaryMaxY: primaryMaxY)
            #expect(abs(roundTrip.origin.x - quartz.origin.x) < 0.0001)
            #expect(abs(roundTrip.origin.y - quartz.origin.y) < 0.0001)
            #expect(roundTrip.size == quartz.size)
        }
    }

    @Test("AppKit global and screen-local coordinate conversion accounts for negative screen origins")
    func globalLocalConversion() {
        let screen = CGRect(x: -1920, y: -300, width: 1920, height: 1080)
        let local = CGRect(x: 120, y: 40, width: 300, height: 200)
        let global = CoordinateConverter.globalAppKitRect(fromLocal: local, screenFrame: screen)
        #expect(global == CGRect(x: -1800, y: -260, width: 300, height: 200))
        #expect(CoordinateConverter.localAppKitRect(fromGlobal: global, screenFrame: screen) == local)
    }

    @Test("2x Retina selection aligns to integer screenshot pixels and pin pixel size matches")
    func pixelCropOnRetina2x() {
        let screenSize = CGSize(width: 1512, height: 982)
        let imageSize = CGSize(width: 3024, height: 1964)
        let local = CGRect(x: 10.25, y: 20.5, width: 100.2, height: 50.1)
        let crop = CoordinateConverter.pixelCropRect(
            forLocalAppKit: local,
            screenSize: screenSize,
            imagePixelSize: imageSize
        )

        // Expected pixel bounds: x from 20.5->20 to 220.9->221, y from 1822.8->1822 to 1923.0->1923.
        #expect(crop == CGRect(x: 20, y: 1822, width: 201, height: 101))
        #expect(crop.maxX <= imageSize.width && crop.maxY <= imageSize.height)
    }

    @Test("1x external display edge or out-of-bounds selection crops are clamped to image bounds")
    func pixelCropClampedToBoundsOn1x() {
        let screenSize = CGSize(width: 1920, height: 1080)
        let local = CGRect(x: 1900, y: -10, width: 50, height: 30)
        let crop = CoordinateConverter.pixelCropRect(
            forLocalAppKit: local,
            screenSize: screenSize,
            imagePixelSize: CGSize(width: 1920, height: 1080)
        )
        #expect(crop.minX == 1900)
        #expect(crop.maxX == 1920)
        #expect(crop.minY >= 0)
        #expect(crop.maxY <= 1080)
    }

    @Test("Tiny 1-2px selections compute pixels correctly under non-integer scale")
    func pixelCropNonIntegerScale() {
        // For example, 3024 pixels wide corresponds to 1680 points wide (1.8x scale).
        let screenSize = CGSize(width: 1680, height: 1050)
        let imageSize = CGSize(width: 3024, height: 1890)
        let local = CGRect(x: 100.2, y: 200, width: 1.2, height: 1.5)
        let crop = CoordinateConverter.pixelCropRect(
            forLocalAppKit: local,
            screenSize: screenSize,
            imagePixelSize: imageSize
        )
        #expect(crop.width >= 2)
        #expect(crop.height >= 2)
    }

    @Test("Arrow-key pixel steps convert to points using the screen's actual scale")
    func pointDeltaConversion() {
        #expect(CoordinateConverter.pointDelta(forPixelDelta: 1, imagePixels: 3024, screenPoints: 1512) == 0.5)
        #expect(CoordinateConverter.pointDelta(forPixelDelta: 10, imagePixels: 1920, screenPoints: 1920) == 10)
    }

    @Test("Multi-screen hit testing identifies the screen under the mouse, including negative coordinates")
    func screenFrameLookup() {
        let frames = [
            CGRect(x: 0, y: 0, width: 1440, height: 900),
            CGRect(x: -1920, y: -100, width: 1920, height: 1080),
            CGRect(x: 0, y: 900, width: 2560, height: 1440)
        ]
        #expect(SelectionGeometry.screenFrame(containing: CGPoint(x: -100, y: 200), in: frames) == frames[1])
        #expect(SelectionGeometry.screenFrame(containing: CGPoint(x: 500, y: 1000), in: frames) == frames[2])
        #expect(SelectionGeometry.screenFrame(containing: CGPoint(x: 99999, y: 0), in: frames) == nil)
    }
}
