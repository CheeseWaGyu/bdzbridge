// Draws the app icon, for iOS and for Android. Run it after changing anything here:
//   cd app && swift scripts/icon.swift
// It writes, all committed, so this only has to run when the drawing changes:
//   - BDBridge/Assets.xcassets/AppIcon.appiconset/AppIcon.png, the iOS icon (1024 x 1024);
//   - ../android/app/src/main/res/mipmap-<density>/ic_launcher_{background,foreground,monochrome}.png, the three
//     layers of Android's adaptive icon (res/mipmap-anydpi-v26/ic_launcher.xml puts them together);
//   - ../android/app/src/main/ic_launcher-playstore.png, the 512 x 512 icon Google Play's listing asks for.
// AppKit is used rather than a design tool so the icon stays in the repository as code.
//
// A recorder on the LAN with the signal reaching it: the bridge, drawn in the graphite of the equipment
// itself, with the red light a recorder shows while recording.
import AppKit

let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let res = app.deletingLastPathComponent().appendingPathComponent("android/app/src/main/res")

func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(red: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255, alpha: alpha)
}

func rounded(_ c: CGContext, _ rect: CGRect, radius: CGFloat, _ color: CGColor) {
    c.setFillColor(color)
    c.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
    c.fillPath()
}

/// The graphite panel the icon stands on, over the whole of a `size` square.
func panel(_ c: CGContext, size: CGFloat) {
    let panel = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                           colors: [rgb(0x3A3F45), rgb(0x0B0D10)] as CFArray, locations: [0, 1])!
    // the ends have to be drawn as well, or the corner past the end point is left transparent
    c.drawLinearGradient(panel, start: CGPoint(x: 0, y: size), end: CGPoint(x: size * 0.25, y: 0),
                         options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
}

/// The recorder and its signal, laid out on a `size` square, the iOS icon's own: written at 1024 and scaled, so the
/// same drawing serves any size. In one colour (`monochrome`) the light and the slot are cut out of the box, as a
/// themed icon on Android has nothing but the shape to show them by.
func emblem(_ c: CGContext, size: CGFloat, monochrome: Bool = false) {
    let k = size / 1024

    // the recorder: a low box with its status light and disc slot
    let box = CGRect(x: 236 * k, y: 232 * k, width: 552 * k, height: 158 * k)
    rounded(c, box, radius: 44 * k, CGColor.white)
    let light = 30 * k
    let lamp = CGRect(x: box.minX + 88 * k - light, y: box.midY - light, width: 2 * light, height: 2 * light)
    let slot = CGRect(x: box.minX + 172 * k, y: box.midY - 15 * k, width: 292 * k, height: 30 * k)
    if monochrome {
        c.saveGState()
        c.setBlendMode(.clear)
        c.fillEllipse(in: lamp)
        rounded(c, slot, radius: 15 * k, CGColor.black)
        c.restoreGState()
    } else {
        c.setFillColor(rgb(0xE8402F))
        c.fillEllipse(in: lamp)
        rounded(c, slot, radius: 15 * k, rgb(0x0B0D10, 0.30))
    }

    // three arcs rising from it, fainter as they go out
    c.setLineCap(.round)
    let centre = CGPoint(x: box.midX, y: box.maxY - 26 * k)
    for (i, radius) in [188.0, 300.0, 412.0].enumerated() {
        c.setStrokeColor(CGColor(gray: 1, alpha: 1 - CGFloat(i) * 0.26))
        c.setLineWidth(44 * k)
        c.addArc(center: centre, radius: radius * k,
                 startAngle: .pi * 0.23, endAngle: .pi * 0.77, clockwise: false)
        c.strokePath()
    }
}

/// The whole icon on a `size` square: the panel and the emblem on it.
func icon(_ c: CGContext, size: CGFloat) {
    panel(c, size: size)
    emblem(c, size: size)
}

/// An Android adaptive icon's layer is 108 dp square, of which a launcher shows the middle 72 dp at most, and a round
/// mask the middle 66 dp. The iOS icon's square is laid on the middle 72 dp, so that the emblem, which reaches about
/// 0.85 of the way from its middle to its edge, stays inside the 66 dp a round mask leaves.
func layer(_ c: CGContext, size: CGFloat, _ draw: (CGContext, CGFloat) -> Void) {
    let inner = size * 72 / 108
    c.translateBy(x: (size - inner) / 2, y: (size - inner) / 2)
    draw(c, inner)
}

func write(_ pixels: Int, to url: URL, _ draw: (CGContext, CGFloat) -> Void) throws {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let context = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    draw(context.cgContext, CGFloat(pixels))
    NSGraphicsContext.restoreGraphicsState()
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try rep.representation(using: .png, properties: [:])!.write(to: url)
    print("wrote \(url.path)")
}

try write(1024, to: app.appendingPathComponent("BDBridge/Assets.xcassets/AppIcon.appiconset/AppIcon.png"), icon)

// The adaptive icon's layers at each density, 108 dp each.
for (density, scale) in [("mdpi", 1.0), ("hdpi", 1.5), ("xhdpi", 2.0), ("xxhdpi", 3.0), ("xxxhdpi", 4.0)] {
    let pixels = Int(108 * scale)
    let folder = res.appendingPathComponent("mipmap-\(density)")
    try write(pixels, to: folder.appendingPathComponent("ic_launcher_background.png")) { c, size in panel(c, size: size) }
    try write(pixels, to: folder.appendingPathComponent("ic_launcher_foreground.png")) { c, size in
        layer(c, size: size) { c, inner in emblem(c, size: inner) }
    }
    try write(pixels, to: folder.appendingPathComponent("ic_launcher_monochrome.png")) { c, size in
        layer(c, size: size) { c, inner in emblem(c, size: inner, monochrome: true) }
    }
}

// Google Play's listing: the whole square, which Play rounds itself.
try write(512, to: res.deletingLastPathComponent().appendingPathComponent("ic_launcher-playstore.png"), icon)
