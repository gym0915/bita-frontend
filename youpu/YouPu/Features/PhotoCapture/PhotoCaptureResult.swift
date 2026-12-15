/**
 * [INPUT]: 依赖 Foundation 和 CoreGraphics。
 * [OUTPUT]: 提供原图、原图展示选择、拍摄时间、主体与取景框数据。
 * [POS]: 拍照确认、裁剪、选盘和食记保存共用照片载荷。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation
import CoreGraphics

/// 原始压缩照片与统一方向的工作画布；不可摆盘时只永久保存原图和 Vision 贴纸。
struct PhotoCaptureResult: Sendable {
    let id: UUID
    let originalData: Data
    let workingImage: Data
    var useOriginalForRecognition = false
    var usesOriginalDisplay: Bool { useOriginalForRecognition || selectedOriginalSticker != nil }
    var recognitionImage: Data? { usesOriginalDisplay ? originalData : subject?.image }
    /// 原图贴纸预览。永久存储使用 originalData。
    var selectedOriginalSticker: Data? = nil
    var confirmedSubjectSticker: Data? = nil
    var isPlatable = true
    var subject: PhotoSubject?
    var recognition: ObjectRecognition? = nil
    /// 会话内的未装饰主体预览；移动动画不读取白边贴纸。
    var landingImage: Data? = nil
    /// Vision 贴纸独立于 MobileSAM 主体，由会话引用管理临时文件。
    var visionSticker: VisionStickerFile? = nil
    /// 选盘确认后的透明展示图；原图、工作图与主体仍各自保留。
    var compositedImage: Data? = nil
    /// 再次选盘时使用的独立透明食物图。
    var editableFoodImage: Data? = nil
    /// 合成图使用的器皿标识；无器皿的照片保持为空。
    var vesselID: String? = nil
    var platePlacement: PlatePlacement? = nil
    var photoTakenAt: Date? = nil

    mutating func selectOriginal() {
        useOriginalForRecognition = true
        subject = nil
        recognition = nil
        landingImage = nil
        visionSticker = nil
        confirmedSubjectSticker = nil
        compositedImage = nil
        editableFoodImage = nil
        vesselID = nil
        platePlacement = nil
    }
}

struct PhotoSubject: Sendable {
    let image: Data
    let mask: Data
    let bounds: CGRect
    let instanceMetadata: PhotoSubjectInstanceMetadata?
    var outline: Data? = nil

    init(image: Data, mask: Data, bounds: CGRect, outline: Data? = nil) {
        self.image = image
        self.mask = mask
        self.bounds = bounds
        instanceMetadata = nil
        self.outline = outline
    }

    init(
        image: Data,
        mask: Data,
        bounds: CGRect,
        selectedInstance: Int,
        instances: [Int],
        labels: Data,
        labelWidth: Int,
        labelHeight: Int,
        outline: Data? = nil
    ) {
        self.image = image
        self.mask = mask
        self.bounds = bounds
        instanceMetadata = PhotoSubjectInstanceMetadata(
            selectedInstance: selectedInstance,
            instances: instances,
            labels: labels,
            labelWidth: labelWidth,
            labelHeight: labelHeight
        )
        self.outline = outline
    }

    var selectedInstance: Int? { instanceMetadata?.selectedInstance }
    var instances: [Int] { instanceMetadata?.instances ?? [] }
    var labels: Data { instanceMetadata?.labels ?? Data() }
    var labelWidth: Int { instanceMetadata?.labelWidth ?? 0 }
    var labelHeight: Int { instanceMetadata?.labelHeight ?? 0 }

    func instance(at point: CGPoint) -> Int? {
        instanceMetadata?.instance(at: point)
    }
}

/// Vision 实例点选所需的元数据；MobileSAM 结果不伪造该能力。
struct PhotoSubjectInstanceMetadata: Sendable {
    let selectedInstance: Int
    let instances: [Int]
    let labels: Data
    let labelWidth: Int
    let labelHeight: Int

    func instance(at point: CGPoint) -> Int? {
        guard labelWidth > 0,
              labelHeight > 0,
              labels.count >= labelWidth * labelHeight,
              (0..<1).contains(point.x),
              (0..<1).contains(point.y) else { return nil }
        let index = Int(point.y * Double(labelHeight)) * labelWidth + Int(point.x * Double(labelWidth))
        let value = Int(labels[index])
        return instances.contains(value) ? value : nil
    }
}

/// 四角定位框只提示主体摆放位置，不参与照片处理。
enum PhotoCaptureFraming {
    static func previewHeight(in size: CGSize) -> CGFloat {
        min(size.width * 16 / 9, size.height * 0.82)
    }

    static func viewfinder(in size: CGSize) -> CGRect {
        let width = size.width * 0.76, height = size.height * 0.48
        // 顶栏标题与底部变焦条占去上下视区，中心取 0.52 使四角框在可用取景框内视觉居中。
        return CGRect(x: (size.width - width) / 2, y: size.height * 0.52 - height / 2, width: width, height: height)
    }
}
