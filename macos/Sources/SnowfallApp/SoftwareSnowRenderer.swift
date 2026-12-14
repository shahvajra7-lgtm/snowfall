import AppKit
import SnowfallCore

@MainActor
public final class SoftwareSnowView: NSView {
    public var frameProvider: ((_ dt: Float) -> RenderFrameData)?
    private var timer: Timer?
    private var lastFrameTime: CFTimeInterval = CACurrentMediaTime()
    private var currentFrame: RenderFrameData = .empty

    public override var isFlipped: Bool { true }

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.isOpaque = false
        layer?.backgroundColor = NSColor.clear.cgColor
        startLoop()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func setTargetFPS(_ fps: Int) {
        timer?.invalidate()
        let interval = 1.0 / Double(max(10, fps))
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.tick()
            }
        }
    }

    private func startLoop() {
        setTargetFPS(60)
    }

    public func stopLoop() {
        timer?.invalidate()
        timer = nil
    }

    private func tick() {
        let now = CACurrentMediaTime()
        let dt = Float(max(0.001, min(0.05, now - lastFrameTime)))
        lastFrameTime = now
        currentFrame = frameProvider?(dt) ?? .empty
        needsDisplay = true
    }

    public override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.clear(bounds)

        // 1. Snow drifts
        if !currentFrame.driftVertices.isEmpty {
            let verts = currentFrame.driftVertices
            ctx.saveGState()
            var i = 0
            while i + 2 < verts.count {
                let v0 = verts[i]
                let v1 = verts[i + 1]
                let v2 = verts[i + 2]
                let avgH = (v0.heightNorm + v1.heightNorm + v2.heightNorm) / 3.0
                let avgA = CGFloat((v0.alpha + v1.alpha + v2.alpha) / 3.0)
                let shade = CGFloat(0.84 + 0.16 * avgH)
                ctx.setFillColor(red: shade * 0.96, green: shade * 0.98, blue: 1.0, alpha: avgA)
                ctx.beginPath()
                ctx.move(to: CGPoint(x: CGFloat(v0.position.x), y: CGFloat(v0.position.y)))
                ctx.addLine(to: CGPoint(x: CGFloat(v1.position.x), y: CGFloat(v1.position.y)))
                ctx.addLine(to: CGPoint(x: CGFloat(v2.position.x), y: CGFloat(v2.position.y)))
                ctx.closePath()
                ctx.fillPath()
                i += 3
            }
            ctx.restoreGState()
        }

        // 2. Icicles
        if !currentFrame.icicleVertices.isEmpty {
            let verts = currentFrame.icicleVertices
            ctx.saveGState()
            var i = 0
            while i + 2 < verts.count {
                let v0 = verts[i]
                let v1 = verts[i + 1]
                let v2 = verts[i + 2]
                let a = CGFloat((v0.alpha + v1.alpha + v2.alpha) / 3.0) * 0.78
                ctx.setFillColor(red: 0.82, green: 0.94, blue: 1.0, alpha: a)
                ctx.beginPath()
                ctx.move(to: CGPoint(x: CGFloat(v0.position.x), y: CGFloat(v0.position.y)))
                ctx.addLine(to: CGPoint(x: CGFloat(v1.position.x), y: CGFloat(v1.position.y)))
                ctx.addLine(to: CGPoint(x: CGFloat(v2.position.x), y: CGFloat(v2.position.y)))
                ctx.closePath()
                ctx.fillPath()
                i += 3
            }
            ctx.restoreGState()
        }

        // 3. Snowmen & snowballs
        for s in currentFrame.shapeInstances {
            ctx.saveGState()
            ctx.translateBy(x: CGFloat(s.center.x), y: CGFloat(s.center.y))
            ctx.rotate(by: CGFloat(s.rotation))
            let a = CGFloat(s.extra.y)
            ctx.setFillColor(red: CGFloat(s.color.x), green: CGFloat(s.color.y), blue: CGFloat(s.color.z), alpha: a)
            let rect = CGRect(
                x: CGFloat(-s.halfSize.x),
                y: CGFloat(-s.halfSize.y),
                width: CGFloat(s.halfSize.x * 2),
                height: CGFloat(s.halfSize.y * 2)
            )
            if s.shapeType < 0.5 || (s.shapeType >= 1.5 && s.shapeType < 2.5) {
                ctx.fillEllipse(in: rect)
            } else if s.shapeType < 1.5 {
                ctx.beginPath()
                ctx.move(to: CGPoint(x: rect.minX, y: rect.minY))
                ctx.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
                ctx.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
                ctx.closePath()
                ctx.fillPath()
            } else if s.shapeType < 4.5 {
                let path = CGPath(roundedRect: rect, cornerWidth: min(rect.width, rect.height) * 0.45, cornerHeight: min(rect.width, rect.height) * 0.45, transform: nil)
                ctx.addPath(path)
                ctx.fillPath()
            } else if s.shapeType < 5.5 {
                let corner = min(min(rect.width, rect.height) * 0.25, 3.2)
                let path = CGPath(roundedRect: rect, cornerWidth: corner, cornerHeight: corner, transform: nil)
                ctx.addPath(path)
                ctx.fillPath()
            } else {
                // Curved snowplow blade fallback
                let dir: CGFloat = s.extra.x >= 0 ? 1 : -1
                let hw = CGFloat(s.halfSize.x)
                let hh = CGFloat(s.halfSize.y)
                ctx.beginPath()
                ctx.move(to: CGPoint(x: dir * 0.74 * hw, y: -0.96 * hh))
                ctx.addQuadCurve(
                    to: CGPoint(x: dir * 0.98 * hw, y: 0.96 * hh),
                    control: CGPoint(x: dir * 0.08 * hw, y: 0)
                )
                ctx.addLine(to: CGPoint(x: dir * 0.46 * hw, y: 0.96 * hh))
                ctx.addQuadCurve(
                    to: CGPoint(x: dir * 0.22 * hw, y: -0.96 * hh),
                    control: CGPoint(x: -dir * 0.42 * hw, y: 0)
                )
                ctx.closePath()
                ctx.fillPath()
            }
            ctx.restoreGState()
        }

        // 4. Falling flakes
        for f in currentFrame.flakeInstances {
            let r = CGFloat(f.size)
            let rect = CGRect(x: CGFloat(f.position.x) - r, y: CGFloat(f.position.y) - r, width: r * 2, height: r * 2)
            ctx.setFillColor(red: 0.96, green: 0.985, blue: 1.0, alpha: CGFloat(f.alpha))
            ctx.fillEllipse(in: rect)
        }
    }
}
