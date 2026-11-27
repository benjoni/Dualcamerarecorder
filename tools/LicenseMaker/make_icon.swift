// Draws the icon of DCR License Maker (icon_1024.png): the dark DualCamRecorder tile with a licence card
// (two colour-bar monitors) and a red seal. Used by build.sh to make AppIcon.icns.
import AppKit

let S: CGFloat = 1024
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1024, pixelsHigh: 1024, bitsPerSample: 8, samplesPerPixel: 4,
                           hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> NSColor { NSColor(calibratedRed: r / 255, green: g / 255, blue: b / 255, alpha: 1) }

// Tile (macOS grid: 824 px body with a shadow)
let tile = NSRect(x: 100, y: 100, width: 824, height: 824)
NSGraphicsContext.saveGraphicsState()
let tileShadow = NSShadow(); tileShadow.shadowColor = NSColor(calibratedWhite: 0, alpha: 0.35)
tileShadow.shadowBlurRadius = 24; tileShadow.shadowOffset = NSSize(width: 0, height: -10); tileShadow.set()
let tilePath = NSBezierPath(roundedRect: tile, xRadius: 185, yRadius: 185)
rgb(30, 30, 32).setFill(); tilePath.fill()
NSGraphicsContext.restoreGraphicsState()
NSGradient(starting: rgb(58, 58, 62), ending: rgb(22, 22, 24))!.draw(in: tilePath, angle: -90)

// Licence card, slightly turned
NSGraphicsContext.saveGraphicsState()
let turn = NSAffineTransform(); turn.translateX(by: 500, yBy: 540); turn.rotate(byDegrees: 6); turn.concat()
let card = NSRect(x: -250, y: -190, width: 500, height: 380)
let cardShadow = NSShadow(); cardShadow.shadowColor = NSColor(calibratedWhite: 0, alpha: 0.5)
cardShadow.shadowBlurRadius = 30; cardShadow.shadowOffset = NSSize(width: 0, height: -14); cardShadow.set()
rgb(242, 240, 234).setFill(); NSBezierPath(roundedRect: card, xRadius: 34, yRadius: 34).fill()
NSShadow().set()
// two monitors with colour bars
let bars = [rgb(192, 192, 192), rgb(250, 204, 21), rgb(34, 190, 214), rgb(52, 199, 89), rgb(236, 72, 153), rgb(229, 52, 42), rgb(37, 99, 235)]
for left in [CGFloat(-210), 15] {
    let screen = NSRect(x: left, y: 10, width: 195, height: 140)
    rgb(40, 40, 44).setFill(); NSBezierPath(roundedRect: screen, xRadius: 14, yRadius: 14).fill()
    let inner = screen.insetBy(dx: 10, dy: 10)
    let w = inner.width / CGFloat(bars.count)
    for (i, c) in bars.enumerated() {
        c.setFill(); NSRect(x: inner.minX + CGFloat(i) * w, y: inner.minY + 26, width: w + 0.5, height: inner.height - 26).fill()
    }
    rgb(20, 20, 60).setFill(); NSRect(x: inner.minX, y: inner.minY, width: inner.width, height: 26).fill()
}
// text lines
rgb(170, 166, 158).setFill()
for (y, width) in [(CGFloat(-60), CGFloat(300)), (-105, 220), (-150, 260)] {
    NSBezierPath(roundedRect: NSRect(x: -210, y: y, width: width, height: 22), xRadius: 11, yRadius: 11).fill()
}
NSGraphicsContext.restoreGraphicsState()

// Red seal with a check
let seal = NSRect(x: 600, y: 190, width: 250, height: 250)
NSGraphicsContext.saveGraphicsState()
let sealShadow = NSShadow(); sealShadow.shadowColor = NSColor(calibratedWhite: 0, alpha: 0.55)
sealShadow.shadowBlurRadius = 24; sealShadow.shadowOffset = NSSize(width: 0, height: -10); sealShadow.set()
let star = NSBezierPath()
let c = NSPoint(x: seal.midX, y: seal.midY)
for i in 0..<48 {
    let a = CGFloat(i) / 48 * 2 * .pi
    let r: CGFloat = i % 2 == 0 ? 125 : 112
    let p = NSPoint(x: c.x + r * cos(a), y: c.y + r * sin(a))
    i == 0 ? star.move(to: p) : star.line(to: p)
}
star.close(); rgb(229, 52, 42).setFill(); star.fill()
NSGraphicsContext.restoreGraphicsState()
NSColor(calibratedWhite: 1, alpha: 0.35).setStroke()
let ring = NSBezierPath(ovalIn: seal.insetBy(dx: 30, dy: 30)); ring.lineWidth = 6; ring.stroke()
let check = NSBezierPath()
check.move(to: NSPoint(x: c.x - 48, y: c.y + 2)); check.line(to: NSPoint(x: c.x - 12, y: c.y - 36))
check.line(to: NSPoint(x: c.x + 52, y: c.y + 40))
check.lineWidth = 26; check.lineCapStyle = .round; check.lineJoinStyle = .round
NSColor.white.setStroke(); check.stroke()

NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
