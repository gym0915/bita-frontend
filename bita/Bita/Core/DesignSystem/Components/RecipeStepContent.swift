/**
 * [INPUT]: depends on Recipe from Core/Domain/Recipe; depends on RecipeStepPresentation and RecipeDisplayFormat from RecipeStepPresentation; depends on AppFlowLayout, AppIconView, AppColor, AppTypography, AppSpacing, AppBorder from Core/DesignSystem
 * [OUTPUT]: 提供 RecipeStepContent 和 RecipeTipList；用量回调可选。
 * [POS]: 详情页使用独立点击层保留自定义胶囊；灶单不传回调。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

private struct InlineQuantityPillAttribute: TextAttribute {}

private struct InlineQuantityPillRenderer: TextRenderer {
    let fillColor: Color
    let borderColor: Color

    var displayPadding: EdgeInsets {
        EdgeInsets(top: 2, leading: 3, bottom: 2, trailing: 3)
    }

    func draw(layout: Text.Layout, in ctx: inout GraphicsContext) {
        for line in layout {
            let runs = Array(line)
            var index = 0
            while index < runs.count {
                if runs[index][InlineQuantityPillAttribute.self] != nil {
                    var end = index + 1
                    var rect = runs[index].typographicBounds.rect
                    while end < runs.count, runs[end][InlineQuantityPillAttribute.self] != nil {
                        rect = rect.union(runs[end].typographicBounds.rect)
                        end += 1
                    }
                    let pill = Path(roundedRect: rect.insetBy(dx: -2, dy: -1.5), cornerRadius: 5, style: .continuous)
                    ctx.fill(pill, with: .color(fillColor))
                    ctx.stroke(pill, with: .color(borderColor), lineWidth: AppBorder.hairline)
                    for i in index..<end {
                        ctx.draw(runs[i])
                    }
                    index = end
                } else {
                    ctx.draw(runs[index])
                    index += 1
                }
            }
        }
    }
}

/// 详情与灶单共用步骤内容；仅详情页提供用量点击。
struct RecipeStepContent: View {
    let title: String
    let details: String
    let usages: [Recipe.IngredientUsage]
    let timers: [Recipe.Timer]
    let tips: [String]
    var highlights: [String] = []
    var inline = false
    var separatesInlineTips = false
    var showsUsageTags = false
    var emphasizesTitle = false
    var usesPillQuantityTags = false
    var showsStepTimers = false
    var onTapUsage: ((Recipe.IngredientUsage) -> Void)? = nil
    @ScaledMetric(relativeTo: .caption) private var quantityFontSize: CGFloat = 13
    @Environment(\.locale) private var locale
    @Environment(\.appReadingSize) private var readingSize

    private var validTimers: [Recipe.Timer] {
        timers.filter { $0.seconds > 0 }
    }

    var body: some View {
        let presentation = RecipeStepPresentation(details: details, usages: usages, timers: timers, locale: locale)
        VStack(alignment: .leading, spacing: AppSpacing.xSmall) {
            if inline {
                inlineContent(presentation)
                    .accessibilityLabel(inlineContent(presentation, usesTags: false))
                    .appTypography(.body)
                    .fixedSize(horizontal: false, vertical: true)
                if separatesInlineTips && !tips.isEmpty {
                    RecipeTipList(tips: tips)
                }
            } else {
                if !title.isEmpty {
                    Text(title)
                        .appTypography(emphasizesTitle ? .bodyEmphasized : .body)
                        .accessibilityAddTraits(.isHeader)
                }
                if showsUsageTags {
                    if !details.isEmpty || !presentation.unanchoredUsages.isEmpty {
                        renderedTaggedDetails(presentation)
                            .appTypography(.body)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    if !details.isEmpty {
                        Text(attributed(presentation.segments))
                            .appTypography(.body)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(Array(presentation.unanchoredUsages.enumerated()), id: \.offset) { _, usage in
                        Text(usage.name + " " + RecipeDisplayFormat.amount(usage.quantityValue, unit: usage.quantityUnit, modifier: usage.quantityModifier, locale: locale))
                            .appTypography(.caption)
                            .foregroundStyle(AppColor.textSecondary)
                    }
                }
                if showsStepTimers {
                    if !validTimers.isEmpty {
                        stepTimerBadges(validTimers)
                            .padding(.top, 2)
                    }
                } else {
                    ForEach(Array(presentation.additionalTimers.enumerated()), id: \.offset) { _, timer in
                        VStack(alignment: .leading, spacing: AppSpacing.xxSmall) {
                            if !timer.label.isEmpty { Text(timer.label).appTypography(.caption) }
                            Text(RecipeDisplayFormat.timer(timer, locale: locale))
                                .appTypography(.quantity)
                        }
                        .foregroundStyle(AppColor.textSecondary)
                        .accessibilityElement(children: .combine)
                    }
                }
                RecipeTipList(tips: tips)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .tint(AppColor.textPrimary)
        .environment(\.openURL, OpenURLAction { url in
            guard let onTapUsage,
                  let usage = usages.first(where: { usageURL($0) == url }) else { return .systemAction }
            onTapUsage(usage)
            return .handled
        })
        .foregroundStyle(AppColor.textPrimary)
    }

    @ViewBuilder
    private func renderedTaggedDetails(_ presentation: RecipeStepPresentation) -> some View {
        if usesPillQuantityTags {
            ZStack(alignment: .leading) {
                taggedDetails(presentation)
                    .textRenderer(InlineQuantityPillRenderer(
                        fillColor: AppColor.surfaceSubtle,
                        borderColor: AppColor.borderSubtle
                    ))
                    .accessibilityHidden(onTapUsage != nil)
                if onTapUsage != nil {
                    taggedDetails(presentation)
                        .opacity(0.001)
                }
            }
        } else {
            taggedDetails(presentation)
        }
    }

    private func stepTimerBadges(_ timers: [Recipe.Timer]) -> some View {
        AppFlowLayout(spacing: AppSpacing.xSmall) {
            ForEach(Array(timers.enumerated()), id: \.offset) { _, timer in
                let durationText = RecipeDisplayFormat.timer(timer, locale: locale)
                let labelText = timer.label.trimmingCharacters(in: .whitespacesAndNewlines)
                HStack(spacing: 5) {
                    AppIconView(
                        icon: .recipeTime,
                        size: 13,
                        isDecorative: true,
                        tint: AppColor.iconSecondary
                    )
                    if !labelText.isEmpty && labelText != durationText {
                        Text(labelText)
                            .appTypography(.caption, lineSpacing: 0)
                            .foregroundStyle(AppColor.textSecondary)
                    }
                    Text(durationText)
                        .appTypography(.caption, lineSpacing: 0)
                        .fontWeight(.medium)
                        .foregroundStyle(AppColor.textPrimary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(AppColor.surfaceSubtle.opacity(0.6), in: Capsule())
                .overlay {
                    Capsule()
                        .strokeBorder(AppColor.borderSubtle.opacity(0.6), lineWidth: AppBorder.hairline)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func inlineContent(_ presentation: RecipeStepPresentation, usesTags: Bool = true) -> Text {
        let heading = AttributedString(title)
        var result = Text(heading)
        if !title.isEmpty && !details.isEmpty { result = Text("\(result) ") }
        for segment in presentation.segments {
            if usesTags && showsUsageTags && segment.isQuantity {
                let amount = String(segment.text.dropFirst().dropLast())
                result = Text("\(result) \(quantityTag(amount, usage: segment.usage)) ")
            } else {
                result = Text("\(result)\(Text(attributed([segment])))")
            }
        }
        for usage in presentation.unanchoredUsages {
            let amount = usage.name + " " + RecipeDisplayFormat.amount(usage.quantityValue, unit: usage.quantityUnit, modifier: usage.quantityModifier, locale: locale)
            if usesTags && showsUsageTags {
                result = Text("\(result) \(quantityTag(amount, usage: usage)) ")
            } else {
                result = Text("\(result) \(amount)")
            }
        }
        for tip in separatesInlineTips ? [] : tips {
            let label = RecipeDisplayFormat.localized("recipeDetail.tipLabel", locale: locale)
            result = Text("\(result) \(label) \(tip)")
        }
        return result
    }

    private func taggedDetails(_ presentation: RecipeStepPresentation, usesTags: Bool = true) -> Text {
        var result = Text("")
        for segment in presentation.segments {
            if usesTags && segment.isQuantity {
                let amount = String(segment.text.dropFirst().dropLast())
                result = Text("\(result) \(quantityTag(amount, usage: segment.usage)) ")
            } else {
                result = Text("\(result)\(Text(attributed([segment])))")
            }
        }
        for usage in presentation.unanchoredUsages {
            let amount = usage.name + " " + RecipeDisplayFormat.amount(usage.quantityValue, unit: usage.quantityUnit, modifier: usage.quantityModifier, locale: locale)
            if usesTags {
                result = Text("\(result) \(quantityTag(amount, usage: usage)) ")
            } else {
                result = Text("\(result) \(amount)")
            }
        }
        return result
    }

    private func usageURL(_ usage: Recipe.IngredientUsage) -> URL? {
        URL(string: "recipe-use://edit?ingredientID=\(usage.ingredientID.uuidString)&useIndex=\(usage.useIndex)")
    }

    private func quantityTag(_ amount: String, usage: Recipe.IngredientUsage?) -> Text {
        // 不换行空格与窄不换行空格保证用量与单位作为整体换行，不拆出孤立空胶囊。
        let nonBreaking = amount.replacingOccurrences(of: " ", with: "\u{00A0}")
        let content = usesPillQuantityTags ? "\u{202F}\(nonBreaking)\u{202F}" : nonBreaking
        var attributedContent = AttributedString(content)
        if onTapUsage != nil, let usage {
            attributedContent.link = usageURL(usage)
            attributedContent.foregroundColor = usesPillQuantityTags ? AppColor.textPrimary : AppColor.textSecondary
        }
        let base = Text(attributedContent)
            .font(AppTypography.font(
                .caption,
                locale: locale,
                scaledSize: quantityFontSize * readingSize.multiplier(for: .caption)
            ))
            .foregroundColor(usesPillQuantityTags ? AppColor.textPrimary : AppColor.textSecondary)
        if usesPillQuantityTags {
            return base.customAttribute(InlineQuantityPillAttribute())
        }
        return base
    }

    private func attributed(_ segments: [RecipeStepPresentation.Segment]) -> AttributedString {
        var result = AttributedString()
        for segment in segments {
            let value = segment.isQuantity
                ? AttributedString(segment.text)
                : RecipeStepPresentation.highlightedText(segment.text, highlights: highlights)
            result += value
        }
        return result
    }
}

struct RecipeTipList: View {
    let tips: [String]
    @ScaledMetric(relativeTo: .callout) private var iconSize: CGFloat = 15
    @Environment(\.appReadingSize) private var readingSize

    var body: some View {
        ForEach(Array(tips.enumerated()), id: \.offset) { _, tip in
            HStack(alignment: .top, spacing: AppSpacing.xSmall) {
                AppIconView(
                    icon: .starFour,
                    size: iconSize * readingSize.multiplier(for: .callout),
                    isDecorative: true,
                    tint: AppColor.textSecondary
                )
                Text(tip)
                    .appTypography(.callout)
                    .foregroundStyle(AppColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        }
    }
}
