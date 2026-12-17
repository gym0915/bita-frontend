/**
 * [INPUT]: 依赖 SwiftUI、品牌图片和认证文案。
 * [OUTPUT]: 提供启动检查页和共用品牌图片。
 * [POS]: 在恢复会话期间显示进度。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

struct BootCheckingView: View {
    var body: some View {
        VStack(spacing: QiShiSpacing.regular) {
            AuthBrandImage()
            ProgressView("auth.boot.checking")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(QiShiColor.surfaceCanvas.ignoresSafeArea())
        .accessibilityIdentifier("auth-boot")
    }
}

struct AuthBrandImage: View {
    var body: some View {
        Image(uiImage: UIImage(named: "LaunchLogo") ?? UIImage())
            .resizable()
            .scaledToFit()
            .frame(width: 72, height: 72)
            .accessibilityHidden(true)
    }
}
