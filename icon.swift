import Cocoa
let side = 1024
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
                           hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let s = CGFloat(side)
let body = NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: s, height: s).insetBy(dx: 52, dy: 52), xRadius: 208, yRadius: 208)
NSGradient(colors: [NSColor(calibratedRed: 0.20, green: 0.22, blue: 0.28, alpha: 1),
                    NSColor(calibratedRed: 0.07, green: 0.08, blue: 0.11, alpha: 1)])?.draw(in: body, angle: -90)
// облачко речи
let bubble = NSBezierPath(roundedRect: NSRect(x: 190, y: 330, width: 644, height: 430), xRadius: 110, yRadius: 110)
let tailP = NSBezierPath(); tailP.move(to: NSPoint(x: 300, y: 350)); tailP.line(to: NSPoint(x: 250, y: 220)); tailP.line(to: NSPoint(x: 420, y: 340)); tailP.close()
NSColor(calibratedRed: 0.97, green: 0.97, blue: 0.95, alpha: 1).setFill(); bubble.fill(); tailP.fill()
// строки субтитров: тусклая и яркая
NSColor(calibratedRed: 0.62, green: 0.64, blue: 0.70, alpha: 1).setFill()
NSBezierPath(roundedRect: NSRect(x: 290, y: 600, width: 444, height: 54), xRadius: 27, yRadius: 27).fill()
NSColor(calibratedRed: 0.35, green: 0.62, blue: 0.95, alpha: 1).setFill()
NSBezierPath(roundedRect: NSRect(x: 290, y: 470, width: 330, height: 54), xRadius: 27, yRadius: 27).fill()
NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
