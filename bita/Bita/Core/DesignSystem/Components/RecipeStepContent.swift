/**
 * [INPUT]: depends on Recipe from Core/Domain/Recipe; depends on RecipeStepPresentation and RecipeDisplayFormat from RecipeStepPresentation; depends on QiShiFlowLayout, QiShiIconView, QiShiColor, QiShiTypography, QiShiSpacing, QiShiBorder from Core/DesignSystem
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
                    ctx.stroke(pill, with: .color(borderColor), lineWidth: QiShiBorder.hairline)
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
    @Environment(\.qiShiReadingSize) private var readingSize

    private var validTimers: [Recipe.Timer] {
        timers.filter { $0.seconds > 0 }
    }

    var body: some View {
        let presentation = RecipeStepPresentation(details: details, usages: usages, timers: timers, locale: locale)
        VStack(alignment: .leading, spacing: QiShiSpacing.xSmall) {
            if inline {
                inlineContent(presentation)
                    .accessibilityLabel(inlineContent(presentation, usesTags: false))
                    .qiShiTypography(.body)
                    .fixedSize(horizontal: false, vertical: true)
                if separatesInlineTips && !tips.isEmpty {
                    RecipeTipList(tips: tips)
                }
            } else {
                if !title.isEmpty {
                    Text(title)
                        .qiShiTypography(emphasizesTitle ? .bodyEmphasized : .body)
                        .accessibilityAddTraits(.isHeader)
                }
                if showsUsageTags {
                    if !details.isEmpty || !presentation.unanchoredUsages.isEmpty {
                        renderedTaggedDetails(presentation)
                            .qiShiTypography(.body)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    if !details.isEmpty {
                        Text(attributed(presentation.segments))
                            .qiShiTypography(.body)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(Array(presentation.unanchoredUsages.enumerated()), id: \.offset) { _, usage in
                        Text(usage.name + " " + RecipeDisplayFormat.amount(usage.quantityValue, unit: usage.quantityUnit, modifier: usage.quantityModifier, locale: locale))
                            .qiShiTypography(.caption)
                            .foregroundStyle(QiShiColor.textSecondary)
                    }
                }
                if showsStepTimers {
                    if !validTimers.isEmpty {
                        stepTimerBadges(validTimers)
                            .padding(.top, 2)
                    }
                } else {
                    ForEach(Array(presentation.additionalTimers.enumerated()), id: \.offset) { _, timer in
                        VStack(alignment: .leading, spacing: QiShiSpacing.xxSmall) {
                            if !timer.label.isEmpty { Text(timer.label).qiShiTypography(.caption) }
                            Text(RecipeDisplayFormat.timer(timer, locale: locale))
                                .qiShiTypography(.quantity)
                        }
                        .foregroundStyle(QiShiColor.textSecondary)
                        .accessibilityElement(children: .combine)
                    }
                }
                RecipeTipList(tips: tips)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .tint(QiShiColor.textPrimary)
        .environment(\.openURL, OpenURLAction { url in
            guard let onTapUsage,
                  let usage = usages.first(where: { usageURL($0) == url }) else { return .systemAction }
            onTapUsage(usage)
            return .handled
        })
        .foregroundStyle(QiShiColor.textPrimary)
    }

    @ViewBuilder
    private func renderedTaggedDetails(_ presentation: RecipeStepPresentation) -> some View {
        if usesPillQuantityTags {
            ZStack(alignment: .leading) {
                taggedDetails(presentation)
                    .textRenderer(InlineQuantityPillRenderer(
                        fillColor: QiShiColor.surfaceSubtle,
                        borderColor: QiShiColor.borderSubtle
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
        QiShiFlowLayout(spacing: QiShiSpacing.xSmall) {
            ForEach(Array(timers.enumerated()), id: \.offset) { _, timer in
                let durationText = RecipeDisplayFormat.timer(timer, locale: locale)
                let labelText = timer.label.trimmingCharacters(in: .whitespacesAndNewlines)
                HStack(spacing: 5) {
                    QiShiIconView(
                        icon: .recipeTime,
                        size: 13,
                        isDecorative: true,
                        tint: QiShiColor.iconSecondary
                    )
                    if !labelText.isEmpty && labelText != durationText {
                        Text(labelText)
                            .qiShiTypography(.caption, lineSpacing: 0)
                            .foregroundStyle(QiShiColor.textSecondary)
                    }
                    Text(durationText)
                        .qiShiTypography(.caption, lineSpacing: 0)
                        .fontWeight(.medium)
                        .foregroundStyle(QiShiColor.textPrimary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(QiShiColor.surfaceSubtle.opacity(0.6), in: Capsule())
                .overlay {
                    Capsule()
                        .strokeBorder(QiShiColor.borderSubtle.opacity(0.6), lineWidth: QiShiBorder.hairline)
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
        URL(string: "youpu-use://edit?ingredientID=\(usage.ingredientID.uuidString)&useIndex=\(usage.useIndex)")
    }

    private func quantityTag(_ amount: String, usage: Recipe.IngredientUsage?) -> Text {
        // 不换行空格与窄不换行空格保证用量与单位作为整体换行，不拆出孤立空胶囊。
        let nonBreaking = amount.replacingOccurrences(of: " ", with: "\u{00A0}")
        let content = usesPillQuantityTags ? "\u{202F}\(nonBreaking)\u{202F}" : nonBreaking
        var attributedContent = AttributedString(content)
        if onTapUsage != nil, let usage {
            attributedContent.link = usageURL(usage)
            attributedContent.foregroundColor = usesPillQuantityTags ? QiShiColor.textPrimary : QiShiColor.textSecondary
        }
        let base = Text(attributedContent)
            .font(QiShiTypography.font(
                .caption,
                locale: locale,
                scaledSize: quantityFontSize * readingSize.multiplier(for: .caption)
            ))
            .foregroundColor(usesPillQuantityTags ? QiShiColor.textPrimary : QiShiColor.textSecondary)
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
    @Environment(\.qiShiReadingSize) private var readingSize

    var body: some View {
        ForEach(Array(tips.enumerated()), id: \.offset) { _, tip in
            HStack(alignment: .top, spacing: QiShiSpacing.xSmall) {
                QiShiIconView(
                    icon: .starFour,
                    size: iconSize * readingSize.multiplier(for: .callout),
                    isDecorative: true,
                    tint: QiShiColor.textSecondary
                )
                Text(tip)
                    .qiShiTypography(.callout)
                    .foregroundStyle(QiShiColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        }
    }
}
