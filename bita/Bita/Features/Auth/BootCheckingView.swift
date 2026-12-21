/**
 * [INPUT]: 依赖 SwiftUI、应用图标、认证文案和减少动态效果设置。
 * [OUTPUT]: 提供 BootCheckingView 和登录页共用的 AuthBrandImage。
 * [POS]: App 按会话阶段展示启动图标或退出提示。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

struct BootCheckingView: View {
    enum Phase { case booting, loggingOut }

    let phase: Phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: QiShiSpacing.regular) {
            if reduceMotion {
                AuthBrandImage()
            } else {
                AuthBrandImage()
                    .phaseAnimator([false, true]) { image, dimmed in
                        image.opacity(dimmed ? 0.82 : 1)
                    } animation: { _ in
                        .easeInOut(duration: 1.2)
                    }
            }
            if phase == .loggingOut {
                Text("auth.logout.progress")
                    .qiShiTypography(.callout)
                    .foregroundStyle(QiShiColor.textSecondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(QiShiColor.surfaceCanvas.ignoresSafeArea())
        .accessibilityIdentifier(phase == .booting ? "auth-boot" : "auth-logout-progress")
    }
}

struct AuthBrandImage: View {
    private var logo: UIImage {
        let icons = Bundle.main.infoDictionary?["CFBundleIcons"] as? [String: Any]
        let primary = icons?["CFBundlePrimaryIcon"] as? [String: Any]
        let names = primary?["CFBundleIconFiles"] as? [String]
        return UIImage(named: names?.last ?? "AppIcon60x60") ?? UIImage(named: "LaunchLogo") ?? UIImage()
    }

    var body: some View {
        Image(uiImage: logo)
            .resizable()
            .scaledToFit()
            .frame(width: 88, height: 88)
            .clipShape(RoundedRectangle(cornerRadius: QiShiRadius.card, style: .continuous))
            .accessibilityHidden(true)
    }
}
