import CoreGraphics
import Foundation

/// 贴图视觉方向（先按顺时针 90° 旋转 quarterTurns 次，再在输出视觉空间施加水平/垂直翻转）。
struct PinOrientation: Equatable, Sendable {
    var quarterTurns: Int
    var isFlippedHorizontal: Bool
    var isFlippedVertical: Bool

    static let identity = PinOrientation(quarterTurns: 0, isFlippedHorizontal: false, isFlippedVertical: false)

    init(quarterTurns: Int = 0, isFlippedHorizontal: Bool = false, isFlippedVertical: Bool = false) {
        self.quarterTurns = PinGeometry.normalizedQuarterTurns(quarterTurns)
        self.isFlippedHorizontal = isFlippedHorizontal
        self.isFlippedVertical = isFlippedVertical
    }

    var isIdentity: Bool {
        quarterTurns == 0 && !isFlippedHorizontal && !isFlippedVertical
    }

    var swapsDimensions: Bool {
        quarterTurns == 1 || quarterTurns == 3
    }

    func flippedHorizontally() -> PinOrientation {
        PinOrientation(
            quarterTurns: quarterTurns,
            isFlippedHorizontal: !isFlippedHorizontal,
            isFlippedVertical: isFlippedVertical
        )
    }

    func flippedVertically() -> PinOrientation {
        PinOrientation(
            quarterTurns: quarterTurns,
            isFlippedHorizontal: isFlippedHorizontal,
            isFlippedVertical: !isFlippedVertical
        )
    }

    /// 旋转时同步交换翻转轴（R±90° ∘ H = V ∘ R±90°），保证用户视角下的叠加方向一致。
    func rotated(by quarterTurnDelta: Int) -> PinOrientation {
        let nextTurns = PinGeometry.normalizedQuarterTurns(quarterTurns + quarterTurnDelta)
        let shouldSwapFlips = abs(quarterTurnDelta) % 2 == 1
        return PinOrientation(
            quarterTurns: nextTurns,
            isFlippedHorizontal: shouldSwapFlips ? isFlippedVertical : isFlippedHorizontal,
            isFlippedVertical: shouldSwapFlips ? isFlippedHorizontal : isFlippedVertical
        )
    }
}

/// 贴图窗口缩放、旋转、镜像、透明度与跨屏位置约束的纯几何计算模块。
enum PinGeometry {
    static let minScale: CGFloat = 0.1
    static let maxScale: CGFloat = 10.0
    static let minOpacity: CGFloat = 0.1
    static let maxOpacity: CGFloat = 1.0
    static let maxInitialScreenFraction: CGFloat = 0.8
    static let cascadeStep: CGFloat = 24
    static let maxCascadeIndex = 8
    static let thumbnailMaxDimension: CGFloat = 64
    static let thumbnailMinDimension: CGFloat = 28

    static func clampedScale(_ scale: CGFloat) -> CGFloat {
        min(max(scale, minScale), maxScale)
    }

    static func clampedOpacity(_ opacity: CGFloat) -> CGFloat {
        min(max(opacity, minOpacity), maxOpacity)
    }

    /// 围绕全局锚点（通常是鼠标指针位置）缩放贴图窗口，保持锚点对应的图像内容点不动。
    static func zoomedFrame(
        currentFrame: CGRect,
        baseSize: CGSize,
        currentScale: CGFloat,
        proposedScale: CGFloat,
        anchorInGlobal: CGPoint
    ) -> (frame: CGRect, scale: CGFloat) {
        let clampedCurrent = clampedScale(currentScale)
        let effectiveCurrent = currentScale > 0 ? currentScale : clampedCurrent
        // 贴图在小屏上被钳制至低于 minScale 时，继续缩小应保持当前尺寸而非反向放大至 minScale。
        if effectiveCurrent < minScale, proposedScale <= effectiveCurrent {
            return (currentFrame, effectiveCurrent)
        }
        let targetScale = clampedScale(proposedScale)
        guard abs(targetScale - effectiveCurrent) > 0.0001,
              currentFrame.width > 0, currentFrame.height > 0,
              baseSize.width > 0, baseSize.height > 0
        else {
            return (currentFrame, effectiveCurrent)
        }

        let newSize = CGSize(width: baseSize.width * targetScale, height: baseSize.height * targetScale)
        let normalizedX = (anchorInGlobal.x - currentFrame.minX) / currentFrame.width
        let normalizedY = (anchorInGlobal.y - currentFrame.minY) / currentFrame.height

        let newOrigin = CGPoint(
            x: anchorInGlobal.x - normalizedX * newSize.width,
            y: anchorInGlobal.y - normalizedY * newSize.height
        )
        return (CGRect(origin: newOrigin, size: newSize), targetScale)
    }

