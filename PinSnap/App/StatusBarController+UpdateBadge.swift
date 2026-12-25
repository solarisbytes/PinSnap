import AppKit

extension StatusBarController {
    static func normalizedVersionLabel(_ rawVersion: String) -> String {
        var trimmed = rawVersion.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
            trimmed.removeFirst()
        }
        let clean = trimmed.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? "v0.0.0" : "v\(clean)"
    }

    static func versionMenuTitle(currentVersion: String, availableUpdateVersion: String?) -> String {
        let current = normalizedVersionLabel(currentVersion)
        guard let availableUpdateVersion else {
            return "当前版本：\(current)"
        }
        let next = normalizedVersionLabel(availableUpdateVersion)
        return "当前版本：\(current)（可更新至 \(next)）"
    }

    static func updateAvailableMenuTitle(version: String) -> String {
        "发现新版本 \(normalizedVersionLabel(version))，下载更新…"
    }

    static func statusToolTip(currentVersion: String, availableUpdateVersion: String?) -> String {
        let current = normalizedVersionLabel(currentVersion)
        guard let availableUpdateVersion else {
            return L10n.format("app.tooltip.base", fallback: "PinSnap %@ — 截图贴图", current)
        }
        let next = normalizedVersionLabel(availableUpdateVersion)
        return L10n.format("app.tooltip.update", fallback: "PinSnap %@ — 发现新版本 %@，点击查看更新", current, next)
    }

    static func statusAccessibilityDescription(availableUpdateVersion: String?) -> String {
        guard let availableUpdateVersion else { return "PinSnap" }
        return "PinSnap，发现新版本 \(normalizedVersionLabel(availableUpdateVersion))"
    }

    static func makeRedDotImage(diameter: CGFloat = 6) -> NSImage {
        let size = NSSize(width: diameter, height: diameter)
        let image = NSImage(size: size, flipped: false) { rect in
            NSColor.systemRed.setFill()
            NSBezierPath(ovalIn: rect).fill()
            return true
        }
        image.isTemplate = false
        return image
    }

    static func makeBadgedStatusIcon(
        baseImage: NSImage,
        isDarkAppearance: Bool,
        dotDiameter: CGFloat = 5
    ) -> NSImage {
        let size = baseImage.size
        let image = NSImage(size: size, flipped: false) { rect in
            baseImage.draw(in: rect)
            let foregroundColor: NSColor = isDarkAppearance ? .white : .black
            foregroundColor.setFill()
            rect.fill(using: .sourceAtop)

            let dotRect = NSRect(
                x: rect.maxX - dotDiameter - 0.5,
                y: rect.maxY - dotDiameter - 0.5,
                width: dotDiameter,
                height: dotDiameter
            )
            let cutoutRect = dotRect.insetBy(dx: -1, dy: -1)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current?.compositingOperation = .clear
            NSBezierPath(ovalIn: cutoutRect).fill()
            NSGraphicsContext.restoreGraphicsState()

            NSColor.systemRed.setFill()
            NSBezierPath(ovalIn: dotRect).fill()
            return true
        }
        image.isTemplate = false
        return image
    }

    func updateStatusButtonAppearance(availableUpdateVersion: String?, forceRedraw: Bool = false) {
        guard let button = statusItem.button else { return }
        let hasUpdate = availableUpdateVersion != nil
        let isDark = button.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        if forceRedraw || lastHasUpdateBadge != hasUpdate || (hasUpdate && lastBadgeIsDark != isDark) {
            if hasUpdate, let baseStatusIcon {
                button.image = Self.makeBadgedStatusIcon(baseImage: baseStatusIcon, isDarkAppearance: isDark)
            } else {
                button.image = baseStatusIcon
            }
            lastHasUpdateBadge = hasUpdate
            lastBadgeIsDark = isDark
        }
        button.image?.accessibilityDescription = Self.statusAccessibilityDescription(
            availableUpdateVersion: availableUpdateVersion
        )
    }
}
