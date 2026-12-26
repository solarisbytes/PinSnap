import CoreGraphics
import Foundation

/// Pin visual orientation (rotate clockwise 90° quarterTurns times, then apply horizontal/vertical flips in the output
/// visual space).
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

    /// Swaps the flip axis when rotating (R±90° ∘ H = V ∘ R±90°) to keep overlay direction consistent from the user's
    /// perspective.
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

/// Pure geometry module for pin window scaling, rotation, mirroring, opacity, and cross-screen position constraints.
enum PinGeometry {
    static let minScale: CGFloat = 0.1
    static let maxScale: CGFloat = 10.0
    static let minOpacity: CGFloat = 0.1
    static let maxOpacity: CGFloat = 1.0
    static let minCornerRadius: CGFloat = 0
    static let maxCornerRadius: CGFloat = 32
    static let defaultCornerRadius: CGFloat = 8
    static let cornerRadiusPresets: [CGFloat] = [0, 4, 8, 12, 16, 24]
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

    static func clampedCornerRadius(_ radius: CGFloat) -> CGFloat {
        guard radius.isFinite else { return defaultCornerRadius }
        return min(max(radius, minCornerRadius), maxCornerRadius)
    }

    /// Scales the pin window around a global anchor (usually the mouse pointer) while keeping the image content point
    /// under the anchor fixed.
    static func zoomedFrame(
        currentFrame: CGRect,
        baseSize: CGSize,
        currentScale: CGFloat,
        proposedScale: CGFloat,
        anchorInGlobal: CGPoint
    ) -> (frame: CGRect, scale: CGFloat) {
        let clampedCurrent = clampedScale(currentScale)
        let effectiveCurrent = currentScale > 0 ? currentScale : clampedCurrent
        // When a pin on a small screen is clamped below minScale, further shrinking should keep the current size
        // instead of zooming back up to minScale.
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

    /// Normalizes the number of 90° rotations to 0...3.
    static func normalizedQuarterTurns(_ turns: Int) -> Int {
        let mod = turns % 4
        return mod >= 0 ? mod : mod + 4
    }

    /// Rotates 90° while keeping the window's visual center fixed and swapping width and height.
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

    /// Computes the current 1x point size from the original base size and rotation count.
    static func rotatedSize(baseSize: CGSize, quarterTurns: Int) -> CGSize {
        let turns = normalizedQuarterTurns(quarterTurns)
        if turns == 1 || turns == 3 {
            return CGSize(width: baseSize.height, height: baseSize.width)
        }
        return baseSize
    }

    /// Orientation transform shared by preview and export (applies visual horizontal/vertical mirroring in the output
    /// rect, then rotation), returning the source drawing size.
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
            // Clockwise 90°
            context.translateBy(x: 0, y: outputSize.height)
            context.rotate(by: -.pi / 2)
            return CGSize(width: outputSize.height, height: outputSize.width)
        case 2:
            context.translateBy(x: outputSize.width, y: outputSize.height)
            context.rotate(by: .pi)
            return outputSize
        case 3:
            // Clockwise 270° (counterclockwise 90°)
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

    /// Computes the window frame after collapsing to thumbnail mode (preserves aspect ratio and center anchor, clamped
    /// within the visible screen).
    static func thumbnailFrame(
        from currentFrame: CGRect,
        visibleFrames: [CGRect],
        maxSide: CGFloat = thumbnailMaxDimension
    ) -> CGRect {
        let clampedMax = max(maxSide, thumbnailMinDimension)
        guard currentFrame.width > 0, currentFrame.height > 0 else { return currentFrame }
        let longest = max(currentFrame.width, currentFrame.height)
        let ratio = longest > clampedMax ? clampedMax / longest : 1
        // Do not round or independently clamp both edges to a minimum, which would distort the aspect ratio of very
        // thin screenshots.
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

    /// Initial point size for a clipboard image: converted by screen scale and limited to 80% of the visible area while
    /// preserving aspect ratio.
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

    /// Cascading initial position near the center of the screen under the mouse to prevent consecutive F3 pins from
    /// overlapping completely.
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

    /// Clamps off-screen pins back onto the nearest visible screen when an external display disconnects or changes
    /// configuration.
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

    /// Computes the initial frame for a new pin: scales to the target screen's visible limit, places it in cascade, and
    /// finally clamps within the current valid screen set (preventing off-screen coordinates after display
    /// disconnection).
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
