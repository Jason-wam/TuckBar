import AppKit
import Foundation

// Renders the TuckBar app icon (1024x1024 PNG).
// Usage: swift scripts/make_icon.swift <output.png>

let outPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon-1024.png"
let size = 1024
guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
                                 bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                 colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { exit(1) }

NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
guard let ctx = NSGraphicsContext.current?.cgContext else { exit(1) }

// Flip to top-left origin so coordinates match the SVG viewBox.
ctx.translateBy(x: 0, y: CGFloat(size))
ctx.scaleBy(x: 1, y: -1)

let margin: CGFloat = 80
let s = (CGFloat(size) - margin * 2) / 64.0
func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: margin + x * s, y: margin + y * s) }
func R(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
    CGRect(x: margin + x * s, y: margin + y * s, width: w * s, height: h * s)
}
func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255.0,
            green: CGFloat((hex >> 8) & 0xFF) / 255.0,
            blue: CGFloat(hex & 0xFF) / 255.0, alpha: alpha)
}
func rounded(_ rect: CGRect, _ radius: CGFloat) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
}
func fill(_ path: CGPath, _ c: CGColor) {
    ctx.addPath(path); ctx.setFillColor(c); ctx.fillPath()
}
func stroke(_ path: CGPath, _ c: CGColor, _ width: CGFloat) {
    ctx.addPath(path); ctx.setStrokeColor(c); ctx.setLineWidth(width); ctx.strokePath()
}
func gradient(_ path: CGPath, _ colors: [CGColor], from: CGPoint, to: CGPoint) {
    ctx.saveGState()
    ctx.addPath(path); ctx.clip()
    let space = CGColorSpaceCreateDeviceRGB()
    if let g = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil) {
        ctx.drawLinearGradient(g, start: from, end: to, options: [])
    }
    ctx.restoreGState()
}

// Drop shadow-ish soft glow under the rounded tile
let tile = rounded(R(2, 2, 60, 60), 14 * s)
fill(rounded(R(2, 2, 60, 60), 14 * s), color(0xBFD9FF, 0.55))
gradient(tile, [color(0xF4F8FF), color(0xDCEBFF), color(0xBDD8FF)], from: P(32, 2), to: P(32, 62))
stroke(tile, color(0xFFFFFF, 0.9), 1.5 * s)

// Bottom glass panel
let lower = rounded(R(15, 34, 34, 19), 5.5 * s)
fill(lower, color(0xFFFFFF, 0.72))
stroke(lower, color(0xFFFFFF, 0.9), 1.0 * s)

// Middle glass panel
let mid = rounded(R(11, 26, 42, 20), 6 * s)
fill(mid, color(0xFFFFFF, 0.92))
stroke(mid, color(0xFFFFFF, 1.0), 1.2 * s)

// Top blue pill
let pill = rounded(R(9, 15, 46, 14), 7 * s)
gradient(pill, [color(0x3B82F6), color(0x1D4ED8)], from: P(32, 15), to: P(32, 29))

// Details inside the pill
fill(rounded(R(14, 20.2, 11, 3.6), 1.8 * s), color(0xFFFFFF, 0.32))
let c1 = CGPath(ellipseIn: R(40.5 - 2, 22 - 2, 4, 4), transform: nil)
fill(c1, color(0xFFFFFF, 0.48))
let c2 = CGPath(ellipseIn: R(47.5 - 2.5, 22 - 2.5, 5, 5), transform: nil)
fill(c2, color(0xFFFFFF, 1.0))

NSGraphicsContext.restoreGraphicsState()

guard let png = rep.representation(using: .png, properties: [:]) else { exit(1) }
try png.write(to: URL(fileURLWithPath: outPath))
print("icon written to \(outPath)")