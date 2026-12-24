import CoreGraphics
@testable import PinSnap
import Testing

struct CoordinateConverterTests {
    @Test("Quartz 与 AppKit 坐标在负坐标副屏场景下双向转换一致")
    func quartzAppKitRoundTripWithNegativeOrigins() {
        let primaryMaxY: CGFloat = 1440
        let quartzRects = [
            CGRect(x: -1920, y: 500, width: 1920, height: 1080), // 主屏左侧，y 向下偏移
            CGRect(x: 200, y: -900, width: 1200, height: 900), // 主屏上方（Quartz 负 y）
            CGRect(x: -2560, y: 1200, width: 2560, height: 1440) // 左下方屏幕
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

    @Test("AppKit 全局与屏幕局部坐标转换考虑屏幕负 origin")
    func globalLocalConversion() {
        let screen = CGRect(x: -1920, y: -300, width: 1920, height: 1080)
        let local = CGRect(x: 120, y: 40, width: 300, height: 200)
        let global = CoordinateConverter.globalAppKitRect(fromLocal: local, screenFrame: screen)
        #expect(global == CGRect(x: -1800, y: -260, width: 300, height: 200))
        #expect(CoordinateConverter.localAppKitRect(fromGlobal: global, screenFrame: screen) == local)
    }

    @Test("2x Retina 选区按截图像素整数对齐且贴图像素尺寸匹配")
    func pixelCropOnRetina2x() {
        let screenSize = CGSize(width: 1512, height: 982)
        let imageSize = CGSize(width: 3024, height: 1964)
        let local = CGRect(x: 10.25, y: 20.5, width: 100.2, height: 50.1)
        let crop = CoordinateConverter.pixelCropRect(
            forLocalAppKit: local,
            screenSize: screenSize,
            imagePixelSize: imageSize
        )

        // 期望像素边界：x 为 20.5→20 到 220.9→221，y 为 1822.8→1822 到 1923.0→1923。
        #expect(crop == CGRect(x: 20, y: 1822, width: 201, height: 101))
        #expect(crop.maxX <= imageSize.width && crop.maxY <= imageSize.height)
    }

    @Test("1x 外接屏贴边或越界选区裁剪被限制在图像边界内")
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

    @Test("非整数 scale 下 1～2px 极小选区像素计算正确")
    func pixelCropNonIntegerScale() {
        // 例如 3024 像素宽对应 1680 point 宽（1.8 倍缩放）。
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

    @Test("方向键像素步进按屏幕实际比例换算为 point")
    func pointDeltaConversion() {
        #expect(CoordinateConverter.pointDelta(forPixelDelta: 1, imagePixels: 3024, screenPoints: 1512) == 0.5)
        #expect(CoordinateConverter.pointDelta(forPixelDelta: 10, imagePixels: 1920, screenPoints: 1920) == 10)
    }

    @Test("多屏命中测试识别鼠标所在屏幕（含负坐标）")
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
