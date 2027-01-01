import Cocoa
import QuartzCore

@MainActor
final class SettingsDetailViewController: NSViewController {
    private enum AnimationKey {
        static let paneEnter = "paneEnter"
        static let paneExit = "paneExit"
    }

    private let titleLabel = NSTextField(labelWithString: "")
    private let paneContainer = NSView()
    private weak var currentPane: NSView?
    private weak var outgoingPane: NSView?
    private var transitionToken: UInt64 = 0
    /// Test seam to exercise animated transitions deterministically without presenting a window.
    var transitionEnvironment: (() -> (windowVisible: Bool, reduceMotion: Bool))?

    override func loadView() {
        let root = SettingsThemedView(backgroundColor: { SettingsPalette.contentBackground })
        if #available(macOS 26.0, *) {
            root.prefersCompactControlSizeMetrics = true
        }
        view = root

        let header = NSView()
        header.translatesAutoresizingMaskIntoConstraints = false
        let headerInner = NSView()
        headerInner.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.wantsLayer = true
        titleLabel.font = .systemFont(ofSize: 20, weight: .semibold)
        titleLabel.textColor = SettingsPalette.label
        titleLabel.lineBreakMode = .byTruncatingTail

        paneContainer.translatesAutoresizingMaskIntoConstraints = false
        paneContainer.wantsLayer = true
        paneContainer.layer?.masksToBounds = true

        headerInner.addSubview(titleLabel)
        header.addSubview(headerInner)
        root.addSubview(header)
        root.addSubview(paneContainer)

        let headerMaxWidth = headerInner.widthAnchor.constraint(equalToConstant: 560)
        headerMaxWidth.priority = .defaultHigh
        let headerFillWidth = headerInner.widthAnchor.constraint(equalTo: header.widthAnchor)
        headerFillWidth.priority = .defaultLow

        let safeGuide = root.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            header.leadingAnchor.constraint(equalTo: safeGuide.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: safeGuide.trailingAnchor),
            header.topAnchor.constraint(equalTo: root.topAnchor),
            header.heightAnchor.constraint(equalToConstant: 52),

            headerInner.centerXAnchor.constraint(equalTo: header.centerXAnchor),
            headerInner.leadingAnchor.constraint(greaterThanOrEqualTo: header.leadingAnchor),
            headerInner.trailingAnchor.constraint(lessThanOrEqualTo: header.trailingAnchor),
            headerInner.topAnchor.constraint(equalTo: header.topAnchor),
            headerInner.bottomAnchor.constraint(equalTo: header.bottomAnchor),
            headerMaxWidth,
            headerFillWidth,

