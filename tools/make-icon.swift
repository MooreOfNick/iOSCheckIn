// Draws the app icon: swift tools/make-icon.swift <out.png>
import AppKit
let size: CGFloat = 1024
let img = NSImage(size: NSSize(width: size, height: size))
img.lockFocus()
// background squircle
let bg = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
NSGradient(starting: NSColor(calibratedRed: 0.16, green: 0.46, blue: 0.90, alpha: 1),
           ending: NSColor(calibratedRed: 0.06, green: 0.23, blue: 0.55, alpha: 1))!.draw(in: bg, angle: -90)
// phone outline
let phone = NSBezierPath(roundedRect: NSRect(x: 300, y: 225, width: 330, height: 580), xRadius: 62, yRadius: 62)
phone.lineWidth = 34
NSColor.white.setStroke(); phone.stroke()
// dynamic island
NSColor.white.setFill()
NSBezierPath(roundedRect: NSRect(x: 415, y: 735, width: 100, height: 28), xRadius: 14, yRadius: 14).fill()
// green check badge
let c = NSRect(x: 520, y: 185, width: 300, height: 300)
NSColor.white.setFill(); NSBezierPath(ovalIn: c.insetBy(dx: -18, dy: -18)).fill()
NSColor(calibratedRed: 0.20, green: 0.76, blue: 0.38, alpha: 1).setFill(); NSBezierPath(ovalIn: c).fill()
let check = NSBezierPath()
check.move(to: NSPoint(x: 595, y: 340)); check.line(to: NSPoint(x: 650, y: 282)); check.line(to: NSPoint(x: 748, y: 395))
check.lineWidth = 40; check.lineCapStyle = .round; check.lineJoinStyle = .round
NSColor.white.setStroke(); check.stroke()
img.unlockFocus()
let rep = NSBitmapImageRep(data: img.tiffRepresentation!)!
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
