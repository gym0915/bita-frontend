/**
 * [INPUT]: 依赖 CoreImage 与 CoreImage.CIFilterBuiltins。
 * [OUTPUT]: 提供 MaskSmoothing，对 Vision 前景蒙版执行边缘平滑、对比收紧与轻微内缩。
 * [POS]: 位于 StickerCutoutPipeline 与 PhotoSubjectExtractor 抠图前处理环节，消除锯齿与深色边缘晕染。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import CoreImage
import CoreImage.CIFilterBuiltins

/// 对 Vision 返回的前景蒙版做平滑：
/// 1) 高斯模糊抹平 Vision 上采样产生的锯齿台阶；
/// 2) 用对比度曲线把模糊后的过渡带重新收紧成清晰、圆润的边；
/// 3) 阈值高于 0.5 时边缘会轻微内缩（σ ≈ 2px、threshold = 0.62 约内缩 0.6~1.0px），去掉深色主体边缘的背景晕边。
///
/// 输入输出都是灰度蒙版（白 = 主体，黑 = 背景）。
nonisolated struct MaskSmoothing: Sendable, Equatable {
    /// 模糊半径占图像长边的比例。1280px 长边 ≈ 2.05px，1600px ≈ 2.56px。
    var blurRatio: CGFloat = 0.0016
    var minSigma: CGFloat = 1.5
    var maxSigma: CGFloat = 3.2
    /// 对比度斜率：越大边缘越利落，越小越柔和。
    var contrast: CGFloat = 14
    /// 阈值：0.5 = 不内缩；0.65 ≈ 内缩 0.79px（1280px 下），有效去掉深色袋子边缘背景晕边。
    var threshold: CGFloat = 0.65

    static let `default` = MaskSmoothing()

    func apply(to mask: CIImage, extent: CGRect) -> CIImage {
        let longSide = max(extent.width, extent.height)
        guard longSide > 0 else { return mask.cropped(to: extent) }
        let sigma = min(maxSigma, max(minSigma, longSide * blurRatio))

        // clampedToExtent：先把边缘像素向外延伸，避免模糊后画布边缘变暗导致贴边主体变透明
        let blurred = mask
            .clampedToExtent()
            .applyingGaussianBlur(sigma: Double(sigma))
            .cropped(to: extent)

        // out = k * (v - t) + 0.5  =>  out = k * v + (0.5 - k * t)
        let k = contrast
        let bias = 0.5 - k * threshold

        let matrix = CIFilter.colorMatrix()
        matrix.inputImage = blurred
        matrix.rVector = CIVector(x: k, y: 0, z: 0, w: 0)
        matrix.gVector = CIVector(x: 0, y: k, z: 0, w: 0)
        matrix.bVector = CIVector(x: 0, y: 0, z: k, w: 0)
        matrix.aVector = CIVector(x: 0, y: 0, z: 0, w: 1)
        matrix.biasVector = CIVector(x: bias, y: bias, z: bias, w: 0)
        guard let stretched = matrix.outputImage else { return blurred }

        // 把结果钳位回 0...1
        let clamp = CIFilter.colorClamp()
        clamp.inputImage = stretched
        return (clamp.outputImage ?? stretched).cropped(to: extent)
    }
}
