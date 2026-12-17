@preconcurrency import AVFoundation
import SwiftUI

enum CameraPreviewConfiguration {
    /// 镜头铺满画布，裁切范围由预览层统一转换到设备坐标。
    static let videoGravity: AVLayerVideoGravity = .resizeAspectFill
}

struct CameraPreview: UIViewRepresentable {
    let service: any PhotoCaptureService
    var onPreviewingChanged: (Bool) -> Void = { _ in }
    var onFocus: (CGPoint, CGPoint) -> Void = { _, _ in }

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.backgroundColor = .black
        view.previewLayer.videoGravity = CameraPreviewConfiguration.videoGravity
        view.onPreviewingChanged = onPreviewingChanged
        view.observePreview()
        view.connectionTask = Task { await service.connectPreview(view.previewLayer) }
        view.onFocus = onFocus
        let tap = UITapGestureRecognizer(target: view, action: #selector(PreviewView.focus(_:)))
        tap.cancelsTouchesInView = false
        view.addGestureRecognizer(tap)
        return view
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {
        uiView.onFocus = onFocus
        uiView.onPreviewingChanged = onPreviewingChanged
    }

    func makeCoordinator() -> Coordinator { Coordinator(service: service) }

    static func dismantleUIView(_ uiView: PreviewView, coordinator: Coordinator) {
        uiView.connectionTask?.cancel()
        uiView.previewObservation?.invalidate()
        uiView.onPreviewingChanged = { _ in }
        Task { await coordinator.service.disconnectPreview(uiView.previewLayer) }
    }

    final class Coordinator {
        let service: any PhotoCaptureService
        init(service: any PhotoCaptureService) { self.service = service }
    }

    final class PreviewView: UIView {
        var connectionTask: Task<Void, Never>?
        var previewObservation: NSKeyValueObservation?
        var onPreviewingChanged: (Bool) -> Void = { _ in }

        func observePreview() {
            previewObservation = previewLayer.observe(\.isPreviewing, options: [.initial, .new]) { [weak self] _, change in
                let isPreviewing = change.newValue ?? false
                Task { @MainActor [weak self] in
                    self?.onPreviewingChanged(isPreviewing)
                }
            }
        }

        var onFocus: (CGPoint, CGPoint) -> Void = { _, _ in }
        @objc func focus(_ gesture: UITapGestureRecognizer) {
            let point = gesture.location(in: self)
            onFocus(point, previewLayer.captureDevicePointConverted(fromLayerPoint: point))
        }

        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }
}
