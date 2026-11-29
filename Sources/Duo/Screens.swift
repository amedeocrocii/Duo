import AppKit

/// A display in global Quartz coordinates (origin top-left of the main display, y grows down).
struct Display {
    let id: CGDirectDisplayID
    let bounds: CGRect
    let isBuiltIn: Bool

    var center: CGPoint { CGPoint(x: bounds.midX, y: bounds.midY) }
}

enum Screens {
    static func all() -> [Display] {
        var count: UInt32 = 0
        _ = CGGetActiveDisplayList(0, nil, &count)
        guard count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        _ = CGGetActiveDisplayList(count, &ids, &count)
        return ids.prefix(Int(count)).compactMap { id in
            // Skip displays that only mirror another one.
            if CGDisplayMirrorsDisplay(id) != 0 { return nil }
            return Display(id: id, bounds: CGDisplayBounds(id), isBuiltIn: CGDisplayIsBuiltin(id) != 0)
        }
    }

    /// Trackpad → built-in screen, mouse → biggest external screen. Nil unless both exist.
    static func homes(_ list: [Display]) -> [DeviceKind: Display]? {
        guard let builtIn = list.first(where: { $0.isBuiltIn }) else { return nil }
        let externals = list.filter { !$0.isBuiltIn }
        guard let external = externals.max(by: { $0.bounds.width * $0.bounds.height < $1.bounds.width * $1.bounds.height }) else {
            return nil
        }
        return [.trackpad: builtIn, .mouse: external]
    }

    static func display(containing p: CGPoint, in list: [Display]) -> Display? {
        list.first { $0.bounds.contains(p) }
    }

    static func clamp(_ p: CGPoint, to r: CGRect) -> CGPoint {
        CGPoint(x: min(max(p.x, r.minX), r.maxX - 1), y: min(max(p.y, r.minY), r.maxY - 1))
    }

    /// Keeps a point on some display (the nearest one if it fell off every screen).
    static func clampToAny(_ p: CGPoint, in list: [Display]) -> CGPoint {
        if display(containing: p, in: list) != nil { return p }
        guard let nearest = list.min(by: { distance(p, $0.bounds) < distance(p, $1.bounds) }) else { return p }
        return clamp(p, to: nearest.bounds)
    }

    static func distance(_ p: CGPoint, _ r: CGRect) -> CGFloat {
        let c = clamp(p, to: r)
        return hypot(c.x - p.x, c.y - p.y)
    }

    /// Quartz (top-left) → Cocoa (bottom-left) coordinates.
    static func toCocoa(_ p: CGPoint) -> NSPoint {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        return NSPoint(x: p.x, y: primaryHeight - p.y)
    }
}

func dist(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }
