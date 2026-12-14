import AppKit
import Metal
import MetalKit
import SnowfallCore

public struct FrameUniforms {
    public var screenSize: SIMD2<Float>
    public var time: Float
    public var pad: Float = 0
}

/// Reusable GPU buffer wrapper using unified `.storageModeShared` memory on Apple Silicon.
private final class DynamicMetalBuffer {
    private(set) var buffer: MTLBuffer?
    private(set) var capacityBytes: Int = 0

    func update<T>(device: MTLDevice, array: [T]) -> MTLBuffer? {
        let byteCount = array.count * MemoryLayout<T>.stride
        guard byteCount > 0 else { return nil }

        if buffer == nil || capacityBytes < byteCount {
            let newCap = max(byteCount, max(4096, capacityBytes * 2))
            buffer = device.makeBuffer(length: newCap, options: .storageModeShared)
            capacityBytes = newCap
        }

        guard let buf = buffer else { return nil }
        array.withUnsafeBytes { raw in
            if let src = raw.baseAddress {
                memcpy(buf.contents(), src, byteCount)
            }
        }
        return buf
    }
}

@MainActor
public final class MetalSnowView: MTKView, MTKViewDelegate {
    private let commandQueue: MTLCommandQueue
    private let driftPipeline: MTLRenderPipelineState
    private let iciclePipeline: MTLRenderPipelineState
    private let flakePipeline: MTLRenderPipelineState
    private let shapePipeline: MTLRenderPipelineState

    private let driftBuffer = DynamicMetalBuffer()
    private let icicleBuffer = DynamicMetalBuffer()
    private let flakeBuffer = DynamicMetalBuffer()
    private let shapeBuffer = DynamicMetalBuffer()

    public var frameProvider: ((_ dt: Float) -> RenderFrameData)?
    private var lastFrameTime: CFTimeInterval = CACurrentMediaTime()
    private var simTime: Float = 0

    public init?(frame: NSRect, device: MTLDevice) {
        guard let queue = device.makeCommandQueue() else {
            return nil
        }
        guard let shaderSource = Self.loadShaderSource() else {
            return nil
        }

        let library: MTLLibrary
        do {
            library = try device.makeLibrary(source: shaderSource, options: nil)
        } catch {
            NSLog("Snowfall Metal shader compilation failed: %@", error.localizedDescription)
            return nil
        }

        do {
            self.driftPipeline = try Self.makePipeline(device: device, library: library, vertex: "drift_vertex", fragment: "drift_fragment")
            self.iciclePipeline = try Self.makePipeline(device: device, library: library, vertex: "icicle_vertex", fragment: "icicle_fragment")
            self.flakePipeline = try Self.makePipeline(device: device, library: library, vertex: "flake_vertex", fragment: "flake_fragment")
            self.shapePipeline = try Self.makePipeline(device: device, library: library, vertex: "shape_vertex", fragment: "shape_fragment")
        } catch {
            NSLog("Snowfall Metal pipeline creation failed: %@", error.localizedDescription)
            return nil
        }

        self.commandQueue = queue
        super.init(frame: frame, device: device)

        self.delegate = self
        self.colorPixelFormat = .bgra8Unorm
        self.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        self.framebufferOnly = true
        self.preferredFramesPerSecond = 60
        self.isPaused = false
        self.enableSetNeedsDisplay = false
        self.wantsLayer = true
        self.layer?.isOpaque = false
        self.layer?.backgroundColor = NSColor.clear.cgColor
    }

    @available(*, unavailable)
    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private static func loadShaderSource() -> String? {
        if let url = Bundle.main.url(forResource: "Shaders", withExtension: "metal"),
           let text = try? String(contentsOf: url, encoding: .utf8) {
            return text
        }
        if let url = Bundle.module.url(forResource: "Shaders", withExtension: "metal"),
           let text = try? String(contentsOf: url, encoding: .utf8) {
            return text
        }
        return nil
    }

