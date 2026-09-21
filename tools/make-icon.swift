// Renders the workflow icon. Build-time only - the workflow itself has no
// Swift dependency. Run: swift tools/make-icon.swift icon.png
//
// `side` below is 512, but the PNG this actually writes comes out
// 1024x1024: NSImage/tiffRepresentation renders at the screen's Retina
// (@2x) backing scale on Apple Silicon, not at the logical point size
// requested. Alfred only requires a square icon, not an exact pixel size,
// so this is harmless - documented here so the size isn't mistaken for a
// bug next time someone reads this file.
import AppKit

let outputPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon.png"
let side = 512.0
let image = NSImage(size: NSSize(width: side, height: side))

image.lockFocus()
NSColor(calibratedRed: 0.13, green: 0.15, blue: 0.20, alpha: 1).setFill()
NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: side, height: side),
             xRadius: 112, yRadius: 112).fill()

let glyph = "🧹" as NSString
let attributes: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: 300)
]
let size = glyph.size(withAttributes: attributes)
glyph.draw(at: NSPoint(x: (side - size.width) / 2, y: (side - size.height) / 2),
           withAttributes: attributes)
image.unlockFocus()

guard let tiff = image.tiffRepresentation,
      let rep = NSBitmapImageRep(data: tiff),
      let png = rep.representation(using: .png, properties: [:]) else {
    FileHandle.standardError.write("failed to render icon\n".data(using: .utf8)!)
    exit(1)
}
try png.write(to: URL(fileURLWithPath: outputPath))
