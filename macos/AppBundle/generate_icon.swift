import AppKit
import CoreGraphics
import ImageIO

let args = CommandLine.arguments
let outIcnsPath = args.count > 1 ? args[1] : "AppIcon.icns"

func renderCGImage(pixelSize: Int) -> CGImage? {
    let s = CGFloat(pixelSize)
    guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
          let ctx = CGContext(
              data: nil,
              width: pixelSize,
              height: pixelSize,
              bitsPerComponent: 8,
              bytesPerRow: 0,
              space: cs,
              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
          ) else {
        return nil
    }

    ctx.clear(CGRect(x: 0, y: 0, width: s, height: s))

    let pad = s * 0.08
    let box = CGRect(x: pad, y: pad, width: s - pad * 2, height: s - pad * 2)
    let corner = box.width * 0.225
    let path = CGPath(roundedRect: box, cornerWidth: corner, cornerHeight: corner, transform: nil)

    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip()

    let colors = [
        CGColor(colorSpace: cs, components: [0.07, 0.16, 0.34, 1.0])!,
        CGColor(colorSpace: cs, components: [0.13, 0.34, 0.62, 1.0])!,
        CGColor(colorSpace: cs, components: [0.26, 0.56, 0.84, 1.0])!
    ] as CFArray
    if let grad = CGGradient(colorsSpace: cs, colors: colors, locations: [0.0, 0.58, 1.0]) {
        ctx.drawLinearGradient(
            grad,
            start: CGPoint(x: box.minX, y: box.minY),
            end: CGPoint(x: box.maxX, y: box.maxY),
            options: []
        )
    }

    let bokeh: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [
        (0.22, 0.78, 0.032, 0.35), (0.76, 0.82, 0.025, 0.30),
        (0.82, 0.28, 0.035, 0.32), (0.20, 0.26, 0.028, 0.28),
        (0.54, 0.86, 0.018, 0.45), (0.34, 0.18, 0.022, 0.38)
    ]
    for (bx, by, br, ba) in bokeh {
        let r = box.width * br
        let cx = box.minX + box.width * bx
        let cy = box.minY + box.height * by
        ctx.setFillColor(red: 0.94, green: 0.98, blue: 1.0, alpha: ba)
        ctx.fillEllipse(in: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2))
    }

    let cx = box.midX
    let cy = box.midY
    let armLen = box.width * 0.31
    ctx.setStrokeColor(red: 0.97, green: 0.99, blue: 1.0, alpha: 0.96)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.setLineWidth(max(1.5, s * 0.042))

    for k in 0..<6 {
        let angle = CGFloat(k) * (.pi / 3.0) + (.pi / 6.0)
        let dx = cos(angle)
        let dy = sin(angle)
        let px = -dy
        let py = dx

        ctx.move(to: CGPoint(x: cx, y: cy))
        ctx.addLine(to: CGPoint(x: cx + dx * armLen, y: cy + dy * armLen))

        for frac in [0.48 as CGFloat, 0.74 as CGFloat] {
            let bLen = armLen * (frac < 0.6 ? 0.26 : 0.18)
            let ox = cx + dx * armLen * frac
            let oy = cy + dy * armLen * frac
            ctx.move(to: CGPoint(x: ox, y: oy))
            ctx.addLine(to: CGPoint(x: ox + (dx * 0.65 + px * 0.76) * bLen, y: oy + (dy * 0.65 + py * 0.76) * bLen))
            ctx.move(to: CGPoint(x: ox, y: oy))
            ctx.addLine(to: CGPoint(x: ox + (dx * 0.65 - px * 0.76) * bLen, y: oy + (dy * 0.65 - py * 0.76) * bLen))
        }
    }
    ctx.strokePath()
    ctx.restoreGState()

    ctx.addPath(path)
    ctx.setStrokeColor(red: 1, green: 1, blue: 1, alpha: 0.22)
    ctx.setLineWidth(max(1.0, s * 0.014))
    ctx.strokePath()

    return ctx.makeImage()
}

let sizes = [16, 32, 64, 128, 256, 512, 1024]
let outURL = URL(fileURLWithPath: outIcnsPath)
guard let dest = CGImageDestinationCreateWithURL(outURL as CFURL, "com.apple.icns" as CFString, sizes.count, nil) else {
    fputs("Failed to create ICNS destination\n", stderr)
    exit(1)
}

for px in sizes {
    if let img = renderCGImage(pixelSize: px) {
        CGImageDestinationAddImage(dest, img, nil)
    }
}

guard CGImageDestinationFinalize(dest) else {
    fputs("Failed to finalize ICNS\n", stderr)
    exit(1)
}
