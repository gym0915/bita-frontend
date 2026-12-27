/**
 * [INPUT]: 依赖 SwiftUI、设计系统颜色和纸纹资源。
 * [OUTPUT]: 提供 AppPaperTextureBackground 和 AppPaperTexture。
 * [POS]: 绘制共享纸纹背景。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

struct AppPaperTextureBackground: View {
    var body: some View {
        AppColor.surfaceCanvas
            .overlay { AppPaperTexture() }
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// 图片的纸纤维记录在透明度通道中，作为蒙版使用，避免白色像素参与底色混合。
struct AppPaperTexture: View {
    var body: some View {
        AppColor.paperTextureInk
            .mask {
                Canvas { context, size in
                    let image = context.resolve(Image("PaperTextureTile", bundle: .main))
                    let width = AppPaperTextureLayout.tileWidth
                    let height = width * image.size.height / image.size.width
                    let columns = Int(ceil(size.width / width))
                    let rows = Int(ceil(size.height / height))

                    // 固定纸纤维的物理尺度；交错镜像让原图边缘连续，避免平铺接缝。
                    for row in 0..<rows {
                        for column in 0..<columns {
                            let flipX = !column.isMultiple(of: 2)
                            let flipY = !row.isMultiple(of: 2)
                            var tile = context
                            tile.translateBy(
                                x: CGFloat(column + (flipX ? 1 : 0)) * width,
                                y: CGFloat(row + (flipY ? 1 : 0)) * height
                            )
                            tile.scaleBy(x: flipX ? -1 : 1, y: flipY ? -1 : 1)
                            tile.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
                        }
                    }
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
