// Draws the app icon: a map pin with sound bars. Run: swift scripts/make_icon.swift OUT.png
import AppKit
let n = 1024
let c = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
func rgb(_ h: Int) -> CGColor { CGColor(srgbRed: CGFloat(h >> 16) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: 1) }
let g = CGGradient(colorsSpace: nil, colors: [rgb(0x12876F), rgb(0x07483C)] as CFArray, locations: [0, 1])!
c.drawLinearGradient(g, start: CGPoint(x: 0, y: 1024), end: CGPoint(x: 0, y: 0), options: [])
let center = CGPoint(x: 512, y: 590), r: CGFloat = 270, tip = CGPoint(x: 512, y: 150)
let a = acos(r / (center.y - tip.y))
let pin = CGMutablePath()
pin.move(to: tip)
pin.addArc(center: center, radius: r, startAngle: -.pi / 2 + a, endAngle: -.pi / 2 - a, clockwise: false)
pin.closeSubpath()
c.setFillColor(rgb(0xF6FAF8)); c.setStrokeColor(rgb(0xF6FAF8)); c.setLineWidth(36); c.setLineJoin(.round)
c.addPath(pin); c.drawPath(using: .fillStroke)
c.setFillColor(rgb(0x0B6E5B))
for (i, h) in [110, 230, 320, 180, 90].enumerated() {
    let rect = CGRect(x: 512 + CGFloat(i - 2) * 84 - 25, y: center.y - CGFloat(h) / 2, width: 50, height: CGFloat(h))
    c.addPath(CGPath(roundedRect: rect, cornerWidth: 25, cornerHeight: 25, transform: nil))
}
c.fillPath()
let rep = NSBitmapImageRep(cgImage: c.makeImage()!)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
