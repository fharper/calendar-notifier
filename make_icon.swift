// Renders AppIcon.icns for Calendar Notifier: a white bell on a red tile.
// Run via ./make_icon.sh. Drawn with plain paths, no SF Symbols (Apple's license
// doesn't allow them in app icons).

import AppKit
import CoreGraphics
import Foundation

let canvas: CGFloat = 1024

func draw(into ctx: CGContext) {
    let space = CGColorSpaceCreateDeviceRGB()
    func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
        CGColor(colorSpace: space, components: [r / 255, g / 255, b / 255, a])!
    }

    // Background edge to edge: macOS masks the icon to its own rounded shape,
    // and the bleed keeps the mask from catching a transparent sliver.
    let bleed = CGRect(x: -40, y: -40, width: canvas + 80, height: canvas + 80)
    ctx.saveGState()
    ctx.addPath(CGPath(rect: bleed, transform: nil))
    ctx.clip()
    let background = CGGradient(colorsSpace: space,
                                colors: [rgb(255, 99, 82), rgb(205, 38, 46)] as CFArray,
                                locations: [0, 1])!
    ctx.drawLinearGradient(background,
                           start: CGPoint(x: canvas / 2, y: bleed.maxY),
                           end: CGPoint(x: canvas / 2, y: bleed.minY),
                           options: [])
    ctx.restoreGState()

    // Bell body, flaring out at the bottom.
    let body = CGMutablePath()
    body.move(to: CGPoint(x: 236, y: 340))
    body.addCurve(to: CGPoint(x: 330, y: 450), control1: CGPoint(x: 300, y: 350), control2: CGPoint(x: 330, y: 390))
    body.addCurve(to: CGPoint(x: 512, y: 790), control1: CGPoint(x: 330, y: 680), control2: CGPoint(x: 390, y: 790))
    body.addCurve(to: CGPoint(x: 694, y: 450), control1: CGPoint(x: 634, y: 790), control2: CGPoint(x: 694, y: 680))
    body.addCurve(to: CGPoint(x: 788, y: 340), control1: CGPoint(x: 694, y: 390), control2: CGPoint(x: 724, y: 350))
    body.closeSubpath()

    // Rim, clapper and the knob on top.
    let rim = CGPath(roundedRect: CGRect(x: 216, y: 300, width: 592, height: 64),
                     cornerWidth: 32, cornerHeight: 32, transform: nil)
    let clapper = CGPath(ellipseIn: CGRect(x: 452, y: 196, width: 120, height: 120), transform: nil)
    let knob = CGPath(ellipseIn: CGRect(x: 476, y: 770, width: 72, height: 72), transform: nil)

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 34, color: rgb(80, 0, 0, 0.30))
    ctx.setFillColor(rgb(255, 255, 255))
    ctx.beginTransparencyLayer(auxiliaryInfo: nil)
    for path in [body as CGPath, rim, clapper, knob] {
        ctx.addPath(path)
        ctx.fillPath()
    }
    ctx.endTransparencyLayer()
    ctx.restoreGState()
}

func render(size: Int, to url: URL) {
    let s = CGFloat(size)
    guard let ctx = CGContext(data: nil, width: size, height: size,
                              bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
        fatalError("could not create context for \(size)")
    }
    ctx.interpolationQuality = .high
    ctx.scaleBy(x: s / canvas, y: s / canvas)
    draw(into: ctx)

    guard let image = ctx.makeImage() else { fatalError("no image at \(size)") }
    let rep = NSBitmapImageRep(cgImage: image)
    rep.size = NSSize(width: size, height: size)
    guard let png = rep.representation(using: .png, properties: [:]) else { fatalError("no png at \(size)") }
    try! png.write(to: url)
}

let outDir = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.iconset")
try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

let entries: [(String, Int)] = [
    ("icon_16x16", 16), ("icon_16x16@2x", 32),
    ("icon_32x32", 32), ("icon_32x32@2x", 64),
    ("icon_128x128", 128), ("icon_128x128@2x", 256),
    ("icon_256x256", 256), ("icon_256x256@2x", 512),
    ("icon_512x512", 512), ("icon_512x512@2x", 1024),
]
for (name, size) in entries {
    render(size: size, to: outDir.appendingPathComponent("\(name).png"))
}
print("wrote \(entries.count) sizes to \(outDir.path)")
