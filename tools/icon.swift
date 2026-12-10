import AppKit
// Draws the app icon: a dark rounded square with a film strip and a yellow cut range.
let out = CommandLine.arguments[1]
let size: CGFloat = 1024
let img = NSImage(size: NSSize(width: size, height: size))
img.lockFocus()
let r = NSRect(x: 100, y: 100, width: 824, height: 824)
NSColor(calibratedRed: 0.11, green: 0.12, blue: 0.15, alpha: 1).setFill()
NSBezierPath(roundedRect: r, xRadius: 185, yRadius: 185).fill()
NSColor(white: 0.32, alpha: 1).setFill()
NSBezierPath(roundedRect: NSRect(x: 190, y: 400, width: 644, height: 224), xRadius: 24, yRadius: 24).fill()
NSColor(white: 0.12, alpha: 1).setFill()
for i in 0..<9 {
    let x = 215 + CGFloat(i) * 70
    NSBezierPath(roundedRect: NSRect(x: x, y: 590, width: 36, height: 20), xRadius: 5, yRadius: 5).fill()
    NSBezierPath(roundedRect: NSRect(x: x, y: 414, width: 36, height: 20), xRadius: 5, yRadius: 5).fill()
}
NSColor(calibratedRed: 1, green: 0.75, blue: 0.2, alpha: 0.9).setFill()
NSBezierPath(rect: NSRect(x: 420, y: 400, width: 220, height: 224)).fill()
NSColor(calibratedRed: 1, green: 0.75, blue: 0.2, alpha: 1).setFill()
NSBezierPath(rect: NSRect(x: 408, y: 300, width: 24, height: 424)).fill()
NSBezierPath(rect: NSRect(x: 628, y: 300, width: 24, height: 424)).fill()
NSColor(calibratedRed: 0.3, green: 0.7, blue: 1, alpha: 1).setFill()
NSBezierPath(roundedRect: NSRect(x: 190, y: 250, width: 160, height: 34), xRadius: 8, yRadius: 8).fill()
NSBezierPath(roundedRect: NSRect(x: 700, y: 250, width: 134, height: 34), xRadius: 8, yRadius: 8).fill()
img.unlockFocus()
let rep = NSBitmapImageRep(data: img.tiffRepresentation!)!
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
