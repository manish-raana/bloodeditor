// Draws the app icon: swiftc icon.swift && ./icon OUT.iconset, then iconutil.
import AppKit
let out = CommandLine.arguments[1]
try! FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
func draw(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let k = CGFloat(px) / 1024
    let t = NSAffineTransform(); t.scale(by: k); t.concat()
    let plate = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
    NSGradient(starting: NSColor(srgbRed: 0.16, green: 0.13, blue: 0.14, alpha: 1), ending: NSColor(srgbRed: 0.05, green: 0.04, blue: 0.05, alpha: 1))!.draw(in: plate, angle: -90)
    let drop = NSBezierPath() // a drop with a play triangle cut out of it
    drop.move(to: NSPoint(x: 512, y: 800))
    drop.curve(to: NSPoint(x: 720, y: 430), controlPoint1: NSPoint(x: 560, y: 690), controlPoint2: NSPoint(x: 720, y: 570))
    drop.curve(to: NSPoint(x: 512, y: 222), controlPoint1: NSPoint(x: 720, y: 312), controlPoint2: NSPoint(x: 626, y: 222))
    drop.curve(to: NSPoint(x: 304, y: 430), controlPoint1: NSPoint(x: 398, y: 222), controlPoint2: NSPoint(x: 304, y: 312))
    drop.curve(to: NSPoint(x: 512, y: 800), controlPoint1: NSPoint(x: 304, y: 570), controlPoint2: NSPoint(x: 464, y: 690))
    NSGradient(starting: NSColor(srgbRed: 1, green: 0.30, blue: 0.36, alpha: 1), ending: NSColor(srgbRed: 0.78, green: 0.08, blue: 0.17, alpha: 1))!.draw(in: drop, angle: -90)
    let play = NSBezierPath()
    play.move(to: NSPoint(x: 458, y: 522)); play.line(to: NSPoint(x: 458, y: 338)); play.line(to: NSPoint(x: 608, y: 430)); play.close()
    play.lineJoinStyle = .round; play.lineWidth = 34
    NSColor.white.set(); play.fill(); play.stroke()
    return rep.representation(using: .png, properties: [:])!
}
for s in [16, 32, 128, 256, 512] {
    try! draw(s).write(to: URL(fileURLWithPath: "\(out)/icon_\(s)x\(s).png"))
    try! draw(s * 2).write(to: URL(fileURLWithPath: "\(out)/icon_\(s)x\(s)@2x.png"))
}
