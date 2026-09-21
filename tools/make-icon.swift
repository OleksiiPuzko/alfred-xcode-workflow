// tools/make-icon.swift
//
// Renders the workflow icon: a broom on an Xcode-blue squircle.
//
// Build-time only. The shipped workflow carries no Swift dependency, and
// icon.png is committed, so nobody installing this ever runs it.
//
// Deterministic by construction: every mark is vector geometry drawn into a
// fixed-size bitmap context, so the output does not depend on the machine's
// Retina backing scale or on the version of the system emoji font. Re-running
// it on another Mac produces the same image.
//
// Run: swift tools/make-icon.swift icon.png

import AppKit

let outputPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon.png"
let side = 1024
let s = CGFloat(side)

guard
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: side,
        pixelsHigh: side,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ),
    let ctx = NSGraphicsContext(bitmapImageRep: rep)
else {
    FileHandle.standardError.write("failed to create bitmap context\n".data(using: .utf8)!)
    exit(1)
}

NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = ctx
ctx.imageInterpolation = .high
let cg = ctx.cgContext

func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: a)
}

func gradient(_ colors: [NSColor]) -> NSGradient {
    // The colour lists below are all non-empty literals, so this cannot fail.
    guard let g = NSGradient(colors: colors) else {
        FileHandle.standardError.write("failed to build gradient\n".data(using: .utf8)!)
        exit(1)
    }
    return g
}

// MARK: - Plate

// Radius as a fraction of the side, matching the macOS app-icon proportion.
let plate = NSBezierPath(
    roundedRect: NSRect(x: 0, y: 0, width: s, height: s),
    xRadius: s * 0.2237,
    yRadius: s * 0.2237
)

cg.saveGState()
plate.addClip()

// Field colours sampled from Xcode's own plate: cyan-azure at the top,
// easing to royal blue at the bottom.
gradient([rgb(0, 185, 255), rgb(0, 165, 255), rgb(42, 140, 255)])
    .draw(in: plate.bounds, angle: -90)

// Blueprint grid, ruled in quarters like Xcode's.
NSColor(white: 1, alpha: 0.11).setStroke()
let grid = NSBezierPath()
grid.lineWidth = s * 0.0075
for f in [CGFloat(0.25), 0.50, 0.75] {
    grid.move(to: CGPoint(x: s * f, y: 0))
    grid.line(to: CGPoint(x: s * f, y: s))
    grid.move(to: CGPoint(x: 0, y: s * f))
    grid.line(to: CGPoint(x: s, y: s * f))
}
grid.stroke()

// Rim light along the top edge.
gradient([NSColor(white: 1, alpha: 0.40), NSColor(white: 1, alpha: 0)])
    .draw(in: NSRect(x: 0, y: s * 0.90, width: s, height: s * 0.10), angle: -90)

cg.restoreGState()

// MARK: - Broom

cg.saveGState()
cg.translateBy(x: s * 0.50, y: s * 0.52)
cg.rotate(by: -.pi / 4.6)

// One shadow for the whole tool, not one per shape.
cg.setShadow(
    offset: CGSize(width: 0, height: -s * 0.014),
    blur: s * 0.040,
    color: NSColor(white: 0, alpha: 0.32).cgColor
)
cg.beginTransparencyLayer(auxiliaryInfo: nil)

// Handle ---------------------------------------------------------------

let handleW = s * 0.043
let handleTop = s * 0.360
let handleBot = s * 0.012

let handle = NSBezierPath(
    roundedRect: NSRect(
        x: -handleW / 2,
        y: handleBot,
        width: handleW,
        height: handleTop - handleBot
    ),
    xRadius: handleW / 2,
    yRadius: handleW / 2
)

cg.saveGState()
handle.addClip()
// Cross-axis shading reads as a cylinder.
gradient([rgb(247, 250, 254), rgb(196, 208, 224), rgb(150, 164, 184)])
    .draw(in: handle.bounds, angle: 0)