    private static func makePipeline(
        device: MTLDevice,
        library: MTLLibrary,
        vertex: String,
        fragment: String
    ) throws -> MTLRenderPipelineState {
        guard let vFunc = library.makeFunction(name: vertex),
              let fFunc = library.makeFunction(name: fragment) else {
            throw NSError(domain: "SnowfallMetal", code: 1, userInfo: [NSLocalizedDescriptionKey: "Missing shader function \(vertex)/\(fragment)"])
        }

        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = vFunc
        desc.fragmentFunction = fFunc
        let attachment = desc.colorAttachments[0]!
        attachment.pixelFormat = .bgra8Unorm
        attachment.isBlendingEnabled = true
        attachment.rgbBlendOperation = .add
        attachment.alphaBlendOperation = .add
        // Shaders output premultiplied alpha: float4(rgb * a, a)
        attachment.sourceRGBBlendFactor = .one
        attachment.destinationRGBBlendFactor = .oneMinusSourceAlpha
        attachment.sourceAlphaBlendFactor = .one
        attachment.destinationAlphaBlendFactor = .oneMinusSourceAlpha

        return try device.makeRenderPipelineState(descriptor: desc)
    }

    public func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    public func draw(in view: MTKView) {
        let now = CACurrentMediaTime()
        let dt = Float(max(0.001, min(0.05, now - lastFrameTime)))
        lastFrameTime = now
        simTime += dt

        let frame = frameProvider?(dt) ?? .empty

        guard let descriptor = view.currentRenderPassDescriptor,
              let drawable = view.currentDrawable,
              let cmdBuf = commandQueue.makeCommandBuffer(),
              let encoder = cmdBuf.makeRenderCommandEncoder(descriptor: descriptor) else {
            return
        }

        var uniforms = FrameUniforms(
            screenSize: SIMD2<Float>(max(1, frame.screenSize.x), max(1, frame.screenSize.y)),
            time: simTime
        )

        if let mtlDevice = view.device {
            if !frame.driftVertices.isEmpty,
               let buf = driftBuffer.update(device: mtlDevice, array: frame.driftVertices) {
                encoder.setRenderPipelineState(driftPipeline)
                encoder.setVertexBuffer(buf, offset: 0, index: 0)
                encoder.setVertexBytes(&uniforms, length: MemoryLayout<FrameUniforms>.stride, index: 1)
                encoder.setFragmentBytes(&uniforms, length: MemoryLayout<FrameUniforms>.stride, index: 1)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: frame.driftVertices.count)
            }

            if !frame.icicleVertices.isEmpty,
               let buf = icicleBuffer.update(device: mtlDevice, array: frame.icicleVertices) {
                encoder.setRenderPipelineState(iciclePipeline)
                encoder.setVertexBuffer(buf, offset: 0, index: 0)
                encoder.setVertexBytes(&uniforms, length: MemoryLayout<FrameUniforms>.stride, index: 1)
                encoder.setFragmentBytes(&uniforms, length: MemoryLayout<FrameUniforms>.stride, index: 1)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: frame.icicleVertices.count)
            }

            if !frame.shapeInstances.isEmpty,
               let buf = shapeBuffer.update(device: mtlDevice, array: frame.shapeInstances) {
                encoder.setRenderPipelineState(shapePipeline)
                encoder.setVertexBuffer(buf, offset: 0, index: 0)
                encoder.setVertexBytes(&uniforms, length: MemoryLayout<FrameUniforms>.stride, index: 1)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: frame.shapeInstances.count)
            }

            if !frame.flakeInstances.isEmpty,
               let buf = flakeBuffer.update(device: mtlDevice, array: frame.flakeInstances) {
                encoder.setRenderPipelineState(flakePipeline)
                encoder.setVertexBuffer(buf, offset: 0, index: 0)
                encoder.setVertexBytes(&uniforms, length: MemoryLayout<FrameUniforms>.stride, index: 1)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: frame.flakeInstances.count)
            }
        }

        encoder.endEncoding()
        cmdBuf.present(drawable)
        cmdBuf.commit()
    }
}
