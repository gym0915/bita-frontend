import SwiftUI
import MetalKit

struct BackgroundDissolveView: UIViewRepresentable {
    let result: PhotoCaptureResult
    var visionSubjectImage: Data? = nil
    var cornerRadius: CGFloat = QiShiRadius.card
    var fillsViewport = false
    var cropPreviewRect: CGRect? = nil
    let reduceMotion: Bool
    let completion: () -> Void

    final class Coordinator {
        var renderer: BackgroundDissolveRenderer?
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: MTLCreateSystemDefaultDevice())
        view.isOpaque = false
        view.backgroundColor = .clear
        view.clearColor = MTLClearColorMake(0, 0, 0, 0)
        view.preferredFramesPerSecond = 60
        view.isAccessibilityElement = false
        if !reduceMotion, let renderer = BackgroundDissolveRenderer(view: view, result: result, visionSubjectImage: visionSubjectImage, cornerRadius: cornerRadius, fillsViewport: fillsViewport, cropPreviewRect: cropPreviewRect, completion: completion) {
            context.coordinator.renderer = renderer
            view.delegate = renderer
        } else {
            view.isPaused = true
            DispatchQueue.main.async { completion() }
        }
        return view
    }
    func updateUIView(_ view: MTKView, context: Context) {
        if reduceMotion { view.isPaused = true; DispatchQueue.main.async { completion() } }
    }
    static func dismantleUIView(_ view: MTKView, coordinator: Coordinator) {
        view.isPaused = true
        view.delegate = nil
        coordinator.renderer = nil
    }
}
