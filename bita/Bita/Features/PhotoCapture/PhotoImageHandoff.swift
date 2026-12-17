import SwiftUI
import UIKit

/// 图片独立于相机弹层，等待缩放退出结束后再落位。
@MainActor
final class PhotoImageHandoff: ObservableObject {
    @Published private(set) var isActive = false
    weak var anchor: UIView?
    var destination: CGRect = .zero
    private var floatingImage: UIImageView?
    private var generation = UUID()
    var image: UIImage? { floatingImage?.image }

    func begin(image: UIImage, frame: CGRect) -> Bool {
        cancel()
        guard let window = anchor?.window, !frame.isEmpty else { return false }
        let view = UIImageView(image: image)
        view.contentMode = .scaleAspectFit
        view.frame = window.convert(frame, from: nil)
        view.isUserInteractionEnabled = false
        view.accessibilityElementsHidden = true
        window.addSubview(view)
        floatingImage = view
        isActive = true
        return true
    }

    func land(after delay: TimeInterval = 0.12) {
        guard let view = floatingImage else { return }
        let id = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.generation == id else { return }
            guard let window = view.window, !self.destination.isEmpty else {
                self.cancel()
                return
            }
            UIView.animate(withDuration: 0.5, delay: 0, options: [.curveEaseInOut]) {
                view.frame = window.convert(self.destination, from: nil)
            } completion: { [weak self] _ in
                guard let self, self.generation == id else { return }
                self.isActive = false
                // 下一帧显示详情图片后移除浮层。
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.generation == id else { return }
                    self.cancel()
                }
            }
        }
    }

    func cancel() {
        generation = UUID()
        floatingImage?.layer.removeAllAnimations()
        floatingImage?.removeFromSuperview()
        floatingImage = nil
        isActive = false
    }

    deinit { floatingImage?.removeFromSuperview() }
}

struct PhotoImageHandoffAnchor: UIViewRepresentable {
    let handoff: PhotoImageHandoff
    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        handoff.anchor = view
        return view
    }
    func updateUIView(_ uiView: UIView, context: Context) {}
}
