/**
 * [INPUT]: depends on SwiftUI, AppColor, AppRadius, AppBorder, and AppShadow
 * [OUTPUT]: provides AppSurfaceRole, AppSurface, appGlassSurface, and appNavigationCapsuleSurface
 * [POS]: unified surface and iOS 26 Liquid Glass material wrapper within Core/DesignSystem/Components
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

enum AppSurfaceRole: CaseIterable {
    case paper
    case raised
    case floating
}

struct AppSurface<Content: View>: View {
    let role: AppSurfaceRole
    @ViewBuilder let content: Content

    init(role: AppSurfaceRole = .paper, @ViewBuilder content: () -> Content) {
        self.role = role
        self.content = content()
    }

    @ViewBuilder
    var body: some View {
        switch role {
        case .paper:
            content
                .background(AppColor.surfaceCanvas, in: shape)
        case .raised:
            content
                .background(AppColor.surfaceRaised, in: shape)
                .overlay { shape.stroke(AppColor.borderSubtle, lineWidth: AppBorder.hairline) }
        case .floating:
            floatingContent
                .appShadow(.surfaceFloating)
        }
    }

    @ViewBuilder
    private var floatingContent: some View {
        content.appGlassSurface(in: shape, interactive: false, showsFallbackBorder: false)
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous)
    }
}

extension View {
    /// 设计系统统一的毛玻璃材质表面，集中处理 iOS 26 Liquid Glass（含可选染色）与低版本降级材质。
    @ViewBuilder
    func appGlassSurface<S: InsettableShape>(
        in shape: S,
        tint: Color? = nil,
        interactive: Bool = false,
        showsFallbackBorder: Bool = true
    ) -> some View {
        if #available(iOS 26, *) {
            let base: Glass = tint.map { .regular.tint($0) } ?? .regular
            glassEffect(interactive ? base.interactive() : base, in: shape)
        } else {
            if let tint {
                background(tint, in: shape)
            } else if showsFallbackBorder {
                background(.ultraThinMaterial, in: shape)
                    .overlay(shape.stroke(AppColor.borderSubtle, lineWidth: AppBorder.hairline))
            } else {
                background(.ultraThinMaterial, in: shape)
            }
        }
    }

    /// 胶囊导航/输入框共用的玻璃表面。
    @ViewBuilder
    func appNavigationCapsuleSurface(interactive: Bool = false) -> some View {
        appGlassSurface(
            in: RoundedRectangle(cornerRadius: AppRadius.pill, style: .continuous),
            interactive: interactive,
            showsFallbackBorder: true
        )
    }
}

#if DEBUG
#Preview("AppSurface · Roles") {
    VStack(spacing: AppSpacing.large) {
        ForEach(AppSurfaceRole.allCases, id: \.self) { role in
            AppSurface(role: role) {
                Text(verbatim: String(describing: role))
                    .appTypography(.body)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
            }
        }
    }
    .padding()
    .background(AppColor.surfaceSubtle)
}
#endif
