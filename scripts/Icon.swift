import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let colors = CGColorSpace(name: CGColorSpace.sRGB)!
func ink(_ n: Int, _ a: Double = 1) -> CGColor {
    CGColor(
        colorSpace: colors,
        components: [Double(n >> 16) / 255, Double((n >> 8) & 255) / 255, Double(n & 255) / 255, a])!
}
func draw(_ pixels: Int, path: String) {
    let c = CGContext(
        data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: colors,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let scale = CGFloat(pixels) / 1024
    c.scaleBy(x: scale, y: scale)
    func box(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ r: Double) -> CGPath {
        CGPath(
            roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: r, cornerHeight: r,
            transform: nil)
    }
    func gradient(_ p: CGPath, _ rgb: [Int], _ start: CGPoint, _ end: CGPoint) {
        c.saveGState()
        c.addPath(p)
        c.clip()
        let grad = CGGradient(
            colorsSpace: colors, colors: rgb.map { ink($0) } as CFArray, locations: nil)!
        c.drawLinearGradient(
            grad, start: start, end: end, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        c.restoreGState()
    }
    func shadow(_ p: CGPath, _ color: CGColor, _ y: Double, _ radius: Double) {
        c.saveGState()
        c.setShadow(offset: CGSize(width: 0, height: y * scale), blur: radius * scale, color: color)
        c.addPath(p)
        c.setFillColor(ink(0x103064))
        c.fillPath()
        c.restoreGState()
    }
    let base = box(100, 100, 824, 824, 188)
    shadow(base, ink(0x00142d, 0.28), -16, 22)
    gradient(base, [0x34cddb, 0x2362de, 0x291e91], CGPoint(x: 270, y: 900), CGPoint(x: 650, y: 100))
    c.addPath(base)
    c.setStrokeColor(ink(0xbbefff, 0.5))
    c.setLineWidth(4)
    c.strokePath()
    let back = box(218, 376, 519, 384, 67)
    shadow(back, ink(0x04296e, 0.26), -12, 32)
    gradient(back, [0xaafbf7, 0x3ec7e8], CGPoint(x: 218, y: 760), CGPoint(x: 478, y: 430))
    let front = box(289, 271, 518, 391, 65)
    shadow(front, ink(0x031c76, 0.38), -15, 27)
    gradient(front, [0xffffff, 0xdfedff], CGPoint(x: 510, y: 655), CGPoint(x: 560, y: 270))
    c.setFillColor(ink(0x99b3ea))
    for x in [343, 380, 417] { c.fillEllipse(in: CGRect(x: x, y: 598, width: 20, height: 20)) }
    c.addPath(box(470, 595, 289, 26, 13))
    c.setFillColor(ink(0xdce9fa))
    c.fillPath()
    c.setStrokeColor(ink(0x3157d3))
    c.setLineWidth(52)
    c.setLineCap(.round)
    c.setLineJoin(.round)
    c.move(to: CGPoint(x: 468, y: 355))
    c.addLine(to: CGPoint(x: 626, y: 513))
    c.strokePath()
    c.move(to: CGPoint(x: 487, y: 513))
    c.addLine(to: CGPoint(x: 626, y: 513))
    c.addLine(to: CGPoint(x: 626, y: 374))
    c.strokePath()
    let out = CGImageDestinationCreateWithURL(
        URL(fileURLWithPath: path) as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(out, c.makeImage()!, nil)
    precondition(CGImageDestinationFinalize(out))
}
let output = CommandLine.arguments[1]
for px in [16, 32, 128, 256, 512] {
    for multiplier in [1, 2] {
        draw(px * multiplier, path: "\(output)/icon_\(px)x\(px)\(multiplier == 2 ? "@2x" : "").png")
    }
}
