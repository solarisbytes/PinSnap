import CoreGraphics

enum FloatingHorizontalAlignment {
    case start
    case center
    case end
}

/// Pure placement rules for floating panels anchored to a selection or button rect inside a visible frame (AppKit
/// y-up).
enum FloatingPlacement {
    private static func clampedSize(_ size: CGSize, in bounds: CGRect, margin: CGFloat) -> CGSize {
        CGSize(
            width: min(size.width, max(1, bounds.width - margin * 2)),
            height: min(size.height, max(1, bounds.height - margin * 2))
        )
    }

    /// Places below the anchor by default (or above when `preferBelow` is false) and flips to the opposite side on
    /// overflow.
    static func frameBelowOrAbove(
        size: CGSize,
        anchor: CGRect,
        in bounds: CGRect,
        gap: CGFloat = 8,
        margin: CGFloat = 6,
        alignment: FloatingHorizontalAlignment = .end,
        preferBelow: Bool = true,
        clampsSize: Bool = false
    ) -> CGRect {
        let effectiveSize = clampsSize ? clampedSize(size, in: bounds, margin: margin) : size
        var originY: CGFloat
        if preferBelow {
            originY = anchor.minY - gap - effectiveSize.height
            if originY < bounds.minY + margin {
                originY = anchor.maxY + gap
            }
        } else {
            originY = anchor.maxY + gap
            if originY + effectiveSize.height > bounds.maxY - margin {
                originY = anchor.minY - gap - effectiveSize.height
            }
        }

        let preferredX: CGFloat = switch alignment {
        case .start: anchor.minX
        case .center: anchor.midX - effectiveSize.width / 2
        case .end: anchor.maxX - effectiveSize.width
        }
        let minX = bounds.minX + margin
        let maxX = max(minX, bounds.maxX - effectiveSize.width - margin)
        let minY = bounds.minY + margin
        let maxY = max(minY, bounds.maxY - effectiveSize.height - margin)
        let originX = min(max(preferredX, minX), maxX)
        let clampedY = min(max(originY, minY), maxY)
        return CGRect(origin: CGPoint(x: originX, y: clampedY), size: effectiveSize)
    }

    /// Places above the anchor, flipping below on overflow, with centered X and size clamped inside `bounds`.
    static func frameAboveOrBelow(
        size: CGSize,
        anchor: CGRect,
        in bounds: CGRect,
        gap: CGFloat = 6,
        margin: CGFloat = 6
    ) -> CGRect {
        frameBelowOrAbove(
            size: size,
            anchor: anchor,
            in: bounds,
            gap: gap,
            margin: margin,
            alignment: .center,
            preferBelow: false,
            clampsSize: true
        )
    }

    /// Places to the right of the anchor, flipping to the left on overflow, top-aligned and clamped to `bounds`.
    static func frameBesideRightOrLeft(
        size: CGSize,
        anchor: CGRect,
        in bounds: CGRect,
        gap: CGFloat = 12,
        margin: CGFloat = 8
    ) -> CGRect {
        var originX = anchor.maxX + gap
        if originX + size.width > bounds.maxX - margin {
            originX = anchor.minX - gap - size.width
        }
        originX = min(max(originX, bounds.minX + margin), max(bounds.minX + margin, bounds.maxX - size.width - margin))
        let rawY = anchor.maxY - size.height
        let originY = min(
            max(rawY, bounds.minY + margin),
            max(bounds.minY + margin, bounds.maxY - size.height - margin)
        )
        return CGRect(origin: CGPoint(x: originX, y: originY), size: size)
    }
}
