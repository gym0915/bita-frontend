/**
 * [INPUT]: 依赖 CoreGraphics、CoreVideo 与 Foundation。
 * [OUTPUT]: 提供 ForegroundInstanceScanner，在 Vision instanceMask 上以定长数组高速选出主前景并计算边界。
 * [POS]: 替代旧版逐像素字典与 CGRect.union 循环，供 StickerCutoutPipeline 与 PhotoSubjectExtractor 共用。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import CoreGraphics
import CoreVideo
import Foundation

/// 在 Vision 的 instanceMask（每个像素是实例编号，0 = 背景）上选出"主前景"。
///
/// 相比旧实现的改进：
/// - 用 256 长度的定长数组代替字典，不再每个像素创建 CGRect 并 union；
/// - 评分规则不变：画面中央区域每像素 4 分，外围每像素 0.25 分；
/// - 结果确定（得分相同时取编号较小者，不再依赖字典遍历顺序）；
/// - 仅在调用方显式需要点选元数据（includeLabels = true）时拷贝逐像素标签图。
nonisolated enum ForegroundInstanceScanner {
    struct Pick: Sendable {
        let label: Int
        /// 归一化边界框，左上角为原点（与 CGImage 坐标系一致）
        let bounds: CGRect
        let labels: Data?
        let labelWidth: Int
        let labelHeight: Int
    }

    /// - Parameters:
    ///   - buffer: `VNInstanceMaskObservation.instanceMask`（OneComponent8）
    ///   - allowed: `VNInstanceMaskObservation.allInstances`
    ///   - forced: 指定实例编号时不再打分，直接用它
    ///   - includeLabels: 是否保留逐像素标签图（连拍路径不需要，单图点选主体路径需要）
    static func selectInstance(
        in buffer: CVPixelBuffer,
        allowed: IndexSet,
        forced: Int? = nil,
        includeLabels: Bool = false
    ) -> Pick? {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }

        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        guard width > 0, height > 0 else { return nil }
        let bytes = base.assumingMemoryBound(to: UInt8.self)

        let labelCount = 256
        var score = [Double](repeating: 0, count: labelCount)
        var minX = [Int](repeating: .max, count: labelCount)
        var maxX = [Int](repeating: -1, count: labelCount)
        var minY = [Int](repeating: .max, count: labelCount)
        var maxY = [Int](repeating: -1, count: labelCount)
        var labelsData = includeLabels ? Data(count: width * height) : nil

        let w = Double(width), h = Double(height)
        // 中央定位区：x ∈ [0.12, 0.88]，y ∈ [0.22, 0.70]
        let cx0 = Int((0.12 * w).rounded(.up)), cx1 = Int((0.88 * w).rounded(.down))
        let cy0 = Int((0.22 * h).rounded(.up)), cy1 = Int((0.70 * h).rounded(.down))

        if includeLabels {
            labelsData?.withUnsafeMutableBytes { dstRaw in
                guard let dst = dstRaw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
                for y in 0..<height {
                    let row = bytes + y * stride
                    dst.advanced(by: y * width).update(from: row, count: width)
                    let inCenterRow = y >= cy0 && y <= cy1
                    for x in 0..<width {
                        let label = Int(row[x])
                        if label == 0 { continue }
                        score[label] += (inCenterRow && x >= cx0 && x <= cx1) ? 4 : 0.25
                        if x < minX[label] { minX[label] = x }
                        if x > maxX[label] { maxX[label] = x }
                        if y < minY[label] { minY[label] = y }
                        if y > maxY[label] { maxY[label] = y }
                    }
                }
            }
        } else {
            for y in 0..<height {
                let row = bytes + y * stride
                let inCenterRow = y >= cy0 && y <= cy1
                for x in 0..<width {
                    let label = Int(row[x])
                    if label == 0 { continue }
                    score[label] += (inCenterRow && x >= cx0 && x <= cx1) ? 4 : 0.25
                    if x < minX[label] { minX[label] = x }
                    if x > maxX[label] { maxX[label] = x }
                    if y < minY[label] { minY[label] = y }
                    if y > maxY[label] { maxY[label] = y }
                }
            }
        }

        let chosen: Int?
        if let forced {
            chosen = forced
        } else {
            chosen = (1..<labelCount)
                .filter { maxX[$0] >= 0 && allowed.contains($0) }
                .max { lhs, rhs in
                    if score[lhs] == score[rhs] {
                        return lhs > rhs
                    }
                    return score[lhs] < score[rhs]
                }
        }
        guard let label = chosen,
              label > 0, label < labelCount,
              allowed.contains(label),
              maxX[label] >= 0 else { return nil }

        let bounds = CGRect(
            x: Double(minX[label]) / w,
            y: Double(minY[label]) / h,
            width: Double(maxX[label] - minX[label] + 1) / w,
            height: Double(maxY[label] - minY[label] + 1) / h
        )
        return Pick(
            label: label,
            bounds: bounds,
            labels: labelsData,
            labelWidth: width,
            labelHeight: height
        )
    }
}
