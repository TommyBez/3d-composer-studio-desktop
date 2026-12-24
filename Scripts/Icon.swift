import AppKit

// Vector master rendered at each native icon size to preserve the light edge.
let root = URL(fileURLWithPath: ".build/Orbita.iconset")
try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
func ink(_ v: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(
        colorSpace: rgb,
        components: [CGFloat(v >> 16) / 255, CGFloat((v >> 8) & 255) / 255, CGFloat(v & 255) / 255, alpha])!
}
func paint(_ n: Int) throws -> Data {
    let c = CGContext(
        data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 4 * n, space: rgb,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.scaleBy(x: CGFloat(n) / 1024, y: CGFloat(n) / 1024)
    func gradient(_ colors: [CGColor], _ from: CGPoint, _ to: CGPoint) {
        let g = CGGradient(colorsSpace: rgb, colors: colors as CFArray, locations: nil)!
        c.drawLinearGradient(g, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }
    func spot(_ at: CGPoint, _ radius: CGFloat, _ color: UInt32, _ alpha: CGFloat) {
        let g = CGGradient(
            colorsSpace: rgb, colors: [ink(color, alpha), ink(color, 0)] as CFArray, locations: nil)!
        c.drawRadialGradient(g, startCenter: at, startRadius: 0, endCenter: at, endRadius: radius, options: [])
    }
    let square = CGPath(
        roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 185, cornerHeight: 185,
        transform: nil)
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -13), blur: 23, color: ink(0x000000, 0.42))
    c.addPath(square)
    c.setFillColor(ink(0x191927))
    c.fillPath()
    c.restoreGState()
    c.saveGState()
    c.addPath(square)
    c.clip()
    gradient([ink(0x353544), ink(0x191928), ink(0x0C0914)], CGPoint(x: 415, y: 930), CGPoint(x: 516, y: 94))
    spot(CGPoint(x: 138, y: 385), 551, 0x443BD6, 0.71)
    spot(CGPoint(x: 825, y: 657), 511, 0x893164, 0.81)
    spot(CGPoint(x: 511, y: 483), 353, 0x0D0915, 0.9)
    c.translateBy(x: 512, y: 512)
    c.rotate(by: 0.37)
    for (i, r) in [376, 309, 246].enumerated() {
        let d = CGFloat(r)
        let h = d * 0.647
        let circle = CGPath(ellipseIn: CGRect(x: -d, y: -h, width: 2 * d, height: 2 * h), transform: nil)
        c.saveGState()
        c.setLineWidth(i == 0 ? 13 : 8)
        c.addPath(circle)
        c.replacePathWithStrokedPath()
        c.clip()
        let opacity: CGFloat = [1, 0.58, 0.34][i]
        gradient(
            [ink(0x5DD7FF, opacity), ink(0xB590FF, opacity), ink(0xFF8A96, opacity)], CGPoint(x: -d, y: 12),
            CGPoint(x: d, y: 24))
        c.restoreGState()
    }
    c.rotate(by: -0.57)
    for (i, h) in [77, 161, 336, 495, 288, 191, 65].enumerated() {
        let x = CGFloat(i - 3) * 64
        let y = CGFloat(h)
        let mid = sin(CGFloat(i) * 1.03) * 43
        let rect = CGRect(x: x - 24, y: mid - y / 2, width: 48, height: y)
        let path = CGPath(roundedRect: rect, cornerWidth: 24, cornerHeight: 24, transform: nil)
        c.saveGState()
        c.setShadow(offset: CGSize(width: 6, height: -13), blur: 21, color: ink(0x090621, 0.83))
        c.addPath(path)
        c.setFillColor(ink(0xC0F85F))
        c.fillPath()
        c.restoreGState()
        c.saveGState()
        c.addPath(path)
        c.clip()
        gradient(
            [ink(0xF9FFE2), ink(0xDEFF8F), ink(0xB1F45E), ink(0x7FCC3B)], CGPoint(x: x - 15, y: rect.maxY),
            CGPoint(x: x + 25, y: rect.minY))
        c.restoreGState()
    }
    c.rotate(by: 0.57)
    for a: CGFloat in [0.61, 3.83] {
        let x = 376 * cos(a)
        let y = 376 * 0.647 * sin(a)
        let glow: UInt32 = x < 0 ? 0x5AC8FF : 0xFF7E8D
        spot(CGPoint(x: x, y: y), 105, glow, 0.84)
        c.setFillColor(ink(glow))
        c.fillEllipse(in: CGRect(x: x - 33, y: y - 33, width: 66, height: 66))
        c.setFillColor(ink(0xFFFFFF, 0.87))
        c.fillEllipse(in: CGRect(x: x - 18, y: y - 9, width: 18, height: 20))
    }
    c.restoreGState()
    c.setLineWidth(4)
    c.addPath(square)
    c.setStrokeColor(ink(0xFFFFFF, 0.20))
    c.strokePath()
    return NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!
}
for n in [16, 32, 128, 256, 512] {
    for s in 1...2 {
        let name = "icon_\(n)x\(n)" + (s == 1 ? "" : "@2x") + ".png"
        try paint(n * s).write(to: root.appendingPathComponent(name))
    }
}
