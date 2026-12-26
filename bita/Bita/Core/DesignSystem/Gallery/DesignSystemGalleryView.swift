/**
 * [INPUT]: 依赖 SwiftUI、UIKit 和 设计系统。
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
        .init(name: "brandPrimary", color: AppColor.brandPrimary, purpose: "品牌主色（焙茶胡桃棕 #57463A），用于选中状态、核心操作、食记打卡点与计时通知。", pages: "一级导航、食谱分类、备餐分类、食记日历、食谱详情、食谱整理和食记编辑。"),
        .init(name: "statusError", color: AppColor.statusError, purpose: "系统危险与错误色（#D92D20），与品牌主色解耦。", pages: "设置、食谱首页删除、选盘失败提示和通用危险操作按钮。"),
        .init(name: "reliefFace", color: AppColor.reliefFace, purpose: "软雕塑控件的默认表面色。", pages: "食谱首页的未完成任务卡片；筛选标签组件的软雕塑样式。"),
        .init(name: "reliefLight", color: AppColor.reliefLight, purpose: "软雕塑表面的高光，白色、不透明度 95%。", pages: "食谱首页的未完成任务卡片；一级导航和软雕塑筛选标签的高光。"),
        .init(name: "reliefShade", color: AppColor.reliefShade, purpose: "软雕塑表面的浅阴影，黑色、不透明度 7%。", pages: "软雕塑筛选标签。"),
        .init(name: "reliefDeepShade", color: AppColor.reliefDeepShade, purpose: "软雕塑控件按下时的内侧深阴影，黑色、不透明度 12%。", pages: "软雕塑筛选标签。"),
        .init(name: "textPrimary", color: AppColor.textPrimary, purpose: "主要文字和前景色（炭墨 #141413）。", pages: "启动页、食谱首页、详情、备餐、食记、设置、拍摄和选盘，以及通用控件。"),
        .init(name: "textSecondary", color: AppColor.textSecondary, purpose: "次要文字色（中性深灰），支持高对比度适配。", pages: "食谱首页、详情、备餐、食记、设置和选盘，以及设置行、状态页和筛选标签。"),
        .init(name: "textMuted", color: AppColor.textMuted, purpose: "弱提示文字色，复用基础中性浅灰色。", pages: "食谱首页搜索提示、备餐、食谱整理编辑器和底部计时信息。"),
        .init(name: "textInverse", color: AppColor.textInverse, purpose: "深色背景上的反白文字和图标色（纯白 #FFFFFF）。", pages: "食谱首页、详情、备餐、食记编辑、选盘和食谱整理，以及填充按钮、周日历。"),
        .init(name: "readingHighlight", color: AppColor.readingHighlight, purpose: "步骤文本的柔和暖沙色阅读划线，不透明度 36%。", pages: "食谱详情和备餐中的步骤文字高亮。"),
        .init(name: "surfaceCanvas", color: AppColor.surfaceCanvas, purpose: "页面基础画布色（极净纯白 #FFFFFF）。", pages: "启动页、食谱首页、详情、设置和根导航；通用容器也会引用。"),
        .init(name: "paperTextureInk", color: AppColor.paperTextureInk, purpose: "纸纹纤维墨色（极净纯白画布默认透明）。", pages: "保留用于纸纹背景组件兼容。"),
        .init(name: "surfaceRaised", color: AppColor.surfaceRaised, purpose: "抬升卡片表面色（纯白 #FFFFFF），配合细边框与柔影分层。", pages: "食谱首页、备餐、食记、拍摄、选盘，以及通用抬升容器。"),
        .init(name: "surfaceSubtle", color: AppColor.surfaceSubtle, purpose: "低强调度表面色（极清浅灰 #F4F4F3）。", pages: "食谱首页、详情用量胶囊与步骤号、食记编辑和食谱整理，以及图片占位。"),
        .init(name: "borderSubtle", color: AppColor.borderSubtle, purpose: "低强调度的画廊细边框与分隔线颜色（#E8E8E6）。", pages: "设置、食谱详情、备餐、食记、选盘和根导航，以及通用按钮和容器。"),
        .init(name: "iconPrimary", color: AppColor.iconPrimary, purpose: "主要图标色，复用基础炭墨色。", pages: "详情指标与章节图标、拍摄页，以及通用图标和图标按钮的默认颜色。"),
        .init(name: "iconSecondary", color: AppColor.iconSecondary, purpose: "次要图标色，复用 textSecondary。", pages: "食谱首页、详情步骤计时、备餐，以及设置行和状态视图。"),
        .init(name: "shadowPrimary", color: AppColor.shadowPrimary, purpose: "通用阴影的基础色，复用基础中性柔影墨色。", pages: "食谱整理、食谱详情和周日历；也通过阴影 Token 用于首页、食记、拍摄和选盘。"),
        .init(name: "statusSuccess", color: AppColor.statusSuccess, purpose: "系统绿色，表示操作或连接成功；保留高对比度适配。", pages: "设置页中的服务连接成功状态；食记编辑反馈。"),
        .init(name: "statusWarning", color: AppColor.statusWarning, purpose: "琥珀警告色，表示非阻断性的提醒或告警状态。", pages: "食记编辑中的提醒反馈图标。"),
        .init(name: "cameraPreview", color: AppColor.cameraPreview, purpose: "相机取景区域的黑色背景。", pages: "拍摄页的取景和裁剪界面。"),
        .init(name: "cameraOverlay", color: AppColor.cameraOverlay, purpose: "相机取景区域的白色前景色。", pages: "拍摄页的取景标记、按钮和提示。"),
        .init(name: "cameraShutterGold", color: AppColor.cameraShutterGold, purpose: "贝壳快门的金色描边。", pages: "拍摄页的贝壳快门组件。"),
        .init(name: "coordinateValidationLLM", color: AppColor.coordinateValidationLLM, purpose: "坐标校验中模型结果的系统青色标记。", pages: "拍摄页和食谱详情中的坐标校验区域。"),
        .init(name: "badgeBackground", color: AppColor.badgeBackground, purpose: "徽标背景色，当前复用 textPrimary。", pages: "食谱首页和工具栏计数徽标。"),
    ]

    private let spacingSamples: [(String, CGFloat)] = [
        ("xxSmall", AppSpacing.xxSmall),
        ("xSmall", AppSpacing.xSmall),
        ("small", AppSpacing.small),
        ("regular", AppSpacing.regular),
        ("medium", AppSpacing.medium),
        ("large", AppSpacing.large),
        ("xLarge", AppSpacing.xLarge),
        ("xxLarge", AppSpacing.xxLarge),
        ("section", AppSpacing.section),
        ("screen", AppSpacing.screen),
    ]

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: AppSpacing.xLarge) {
                header
                GalleryComponentGroup(title: "calendar.sample") {
                    AppWeeklyCalendarStrip(selection: $calendarSelection,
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
            .padding(.horizontal, AppSpacing.regular)
            .padding(.vertical, AppSpacing.large)
        }
        .background(AppColor.surfaceCanvas)
        .foregroundStyle(AppColor.textPrimary)
        .accessibilityIdentifier("design-system-gallery")
    }

    private var componentsSection: some View {
        GallerySection(title: "gallery.section.components") {
            VStack(alignment: .leading, spacing: AppSpacing.xLarge) {
                GalleryComponentGroup(title: "gallery.component.button") {
                    VStack(spacing: AppSpacing.small) {
                        AppButton(action: {}) {
                            Text("gallery.components.action.primary")
                        }
                        AppButton(role: .secondary, action: {}) {
                            Text("gallery.components.action.secondary")
                        }
                        AppButton(role: .destructive, action: {}) {
                            Text("gallery.components.action.destructive")
                        }
                        AppButton(isLoading: true, action: {}) {
                            Text("gallery.components.action.loading")
                        }
                        AppButton(action: {}) {
                            Text("gallery.components.action.disabled")
                        }
                        .disabled(true)
                    }
                }

                GalleryComponentGroup(title: "gallery.component.iconButton") {
                    HStack(spacing: AppSpacing.regular) {
                        AppIconButton(icon: .back, action: {})
                        AppIconButton(icon: .settings, role: .surface, action: {})
                        AppIconButton(icon: .more, role: .navigation, action: {})
                            .disabled(true)
                    }
                }

                GalleryComponentGroup(title: "AppToolbarIconButton / AppCountBadge") {
                    HStack(spacing: AppSpacing.large) {
                        AppToolbarIconButton(icon: .recipes, accessibilityIdentifier: "gallery-toolbar-recipes", badgeCount: 3, action: {})
                        AppCountBadge(count: 12)
                        AppCountBadge(count: 12, isSelected: true, showsBorder: true)
                            .padding(AppSpacing.xSmall)
                            .background(AppColor.textPrimary, in: Capsule())
                        AppCircularNavigationControl {
                            AppIconView(icon: .more, size: 20, isDecorative: true, tint: AppColor.iconPrimary)
                        }
                    }
                }

                GalleryComponentGroup(title: "AppShellCaptureFace") {
                    GalleryShellCaptureSample()
                }

                GalleryComponentGroup(title: "AppPaperTexture") {
                    RoundedRectangle(cornerRadius: AppRadius.card)
                        .fill(AppColor.surfaceCanvas)
                        .overlay { AppPaperTexture().clipShape(RoundedRectangle(cornerRadius: AppRadius.card)) }
                        .overlay { RoundedRectangle(cornerRadius: AppRadius.card).stroke(AppColor.borderSubtle) }
                        .frame(height: 100)
                }

                GalleryComponentGroup(title: "gallery.component.surface") {
                    VStack(spacing: AppSpacing.small) {
                        surfaceSample(role: .paper, label: "gallery.components.surface.paper")
                        surfaceSample(role: .raised, label: "gallery.components.surface.raised")
                        surfaceSample(role: .floating, label: "gallery.components.surface.floating")
                    }
                    .padding(AppSpacing.small)
                    .background(AppColor.surfaceSubtle)
                }

                GalleryComponentGroup(title: "gallery.component.navigationBar") {
                    AppNavigationBar(title: "gallery.components.navigation.title") {
                        AppIconButton(icon: .back, action: {})
                    } trailing: {
                        AppIconButton(icon: .more, action: {})
                    }
                }

                GalleryComponentGroup(title: "AppSectionNavigationBar") {
                    AppSectionNavigationBar(backgroundStyle: .paper) {
                        Text("gallery.components.navigation.title")
                            .appTypography(.homeNavigationTitle)
                    } trailing: {
                        AppSectionNavigationActions {
                            Button(action: {}) {
                                AppIconView(icon: .settings, size: 20, isDecorative: true, tint: AppColor.iconPrimary)
                            }
                            .accessibilityLabel(AppIcon.settings.accessibilityLabel)
                        }
                    }
                }

                GalleryComponentGroup(title: "gallery.component.filterTabs") {
                    AppFilterTabs(
                        selection: $selectedFilter,
                        tabs: [
                            .init(value: .all, label: "gallery.components.filter.all"),
                            .init(value: .favorites, label: "gallery.components.filter.favorites"),
                            .init(value: .quick, label: "gallery.components.filter.quick"),
                        ]
                    )
                }

                GalleryComponentGroup(title: "AppFilterTabs · iconUnderline") {
                    AppFilterTabs(selection: $selectedIconFilter, tabs: filterSamples, style: .iconUnderline, showsCounts: false)
                }

                GalleryComponentGroup(title: "AppFilterTabs · stackedIconUnderline") {
                    AppFilterTabs(selection: $selectedStackedFilter, tabs: filterSamples, style: .stackedIconUnderline, showsCounts: false)
                }

                GalleryComponentGroup(title: "AppFilterTabs · softRelief") {
                    AppFilterTabs(selection: $selectedReliefFilter, tabs: filterSamples, style: .softRelief)
                }

                GalleryComponentGroup(title: "gallery.component.settingsRow") {
                    VStack(spacing: 0) {
                        AppSettingsRow(
                            icon: .settings,
                            title: "gallery.components.settings.account",
                            value: "gallery.components.settings.connected",
                            action: {}
                        )
                        Divider()
                        AppSettingsRow(
                            icon: .capture,
                            title: "gallery.components.settings.haptics",
                            isOn: $settingsToggleIsOn
                        )
                    }
                }

                GalleryComponentGroup(title: "gallery.component.stateView") {
                    VStack(spacing: AppSpacing.small) {
                        AppStateView(
                            kind: .empty,
                            title: "gallery.components.state.empty.title",
                            message: "gallery.components.state.empty.message"
                        )
                        AppStateView(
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

    private var filterSamples: [AppFilterTab<GalleryFilter>] {
        [
            .init(value: .all, label: "gallery.components.filter.all", icon: .categoryAll, count: 12),
            .init(value: .favorites, label: "gallery.components.filter.favorites", icon: .categoryDish, count: 5),
            .init(value: .quick, label: "gallery.components.filter.quick", icon: .recipeTime, count: 3),
        ]
    }

    private func surfaceSample(role: AppSurfaceRole, label: LocalizedStringKey) -> some View {
        AppSurface(role: role) {
            Text(label)
                .appTypography(.body)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: AppSpacing.xSmall) {
            Text("gallery.title")
                .appTypography(.displayLargeEditorial)
            Text("gallery.subtitle")
                .appTypography(.callout)
                .foregroundStyle(AppColor.textSecondary)
            Text(colorScheme == .dark ? "gallery.appearance.dark" : "gallery.appearance.light")
                .appTypography(.caption)
                .foregroundStyle(AppColor.textSecondary)
        }
    }

    private var typographySection: some View {
        GallerySection(title: "gallery.section.typography") {
            VStack(alignment: .leading, spacing: AppSpacing.regular) {
                ForEach(AppTypographyStyle.allCases) { style in
                    VStack(alignment: .leading, spacing: AppSpacing.xxSmall) {
                        Text(verbatim: style.rawValue)
                            .appTypography(.caption)
                            .foregroundStyle(AppColor.textSecondary)
                        Text("gallery.typography.sample")
                            .appTypography(style)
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
                columns: [GridItem(.adaptive(minimum: 88), spacing: AppSpacing.small)],
                spacing: AppSpacing.regular
            ) {
                ForEach(AppIcon.allCases) { icon in
                    VStack(spacing: AppSpacing.xSmall) {
                        AppIconView(icon: icon, size: 28, tint: AppColor.iconPrimary)
                        Text(icon.accessibilityLabel)
                            .appTypography(.caption)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }

    private var formattingSection: some View {
        GallerySection(title: "gallery.section.formatting") {
            VStack(alignment: .leading, spacing: AppSpacing.xSmall) {
                formattingRow("gallery.format.date", AppFormat.date(Self.sampleDate, locale: locale))
                formattingRow("gallery.format.number", AppFormat.decimal(1_234.5, locale: locale))
                formattingRow("gallery.format.calories", AppFormat.calories(420, locale: locale))
                formattingRow("gallery.format.portion", AppFormat.portion(2, locale: locale))
                formattingRow("gallery.format.mass", AppFormat.massInGrams(150, locale: locale))
            }
        }
    }

    private var colorsSection: some View {
        GallerySection(title: "gallery.section.colors") {
            LazyVStack(alignment: .leading, spacing: AppSpacing.regular) {
                ForEach(colorSamples) { sample in
                    HStack(alignment: .top, spacing: AppSpacing.small) {
                        GalleryColorSwatch(color: sample.color)
                        VStack(alignment: .leading, spacing: AppSpacing.xxSmall) {
                            Text(verbatim: sample.name)
                                .appTypography(.controlLabel)
                                .foregroundStyle(AppColor.textPrimary)
                            Text(verbatim: sample.purpose)
                                .appTypography(.caption)
                                .foregroundStyle(AppColor.textPrimary)
                            Text(verbatim: "使用：" + sample.pages)
                                .appTypography(.caption)
                                .foregroundStyle(AppColor.textSecondary)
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
            VStack(alignment: .leading, spacing: AppSpacing.xSmall) {
                ForEach(spacingSamples, id: \.0) { name, value in
                    HStack(spacing: AppSpacing.small) {
                        Text(verbatim: name)
                            .appTypography(.caption)
                            .frame(width: 68, alignment: .leading)
                        Capsule()
                            .fill(AppColor.textPrimary)
                            .frame(width: value, height: 6)
                        Text(verbatim: "\(Int(value)) pt")
                            .appTypography(.quantity)
                            .foregroundStyle(AppColor.textSecondary)
                    }
                }
            }
        }
    }

    private var radiusSection: some View {
        GallerySection(title: "gallery.section.radius") {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 88), spacing: AppSpacing.small)],
                spacing: AppSpacing.small
            ) {
                radiusSample("controlSmall", AppRadius.controlSmall)
                radiusSample("controlRegular", AppRadius.controlRegular)
                radiusSample("controlLarge", AppRadius.controlLarge)
                radiusSample("card", AppRadius.card)
                radiusSample("sheet", AppRadius.sheet)
                radiusSample("pill", AppRadius.pill)
            }
        }
    }

    private var borderSection: some View {
        GallerySection(title: "gallery.section.borders") {
            HStack(spacing: AppSpacing.small) {
                borderSample("hairline", AppBorder.hairline)
                borderSample("standard", AppBorder.standard)
                borderSample("emphasized", AppBorder.emphasized)
            }
        }
    }

    private var shadowSection: some View {
        GallerySection(title: "gallery.section.shadows") {
            VStack(spacing: AppSpacing.large) {
                shadowSample("imageSoft", .imageSoft)
                shadowSample("imageContact", .imageContact)
                shadowSample("surfaceFloating", .surfaceFloating)
                shadowSample("navigationFloating", .navigationFloating)
                shadowSample("searchFloating", .searchFloating)
            }
            .padding(.horizontal, AppSpacing.small)
        }
    }

    private var motionSection: some View {
        GallerySection(title: "gallery.section.motion") {
            VStack(alignment: .leading, spacing: AppSpacing.regular) {
                Text(reduceMotion ? "gallery.motion.reduced" : "gallery.motion.standard")
                    .appTypography(.caption)
                    .foregroundStyle(AppColor.textSecondary)

                ZStack(alignment: motionSampleIsActive ? .trailing : .leading) {
                    Capsule()
                        .fill(AppColor.surfaceSubtle)
                        .frame(height: 44)
                    Circle()
                        .fill(AppColor.textPrimary)
                        .frame(width: 32, height: 32)
                        .padding(.horizontal, 6)
                }
                .frame(maxWidth: .infinity)
                .animation(AppMotion.emphasis(reduceMotion: reduceMotion), value: motionSampleIsActive)
                .accessibilityIdentifier("gallery-motion-sample")

                Button("gallery.motion.trigger") {
                    motionSampleIsActive.toggle()
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private func radiusSample(_ name: String, _ radius: CGFloat) -> some View {
        VStack(spacing: AppSpacing.xSmall) {
            RoundedRectangle(cornerRadius: radius)
                .fill(AppColor.surfaceSubtle)
                .frame(width: 88, height: 64)
                .overlay {
                    RoundedRectangle(cornerRadius: radius)
                        .stroke(AppColor.borderSubtle, lineWidth: AppBorder.standard)
                }
            Text(verbatim: name)
                .appTypography(.caption)
        }
    }

    private func borderSample(_ name: String, _ width: CGFloat) -> some View {
        VStack(spacing: AppSpacing.xSmall) {
            RoundedRectangle(cornerRadius: AppRadius.controlSmall)
                .stroke(AppColor.textPrimary, lineWidth: width)
                .frame(height: 48)
            Text(verbatim: name)
                .appTypography(.caption)
        }
        .frame(maxWidth: .infinity)
    }

    private func shadowSample(_ name: String, _ role: AppShadow) -> some View {
        Text(verbatim: name)
            .appTypography(.caption)
            .frame(maxWidth: .infinity)
            .frame(height: 64)
            .background(AppColor.surfaceRaised)
            .clipShape(RoundedRectangle(cornerRadius: AppRadius.card))
            .appShadow(role)
    }

    private func typographyLocaleSample(
        locale: Locale,
        title: LocalizedStringKey,
        sample: LocalizedStringKey
    ) -> some View {
        VStack(alignment: .leading, spacing: AppSpacing.xSmall) {
            Text(title)
                .appTypography(.caption)
                .foregroundStyle(AppColor.textSecondary)
            Text(sample)
                .appTypography(.displayMedium)
                .fixedSize(horizontal: false, vertical: true)
            Text(sample)
                .appTypography(.body)
                .fixedSize(horizontal: false, vertical: true)
        }
        .environment(\.locale, locale)
    }

    private func formattingRow(_ label: LocalizedStringKey, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: AppSpacing.small) {
            Text(label)
                .appTypography(.caption)
                .foregroundStyle(AppColor.textSecondary)
                .frame(width: 72, alignment: .leading)
            Text(verbatim: value)
                .appTypography(.quantity)
        }
    }

    private static let sampleDate = Date(timeIntervalSince1970: 1_790_121_600)
}

private struct GallerySection<Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.regular) {
            Text(title)
                .appTypography(.title)
            content
        }
    }
}

private struct GalleryComponentGroup<Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.small) {
            Text(title)
                .appTypography(.caption)
                .foregroundStyle(AppColor.textSecondary)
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
        let background = rgba(AppColor.surfaceCanvas, traits: traits)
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

        RoundedRectangle(cornerRadius: AppRadius.controlRegular)
            .fill(color)
            .frame(width: 88, height: 64)
            .overlay {
                RoundedRectangle(cornerRadius: AppRadius.controlRegular)
                    .stroke(AppColor.borderSubtle, lineWidth: AppBorder.standard)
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
        AppShellCaptureFace(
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
