import AppKit
import QuartzCore

/// Draws the parked cursor ("ghost") and the landing pulse. Click-through, on every Space,
/// over full-screen apps, just below the real cursor.
@MainActor
final class OverlayController {
    private lazy var ghostPanel: NSPanel = Self.makePanel()
    private lazy var ghostImageView: NSImageView = {
        let v = NSImageView()
        v.imageScaling = .scaleProportionallyUpOrDown
        v.autoresizingMask = [.width, .height]
        let shadow = NSShadow()
        shadow.shadowBlurRadius = 3
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.25)
        v.shadow = shadow
        return v
    }()
    private lazy var pulsePanel: NSPanel = {
        let p = Self.makePanel()
        let v = NSView()
        v.wantsLayer = true
        p.contentView = v
        return p
    }()

    private var ghostPoint: CGPoint?
    private var targetAlpha: CGFloat = 0
    private var suppressed = false

    init() {
        ghostPanel.contentView = ghostImageView
    }

    // MARK: Ghost

    func showGhost(at p: CGPoint, opacity: CGFloat) {
        let moved = ghostPoint.map { dist($0, p) > 1 } ?? true
        ghostPoint = p
        targetAlpha = opacity
        suppressed = false
        if moved {
            ghostImageView.image = NSCursor.arrow.image
            ghostPanel.alphaValue = 0
            ghostPanel.setFrame(ghostFrame(for: p), display: true)
            ghostPanel.orderFrontRegardless()
        }
        fade(to: opacity)
    }

    func hideGhost() {
        ghostPoint = nil
        targetAlpha = 0
        fade(to: 0)
    }

    /// Hide the ghost while the real cursor sits on top of it.
    func cursorMoved(to p: CGPoint) {
        guard let g = ghostPoint, targetAlpha > 0 else { return }
        let d = dist(g, p)
        if !suppressed && d < 14 {
            suppressed = true
            fade(to: 0)
        } else if suppressed && d > 28 {
            suppressed = false
            fade(to: targetAlpha)
        }
    }

    private func fade(to alpha: CGFloat) {
        let panel = ghostPanel
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            panel.animator().alphaValue = alpha
        }
    }

    private func ghostFrame(for p: CGPoint) -> NSRect {
        let cursor = NSCursor.arrow
        let size = cursor.image.size
        let hot = cursor.hotSpot // from the image's top-left
        let s = cursorScale
        let c = Screens.toCocoa(p)
        return NSRect(
            x: c.x - hot.x * s,
            y: c.y - (size.height - hot.y) * s,
            width: size.width * s,
            height: size.height * s
        )
    }

    /// Matches Accessibility > Display > Pointer size.
    private var cursorScale: CGFloat {
        let v = UserDefaults(suiteName: "com.apple.universalaccess")?.double(forKey: "mouseDriverCursorSize") ?? 1
        return v >= 1 ? CGFloat(v) : 1
    }

    // MARK: Landing pulse

    func pulse(at p: CGPoint) {
        let size: CGFloat = 96
        let c = Screens.toCocoa(p)
        let panel = pulsePanel
        panel.setFrame(NSRect(x: c.x - size / 2, y: c.y - size / 2, width: size, height: size), display: false)
        guard let host = panel.contentView, let root = host.layer else { return }
        root.sublayers?.forEach { $0.removeFromSuperlayer() }

        let ring = CAShapeLayer()
        ring.frame = host.bounds
        ring.path = CGPath(ellipseIn: host.bounds.insetBy(dx: 6, dy: 6), transform: nil)
        ring.fillColor = NSColor.controlAccentColor.withAlphaComponent(0.12).cgColor
        ring.strokeColor = NSColor.controlAccentColor.cgColor
        ring.lineWidth = 2.5
        ring.opacity = 0
        root.addSublayer(ring)

        panel.alphaValue = 1
        panel.orderFrontRegardless()

        let scale = CABasicAnimation(keyPath: "transform.scale")
        scale.fromValue = 1.0
        scale.toValue = 0.2
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [0.0, 0.95, 0.0]
        fade.keyTimes = [0.0, 0.2, 1.0]
        let group = CAAnimationGroup()
        group.animations = [scale, fade]
        group.duration = 0.45
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        ring.add(group, forKey: "pulse")
    }

    // MARK: Helpers

    private static func makePanel() -> NSPanel {
        let p = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 32, height: 32),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.ignoresMouseEvents = true
        p.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.cursorWindow)) - 1)
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        p.isReleasedWhenClosed = false
        p.hidesOnDeactivate = false
        p.animationBehavior = .none
        return p
    }
}