            titleLabel.leadingAnchor.constraint(equalTo: headerInner.leadingAnchor, constant: 32),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: headerInner.trailingAnchor, constant: -32),
            titleLabel.centerYAnchor.constraint(equalTo: headerInner.centerYAnchor),

            paneContainer.leadingAnchor.constraint(equalTo: safeGuide.leadingAnchor),
            paneContainer.trailingAnchor.constraint(equalTo: safeGuide.trailingAnchor),
            paneContainer.topAnchor.constraint(equalTo: header.bottomAnchor),
            paneContainer.bottomAnchor.constraint(equalTo: root.bottomAnchor)
        ])
    }

    func showPane(_ pane: NSView, title: String, direction: Int = 0) {
        loadViewIfNeeded()
        transitionToken &+= 1
        let token = transitionToken

        if let stale = outgoingPane {
            if stale !== pane {
                resetLayer(stale.layer)
                stale.removeFromSuperview()
            }
            outgoingPane = nil
        }

        let previousPane = currentPane
        let env = transitionEnvironment?()
            ?? (windowVisible: view.window?.isVisible == true, reduceMotion: SettingsAnimation.reduceMotion)
        let shouldAnimate = Self.shouldAnimateTransition(
            from: previousPane,
            to: pane,
            direction: direction,
            windowVisible: env.windowVisible,
            reduceMotion: env.reduceMotion
        )

        if shouldAnimate, let previousPane {
            outgoingPane = previousPane
            animatePaneOut(previousPane, direction: direction, token: token)
        } else if previousPane !== pane {
            previousPane?.layer?.removeAllAnimations()
            previousPane?.removeFromSuperview()
        }

        titleLabel.stringValue = title
        installIncomingPane(pane)
        if shouldAnimate {
            animatePaneIn(pane, direction: direction)
        } else {
            resetLayer(pane.layer)
            resetLayer(titleLabel.layer)
        }
    }

    private func installIncomingPane(_ pane: NSView) {
        pane.translatesAutoresizingMaskIntoConstraints = false
        pane.wantsLayer = true
        resetLayer(pane.layer)
        if pane.superview !== paneContainer {
            paneContainer.addSubview(pane)
            NSLayoutConstraint.activate([
                pane.leadingAnchor.constraint(equalTo: paneContainer.leadingAnchor),
                pane.trailingAnchor.constraint(equalTo: paneContainer.trailingAnchor),
                pane.topAnchor.constraint(equalTo: paneContainer.topAnchor),
                pane.bottomAnchor.constraint(equalTo: paneContainer.bottomAnchor)
            ])
        } else if paneContainer.subviews.last !== pane {
            paneContainer.addSubview(pane, positioned: .above, relativeTo: nil)
        }
        currentPane = pane
    }

    private func resetLayer(_ layer: CALayer?) {
        layer?.removeAllAnimations()
        layer?.opacity = 1
        layer?.transform = CATransform3DIdentity
    }

    static func shouldAnimateTransition(
        from previousPane: NSView?,
        to nextPane: NSView,
        direction: Int,
        windowVisible: Bool,
        reduceMotion: Bool
    ) -> Bool {
        direction != 0
            && previousPane != nil
            && previousPane !== nextPane
            && windowVisible
            && !reduceMotion
    }

    private func directionSign(for direction: Int) -> CGFloat {
        direction < 0 ? -1 : 1
    }

    private func animatePaneIn(_ pane: NSView, direction: Int) {
        let sign = directionSign(for: direction)
        addFadeAndGlide(to: pane.layer, fromYOffset: -10 * sign, duration: 0.24)
        addFadeAndGlide(to: titleLabel.layer, fromYOffset: -5 * sign, duration: 0.18)
    }

    private struct FadeTranslateSpec {
        let fromOpacity: Float
        let toOpacity: Float
        let fadeDuration: CFTimeInterval
        let fromYOffset: CGFloat
        let toYOffset: CGFloat
        let duration: CFTimeInterval
        let timing: CAMediaTimingFunction
    }

    private func animatePaneOut(_ pane: NSView, direction: Int, token: UInt64) {
        guard let layer = pane.layer else {
            pane.removeFromSuperview()
            outgoingPane = nil
            return
        }
        let sign = directionSign(for: direction)
        let group = makeFadeAndTranslateGroup(FadeTranslateSpec(
            fromOpacity: 1,
            toOpacity: 0,
            fadeDuration: 0.12,
            fromYOffset: 0,
            toYOffset: 6 * sign,
            duration: 0.12,
            timing: CAMediaTimingFunction(controlPoints: 0.25, 0.1, 0.25, 1)
        ))

        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self, weak pane] in
            MainActor.assumeIsolated {
                guard let self, let pane else { return }
                self.completePaneExit(pane, token: token)
            }
        }
        SettingsAnimation.withoutImplicitActions {
            layer.opacity = 0
        }
        layer.add(group, forKey: AnimationKey.paneExit)
        CATransaction.commit()
    }

    func completePaneExit(_ pane: NSView, token: UInt64) {
        guard transitionToken == token, outgoingPane === pane, currentPane !== pane else { return }
        resetLayer(pane.layer)
        pane.removeFromSuperview()
        outgoingPane = nil
    }

    private func addFadeAndGlide(to layer: CALayer?, fromYOffset: CGFloat, duration: CFTimeInterval) {
        guard let layer else { return }
        let group = makeFadeAndTranslateGroup(FadeTranslateSpec(
            fromOpacity: 0,
            toOpacity: 1,
            fadeDuration: duration * 0.85,
            fromYOffset: fromYOffset,
            toYOffset: 0,
            duration: duration,
            timing: CAMediaTimingFunction(controlPoints: 0.22, 1, 0.36, 1)
        ))
        layer.add(group, forKey: AnimationKey.paneEnter)
    }

    private func makeFadeAndTranslateGroup(_ spec: FadeTranslateSpec) -> CAAnimationGroup {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = spec.fromOpacity
        fade.toValue = spec.toOpacity
        fade.duration = spec.fadeDuration
        fade.timingFunction = spec.timing

        let translate = CABasicAnimation(keyPath: "transform")
        translate.fromValue = NSValue(caTransform3D: CATransform3DMakeTranslation(0, spec.fromYOffset, 0))
        translate.toValue = NSValue(caTransform3D: CATransform3DMakeTranslation(0, spec.toYOffset, 0))
        translate.duration = spec.duration
        translate.timingFunction = spec.timing

        let group = CAAnimationGroup()
        group.animations = [fade, translate]
        group.duration = spec.duration
        return group
    }
}
