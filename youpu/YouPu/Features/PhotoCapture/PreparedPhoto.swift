import Foundation

/// 方向已烘平的像素画布；SAM 使用源图分辨率，LLM 使用单独的上传画布。
struct PreparedPhoto: Sendable, Equatable {
    let data: Data
    let pixelSize: PixelSize

    init(data: Data, pixelWidth: Int, pixelHeight: Int) {
        self.data = data
        pixelSize = PixelSize(width: pixelWidth, height: pixelHeight)
    }

    var pixelWidth: Int { pixelSize.width }
    var pixelHeight: Int { pixelSize.height }
}

/// 显式的像素尺寸避免把 SwiftUI 布局点与图像像素混用。
struct PixelSize: Sendable, Equatable {
    let width: Int
    let height: Int

    var isValid: Bool { width > 0 && height > 0 }
}

/// 图像像素坐标，原点位于左上角。
struct ImagePixelPoint: Sendable, Equatable {
    let x: Int
    let y: Int
}
