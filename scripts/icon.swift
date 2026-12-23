// Draws the app icon: a blood drop with a download arrow, on a dark wine tile.
//
//   swift scripts/icon.swift OUT_DIR SIZE [SIZE ...]     writes OUT_DIR/icon_SIZE.png
//
// Everything is laid out on a 1024 grid with y up, then scaled to the size asked for.
import CoreGraphics
import Foundation
import ImageIO

let space = CGColorSpace(name: CGColorSpace.sRGB)!

func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(
        colorSpace: space,
        components: [
            CGFloat((hex >> 16) & 0xFF) / 255, CGFloat((hex >> 8) & 0xFF) / 255, CGFloat(hex & 0xFF) / 255, alpha,
        ])!
}

func gradient(_ stops: [(CGFloat, CGColor)]) -> CGGradient {
    CGGradient(colorsSpace: space, colors: stops.map { $0.1 } as CFArray, locations: stops.map { $0.0 })!
}

/// The rounded square of a Mac icon, with corners that ease in instead of starting abruptly.
func tile(_ rect: CGRect, _ r: CGFloat) -> CGPath {
    let path = CGMutablePath()
    // One corner, described from the top right; the other three are the same corner mirrored.
    func corner(_ sx: CGFloat, _ sy: CGFloat, _ swap: Bool, _ first: Bool) {
        let ox = sx > 0 ? rect.maxX : rect.minX
        let oy = sy > 0 ? rect.maxY : rect.minY
        func p(_ a: CGFloat, _ b: CGFloat) -> CGPoint {
            let (u, v) = swap ? (b, a) : (a, b)
            return CGPoint(x: ox - sx * u * r, y: oy - sy * v * r)
        }
        let start = p(1.52866471, 0)
        if first { path.move(to: start) } else { path.addLine(to: start) }
        path.addCurve(to: p(0.66993427, 0.06549600), control1: p(1.08849323, 0), control2: p(0.86840689, 0))
        path.addLine(to: p(0.63149399, 0.07491100))
        path.addCurve(to: p(0.07491176, 0.63149399), control1: p(0.37282392, 0.16905899), control2: p(0.16906013, 0.37282401))
        path.addCurve(to: p(0, 1.52866483), control1: p(0, 0.86840701), control2: p(0, 1.08849299))
    }
    corner(1, 1, false, true)  // top right, heading down
    corner(1, -1, true, false)  // bottom right, heading left
    corner(-1, -1, false, false)  // bottom left, heading up
    corner(-1, 1, true, false)  // top left, heading right
    path.closeSubpath()
    return path
}

// The drop: a round belly with a tip above it.
let cx: CGFloat = 512
let belly = CGPoint(x: cx, y: 432)
let bellyR: CGFloat = 196
let tipY: CGFloat = 822

func drop(grow: CGFloat = 0) -> CGPath {
    let r = bellyR + grow
    let lean: CGFloat = 0.50  // where the shoulders leave the circle, in radians above level
    let right = CGPoint(x: belly.x + r * cos(lean), y: belly.y + r * sin(lean))
    let left = CGPoint(x: 2 * belly.x - right.x, y: right.y)
    let pull = r * 0.62
    let tip = CGPoint(x: cx, y: tipY + grow)
    let path = CGMutablePath()
    path.move(to: tip)
    path.addCurve(
        to: right,
        control1: CGPoint(x: cx + 26, y: tip.y - 96),
        control2: CGPoint(x: right.x - pull * sin(lean), y: right.y + pull * cos(lean)))
    path.addArc(center: belly, radius: r, startAngle: lean, endAngle: .pi - lean, clockwise: true)
    path.addCurve(
        to: tip,
        control1: CGPoint(x: left.x + pull * sin(lean), y: left.y + pull * cos(lean)),
        control2: CGPoint(x: cx - 26, y: tip.y - 96))
    path.closeSubpath()
    return path
}

/// The arrow, as a line to be stroked. Small icons get a heavier one.
func arrow(_ size: Int) -> (CGPath, CGFloat) {
    let small = size <= 64
    let width: CGFloat = small ? 58 : 46
    let half: CGFloat = small ? 98 : 92  // half the height of the arrow
    let wing: CGFloat = small ? 84 : 80
    let mid = CGPoint(x: cx, y: belly.y - 6)
    let path = CGMutablePath()
    path.move(to: CGPoint(x: mid.x, y: mid.y + half))
    path.addLine(to: CGPoint(x: mid.x, y: mid.y - half))
    path.move(to: CGPoint(x: mid.x - wing, y: mid.y - half + wing))
    path.addLine(to: CGPoint(x: mid.x, y: mid.y - half))
    path.addLine(to: CGPoint(x: mid.x + wing, y: mid.y - half + wing))
    return (path, width)
}

