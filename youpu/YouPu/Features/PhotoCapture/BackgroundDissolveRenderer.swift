import MetalKit
import UIKit

/// 每帧仅向 GPU 传入进度；碎片始终采样起点 UV，不裁切移动后的粒子。
@MainActor
final class BackgroundDissolveRenderer: NSObject, MTKViewDelegate {
    struct Uniforms {
        var viewport: SIMD2<Float>
        var imageSize: SIMD2<Float>
        var imageOrigin: SIMD2<Float>
        var center: SIMD2<Float>
        var progress: Float
        var cell: Float
    }
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private let photo: MTLTexture
    private let mask: MTLTexture
    private var usesVisionAlpha: UInt32
    private let cornerRadius: CGFloat
    private let fillsViewport: Bool
    private let cropPreviewRect: CGRect?
    private let center: SIMD2<Float>
    private let completion: () -> Void
    private var started: CFTimeInterval?
    private var finished = false

    init?(view: MTKView, result: PhotoCaptureResult, visionSubjectImage: Data? = nil, cornerRadius: CGFloat = QiShiRadius.card, fillsViewport: Bool = false, cropPreviewRect: CGRect? = nil, completion: @escaping () -> Void) {
        guard let device = view.device, let queue = device.makeCommandQueue(),
              let library = device.makeDefaultLibrary(), let subject = result.subject else { return nil }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "dissolveVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "dissolveFragment")
        let attachment = descriptor.colorAttachments[0]!
        attachment.pixelFormat = view.colorPixelFormat
        attachment.isBlendingEnabled = true
        attachment.sourceRGBBlendFactor = .one
        attachment.destinationRGBBlendFactor = .oneMinusSourceAlpha
        attachment.sourceAlphaBlendFactor = .one
        attachment.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        let loader = MTKTextureLoader(device: device)
        do {
            pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
            photo = try loader.newTexture(data: result.workingImage, options: [.SRGB: false, .origin: MTKTextureLoader.Origin.topLeft])
            mask = try loader.newTexture(data: visionSubjectImage ?? subject.mask, options: [.SRGB: false, .origin: MTKTextureLoader.Origin.topLeft])
        } catch { return nil }
        usesVisionAlpha = visionSubjectImage == nil ? 0 : 1
        self.cornerRadius = cornerRadius
        self.fillsViewport = fillsViewport
        self.cropPreviewRect = cropPreviewRect
        self.queue = queue
        self.completion = completion
        center = SIMD2(Float(subject.bounds.midX), Float(subject.bounds.midY))
        super.init()
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard !finished else { return }
        let now = CACurrentMediaTime()
        let progress = started.map { Float((now - $0) / QiShiMotion.photoDissolveDuration) } ?? 0
        guard progress < 1 else { finish(view); return }
        guard let drawable = view.currentDrawable, let pass = view.currentRenderPassDescriptor,
              let command = queue.makeCommandBuffer(), let encoder = command.makeRenderCommandEncoder(descriptor: pass) else {
            finish(view)
            return
        }
        let viewport = SIMD2(Float(view.bounds.width), Float(view.bounds.height))
        guard viewport.x > 0, viewport.y > 0 else { encoder.endEncoding(); return }
        let scale = fillsViewport
            ? max(viewport.x / Float(photo.width), viewport.y / Float(photo.height))
            : min(viewport.x / Float(photo.width), viewport.y / Float(photo.height))
        let size = cropPreviewRect.map { SIMD2(Float($0.width) * viewport.x, Float($0.height) * viewport.y) }
            ?? SIMD2(Float(photo.width), Float(photo.height)) * scale
        let origin = cropPreviewRect.map { SIMD2(Float($0.minX) * viewport.x, Float($0.minY) * viewport.y) }
            ?? (viewport - size) * 0.5
        let constrained = ProcessInfo.processInfo.isLowPowerModeEnabled || ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
        let cell: Float = constrained ? 7 : 4
        var uniforms = Uniforms(viewport: viewport, imageSize: size, imageOrigin: origin, center: center, progress: progress, cell: cell)
        encoder.setRenderPipelineState(pipeline)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        var sourceFrame = SIMD3<Float>(size.x, size.y, Float(cornerRadius))
        encoder.setFragmentBytes(&sourceFrame, length: MemoryLayout<SIMD3<Float>>.stride, index: 1)
        encoder.setFragmentBytes(&usesVisionAlpha, length: MemoryLayout<UInt32>.size, index: 0)
        encoder.setFragmentTexture(photo, index: 0)
        encoder.setFragmentTexture(mask, index: 1)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6,
                               instanceCount: Int(ceil(size.x / cell) * ceil(size.y / cell)))
        encoder.endEncoding()
        command.present(drawable)
        command.commit()
        if started == nil { started = now }
    }

    private func finish(_ view: MTKView) {
        guard !finished else { return }
        finished = true
        view.isPaused = true
        completion()
    }
}
