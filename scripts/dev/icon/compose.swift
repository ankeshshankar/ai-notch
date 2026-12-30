import AppKit
import SwiftUI
// compose <art.png> <out1024.png>: the icon's shape, the notch, the shadow and the light edge
let a = CommandLine.arguments
let art = NSImage(contentsOfFile: a[1])!.cgImage(forProposedRect: nil, context: nil, hints: nil)!

let nw: CGFloat = 372, nh: CGFloat = 112
let cs = CGColorSpace(name: CGColorSpace.sRGB)!
let c = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
c.interpolationQuality = .high
let body = CGRect(x: 100, y: 100, width: 824, height: 824)
let shape = Path(roundedRect: body, cornerRadius: 186, style: .continuous).cgPath
c.saveGState(); c.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: CGColor(gray: 0, alpha: 0.32)); c.addPath(shape); c.setFillColor(CGColor(gray: 0.1, alpha: 1)); c.fillPath(); c.restoreGState()
c.saveGState(); c.addPath(shape); c.clip(); c.draw(art, in: body)
do {
  let r: CGFloat = 52, f: CGFloat = 26, x0 = 512 - nw/2, x1 = 512 + nw/2, top: CGFloat = 924, bot = 924 - nh
  let p = CGMutablePath(); p.move(to: CGPoint(x: x0 - f, y: top + 4)); p.addLine(to: CGPoint(x: x0 - f, y: top)); p.addQuadCurve(to: CGPoint(x: x0, y: top - f), control: CGPoint(x: x0, y: top)); p.addLine(to: CGPoint(x: x0, y: bot + r)); p.addQuadCurve(to: CGPoint(x: x0 + r, y: bot), control: CGPoint(x: x0, y: bot)); p.addLine(to: CGPoint(x: x1 - r, y: bot)); p.addQuadCurve(to: CGPoint(x: x1, y: bot + r), control: CGPoint(x: x1, y: bot)); p.addLine(to: CGPoint(x: x1, y: top - f)); p.addQuadCurve(to: CGPoint(x: x1 + f, y: top), control: CGPoint(x: x1, y: top)); p.addLine(to: CGPoint(x: x1 + f, y: top + 4)); p.closeSubpath()
  c.saveGState(); c.setShadow(offset: CGSize(width: 0, height: -8), blur: 22, color: CGColor(gray: 0, alpha: 0.38)); c.addPath(p); c.setFillColor(CGColor(gray: 0, alpha: 1)); c.fillPath(); c.restoreGState()
}
c.restoreGState()
// a fine light edge, brighter at the top, as on the system's own icons
c.saveGState(); c.addPath(shape); c.clip(); c.addPath(shape); c.setLineWidth(5); c.replacePathWithStrokedPath(); c.clip()
let g = CGGradient(colorsSpace: cs, colors: [CGColor(gray: 1, alpha: 0.42), CGColor(gray: 1, alpha: 0.06), CGColor(gray: 1, alpha: 0.16)] as CFArray, locations: [0, 0.5, 1])!
c.drawLinearGradient(g, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: []); c.restoreGState()
try! NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: a[2]))