func draw(_ size: Int) -> CGImage {
    let ctx = CGContext(
        data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: space,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let k = CGFloat(size) / 1024  // shadows ignore the scale below, so their sizes are multiplied by hand
    ctx.scaleBy(x: k, y: k)
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high

    let square = CGRect(x: 100, y: 100, width: 824, height: 824)
    let plate = tile(square, 185.4)

    // The tile and the shadow under it.
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -12 * k), blur: 24 * k, color: rgb(0x000000, 0.42))
    ctx.addPath(plate)
    ctx.setFillColor(rgb(0x0E0608))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(plate)
    ctx.clip()
    ctx.drawLinearGradient(
        gradient([(0, rgb(0x1A090C)), (1, rgb(0x0E0608))]),
        start: CGPoint(x: 512, y: square.maxY), end: CGPoint(x: 512, y: square.minY), options: [])
    // Light from above, and a faint red glow behind the drop.
    ctx.drawRadialGradient(
        gradient([(0, rgb(0x5A1820, 0.22)), (1, rgb(0x5A1820, 0))]),
        startCenter: CGPoint(x: 512, y: 960), startRadius: 0, endCenter: CGPoint(x: 512, y: 960), endRadius: 620,
        options: [])
    ctx.drawRadialGradient(
        gradient([(0, rgb(0x8E0A12, 0.30)), (1, rgb(0x8E0A12, 0))]),
        startCenter: CGPoint(x: 512, y: 480), startRadius: 0, endCenter: CGPoint(x: 512, y: 480), endRadius: 400,
        options: [])
    // A hairline of light on the top edge, darkness on the bottom one.
    ctx.addPath(plate)
    ctx.replacePathWithStrokedPath()
    ctx.clip()
    ctx.drawLinearGradient(
        gradient([(0, rgb(0xFFE8E0, 0.20)), (0.22, rgb(0xFFE8E0, 0.03)), (0.8, rgb(0x000000, 0)), (1, rgb(0x000000, 0.45))]),
        start: CGPoint(x: 512, y: square.maxY), end: CGPoint(x: 512, y: square.minY), options: [])
    ctx.restoreGState()

    // The drop's own shadow on the tile.
    let shape = drop()
    ctx.saveGState()
    ctx.addPath(plate)
    ctx.clip()
    ctx.setShadow(offset: CGSize(width: 0, height: -16 * k), blur: 40 * k, color: rgb(0x000000, 0.55))
    ctx.addPath(shape)
    ctx.setFillColor(rgb(0x8E0A12))
    ctx.fillPath()
    ctx.restoreGState()

    // Its body: bright at the rim, the body colour inside, darker low on the left.
    ctx.saveGState()
    ctx.addPath(shape)
    ctx.clip()
    ctx.setFillColor(rgb(0xE0202B))
    ctx.fill(CGRect(x: 0, y: 0, width: 1024, height: 1024))

    // The body is the same drop, shrunk and pushed up and left, with a soft edge.
    ctx.saveGState()
    var inward = CGAffineTransform(translationX: -9, y: 12)
        .translatedBy(x: belly.x, y: belly.y).scaledBy(x: 0.945, y: 0.955).translatedBy(x: -belly.x, y: -belly.y)
    let inner = shape.copy(using: &inward)!
    ctx.setShadow(offset: .zero, blur: 34 * k, color: rgb(0x8E0A12))
    ctx.setFillColor(rgb(0x8E0A12))
    for _ in 0..<3 {
        ctx.addPath(inner)
        ctx.fillPath()
    }
    ctx.restoreGState()

    // Volume: lighter towards the upper left, deeper towards the lower left edge.
    ctx.drawRadialGradient(
        gradient([(0, rgb(0xC4141F, 0.55)), (1, rgb(0xC4141F, 0))]),
        startCenter: CGPoint(x: 452, y: 520), startRadius: 0, endCenter: CGPoint(x: 452, y: 520), endRadius: 260,
        options: [])
    ctx.drawRadialGradient(
        gradient([(0, rgb(0x3A0206, 0)), (0.62, rgb(0x3A0206, 0)), (1, rgb(0x3A0206, 0.62))]),
        startCenter: CGPoint(x: 590, y: 560), startRadius: 0, endCenter: CGPoint(x: 590, y: 560), endRadius: 400,
        options: [])
    ctx.restoreGState()

    // The arrow, pressed into the drop: a lit lower lip, then the hole.
    let (line, width) = arrow(size)
    ctx.saveGState()
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.setLineWidth(width)
    if size > 64 {
        ctx.translateBy(x: 0, y: -4)
        ctx.addPath(line)
        ctx.setStrokeColor(rgb(0xF0404A, 0.55))
        ctx.strokePath()
        ctx.translateBy(x: 0, y: 4)
    }
    ctx.addPath(line)
    ctx.replacePathWithStrokedPath()
    ctx.clip()
    ctx.drawLinearGradient(
        gradient([(0, rgb(0x0A0305)), (1, rgb(0x1E080C))]),
        start: CGPoint(x: 512, y: belly.y + 100), end: CGPoint(x: 512, y: belly.y - 110),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    ctx.restoreGState()

    // One soft highlight on the upper left of the belly, and a glint inside it.
    ctx.saveGState()
    ctx.addPath(shape)
    ctx.clip()
    ctx.translateBy(x: 408, y: 522)
    ctx.rotate(by: -0.32)
    ctx.scaleBy(x: 1, y: 2.1)
    ctx.drawRadialGradient(
        gradient([(0, rgb(0xFFD9D4, 0.78)), (0.45, rgb(0xFF9A98, 0.30)), (1, rgb(0xFF9A98, 0))]),
        startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: 30, options: [])
    ctx.restoreGState()

    return ctx.makeImage()!
}

let args = CommandLine.arguments
guard args.count >= 3 else {
    FileHandle.standardError.write("usage: swift scripts/icon.swift OUT_DIR SIZE [SIZE ...]\n".data(using: .utf8)!)
    exit(2)
}
for word in args[2...] {
    guard let size = Int(word), size > 0 else {
        FileHandle.standardError.write("not a size: \(word)\n".data(using: .utf8)!)
        exit(2)
    }
    let url = URL(fileURLWithPath: args[1]).appendingPathComponent("icon_\(size).png")
    guard let out = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else {
        FileHandle.standardError.write("cannot write \(url.path)\n".data(using: .utf8)!)
        exit(1)
    }
    CGImageDestinationAddImage(out, draw(size), nil)
    guard CGImageDestinationFinalize(out) else {
        FileHandle.standardError.write("cannot write \(url.path)\n".data(using: .utf8)!)
        exit(1)
    }
}