    /// 将旋转 90° 的次数规范化到 0...3。
    static func normalizedQuarterTurns(_ turns: Int) -> Int {
        let mod = turns % 4
        return mod >= 0 ? mod : mod + 4
    }

    /// 旋转 90° 后保持窗口视觉中心不变，交换宽高。
    static func rotatedFrame(currentFrame: CGRect) -> CGRect {
        let center = CGPoint(x: currentFrame.midX, y: currentFrame.midY)
        let newSize = CGSize(width: currentFrame.height, height: currentFrame.width)
        return CGRect(
            x: center.x - newSize.width / 2,
            y: center.y - newSize.height / 2,
            width: newSize.width,
            height: newSize.height
        )
    }

    /// 根据原始基准尺寸与旋转次数计算当前 1x point 尺寸。
    static func rotatedSize(baseSize: CGSize, quarterTurns: Int) -> CGSize {
        let turns = normalizedQuarterTurns(quarterTurns)
        if turns == 1 || turns == 3 {
            return CGSize(width: baseSize.height, height: baseSize.width)
        }
        return baseSize
    }

    /// 预览与导出共用的方向变换（在输出矩形内先施加视觉水平/垂直镜像，再施加旋转），返回源图绘制尺寸。
    static func applyOrientation(
        _ orientation: PinOrientation,
        in context: CGContext,
        outputSize: CGSize
    ) -> CGSize {
        if orientation.isFlippedHorizontal {
            context.translateBy(x: outputSize.width, y: 0)
            context.scaleBy(x: -1, y: 1)
        }
        if orientation.isFlippedVertical {
            context.translateBy(x: 0, y: outputSize.height)
            context.scaleBy(x: 1, y: -1)
        }
        let turns = normalizedQuarterTurns(orientation.quarterTurns)
        switch turns {
        case 1:
            // 顺时针 90°
            context.translateBy(x: 0, y: outputSize.height)
            context.rotate(by: -.pi / 2)
            return CGSize(width: outputSize.height, height: outputSize.width)
        case 2:
            context.translateBy(x: outputSize.width, y: outputSize.height)
            context.rotate(by: .pi)
            return outputSize
        case 3:
            // 顺时针 270°（逆时针 90°）
            context.translateBy(x: outputSize.width, y: 0)
            context.rotate(by: .pi / 2)
            return CGSize(width: outputSize.height, height: outputSize.width)
        default:
            return outputSize
        }
    }

    static func scaleAfterClamping(baseScale: CGFloat, originalWidth: CGFloat, newWidth: CGFloat) -> CGFloat {
        guard originalWidth > 0, abs(newWidth - originalWidth) > 0.5 else { return baseScale }
        return min(max(baseScale * (newWidth / originalWidth), 0.01), maxScale)
    }

    /// 计算缩略图折叠后的窗口 frame（保持宽高比、中心锚点并钳制在可见屏幕内）。
    static func thumbnailFrame(
        from currentFrame: CGRect,
        visibleFrames: [CGRect],
        maxSide: CGFloat = thumbnailMaxDimension
    ) -> CGRect {
        let clampedMax = max(maxSide, thumbnailMinDimension)
        guard currentFrame.width > 0, currentFrame.height > 0 else { return currentFrame }
        let longest = max(currentFrame.width, currentFrame.height)
        let ratio = longest > clampedMax ? clampedMax / longest : 1
        // 不取整也不独立强制两条边的最小值，避免细长截图的宽高比失真。
        let finalWidth = min(clampedMax, currentFrame.width * ratio)
        let finalHeight = min(clampedMax, currentFrame.height * ratio)
        let center = CGPoint(x: currentFrame.midX, y: currentFrame.midY)
        let raw = CGRect(
            x: center.x - finalWidth / 2,
            y: center.y - finalHeight / 2,
            width: finalWidth,
            height: finalHeight
        )
        return clampFrame(raw, toVisibleScreens: visibleFrames)
    }

