// Renders Duo's app icon into an .iconset folder. Usage: swift MakeIcon.swift <out.iconset>
import AppKit

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.iconset"
try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)

func arrow(tipX: CGFloat, tipY: CGFloat, size: CGFloat) -> NSBezierPath {
    // Classic pointer shape, tip at (0,0), y grows downward.
    let pts: [(CGFloat, CGFloat)] = [(0, 0), (0, 0.74), (0.19, 0.58), (0.31, 0.86), (0.43, 0.81), (0.31, 0.54), (0.54, 0.54)]
    let path = NSBezierPath()
    for (i, pt) in pts.enumerated() {
        let q = NSPoint(x: tipX + pt.0 * size, y: tipY - pt.1 * size)
        if i == 0 { path.move(to: q) } else { path.line(to: q) }
    }
    path.close()
    path.lineJoinStyle = .round
    return path
}

func render(_ px: Int) -> Data? {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    let s = CGFloat(px)
    let inset = s * 0.09
    let rect = NSRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let tile = NSBezierPath(roundedRect: rect, xRadius: rect.width * 0.225, yRadius: rect.width * 0.225)
    NSGradient(colors: [
        NSColor(calibratedRed: 0.36, green: 0.46, blue: 1.0, alpha: 1),
        NSColor(calibratedRed: 0.56, green: 0.27, blue: 0.95, alpha: 1),
    ])?.draw(in: tile, angle: -60)

    let size = rect.width * 0.5
    let ghost = arrow(tipX: rect.minX + rect.width * 0.17, tipY: rect.maxY - rect.height * 0.15, size: size)
    NSColor.white.withAlphaComponent(0.38).setFill()
    ghost.fill()

    let main = arrow(tipX: rect.minX + rect.width * 0.40, tipY: rect.maxY - rect.height * 0.30, size: size)
    NSColor.white.setFill()
    main.fill()
    NSColor.black.withAlphaComponent(0.22).setStroke()
    main.lineWidth = s * 0.012
    main.stroke()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

let sizes: [(String, Int)] = [
    ("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64),
    ("128x128", 128), ("128x128@2x", 256), ("256x256", 256), ("256x256@2x", 512),
    ("512x512", 512), ("512x512@2x", 1024),
]
for (name, px) in sizes {
    if let data = render(px) {
        try? data.write(to: URL(fileURLWithPath: "\(out)/icon_\(name).png"))
    }
}
