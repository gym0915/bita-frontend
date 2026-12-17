/**
 * [INPUT]: 依赖 SwiftUI 与设计系统 QiShiColor、QiShiRadius、QiShiBorder、QiShiSpacing、QiShiShadow、QiShiPlatePickerLayout。
 * [OUTPUT]: 提供 QiShiStageTrayScaffold，封装「固定顶栏 + 弹性居中舞台 + 底部悬浮托盘」通用创作页骨架。
 * [POS]: Core/DesignSystem/Components 通用布局容器，供选盘页及未来的贴纸样式/手帐装饰选择器复用。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

/// 固定创作舞台 + 底部悬浮托盘骨架：舞台始终居中停留在视野内，不随底部素材选择滚动。
struct QiShiStageTrayScaffold<Header: View, Stage: View, Tray: View>: View {
    @ViewBuilder let header: () -> Header
    @ViewBuilder let stage: () -> Stage
    @ViewBuilder let tray: () -> Tray

    var body: some View {
        VStack(spacing: 0) {
            header()
                .zIndex(QiShiPlatePickerLayout.navigationLayer)

            stage()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .zIndex(QiShiPlatePickerLayout.floatingPlateLayer)

            tray()
                .frame(maxWidth: .infinity)
                .padding(.top, QiShiSpacing.regular)
                .padding(.bottom, QiShiSpacing.small)
                .background {
                    let trayShape = UnevenRoundedRectangle(
                        topLeadingRadius: QiShiRadius.sheet,
                        bottomLeadingRadius: 0,
                        bottomTrailingRadius: 0,
                        topTrailingRadius: QiShiRadius.sheet,
                        style: .continuous
                    )
                    trayShape
                        .fill(QiShiColor.surfaceRaised)
                        .overlay(alignment: .top) {
                            trayShape
                                .strokeBorder(QiShiColor.borderSubtle.opacity(0.75), lineWidth: QiShiBorder.hairline)
                        }
                        .qiShiShadow(.surfaceFloating)
                        .ignoresSafeArea(edges: .bottom)
                }
        }
    }
}