    /// 剪贴板图像的初始 point 尺寸：按屏幕 scale 换算，并限制在可视区域 80% 以内，保持宽高比。
    static func initialImagePointSize(
        pixelSize: CGSize,
        screenScale: CGFloat,
        visibleFrame: CGRect
    ) -> CGSize {
        let scale = max(screenScale, 1)
        let rawWidth = max(pixelSize.width / scale, 1)
        let rawHeight = max(pixelSize.height / scale, 1)
        let maxWidth = max(visibleFrame.width * maxInitialScreenFraction, 1)
        let maxHeight = max(visibleFrame.height * maxInitialScreenFraction, 1)
        let fitRatio = min(1, maxWidth / rawWidth, maxHeight / rawHeight)
        return CGSize(
            width: max(1, (rawWidth * fitRatio).rounded()),
            height: max(1, (rawHeight * fitRatio).rounded())
        )
    }

    /// 鼠标所在屏幕中心附近的级联初始位置，避免连续 F3 完全重叠。
    static func cascadeFrame(
        size: CGSize,
        in visibleFrame: CGRect,
        cascadeIndex: Int
    ) -> CGRect {
        let stepIndex = CGFloat(cascadeIndex % (maxCascadeIndex + 1)) - CGFloat(maxCascadeIndex / 2)
        let offset = stepIndex * cascadeStep
        let rawOrigin = CGPoint(
            x: visibleFrame.midX - size.width / 2 + offset,
            y: visibleFrame.midY - size.height / 2 - offset
        )
        let clampedOrigin = CGPoint(
            x: min(max(rawOrigin.x, visibleFrame.minX), max(visibleFrame.minX, visibleFrame.maxX - size.width)),
            y: min(max(rawOrigin.y, visibleFrame.minY), max(visibleFrame.minY, visibleFrame.maxY - size.height))
        )
        return CGRect(origin: clampedOrigin, size: size)
    }

    /// 外接显示器断开或参数变化时，将不可见贴图 clamp 回最近可见屏幕。
    static func clampFrame(_ frame: CGRect, toVisibleScreens visibleFrames: [CGRect]) -> CGRect {
        guard !visibleFrames.isEmpty else { return frame }
        let minVisibleOverlap: CGFloat = 24
        for visible in visibleFrames {
            let intersection = frame.intersection(visible)
            let hasWidth = intersection.width >= min(minVisibleOverlap, frame.width)
            let hasHeight = intersection.height >= min(minVisibleOverlap, frame.height)
            if !intersection.isNull, hasWidth, hasHeight {
                return frame
            }
        }
        let target = nearestScreen(to: frame, in: visibleFrames)
        let width: CGFloat
        let height: CGFloat
        if frame.width > 0, frame.height > 0 {
            let fitRatio = min(1, target.width / frame.width, target.height / frame.height)
            width = frame.width * fitRatio
            height = frame.height * fitRatio
        } else {
            width = min(frame.width, target.width)
            height = min(frame.height, target.height)
        }
        let originX = min(max(frame.minX, target.minX), max(target.minX, target.maxX - width))
        let originY = min(max(frame.minY, target.minY), max(target.minY, target.maxY - height))
        return CGRect(x: originX, y: originY, width: width, height: height)
    }

    /// 计算新贴图初始 frame：按目标屏幕可视上限缩放并级联放置，最后钳制在当前有效屏幕集合内（防止断屏后落到离屏坐标）。
    static func pinFrame(
        pixelSize: CGSize,
        scale: CGFloat,
        targetVisibleFrame: CGRect,
        allVisibleFrames: [CGRect]
    ) -> CGRect {
        let size = initialImagePointSize(pixelSize: pixelSize, screenScale: scale, visibleFrame: targetVisibleFrame)
        let rawFrame = cascadeFrame(size: size, in: targetVisibleFrame, cascadeIndex: 0)
        return clampFrame(rawFrame, toVisibleScreens: allVisibleFrames)
    }

    private static func nearestScreen(to frame: CGRect, in screens: [CGRect]) -> CGRect {
        let center = CGPoint(x: frame.midX, y: frame.midY)
        return screens.min { lhs, rhs in
            let ld = hypot(center.x - lhs.midX, center.y - lhs.midY)
            let rd = hypot(center.x - rhs.midX, center.y - rhs.midY)
            return ld < rd
        } ?? screens[0]
    }
}
