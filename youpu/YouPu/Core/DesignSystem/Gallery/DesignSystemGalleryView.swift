/**
 * [INPUT]: 依赖 SwiftUI、UIKit 和 QiShi 设计系统。
 * [OUTPUT]: 提供调试用设计系统画廊。
 * [POS]: 展示设计 Token 和组件示例。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
#if DEBUG
import SwiftUI
import UIKit

struct DesignSystemGalleryView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.locale) private var locale
    @State private var calendarSelection = Date()
    @State private var motionSampleIsActive = false
    @State private var selectedFilter = GalleryFilter.all
    @State private var selectedIconFilter = GalleryFilter.all
    @State private var selectedStackedFilter = GalleryFilter.all
    @State private var selectedReliefFilter = GalleryFilter.all
    @State private var settingsToggleIsOn = true

    private let colorSamples: [GalleryColorSample] = [
        .init(name: "brandPrimary", color: QiShiColor.brandPrimary, purpose: "品牌主色（焙茶胡桃棕 #57463A），用于选中状态、核心操作、食记打卡点与计时通知。", pages: "一级导航、菜谱分类、备餐分类、食记日历、菜谱详情、食谱整理和食记编辑。"),
        .init(name: "statusError", color: QiShiColor.statusError, purpose: "系统危险与错误色（#D92D20），与品牌主色解耦。", pages: "设置、菜谱首页删除、选盘失败提示和通用危险操作按钮。"),
        .init(name: "reliefFace", color: QiShiColor.reliefFace, purpose: "软雕塑控件的默认表面色。", pages: "菜谱首页的未完成任务卡片；筛选标签组件的软雕塑样式。"),
        .init(name: "reliefLight", color: QiShiColor.reliefLight, purpose: "软雕塑表面的高光，白色、不透明度 95%。", pages: "菜谱首页的未完成任务卡片；一级导航和软雕塑筛选标签的高光。"),
        .init(name: "reliefShade", color: QiShiColor.reliefShade, purpose: "软雕塑表面的浅阴影，黑色、不透明度 7%。", pages: "软雕塑筛选标签。"),
        .init(name: "reliefDeepShade", color: QiShiColor.reliefDeepShade, purpose: "软雕塑控件按下时的内侧深阴影，黑色、不透明度 12%。", pages: "软雕塑筛选标签。"),
        .init(name: "textPrimary", color: QiShiColor.textPrimary, purpose: "主要文字和前景色（炭墨 #141413）。", pages: "启动页、菜谱首页、详情、备餐、食记、设置、拍摄和选盘，以及通用控件。"),
        .init(name: "textSecondary", color: QiShiColor.textSecondary, purpose: "次要文字色（中性深灰），支持高对比度适配。", pages: "菜谱首页、详情、备餐、食记、设置和选盘，以及设置行、状态页和筛选标签。"),
        .init(name: "textMuted", color: QiShiColor.textMuted, purpose: "弱提示文字色，复用基础中性浅灰色。", pages: "菜谱首页搜索提示、备餐、食谱整理编辑器和底部计时信息。"),
        .init(name: "textInverse", color: QiShiColor.textInverse, purpose: "深色背景上的反白文字和图标色（纯白 #FFFFFF）。", pages: "菜谱首页、详情、备餐、食记编辑、选盘和食谱整理，以及填充按钮、周日历。"),
        .init(name: "readingHighlight", color: QiShiColor.readingHighlight, purpose: "步骤文本的柔和暖沙色阅读划线，不透明度 36%。", pages: "菜谱详情和备餐中的步骤文字高亮。"),
        .init(name: "surfaceCanvas", color: QiShiColor.surfaceCanvas, purpose: "页面基础画布色（极净纯白 #FFFFFF）。", pages: "启动页、菜谱首页、详情、设置和根导航；通用容器也会引用。"),
        .init(name: "paperTextureInk", color: QiShiColor.paperTextureInk, purpose: "纸纹纤维墨色（极净纯白画布默认透明）。", pages: "保留用于纸纹背景组件兼容。"),
        .init(name: "surfaceRaised", color: QiShiColor.surfaceRaised, purpose: "抬升卡片表面色（纯白 #FFFFFF），配合细边框与柔影分层。", pages: "菜谱首页、备餐、食记、拍摄、选盘，以及通用抬升容器。"),
        .init(name: "surfaceSubtle", color: QiShiColor.surfaceSubtle, purpose: "低强调度表面色（极清浅灰 #F4F4F3）。", pages: "菜谱首页、详情用量胶囊与步骤号、食记编辑和食谱整理，以及图片占位。"),
        .init(name: "borderSubtle", color: QiShiColor.borderSubtle, purpose: "低强调度的画廊细边框与分隔线颜色（#E8E8E6）。", pages: "设置、菜谱详情、备餐、食记、选盘和根导航，以及通用按钮和容器。"),
        .init(name: "iconPrimary", color: QiShiColor.iconPrimary, purpose: "主要图标色，复用基础炭墨色。", pages: "详情指标与章节图标、拍摄页，以及通用图标和图标按钮的默认颜色。"),
        .init(name: "iconSecondary", color: QiShiColor.iconSecondary, purpose: "次要图标色，复用 textSecondary。", pages: "菜谱首页、详情步骤计时、备餐，以及设置行和状态视图。"),
        .init(name: "shadowPrimary", color: QiShiColor.shadowPrimary, purpose: "通用阴影的基础色，复用基础中性柔影墨色。", pages: "食谱整理、菜谱详情和周日历；也通过阴影 Token 用于首页、食记、拍摄和选盘。"),
        .init(name: "statusSuccess", color: QiShiColor.statusSuccess, purpose: "系统绿色，表示操作或连接成功；保留高对比度适配。", pages: "设置页中的服务连接成功状态；食记编辑反馈。"),
        .init(name: "statusWarning", color: QiShiColor.statusWarning, purpose: "琥珀警告色，表示非阻断性的提醒或告警状态。", pages: "食记编辑中的提醒反馈图标。"),
        .init(name: "cameraPreview", color: QiShiColor.cameraPreview, purpose: "相机取景区域的黑色背景。", pages: "拍摄页的取景和裁剪界面。"),
        .init(name: "cameraOverlay", color: QiShiColor.cameraOverlay, purpose: "相机取景区域的白色前景色。", pages: "拍摄页的取景标记、按钮和提示。"),
        .init(name: "cameraShutterGold", color: QiShiColor.cameraShutterGold, purpose: "贝壳快门的金色描边。", pages: "拍摄页的贝壳快门组件。"),
        .init(name: "coordinateValidationLLM", color: QiShiColor.coordinateValidationLLM, purpose: "坐标校验中模型结果的系统青色标记。", pages: "拍摄页和菜谱详情中的坐标校验区域。"),
        .init(name: "badgeBackground", color: QiShiColor.badgeBackground, purpose: "徽标背景色，当前复用 textPrimary。", pages: "菜谱首页和工具栏计数徽标。"),
    ]

    private let spacingSamples: [(String, CGFloat)] = [
        ("xxSmall", QiShiSpacing.xxSmall),
        ("xSmall", QiShiSpacing.xSmall),
        ("small", QiShiSpacing.small),
        ("regular", QiShiSpacing.regular),
        ("medium", QiShiSpacing.medium),
        ("large", QiShiSpacing.large),
        ("xLarge", QiShiSpacing.xLarge),
        ("xxLarge", QiShiSpacing.xxLarge),
        ("section", QiShiSpacing.section),
        ("screen", QiShiSpacing.screen),
    ]

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: QiShiSpacing.xLarge) {
                header
                GalleryComponentGroup(title: "calendar.sample") {
                    QiShiWeeklyCalendarStrip(selection: $calendarSelection,
                                             hasRecord: { Calendar.current.component(.day, from: $0).isMultiple(of: 3) })
                }
                componentsSection
                typographySection
                iconsSection
                formattingSection
                colorsSection
                spacingSection
                radiusSection
                borderSection
                shadowSection
                motionSection
            }
            .padding(.horizontal, QiShiSpacing.regular)
            .padding(.vertical, QiShiSpacing.large)
        }
        .background(QiShiColor.surfaceCanvas)
        .foregroundStyle(QiShiColor.textPrimary)
        .accessibilityIdentifier("design-system-gallery")
    }

    private var componentsSection: some View {
        GallerySection(title: "gallery.section.components") {
            VStack(alignment: .leading, spacing: QiShiSpacing.xLarge) {
                GalleryComponentGroup(title: "gallery.component.button") {
                    VStack(spacing: QiShiSpacing.small) {
                        QiShiButton(action: {}) {
                            Text("gallery.components.action.primary")
                        }
                        QiShiButton(role: .secondary, action: {}) {
                            Text("gallery.components.action.secondary")
                        }
                        QiShiButton(role: .destructive, action: {}) {
                            Text("gallery.components.action.destructive")
                        }
                        QiShiButton(isLoading: true, action: {}) {
                            Text("gallery.components.action.loading")
                        }
                        QiShiButton(action: {}) {
                            Text("gallery.components.action.disabled")
                        }
                        .disabled(true)
                    }
                }

                GalleryComponentGroup(title: "gallery.component.iconButton") {
                    HStack(spacing: QiShiSpacing.regular) {
                        QiShiIconButton(icon: .back, action: {})
                        QiShiIconButton(icon: .settings, role: .surface, action: {})
                        QiShiIconButton(icon: .more, role: .navigation, action: {})
                            .disabled(true)
                    }
                }

                GalleryComponentGroup(title: "QiShiToolbarIconButton / QiShiCountBadge") {
                    HStack(spacing: QiShiSpacing.large) {
                        QiShiToolbarIconButton(icon: .recipes, accessibilityIdentifier: "gallery-toolbar-recipes", badgeCount: 3, action: {})
                        QiShiCountBadge(count: 12)
                        QiShiCountBadge(count: 12, isSelected: true, showsBorder: true)
                            .padding(QiShiSpacing.xSmall)
                            .background(QiShiColor.textPrimary, in: Capsule())
                        QiShiCircularNavigationControl {
                            QiShiIconView(icon: .more, size: 20, isDecorative: true, tint: QiShiColor.iconPrimary)
                        }
                    }
                }

                GalleryComponentGroup(title: "QiShiShellCaptureFace") {
                    GalleryShellCaptureSample()
                }

                GalleryComponentGroup(title: "QiShiPaperTexture") {
                    RoundedRectangle(cornerRadius: QiShiRadius.card)
                        .fill(QiShiColor.surfaceCanvas)
                        .overlay { QiShiPaperTexture().clipShape(RoundedRectangle(cornerRadius: QiShiRadius.card)) }
                        .overlay { RoundedRectangle(cornerRadius: QiShiRadius.card).stroke(QiShiColor.borderSubtle) }
                        .frame(height: 100)
                }

                GalleryComponentGroup(title: "gallery.component.surface") {
                    VStack(spacing: QiShiSpacing.small) {
                        surfaceSample(role: .paper, label: "gallery.components.surface.paper")
                        surfaceSample(role: .raised, label: "gallery.components.surface.raised")
                        surfaceSample(role: .floating, label: "gallery.components.surface.floating")
                    }
                    .padding(QiShiSpacing.small)
                    .background(QiShiColor.surfaceSubtle)
                }

                GalleryComponentGroup(title: "gallery.component.navigationBar") {
                    QiShiNavigationBar(title: "gallery.components.navigation.title") {
                        QiShiIconButton(icon: .back, action: {})
                    } trailing: {
                        QiShiIconButton(icon: .more, action: {})
                    }
                }

                GalleryComponentGroup(title: "QiShiSectionNavigationBar") {
                    QiShiSectionNavigationBar(backgroundStyle: .paper) {
                        Text("gallery.components.navigation.title")
                            .qiShiTypography(.homeNavigationTitle)
                    } trailing: {
                        QiShiSectionNavigationActions {
                            Button(action: {}) {
                                QiShiIconView(icon: .settings, size: 20, isDecorative: true, tint: QiShiColor.iconPrimary)
                            }
                            .accessibilityLabel(QiShiIcon.settings.accessibilityLabel)
                        }
                    }
                }

                GalleryComponentGroup(title: "gallery.component.filterTabs") {
                    QiShiFilterTabs(
                        selection: $selectedFilter,
                        tabs: [
                            .init(value: .all, label: "gallery.components.filter.all"),
                            .init(value: .favorites, label: "gallery.components.filter.favorites"),
                            .init(value: .quick, label: "gallery.components.filter.quick"),
                        ]
                    )
                }

                GalleryComponentGroup(title: "QiShiFilterTabs · iconUnderline") {
                    QiShiFilterTabs(selection: $selectedIconFilter, tabs: filterSamples, style: .iconUnderline, showsCounts: false)
                }

                GalleryComponentGroup(title: "QiShiFilterTabs · stackedIconUnderline") {
                    QiShiFilterTabs(selection: $selectedStackedFilter, tabs: filterSamples, style: .stackedIconUnderline, showsCounts: false)
                }

                GalleryComponentGroup(title: "QiShiFilterTabs · softRelief") {
                    QiShiFilterTabs(selection: $selectedReliefFilter, tabs: filterSamples, style: .softRelief)
                }

                GalleryComponentGroup(title: "gallery.component.settingsRow") {
                    VStack(spacing: 0) {
                        QiShiSettingsRow(
                            icon: .settings,
                            title: "gallery.components.settings.account",
                            value: "gallery.components.settings.connected",
                            action: {}
                        )
                        Divider()
                        QiShiSettingsRow(
                            icon: .capture,
                            title: "gallery.components.settings.haptics",
                            isOn: $settingsToggleIsOn
                        )
                    }
                }

                GalleryComponentGroup(title: "gallery.component.stateView") {
                    VStack(spacing: QiShiSpacing.small) {
                        QiShiStateView(
                            kind: .empty,
                            title: "gallery.components.state.empty.title",
                            message: "gallery.components.state.empty.message"
                        )
                        QiShiStateView(
                            kind: .error,
                            title: "gallery.components.state.error.title",
                            message: "gallery.components.state.error.message",
                            actionTitle: "gallery.components.state.retry",
                            action: {}
                        )
                    }
                }
            }
        }
    }

    private var filterSamples: [QiShiFilterTab<GalleryFilter>] {
        [
            .init(value: .all, label: "gallery.components.filter.all", icon: .categoryAll, count: 12),
            .init(value: .favorites, label: "gallery.components.filter.favorites", icon: .categoryDish, count: 5),
            .init(value: .quick, label: "gallery.components.filter.quick", icon: .recipeTime, count: 3),
        ]
    }

    private func surfaceSample(role: QiShiSurfaceRole, label: LocalizedStringKey) -> some View {
        QiShiSurface(role: role) {
            Text(label)
                .qiShiTypography(.body)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: QiShiSpacing.xSmall) {
            Text("gallery.title")
                .qiShiTypography(.displayLargeEditorial)
            Text("gallery.subtitle")
                .qiShiTypography(.callout)
                .foregroundStyle(QiShiColor.textSecondary)
            Text(colorScheme == .dark ? "gallery.appearance.dark" : "gallery.appearance.light")
                .qiShiTypography(.caption)
                .foregroundStyle(QiShiColor.textSecondary)
        }
    }

    private var typographySection: some View {
        GallerySection(title: "gallery.section.typography") {
            VStack(alignment: .leading, spacing: QiShiSpacing.regular) {
                ForEach(QiShiTypographyStyle.allCases) { style in
                    VStack(alignment: .leading, spacing: QiShiSpacing.xxSmall) {
                        Text(verbatim: style.rawValue)
                            .qiShiTypography(.caption)
                            .foregroundStyle(QiShiColor.textSecondary)
                        Text("gallery.typography.sample")
                            .qiShiTypography(style)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Divider()

                typographyLocaleSample(
                    locale: Locale(identifier: "zh-Hans"),
                    title: "gallery.typography.chinese",
                    sample: "gallery.typography.sample.chinese"
                )
                typographyLocaleSample(
                    locale: Locale(identifier: "en"),
                    title: "gallery.typography.english",
                    sample: "gallery.typography.sample.english"
                )
            }
        }
    }

    private var iconsSection: some View {
        GallerySection(title: "gallery.section.icons") {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 88), spacing: QiShiSpacing.small)],
                spacing: QiShiSpacing.regular
            ) {
                ForEach(QiShiIcon.allCases) { icon in
                    VStack(spacing: QiShiSpacing.xSmall) {
                        QiShiIconView(icon: icon, size: 28, tint: QiShiColor.iconPrimary)
                        Text(icon.accessibilityLabel)
                            .qiShiTypography(.caption)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }

    private var formattingSection: some View {
        GallerySection(title: "gallery.section.formatting") {
            VStack(alignment: .leading, spacing: QiShiSpacing.xSmall) {
                formattingRow("gallery.format.date", QiShiFormat.date(Self.sampleDate, locale: locale))
                formattingRow("gallery.format.number", QiShiFormat.decimal(1_234.5, locale: locale))
                formattingRow("gallery.format.calories", QiShiFormat.calories(420, locale: locale))
                formattingRow("gallery.format.portion", QiShiFormat.portion(2, locale: locale))
                formattingRow("gallery.format.mass", QiShiFormat.massInGrams(150, locale: locale))
            }
        }
    }

    private var colorsSection: some View {
        GallerySection(title: "gallery.section.colors") {
            LazyVStack(alignment: .leading, spacing: QiShiSpacing.regular) {
                ForEach(colorSamples) { sample in
                    HStack(alignment: .top, spacing: QiShiSpacing.small) {
                        GalleryColorSwatch(color: sample.color)
                        VStack(alignment: .leading, spacing: QiShiSpacing.xxSmall) {
                            Text(verbatim: sample.name)
                                .qiShiTypography(.controlLabel)
                                .foregroundStyle(QiShiColor.textPrimary)
                            Text(verbatim: sample.purpose)
                                .qiShiTypography(.caption)
                                .foregroundStyle(QiShiColor.textPrimary)
                            Text(verbatim: "使用：" + sample.pages)
                                .qiShiTypography(.caption)
                                .foregroundStyle(QiShiColor.textSecondary)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private var spacingSection: some View {
        GallerySection(title: "gallery.section.spacing") {
            VStack(alignment: .leading, spacing: QiShiSpacing.xSmall) {
                ForEach(spacingSamples, id: \.0) { name, value in
                    HStack(spacing: QiShiSpacing.small) {
                        Text(verbatim: name)
                            .qiShiTypography(.caption)
                            .frame(width: 68, alignment: .leading)
                        Capsule()
                            .fill(QiShiColor.textPrimary)
                            .frame(width: value, height: 6)
                        Text(verbatim: "\(Int(value)) pt")
                            .qiShiTypography(.quantity)
                            .foregroundStyle(QiShiColor.textSecondary)
                    }
                }
            }
        }
    }

    private var radiusSection: some View {
        GallerySection(title: "gallery.section.radius") {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 88), spacing: QiShiSpacing.small)],
                spacing: QiShiSpacing.small
            ) {
                radiusSample("controlSmall", QiShiRadius.controlSmall)
                radiusSample("controlRegular", QiShiRadius.controlRegular)
                radiusSample("controlLarge", QiShiRadius.controlLarge)
                radiusSample("card", QiShiRadius.card)
                radiusSample("sheet", QiShiRadius.sheet)
                radiusSample("pill", QiShiRadius.pill)
            }
        }
    }

    private var borderSection: some View {
        GallerySection(title: "gallery.section.borders") {
            HStack(spacing: QiShiSpacing.small) {
                borderSample("hairline", QiShiBorder.hairline)
                borderSample("standard", QiShiBorder.standard)
                borderSample("emphasized", QiShiBorder.emphasized)
            }
        }
    }

    private var shadowSection: some View {
        GallerySection(title: "gallery.section.shadows") {
            VStack(spacing: QiShiSpacing.large) {
                shadowSample("imageSoft", .imageSoft)
                shadowSample("imageContact", .imageContact)
                shadowSample("surfaceFloating", .surfaceFloating)
                shadowSample("navigationFloating", .navigationFloating)
                shadowSample("searchFloating", .searchFloating)
            }
            .padding(.horizontal, QiShiSpacing.small)
        }
    }

    private var motionSection: some View {
        GallerySection(title: "gallery.section.motion") {
            VStack(alignment: .leading, spacing: QiShiSpacing.regular) {
                Text(reduceMotion ? "gallery.motion.reduced" : "gallery.motion.standard")
                    .qiShiTypography(.caption)
                    .foregroundStyle(QiShiColor.textSecondary)

                ZStack(alignment: motionSampleIsActive ? .trailing : .leading) {
                    Capsule()
                        .fill(QiShiColor.surfaceSubtle)
                        .frame(height: 44)
                    Circle()
                        .fill(QiShiColor.textPrimary)
                        .frame(width: 32, height: 32)
                        .padding(.horizontal, 6)
                }
                .frame(maxWidth: .infinity)
                .animation(QiShiMotion.emphasis(reduceMotion: reduceMotion), value: motionSampleIsActive)
                .accessibilityIdentifier("gallery-motion-sample")

                Button("gallery.motion.trigger") {
                    motionSampleIsActive.toggle()
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private func radiusSample(_ name: String, _ radius: CGFloat) -> some View {
        VStack(spacing: QiShiSpacing.xSmall) {
            RoundedRectangle(cornerRadius: radius)
                .fill(QiShiColor.surfaceSubtle)
                .frame(width: 88, height: 64)
                .overlay {
                    RoundedRectangle(cornerRadius: radius)
                        .stroke(QiShiColor.borderSubtle, lineWidth: QiShiBorder.standard)
                }
            Text(verbatim: name)
                .qiShiTypography(.caption)
        }
    }

    private func borderSample(_ name: String, _ width: CGFloat) -> some View {
        VStack(spacing: QiShiSpacing.xSmall) {
            RoundedRectangle(cornerRadius: QiShiRadius.controlSmall)
                .stroke(QiShiColor.textPrimary, lineWidth: width)
                .frame(height: 48)
            Text(verbatim: name)
                .qiShiTypography(.caption)
        }
        .frame(maxWidth: .infinity)
    }

    private func shadowSample(_ name: String, _ role: QiShiShadow) -> some View {
        Text(verbatim: name)
            .qiShiTypography(.caption)
            .frame(maxWidth: .infinity)
            .frame(height: 64)
            .background(QiShiColor.surfaceRaised)
            .clipShape(RoundedRectangle(cornerRadius: QiShiRadius.card))
            .qiShiShadow(role)
    }

    private func typographyLocaleSample(
        locale: Locale,
        title: LocalizedStringKey,
        sample: LocalizedStringKey
    ) -> some View {
        VStack(alignment: .leading, spacing: QiShiSpacing.xSmall) {
            Text(title)
                .qiShiTypography(.caption)
                .foregroundStyle(QiShiColor.textSecondary)
            Text(sample)
                .qiShiTypography(.displayMedium)
                .fixedSize(horizontal: false, vertical: true)
            Text(sample)
                .qiShiTypography(.body)
                .fixedSize(horizontal: false, vertical: true)
        }
        .environment(\.locale, locale)
    }

    private func formattingRow(_ label: LocalizedStringKey, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: QiShiSpacing.small) {
            Text(label)
                .qiShiTypography(.caption)
                .foregroundStyle(QiShiColor.textSecondary)
                .frame(width: 72, alignment: .leading)
            Text(verbatim: value)
                .qiShiTypography(.quantity)
        }
    }

    private static let sampleDate = Date(timeIntervalSince1970: 1_790_121_600)
}

private struct GallerySection<Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: QiShiSpacing.regular) {
            Text(title)
                .qiShiTypography(.title)
            content
        }
    }
}

private struct GalleryComponentGroup<Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: QiShiSpacing.small) {
            Text(title)
                .qiShiTypography(.caption)
                .foregroundStyle(QiShiColor.textSecondary)
            content
        }
    }
}

private enum GalleryFilter: Hashable {
    case all
    case favorites
    case quick
}

private struct GalleryColorSample: Identifiable {
    let name: String
    let color: Color
    let purpose: String
    let pages: String

    var id: String { name }
}

private struct GalleryColorSwatch: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    let color: Color

    var body: some View {
        let traits = UITraitCollection { traits in
            traits.userInterfaceStyle = colorScheme == .dark ? .dark : .light
            traits.accessibilityContrast = contrast == .increased ? .high : .normal
        }
        let value = rgba(color, traits: traits)
        let background = rgba(QiShiColor.surfaceCanvas, traits: traits)
        let effective = zip(value.prefix(3), background.prefix(3)).map { foreground, background in
            foreground * value[3] + background * (1 - value[3])
        }
        let luminance = zip(effective, [0.2126, 0.7152, 0.0722]).reduce(0.0) { total, pair in
            let channel = Double(pair.0)
            let linear = channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
            return total + linear * pair.1
        }
        let hex = String(format: "#%02X%02X%02X", Int((value[0] * 255).rounded()),
                         Int((value[1] * 255).rounded()), Int((value[2] * 255).rounded()))

        RoundedRectangle(cornerRadius: QiShiRadius.controlRegular)
            .fill(color)
            .frame(width: 88, height: 64)
            .overlay {
                RoundedRectangle(cornerRadius: QiShiRadius.controlRegular)
                    .stroke(QiShiColor.borderSubtle, lineWidth: QiShiBorder.standard)
            }
            .overlay {
                VStack(spacing: 2) {
                    Text(verbatim: hex)
                    if value[3] < 0.999 {
                        Text(verbatim: "\(Int((value[3] * 100).rounded()))%")
                    }
                }
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(luminance > 0.179 ? Color.black : Color.white)
                .accessibilityElement(children: .combine)
            }
    }

    private func rgba(_ color: Color, traits: UITraitCollection) -> [CGFloat] {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        UIColor(color).resolvedColor(with: traits).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        return [red, green, blue, alpha]
    }
}

private struct GalleryShellCaptureSample: View {
    @State private var captureTrigger = 0

    var body: some View {
        Button {
            captureTrigger += 1
        } label: {
            Color.clear
        }
        .buttonStyle(GalleryShellCaptureButtonStyle(captureTrigger: captureTrigger))
    }
}

private struct GalleryShellCaptureButtonStyle: ButtonStyle {
    let captureTrigger: Int

    func makeBody(configuration: Configuration) -> some View {
        QiShiShellCaptureFace(
            diameter: 88,
            captureTrigger: captureTrigger,
            isPressed: configuration.isPressed
        )
        .scaleEffect(configuration.isPressed ? 0.93 : 1)
        .animation(.spring(response: 0.24, dampingFraction: 0.74), value: configuration.isPressed)
    }
}

#Preview("Light") {
    DesignSystemGalleryView()
        .preferredColorScheme(.light)
}

#endif
