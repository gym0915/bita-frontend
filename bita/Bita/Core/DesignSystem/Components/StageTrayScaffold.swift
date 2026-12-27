/**
 * [INPUT]: 依赖 SwiftUI 与设计系统 AppColor、AppRadius、AppBorder、AppSpacing、AppShadow、AppPlatePickerLayout。
 * [OUTPUT]: 提供 AppStageTrayScaffold，封装「固定顶栏 + 弹性居中舞台 + 底部悬浮托盘」通用创作页骨架。
 * [POS]: Core/DesignSystem/Components 通用布局容器，供选盘页及未来的贴纸样式/手帐装饰选择器复用。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

/// 固定创作舞台 + 底部悬浮托盘骨架：舞台始终居中停留在视野内，不随底部素材选择滚动。
struct AppStageTrayScaffold<Header: View, Stage: View, Tray: View>: View {
    @ViewBuilder let header: () -> Header
    @ViewBuilder let stage: () -> Stage
    @ViewBuilder let tray: () -> Tray

    var body: some View {
        VStack(spacing: 0) {
            header()
                .zIndex(AppPlatePickerLayout.navigationLayer)

            stage()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .zIndex(AppPlatePickerLayout.floatingPlateLayer)

            tray()
                .frame(maxWidth: .infinity)
                .padding(.top, AppSpacing.regular)
                .padding(.bottom, AppSpacing.small)
                .background {
                    let trayShape = UnevenRoundedRectangle(
                        topLeadingRadius: AppRadius.sheet,
                        bottomLeadingRadius: 0,
                        bottomTrailingRadius: 0,
                        topTrailingRadius: AppRadius.sheet,
                        style: .continuous
                    )
                    trayShape
                        .fill(AppColor.surfaceRaised)
                        .overlay(alignment: .top) {
                            trayShape
                                .strokeBorder(AppColor.borderSubtle.opacity(0.75), lineWidth: AppBorder.hairline)
                        }
                        .appShadow(.surfaceFloating)
                        .ignoresSafeArea(edges: .bottom)
                }
        }
    }
}
