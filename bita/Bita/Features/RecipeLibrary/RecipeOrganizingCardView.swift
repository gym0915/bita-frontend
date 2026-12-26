/**
 * [INPUT]: 依赖 SwiftUI、图文整体模切、盘面目录、墨晕 Shader 和状态卡文案。
 * [OUTPUT]: 提供待掌勺盘面与任务卡。
 * [POS]: 整理卡用完整文本宽度显示阶段文案，右下角显示任务序号。失败卡底部为两行原因和重试按钮预留宽度。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

// MARK: - 盘面

struct RecipeEmptyPlateArtworkView: View {
    let recipeID: UUID
    var showsAwaitingTag = true
    var tagLocalizationKey: StaticString = "recipeLibrary.plate.awaitingCooking"
    var tagDefaultValue: String.LocalizationValue = "待掌勺"
    var tagScaleMultiplier: CGFloat = 1

    var body: some View {
        let asset = RecipeOrganizingPlateCatalog.plate(for: recipeID).compositeAssetName
        if showsAwaitingTag {
            RecipeOrganizingPlateArtwork(assetName: asset, appearance: .foodDieCut.withoutRim)
                .overlay {
                    RecipeAwaitingCookingTag(
                        localizationKey: tagLocalizationKey,
                        defaultValue: tagDefaultValue,
                        scaleMultiplier: tagScaleMultiplier
                    )
                }
                .combinedStickerContour()
        } else {
            RecipeOrganizingPlateArtwork(assetName: asset)
        }
    }
}

struct OrganizingPlateBloomState: Equatable {
    let spread: Double
    let chroma: Double
}

enum OrganizingPlateBloomPhase {
    case blank, monochrome
    // 直出任务没有灰纹起始时间。
    case blooming(startedAt: Date?, contentStartedAt: Date?)
    case completing(startedAt: Date?, contentStartedAt: Date?, completedAt: Date)

    static let completionDuration: TimeInterval = 1.25
    // 思考阶段灰纹的时间常数。低档思考约 40 秒，此时扩散量约 0.75。
    static let thinkingTimeConstant: TimeInterval = 30
    static let thinkingEaseIn: TimeInterval = 0.9

    private static func smoothstep(_ x: Double) -> Double {
        let t = min(1, max(0, x))
        return t * t * (3 - 2 * t)
    }

    private static func thinkingSpread(elapsed: TimeInterval) -> Double {
        let t = max(0, elapsed)
        return 0.93 * (1 - exp(-t / thinkingTimeConstant)) * smoothstep(t / thinkingEaseIn)
    }

    func state(at date: Date, reduceMotion: Bool) -> OrganizingPlateBloomState {
        switch self {
        case .blank: return .init(spread: 0, chroma: 0)
        case .monochrome: return .init(spread: 1, chroma: 0)
        case let .blooming(start, output):
            if reduceMotion { return .init(spread: 1, chroma: output == nil ? 0 : 0.72) }
            let gray = start.map { Self.thinkingSpread(elapsed: (output ?? date).timeIntervalSince($0)) } ?? 1
            guard let output else { return .init(spread: gray, chroma: 0) }
            let elapsed = max(0, date.timeIntervalSince(output))
            // 剩余灰纹越多，正文到达后补满越从容。
            let delay = start == nil ? 0 : 0.4 + 1.0 * (1 - gray)
            if elapsed == 0 { return .init(spread: gray, chroma: 0) }
            let fill = delay == 0 ? 1 : Self.smoothstep(elapsed / delay)
            return .init(spread: 1 - (1 - gray) * (1 - fill),
                         chroma: 0.93 * (1 - exp(-max(0, elapsed - delay) / 12)))
        case let .completing(start, output, end):
            if reduceMotion { return .init(spread: 1, chroma: 1) }
            let initial = Self.blooming(startedAt: start, contentStartedAt: output).state(at: end, reduceMotion: false)
            let elapsed = max(0, date.timeIntervalSince(end))
            if elapsed == 0 { return initial }
            let delay = 0.4 * (1 - initial.spread)
            let gray = delay == 0 ? 1 : 1 - (1 - initial.spread) * pow(max(0, 1 - elapsed / delay), 2)
            let t = min(1, max(0, (elapsed - delay) / (1.05 - delay)))
            return .init(spread: gray, chroma: initial.chroma + (1 - initial.chroma) * t * t * (3 - 2 * t))
        }
    }
}

struct RecipeInkBloomPlateView: View {
    let plate: RecipeOrganizingPlateSpec
    let phase: OrganizingPlateBloomPhase
    let isActive: Bool
    var recipeID: UUID?

    // 墨源种子按食谱 UUID 稳定取值，同一任务重启后布局不变。
    private var inkSeed: Float {
        guard let recipeID else { return 3.7 }
        let bytes = recipeID.uuid
        let folded = [bytes.0, bytes.3, bytes.6, bytes.9, bytes.12, bytes.15]
            .reduce(UInt32(17)) { $0 &* 31 &+ UInt32($1) }
        return Float(folded % 9_973) / 97.0
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var compositeVisible = false

    private var startsWithGray: Bool {
        switch phase {
        case .blooming(nil, _), .completing(nil, _, _), .monochrome: return true
        default: return false
        }
    }

    private var finishDate: Date? {
        if case let .completing(_, _, date) = phase { return date }
        return nil
    }

    private var pausesClock: Bool { !isActive || reduceMotion || compositeVisible }

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            RecipeOrganizingPlateArtwork(assetName: plate.vesselAssetName)
                .frame(width: side, height: side)
                .overlay {
                    if case .blank = phase {
                        EmptyView()
                    } else {
                        pattern(subjectSide: side / (1 + 2 * StickerStyle.paddingFraction))
                            .id(startsWithGray)
                            .transition(.opacity)
                    }
                }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.32), value: startsWithGray)
                .overlay {
                    if let finishDate {
                        RecipeOrganizingPlateArtwork(assetName: plate.compositeAssetName)
                            .opacity(compositeVisible ? 1 : 0)
                            .task(id: finishDate) {
                                let delay = reduceMotion ? 0 : max(0, finishDate.addingTimeInterval(1.05).timeIntervalSinceNow)
                                try? await Task.sleep(for: .seconds(delay))
                                guard !Task.isCancelled else { return }
                                withAnimation(reduceMotion ? nil : .linear(duration: 0.18)) { compositeVisible = true }
                            }
                            .onDisappear { compositeVisible = false }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }

    private func pattern(subjectSide: CGFloat) -> some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: pausesClock)) { context in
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
                        .float(1),
                        .float(pausesClock ? 1 : 0),
                        .float(inkSeed)
                    ),
                    isEnabled: state.spread < 0.995 || state.chroma < 0.995
                )
        }
    }
}

private struct RecipeOrganizingPlateArtwork: View {
    let assetName: String
    var appearance: StickerAppearance = .foodDieCut

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            let subjectSide = side / (1 + 2 * StickerStyle.paddingFraction)
            StickerView(
                size: CGSize(width: side, height: side),
                appearance: appearance,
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
    var localizationKey: StaticString = "recipeLibrary.plate.awaitingCooking"
    var defaultValue: String.LocalizationValue = "待掌勺"
    var scaleMultiplier: CGFloat = 1

    var body: some View {
        let label = String(localized: localizationKey, defaultValue: defaultValue, locale: locale)
        let glyphs = Array(label)
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            let scale = side / 136
            let textScale = scale * scaleMultiplier
            let plateRadius = (side / (1 + 2 * StickerStyle.paddingFraction)) / 2
            let radius = plateRadius - 1 * textScale
            let baseStep = min(12.5 / 54, (.pi / 3.2) / Double(max(glyphs.count - 1, 1)))
            let step = baseStep * Double(scaleMultiplier)
            let centerAngle = Double.pi / 4
            let startAngle = centerAngle + step * Double(max(glyphs.count - 1, 0)) / 2
            let fontSize = min(11, CGFloat(baseStep) * 54 * 0.90) * textScale

            StickerView(
                size: CGSize(width: side, height: side),
                ringWidth: 4.0 * textScale,
                appearance: .labelDieCut.withoutRim,
                cacheKey: "recipe-awaiting-cooking-arc-\(label)-\(Int((scaleMultiplier * 100).rounded()))"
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
        case organizing(title: String?, subtitle: String?, status: String, pulses: Bool, bloom: OrganizingPlateBloomPhase, recipeID: UUID, backCount: Int, activeCount: Int)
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
        case let .organizing(title, subtitle, statusText, pulses, bloom, recipeID, backCount, activeCount):
            cardShell(recipeID: recipeID, bloom: bloom, backCount: backCount) {
                VStack(alignment: .leading, spacing: QiShiSpacing.xSmall) {
                    ZStack(alignment: .leading) {
                        Text(verbatim: title ?? String(
                            localized: "recipeGeneration.card.organizingTitle", defaultValue: "新食谱整理中", locale: locale
                        ))
                        .qiShiTypography(.recipeCardTitle)
                        .lineLimit(1)
                        .id(title)
                        .transition(allowsMotion ? AnyTransition(.blurReplace) : .identity)
                    }
                    .animation(QiShiMotion.emphasis(reduceMotion: !allowsMotion), value: title)

                    if let subtitle { caption(subtitle) }

                    status(statusText, pulses: pulses, maxLines: 2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Spacer(minLength: 0)
                    HStack(spacing: 4) {
                        ForEach(0..<activeCount, id: \.self) { _ in
                            Circle()
                                .fill(QiShiColor.brandPrimary.opacity(0.72))
                                .frame(width: 5, height: 5)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 12, alignment: .trailing)
                    .accessibilityHidden(true)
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
                    isActive: isActive,
                    recipeID: recipeID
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
            .qiShiShadow(.recipeListCard)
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
                bloom: .blooming(startedAt: .now, contentStartedAt: nil), recipeID: UUID(), backCount: 2, activeCount: 3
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