cg.restoreGState()

// Bristles -------------------------------------------------------------

let topY = s * 0.042
let botY = -s * 0.268
let topHalf = s * 0.060
let botHalf = s * 0.152

let bristles = NSBezierPath()
bristles.move(to: CGPoint(x: -topHalf, y: topY))
bristles.line(to: CGPoint(x: topHalf, y: topY))
bristles.curve(
    to: CGPoint(x: botHalf, y: botY),
    controlPoint1: CGPoint(x: topHalf * 1.20, y: topY - s * 0.13),
    controlPoint2: CGPoint(x: botHalf * 0.93, y: botY + s * 0.11)
)
bristles.curve(
    to: CGPoint(x: -botHalf, y: botY),
    controlPoint1: CGPoint(x: botHalf * 0.46, y: botY - s * 0.050),
    controlPoint2: CGPoint(x: -botHalf * 0.46, y: botY - s * 0.050)
)
bristles.curve(
    to: CGPoint(x: -topHalf, y: topY),
    controlPoint1: CGPoint(x: -botHalf * 0.93, y: botY + s * 0.11),
    controlPoint2: CGPoint(x: -topHalf * 1.20, y: topY - s * 0.13)
)
bristles.close()

cg.saveGState()
bristles.addClip()

gradient([rgb(253, 246, 224), rgb(240, 223, 172), rgb(206, 180, 122)])
    .draw(in: bristles.bounds, angle: -90)

// Straw texture, fanning out with the silhouette.
let strands = 15
rgb(120, 92, 46, 0.26).setStroke()
for i in 0...strands {
    let t = CGFloat(i) / CGFloat(strands) * 2 - 1
    let strand = NSBezierPath()
    strand.move(to: CGPoint(x: t * topHalf * 0.78, y: topY))
    strand.curve(
        to: CGPoint(x: t * botHalf, y: botY - s * 0.022),
        controlPoint1: CGPoint(x: t * topHalf * 1.05, y: topY - s * 0.14),
        controlPoint2: CGPoint(x: t * botHalf * 0.97, y: botY + s * 0.09)
    )
    strand.lineWidth = s * 0.0055
    strand.lineCapStyle = .round
    strand.stroke()
}

// Binding threads. Kept far enough apart to read as two at icon sizes.
rgb(183, 106, 62).setFill()
NSBezierPath(rect: NSRect(x: -s * 0.22, y: -s * 0.022, width: s * 0.44, height: s * 0.011)).fill()
NSBezierPath(rect: NSRect(x: -s * 0.22, y: -s * 0.088, width: s * 0.44, height: s * 0.011)).fill()

// Shade the bristles away from the light.
gradient([rgb(0, 0, 0, 0.18), rgb(0, 0, 0, 0)])
    .draw(in: bristles.bounds, angle: 0)

cg.restoreGState()

// Collar ---------------------------------------------------------------

let collarW = s * 0.098
let collar = NSBezierPath(
    roundedRect: NSRect(x: -collarW / 2, y: s * 0.004, width: collarW, height: s * 0.074),
    xRadius: s * 0.020,
    yRadius: s * 0.020
)

cg.saveGState()
collar.addClip()
gradient([rgb(238, 243, 250), rgb(178, 190, 208), rgb(128, 142, 162)])
    .draw(in: collar.bounds, angle: 0)
cg.restoreGState()

cg.endTransparencyLayer()
cg.restoreGState()

// MARK: - Write

NSGraphicsContext.restoreGraphicsState()

guard let png = rep.representation(using: .png, properties: [:]) else {
    FileHandle.standardError.write("failed to encode PNG\n".data(using: .utf8)!)
    exit(1)
}

do {
    try png.write(to: URL(fileURLWithPath: outputPath))
} catch {
    FileHandle.standardError.write("failed to write \(outputPath): \(error)\n".data(using: .utf8)!)
    exit(1)
}
