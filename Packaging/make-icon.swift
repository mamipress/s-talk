// Draws the s-talk icons with CoreGraphics and writes an .iconset directory (PNG files at all required sizes).
//   make-icon <ide|app> <out.iconset>
// ide: the IDE icon (speech balloon with "s›"). app: the default icon of applications made with s-talk
// (speech balloon with a small window). Run through Packaging/make-icon.sh, which also calls iconutil.
import AppKit
import CoreText

let args = CommandLine.arguments
guard args.count == 3, ["ide", "app"].contains(args[1]) else {
    FileHandle.standardError.write("usage: make-icon <ide|app> <out.iconset>\n".data(using: .utf8)!)
    exit(2)
}
let variant = args[1]
let outDir = URL(fileURLWithPath: args[2])

func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255, blue: CGFloat(hex & 0xff) / 255, alpha: alpha)
}

/// Draws the icon in a 1024-unit square (origin bottom-left), scaled to `pixels`.
func draw(_ ctx: CGContext, pixels: Int) {
    let s = CGFloat(pixels) / 1024
    ctx.scaleBy(x: s, y: s)
    let space = CGColorSpace(name: CGColorSpace.sRGB)!

    // Rounded square on the macOS icon grid (824 pt body, 100 pt margin), with a soft drop shadow.
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let shape = CGPath(roundedRect: body, cornerWidth: 186, cornerHeight: 186, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10 * s), blur: 24 * s, color: rgb(0x000000, 0.30))
    ctx.addPath(shape)
    ctx.setFillColor(rgb(0x1b6b72))
    ctx.fillPath()
    ctx.restoreGState()

    let colors: [CGColor] = variant == "ide" ? [rgb(0x2bb3a3), rgb(0x1f5fa8)] : [rgb(0x8fa3b8), rgb(0x4a5d75)]
    ctx.saveGState()
    ctx.addPath(shape)
    ctx.clip()
    let gradient = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: 924), end: CGPoint(x: 0, y: 100), options: [])
    // A faint highlight along the top edge.
    let shine = CGGradient(colorsSpace: space, colors: [rgb(0xffffff, 0.22), rgb(0xffffff, 0)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(shine, start: CGPoint(x: 0, y: 924), end: CGPoint(x: 0, y: 620), options: [])
    ctx.restoreGState()

    // Speech balloon: a rounded rectangle with a tail at the lower left.
    let balloon = CGMutablePath()
    balloon.addRoundedRect(in: CGRect(x: 232, y: 372, width: 560, height: 380), cornerWidth: 96, cornerHeight: 96)
    balloon.move(to: CGPoint(x: 318, y: 392))
    balloon.addLine(to: CGPoint(x: 286, y: 252))
    balloon.addLine(to: CGPoint(x: 452, y: 392))
    balloon.closeSubpath()
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -8 * s), blur: 18 * s, color: rgb(0x000000, 0.22))
    ctx.addPath(balloon)
    ctx.setFillColor(rgb(0xffffff))
    ctx.fillPath()
    ctx.restoreGState()

    if variant == "ide" {
        // "s›": the language's initial and a prompt mark.
        var font = NSFont.systemFont(ofSize: 300, weight: .heavy)
        if let d = font.fontDescriptor.withDesign(.rounded), let f = NSFont(descriptor: d, size: 300) { font = f }
        let text = NSAttributedString(string: "s›", attributes: [.font: font, .foregroundColor: NSColor(cgColor: rgb(0x1f6f9a))!, .kern: 6])
        let line = CTLineCreateWithAttributedString(text)
        let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        ctx.textPosition = CGPoint(x: 512 - bounds.midX, y: 562 - bounds.midY)
        CTLineDraw(line, ctx)
    } else {
        // A small window: frame, title bar, three lines of content.
        let ink = rgb(0x4a5d75)
        let win = CGRect(x: 352, y: 452, width: 320, height: 220)
        ctx.addPath(CGPath(roundedRect: win, cornerWidth: 28, cornerHeight: 28, transform: nil))
        ctx.setStrokeColor(ink)
        ctx.setLineWidth(26)
        ctx.strokePath()
        ctx.setFillColor(ink)
        ctx.fill(CGRect(x: 352, y: 606, width: 320, height: 26))
        for (i, w) in [200.0, 150.0].enumerated() {
            ctx.addPath(CGPath(roundedRect: CGRect(x: 396, y: 546 - CGFloat(i) * 50, width: w, height: 24), cornerWidth: 12, cornerHeight: 12, transform: nil))
            ctx.fillPath()
        }
    }
}

func png(pixels: Int) -> Data {
    let ctx = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.interpolationQuality = .high
    draw(ctx, pixels: pixels)
    let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    return rep.representation(using: .png, properties: [:])!
}

try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
for (points, scale) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
    let name = "icon_\(points)x\(points)" + (scale == 2 ? "@2x" : "") + ".png"
    try png(pixels: points * scale).write(to: outDir.appendingPathComponent(name))
}
