import AppKit
let src = NSImage(contentsOfFile: CommandLine.arguments[1])!
let out = CommandLine.arguments[2]
let S: CGFloat = 1024, body: CGFloat = 824, inset = (S - body) / 2
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(S), pixelsHigh: Int(S), bitsPerSample: 8,
    samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
let ctx = NSGraphicsContext(bitmapImageRep: rep)!
NSGraphicsContext.current = ctx
ctx.imageInterpolation = .high
let rect = NSRect(x: inset, y: inset, width: body, height: body)
// soft drop shadow like system icons
let shadow = NSShadow(); shadow.shadowBlurRadius = 20; shadow.shadowOffset = NSSize(width: 0, height: -8)
shadow.shadowColor = NSColor.black.withAlphaComponent(0.3); shadow.set()
let path = NSBezierPath(roundedRect: rect, xRadius: 185, yRadius: 185)
NSColor.black.setFill(); path.fill()
NSShadow().set()
path.addClip()
// cover-fit the square photo
src.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
