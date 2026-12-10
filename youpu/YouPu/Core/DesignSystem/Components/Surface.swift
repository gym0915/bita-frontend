/**
 * [INPUT]: depends on SwiftUI, QiShiColor, QiShiRadius, QiShiBorder, and QiShiShadow
 * [OUTPUT]: provides QiShiSurfaceRole, QiShiSurface, qiShiGlassSurface, and qiShiNavigationCapsuleSurface
 * [POS]: unified surface and iOS 26 Liquid Glass material wrapper within Core/DesignSystem/Components
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

enum QiShiSurfaceRole: CaseIterable {
    case paper
    case raised
    case floating
}

struct QiShiSurface<Content: View>: View {
    let role: QiShiSurfaceRole
    @ViewBuilder let content: Content

    init(role: QiShiSurfaceRole = .paper, @ViewBuilder content: () -> Content) {
        self.role = role
        self.content = content()
    }

    @ViewBuilder
    var body: some View {
        switch role {
        case .paper:
            content
                .background(QiShiColor.surfaceCanvas, in: shape)
        case .raised:
            content
                .background(QiShiColor.surfaceRaised, in: shape)
                .overlay { shape.stroke(QiShiColor.borderSubtle, lineWidth: QiShiBorder.hairline) }
        case .floating:
            floatingContent
                .qiShiShadow(.surfaceFloating)
        }
    }

    @ViewBuilder
    private var floatingContent: some View {
        content.qiShiGlassSurface(in: shape, interactive: false, showsFallbackBorder: false)
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: QiShiRadius.card, style: .continuous)
    }
}

extension View {
    /// 设计系统统一的毛玻璃材质表面，集中处理 iOS 26 Liquid Glass（含可选染色）与低版本降级材质。
    @ViewBuilder
    func qiShiGlassSurface<S: InsettableShape>(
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
                    .overlay(shape.stroke(QiShiColor.borderSubtle, lineWidth: QiShiBorder.hairline))
            } else {
                background(.ultraThinMaterial, in: shape)
            }
        }
    }

    /// 胶囊导航/输入框共用的玻璃表面。
    @ViewBuilder
    func qiShiNavigationCapsuleSurface(interactive: Bool = false) -> some View {
        qiShiGlassSurface(
            in: RoundedRectangle(cornerRadius: QiShiRadius.pill, style: .continuous),
            interactive: interactive,
            showsFallbackBorder: true
        )
    }
}

#if DEBUG
#Preview("QiShiSurface · Roles") {
    VStack(spacing: QiShiSpacing.large) {
        ForEach(QiShiSurfaceRole.allCases, id: \.self) { role in
            QiShiSurface(role: role) {
                Text(verbatim: String(describing: role))
                    .qiShiTypography(.body)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
            }
        }
    }
    .padding()
    .background(QiShiColor.surfaceSubtle)
}
#endif
