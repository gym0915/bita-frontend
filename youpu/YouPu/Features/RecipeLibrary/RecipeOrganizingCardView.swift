/**
 * [INPUT]: 依赖 SwiftUI、盘面目录、墨晕 Shader 和状态卡文案。
 * [OUTPUT]: 提供待掌勺盘面与任务卡。
 * [POS]: 整理卡显示阶段文案并淡入切换。失败卡底部为两行原因和重试按钮预留宽度。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

// MARK: - 盘面

struct RecipeEmptyPlateArtworkView: View {
    let recipeID: UUID
    var showsAwaitingTag = true

    var body: some View {
        RecipeOrganizingPlateArtwork(assetName: RecipeOrganizingPlateCatalog.plate(for: recipeID).compositeAssetName)
            .overlay {
                if showsAwaitingTag {
                    RecipeAwaitingCookingTag()
                }
            }
    }
}

struct OrganizingPlateBloomState: Equatable {
    let spread: Double
    let chroma: Double
}

enum OrganizingPlateBloomPhase {
    case blooming(startedAt: Date, contentStartedAt: Date?)
    case completing(startedAt: Date, contentStartedAt: Date?, completedAt: Date)
    case monochrome

    static let completionDuration: TimeInterval = 1.25

    func state(at date: Date, reduceMotion: Bool) -> OrganizingPlateBloomState {
        switch self {
        case let .blooming(startedAt, contentStartedAt):
            return Self.bloomState(at: date, startedAt: startedAt, contentStartedAt: contentStartedAt, reduceMotion: reduceMotion)
        case let .completing(startedAt, contentStartedAt, completedAt):
            if reduceMotion || date >= completedAt.addingTimeInterval(Self.completionDuration) {
                return .init(spread: 1, chroma: 1)
            }
            let initial = Self.bloomState(at: completedAt, startedAt: startedAt, contentStartedAt: contentStartedAt, reduceMotion: false)
            let fraction = min(max(date.timeIntervalSince(completedAt) / Self.completionDuration, 0), 1)
            let spreadT = min(fraction / 0.85, 1)
            let spreadEased = 1 - pow(1 - spreadT, 3)
            let chromaEased = fraction * fraction * (3 - 2 * fraction)
            return .init(
                spread: initial.spread + (1 - initial.spread) * spreadEased,
                chroma: initial.chroma + (1 - initial.chroma) * chromaEased
            )
        case .monochrome:
            return .init(spread: 0, chroma: 0)
        }
    }

    private static func bloomState(
        at date: Date, startedAt: Date, contentStartedAt: Date?, reduceMotion: Bool
    ) -> OrganizingPlateBloomState {
        if reduceMotion {
            return contentStartedAt == nil ? .init(spread: 0.38, chroma: 0) : .init(spread: 0.62, chroma: 0.72)
        }
        let elapsed = max(0, date.timeIntervalSince(startedAt))
        let baseSpread = 0.12 + 0.72 * (1 - exp(-elapsed / 48))
        guard let contentStartedAt else { return .init(spread: baseSpread, chroma: 0) }
        let contentElapsed = max(0, date.timeIntervalSince(contentStartedAt))
        return .init(
            spread: baseSpread + (0.90 - baseSpread) * (1 - exp(-contentElapsed / 8)),
            chroma: 0.92 * (1 - exp(-contentElapsed / 4.5))
        )
    }
}

struct RecipeInkBloomPlateView: View {
    let plate: RecipeOrganizingPlateSpec
    let phase: OrganizingPlateBloomPhase
    let isActive: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var pausesClock: Bool { !isActive || reduceMotion }

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            RecipeOrganizingPlateArtwork(assetName: plate.vesselAssetName)
                .frame(width: side, height: side)
                .overlay {
                    if case .monochrome = phase {
                        EmptyView()
                    } else {
                        pattern(subjectSide: side / (1 + 2 * StickerStyle.paddingFraction))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }

    private func pattern(subjectSide: CGFloat) -> some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: pausesClock)) { context in
            let state = phase.state(at: context.date, reduceMotion: reduceMotion)
            let time = pausesClock ? 0 : context.date.timeIntervalSinceReferenceDate
                .truncatingRemainder(dividingBy: 3_600)
            Image(plate.patternAssetName)
                .resizable()
                .scaledToFit()
                .frame(width: subjectSide, height: subjectSide)
                .colorEffect(
                    ShaderLibrary.inkBloomReveal(
                        .float2(CGSize(width: subjectSide, height: subjectSide)),
                        .float(time),
                        .float(state.spread),
                        .float(state.chroma),
                        .float(0.18),
                        .float(pausesClock ? 1 : 0)
                    ),
                    isEnabled: state.spread < 0.995 || state.chroma < 0.995
                )
        }
    }
}

private struct RecipeOrganizingPlateArtwork: View {
    let assetName: String

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            let subjectSide = side / (1 + 2 * StickerStyle.paddingFraction)
            StickerView(
                size: CGSize(width: side, height: side),
                appearance: .foodDieCut,
                cacheKey: "recipe-organizing-plate-\(assetName)"
            ) {
                Image(assetName)
                    .resizable()
                    .scaledToFit()
                    .frame(width: subjectSide, height: subjectSide)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

private struct RecipeAwaitingCookingTag: View {
    @Environment(\.locale) private var locale

    var body: some View {
        let label = String(localized: "recipeLibrary.plate.awaitingCooking", defaultValue: "待掌勺", locale: locale)
        let glyphs = Array(label)
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            let scale = side / 136
            let plateRadius = (side / (1 + 2 * StickerStyle.paddingFraction)) / 2
            let radius = plateRadius - 1 * scale
            let step = min(12.5 / 54, (.pi / 3.2) / Double(max(glyphs.count - 1, 1)))
            let centerAngle = Double.pi / 4
            let startAngle = centerAngle + step * Double(max(glyphs.count - 1, 0)) / 2
            let fontSize = min(11, CGFloat(step) * 54 * 0.90) * scale

            StickerView(
                size: CGSize(width: side, height: side),
                ringWidth: 4.0 * scale,
                appearance: .labelDieCut,
                cacheKey: "recipe-awaiting-cooking-arc-\(label)"
            ) {
                ZStack {
                    ForEach(Array(glyphs.enumerated()), id: \.offset) { index, glyph in
                        if glyph != " " {
                            let angle = startAngle - step * Double(index)
                            Text(verbatim: String(glyph))
                                .font(QiShiTypography.font(.caption, locale: locale, scaledSize: fontSize))
                                .fontWeight(.semibold)
                                .foregroundStyle(QiShiColor.brandPrimary)
                                .fixedSize()
                                .rotationEffect(.radians(angle - .pi / 2))
                                .position(
                                    x: side / 2 + radius * CGFloat(cos(angle)),
                                    y: side / 2 + radius * CGFloat(sin(angle))
                                )
                        }
                    }
                }
                .frame(width: side, height: side)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: label))
    }
}

// MARK: - 状态卡

struct RecipeOrganizingDeckCardView: View {
    enum Mode {
        // stackIndex 使用界面序号，从 1 开始。
        case organizing(title: String?, subtitle: String?, status: String, pulses: Bool, bloom: OrganizingPlateBloomPhase, recipeID: UUID, stackIndex: Int, stackTotal: Int)
        case failed(
            recipeID: UUID,
            sourceText: String,
            reasonText: String,
            primaryActionTitle: LocalizedStringKey,
            stackRemainingCount: Int,
            onPrimaryAction: () -> Void,
            onEditSource: () -> Void,
            onDiscard: () -> Void
        )
    }

    let mode: Mode
    let isSectionActive: Bool

    @Environment(\.locale) private var locale
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pendingDiscard: (source: String, action: () -> Void)?
    @State private var confirmsDiscard = false

    private var isActive: Bool { isSectionActive && scenePhase == .active }
    private var allowsMotion: Bool { isActive && !reduceMotion }

    var body: some View {
        card(for: mode)
            .confirmationDialog(
                String(localized: "recipeGeneration.card.discardConfirmTitle", defaultValue: "放弃此次食谱整理？", locale: locale),
                isPresented: $confirmsDiscard,
                titleVisibility: .visible,
                presenting: pendingDiscard
            ) { discard in
                Button(role: .destructive) {
                    discard.action()
                    pendingDiscard = nil
                } label: {
                    Text(verbatim: String(localized: "recipeGeneration.card.discard", defaultValue: "放弃此次食谱整理", locale: locale))
                }
                Button("common.cancel", role: .cancel) { pendingDiscard = nil }
            } message: { discard in
                Text(verbatim: RecipeLibraryGenerationCardPresentation.discardMessage(source: discard.source, locale: locale))
            }
    }

    @ViewBuilder
    private func card(for mode: Mode) -> some View {
        switch mode {
        case let .organizing(title, subtitle, statusText, pulses, bloom, recipeID, index, total):
            cardShell(recipeID: recipeID, bloom: bloom, backCount: total - index) {
                VStack(alignment: .leading, spacing: QiShiSpacing.xSmall) {
                    ZStack(alignment: .leading) {
                        Text(verbatim: title ?? String(
                            localized: "recipeGeneration.card.organizingTitle", defaultValue: "新菜谱整理中", locale: locale
                        ))
                        .qiShiTypography(.recipeCardTitle)
                        .lineLimit(1)
                        .id(title)
                        .transition(allowsMotion ? AnyTransition(.blurReplace) : .identity)
                    }
                    .animation(QiShiMotion.emphasis(reduceMotion: !allowsMotion), value: title)

                    if let subtitle { caption(subtitle) }

                    HStack(spacing: QiShiSpacing.xxSmall) {
                        status(statusText, pulses: pulses, maxLines: 2)
                        Spacer(minLength: 0)
                        if total > 1 {
                            Text("\(max(1, min(index, total))) / \(total)")
                                .qiShiTypography(.metadata, lineSpacing: 0)
                                .foregroundStyle(QiShiColor.textSecondary)
                                .lineLimit(1)
                                .fixedSize()
                                .padding(.horizontal, QiShiSpacing.xSmall)
                                .padding(.vertical, QiShiSpacing.xxSmall)
                                .background(QiShiColor.surfaceSubtle, in: Capsule())
                        }
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
            }

        case let .failed(recipeID, source, reason, actionTitle, remaining, action, edit, discard):
            Button(action: edit) {
                cardShell(recipeID: recipeID, bloom: .monochrome, backCount: remaining - 1, plateSize: 96) {
                    VStack(alignment: .leading, spacing: QiShiSpacing.xSmall) {
                        failedHeading(count: remaining)
                            .padding(.trailing, QiShiTouchTarget.minimum - QiShiSpacing.xSmall)
                        caption("“\(RecipeLibraryGenerationCardPresentation.sourceExcerpt(source, limit: 80))”")
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                } footer: {
                    HStack(alignment: .bottom, spacing: QiShiSpacing.small) {
                        status(reason, pulses: false, maxLines: 2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        failedActionLabel(actionTitle)
                            .hidden()
                            .accessibilityHidden(true)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(Text("recipeGeneration.card.editSource"))
            .overlay(alignment: .topTrailing) {
                Menu {
                    Button(action: edit) {
                        Text(verbatim: String(localized: "recipeGeneration.card.editSource", defaultValue: "编辑", locale: locale))
                    }
                    Button(role: .destructive) {
                        pendingDiscard = (source, discard)
                        confirmsDiscard = true
                    } label: {
                        Text(verbatim: String(localized: "recipeGeneration.card.discard", defaultValue: "删除", locale: locale))
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .foregroundStyle(QiShiColor.textMuted)
                        .frame(width: QiShiTouchTarget.minimum, height: QiShiTouchTarget.minimum)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(Text(verbatim: String(
                    localized: "recipeGeneration.card.moreActions", defaultValue: "更多操作", locale: locale
                )))
                .padding(.top, QiShiSpacing.xLarge)
                .padding(.trailing, QiShiSpacing.xSmall)
            }
            .overlay(alignment: .bottomTrailing) {
                Button(action: action) { failedActionLabel(actionTitle) }
                .buttonStyle(.plain)
                .accessibilityIdentifier("recipe-organizing-primary-action")
                .padding(.horizontal, QiShiSpacing.medium)
                .padding(.bottom, QiShiSpacing.small + 2)
            }
        }
    }

    private func failedHeading(count: Int) -> some View {
        let title = Text("recipeGeneration.card.failedTitle")
            .qiShiTypography(.recipeCardTitle)
            .lineLimit(1)
        return ViewThatFits(in: .horizontal) {
            if count > 1 {
                let format = QiShiFormat.localizedString("recipeGeneration.card.failedCount", locale: locale)
                HStack(spacing: 0) {
                    title.fixedSize()
                    Spacer(minLength: QiShiSpacing.xxSmall)
                    Text(String(format: format, locale: locale, Int64(count)))
                        .qiShiTypography(.metadata, lineSpacing: 0)
                        .foregroundStyle(QiShiColor.textSecondary)
                        .fixedSize()
                }
            }
            title
        }
    }

    private func failedActionLabel(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .qiShiTypography(.caption, lineSpacing: 0)
            .fontWeight(.medium)
            .foregroundStyle(QiShiColor.textInverse)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, QiShiSpacing.small)
            .padding(.vertical, QiShiSpacing.xxSmall)
            .frame(minHeight: 30)
            .background(QiShiColor.brandPrimary, in: Capsule())
            .frame(minHeight: QiShiTouchTarget.minimum, alignment: .bottom)
            .contentShape(Rectangle())
    }

    private func cardShell<Copy: View, Footer: View>(
        recipeID: UUID,
        bloom: OrganizingPlateBloomPhase,
        backCount: Int,
        plateSize: CGFloat = 136,
        @ViewBuilder copy: () -> Copy,
        @ViewBuilder footer: () -> Footer = { EmptyView() }
    ) -> some View {
        VStack(alignment: .leading, spacing: QiShiSpacing.xSmall) {
            HStack(alignment: .top, spacing: QiShiSpacing.small) {
                RecipeInkBloomPlateView(
                    plate: RecipeOrganizingPlateCatalog.plate(for: recipeID),
                    phase: bloom,
                    isActive: isActive
                )
                .id(recipeID)
                .frame(width: plateSize, height: plateSize)
                .padding(.leading, -8)
                .padding(.top, 92 - plateSize)
                copy()
            }
            footer()
        }
        .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, QiShiSpacing.medium)
        .padding(.top, QiShiSpacing.medium)
        .padding(.bottom, QiShiSpacing.small + 2)
        .background {
            ZStack(alignment: .bottom) {
                ForEach((0..<min(2, max(0, backCount))).reversed(), id: \.self) { index in
                    cardSurface
                        .padding(.horizontal, CGFloat(index + 1) * QiShiSpacing.xSmall)
                        .offset(y: CGFloat(index + 1) * QiShiSpacing.xxSmall)
                }
                cardSurface
            }
            .accessibilityHidden(true)
        }
        .padding(.top, QiShiSpacing.large)
    }

    private var cardSurface: some View {
        let shape = RoundedRectangle(cornerRadius: QiShiRadius.card, style: .continuous)
        return shape
            .fill(QiShiColor.surfaceRaised)
            .overlay {
                shape.strokeBorder(QiShiColor.borderSubtle.opacity(0.55), lineWidth: QiShiBorder.hairline)
            }
            .qiShiShadow(.surfaceFloating)
    }

    private func caption(_ value: String) -> some View {
        Text(verbatim: value)
            .qiShiTypography(.caption, lineSpacing: 0)
            .foregroundStyle(QiShiColor.textSecondary)
            .lineLimit(1)
    }

    private func status(_ value: String, pulses: Bool = true, maxLines: Int = 1) -> some View {
        HStack(alignment: maxLines == 1 ? .center : .firstTextBaseline, spacing: QiShiSpacing.xxSmall) {
            let dot = Circle()
                .fill(QiShiColor.brandPrimary)
                .frame(width: 5, height: 5)
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 3 }
                .accessibilityHidden(true)
            if pulses && allowsMotion {
                dot.phaseAnimator([0.55, 0.88]) { dot, opacity in
                    dot.opacity(opacity)
                } animation: { _ in .easeInOut(duration: 1.2) }
            } else {
                dot.opacity(0.72)
            }
            Text(verbatim: value)
                .contentTransition(reduceMotion ? .identity : .opacity)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.3), value: value)
                .qiShiTypography(.caption, lineSpacing: 0)
                .foregroundStyle(QiShiColor.textSecondary)
                .lineLimit(maxLines)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

#Preview("食谱整理状态卡") {
    VStack(spacing: QiShiSpacing.large) {
        RecipeOrganizingDeckCardView(
            mode: .organizing(
                title: "葱爆牛肉", subtitle: "离开或关闭 App 也会继续整理", status: "后台整理中", pulses: true,
                bloom: .blooming(startedAt: .now, contentStartedAt: nil), recipeID: UUID(), stackIndex: 1, stackTotal: 3
            ),
            isSectionActive: true
        )
        RecipeOrganizingDeckCardView(
            mode: .failed(
                recipeID: UUID(), sourceText: "花生加热水浸泡后沥干。", reasonText: "网络断开",
                primaryActionTitle: "recipeGeneration.card.retryAll", stackRemainingCount: 2,
                onPrimaryAction: {}, onEditSource: {}, onDiscard: {}
            ),
            isSectionActive: true
        )
        RecipeEmptyPlateArtworkView(recipeID: UUID()).frame(width: 136, height: 136)
    }
    .padding(QiShiSpacing.regular)
    .background(QiShiColor.surfaceCanvas)
}
