import AppKit
import Foundation
let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
for size in [16, 32, 64, 128, 256, 512, 1024] {
    let image = NSImage(size: NSSize(width: size, height: size))
    image.lockFocus()
    let transform = NSAffineTransform(); transform.scale(by: CGFloat(size) / 1024); transform.concat()
    NSColor(calibratedWhite: 0.92, alpha: 1).setFill()
    NSBezierPath(roundedRect: NSRect(x: 76, y: 66, width: 872, height: 872), xRadius: 194, yRadius: 194).fill()
    NSColor.white.setFill()
    NSBezierPath(roundedRect: NSRect(x: 80, y: 86, width: 864, height: 864), xRadius: 186, yRadius: 186).fill()
    NSGraphicsContext.saveGraphicsState()
    NSBezierPath(roundedRect: NSRect(x: 80, y: 86, width: 864, height: 864), xRadius: 186, yRadius: 186).addClip()
    NSColor(calibratedRed: 0.91, green: 0.29, blue: 0.27, alpha: 1).setFill()
    NSBezierPath(rect: NSRect(x: 80, y: 724, width: 864, height: 226)).fill()
    NSGraphicsContext.restoreGraphicsState()
    NSColor.white.withAlphaComponent(0.88).setFill()
    for x in [265, 490, 715] { NSBezierPath(roundedRect: NSRect(x: x, y: 808, width: 46, height: 16), xRadius: 8, yRadius: 8).fill() }
    NSColor(calibratedWhite: 0.91, alpha: 1).setStroke()
    let grid = NSBezierPath(); grid.lineWidth = 5
    for y in [280, 440, 600] { grid.move(to: NSPoint(x: 185, y: y)); grid.line(to: NSPoint(x: 839, y: y)) }
    for x in [397, 621] { grid.move(to: NSPoint(x: x, y: 185)); grid.line(to: NSPoint(x: x, y: 660)) }
    grid.stroke()
    for (rect, color) in [(NSRect(x: 191, y: 452, width: 188, height: 202), NSColor(calibratedRed: 0.71, green: 0.82, blue: 0.93, alpha: 1)), (NSRect(x: 412, y: 295, width: 193, height: 187), NSColor(calibratedRed: 0.83, green: 0.77, blue: 0.93, alpha: 1)), (NSRect(x: 638, y: 190, width: 191, height: 230), NSColor(calibratedRed: 0.79, green: 0.86, blue: 0.73, alpha: 1))] {
        color.setFill(); NSBezierPath(roundedRect: rect, xRadius: 15, yRadius: 15).fill()
    }
    image.unlockFocus()
    let representation = NSBitmapImageRep(data: image.tiffRepresentation!)!
    let data = representation.representation(using: .png, properties: [:])!
    if [16, 32, 128, 256, 512].contains(size) { try data.write(to: folder.appendingPathComponent("icon_\(size)x\(size).png")) }
    if [32, 64, 256, 512, 1024].contains(size) { try data.write(to: folder.appendingPathComponent("icon_\(size/2)x\(size/2)@2x.png")) }
}
