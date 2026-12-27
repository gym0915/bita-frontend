import SwiftUI

struct CookingStepTimerContent: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.appReadingSize) private var readingSize
    let details: String
    let timers: [Recipe.Timer]
    let highlights: [String]
    let keyPrefix: String
    let destination: CookingCountdownStore.Destination
    let store: CookingCountdownStore
    @ScaledMetric(relativeTo: .body) private var baseControlHeight: CGFloat = 28

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.xSmall) {
            ForEach(Array(CookingTimerSentence.make(details: details, timers: timers).enumerated()), id: \.offset) { _, sentence in
                sentenceContent(sentence)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func sentenceContent(_ sentence: CookingTimerSentence) -> some View {
        if sentence.timerIndices.isEmpty {
            sentenceText(sentence.text)
        } else if sentence.text.isEmpty {
            timerControls(sentence.timerIndices)
        } else {
            let tokens = CookingTimerFlowLayout.tokens(for: sentence.text)
            let highlightedTokens = RecipeStepPresentation.highlightedTokens(
                tokens,
                sourceText: sentence.text,
                highlights: highlights
            )
            CookingTimerFlowLayout(
                controlSpacing: AppSpacing.xSmall,
                lineSpacing: AppTypography.multilineLineSpacing
            ) {
                ForEach(Array(highlightedTokens.enumerated()), id: \.offset) { index, token in
                    Text(token)
                        .appTypography(.body)
                        .accessibilityLabel(index == 0 ? Text(sentence.text) : Text(""))
                        .accessibilityHidden(index != 0)
                }
                timerControls(sentence.timerIndices)
            }
        }
    }

    private func sentenceText(_ text: String) -> some View {
        Text(RecipeStepPresentation.highlightedText(text, highlights: highlights))
            .appTypography(.body)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func timerControls(_ indices: [Int]) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: AppSpacing.xSmall) {
                ForEach(indices, id: \.self) { index in
                    timerControl(timers[index], index: index)
                }
            }
            VStack(alignment: .leading, spacing: AppSpacing.xSmall) {
                ForEach(indices, id: \.self) { index in
                    timerControl(timers[index], index: index)
                }
            }
        }
    }

    private func timerControl(_ timer: Recipe.Timer, index: Int) -> some View {
        let key = "\(keyPrefix)-\(index)"
        let controlHeight = baseControlHeight * readingSize.multiplier(for: .callout)
        return TimelineView(.periodic(from: .now, by: 1)) { timeline in
            let entry = store.entries[key]
            let remaining = min(
                TimeInterval(timer.seconds),
                entry?.remaining(at: timeline.date) ?? TimeInterval(timer.seconds)
            )
            let seconds = Int(ceil(remaining))
            let isRunning = entry?.deadline != nil && seconds > 0
            let isComplete = entry != nil && seconds == 0
            let actionKey = isRunning ? "cookingList.timer.pause" :
                entry == nil ? "cookingList.timer.start" :
                isComplete ? "cookingList.timer.restart" : "cookingList.timer.resume"

            let isWarmHighlight = entry == nil || isRunning
            let capsuleFill = isWarmHighlight
                ? AppColor.brandPrimary.opacity(0.08)
                : AppColor.surfaceSubtle
            let capsuleBorder = isWarmHighlight
                ? AppColor.brandPrimary.opacity(isRunning ? 0.38 : 0.22)
                : AppColor.borderSubtle

            HStack(spacing: 0) {
                if entry == nil {
                    Button {
                        Task {
                            await store.toggleAlarm(key, duration: timer.seconds, label: timer.label,
                                                    destination: destination)
                        }
                    } label: {
                        HStack(spacing: AppSpacing.xxSmall) {
                            AppIconView(icon: .recipeTime, size: controlHeight * 0.54,
                                          isDecorative: true, tint: AppColor.brandPrimary)
                            Text(clockText(timer.seconds))
                                .monospacedDigit()
                                .appTypography(.callout, lineSpacing: 0)
                                .fontWeight(.medium)
                                .foregroundStyle(AppColor.brandPrimary)
                        }
                        .padding(.horizontal, AppSpacing.small)
                        .frame(height: controlHeight)
                        .transition(.opacity.combined(with: .scale(scale: 0.88)))
                    }
                    .buttonStyle(.plain)
                    .contentShape(Capsule().inset(by: -8))
                    .accessibilityLabel(Text("cookingList.timer.start"))
                    .accessibilityValue(Text(clockText(timer.seconds)))
                    .accessibilityIdentifier("cooking-timer-\(key)")
                    .disabled(store.pendingKeys.contains(key))
                } else {
                    Button {
                        Task {
                            await store.cancelAlarm(key)
                        }
                    } label: {
                        Label {
                            Text("cookingList.timer.close")
                        } icon: {
                            AppIconView(icon: .close, size: controlHeight * 0.5, isDecorative: true,
                                          tint: AppColor.textPrimary)
                        }
                        .labelStyle(.iconOnly)
                        .frame(width: controlHeight, height: controlHeight)
                    }
                    .buttonStyle(.plain)
                    .contentShape(Rectangle().inset(by: -8))
                    .accessibilityLabel(Text("cookingList.timer.close"))
                    .accessibilityIdentifier("cooking-timer-close-\(key)")
                    .transition(.opacity.combined(with: .move(edge: .trailing)))
                    .disabled(store.pendingKeys.contains(key))

                    timerDivider

                    Button {
                        Task {
                            await store.toggleAlarm(key, duration: timer.seconds, label: timer.label,
                                                    destination: destination)
                        }
                    } label: {
                        Text(clockText(seconds))
                            .monospacedDigit()
                            .appTypography(.callout, lineSpacing: 0)
                            .fontWeight(isRunning ? .medium : .regular)
                            .foregroundStyle(isRunning ? AppColor.brandPrimary : AppColor.textPrimary)
                            .padding(.horizontal, AppSpacing.small)
                            .frame(height: controlHeight)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .contentShape(Rectangle().inset(by: -8))
                    .accessibilityLabel(Text(LocalizedStringKey(actionKey)))
                    .accessibilityValue(Text(clockText(seconds)))
                    .accessibilityIdentifier("cooking-timer-\(key)")
                    .transition(.opacity.combined(with: .scale(scale: 0.92, anchor: .leading)))
                    .disabled(store.pendingKeys.contains(key))

                    timerDivider

                    Button {
                        Task {
                            await store.restartAlarm(key, duration: timer.seconds, label: timer.label,
                                                     destination: destination)
                        }
                    } label: {
                        Label {
                            Text("cookingList.timer.reset")
                        } icon: {
                            AppIconView(icon: .timerReset, size: controlHeight * 0.5, isDecorative: true,
                                          tint: AppColor.textSecondary)
                        }
                        .labelStyle(.iconOnly)
                        .frame(width: controlHeight, height: controlHeight)
                    }
                    .buttonStyle(.plain)
                    .contentShape(Rectangle().inset(by: -8))
                    .accessibilityLabel(Text("cookingList.timer.reset"))
                    .accessibilityIdentifier("cooking-timer-reset-\(key)")
                    .transition(.opacity.combined(with: .move(edge: .leading)))
                    .disabled(store.pendingKeys.contains(key))
                }
            }
            .fixedSize(horizontal: true, vertical: false)
            .frame(height: controlHeight)
            .background(capsuleFill, in: Capsule())
            .overlay {
                Capsule().stroke(capsuleBorder, lineWidth: AppBorder.standard)
            }
            .animation(AppMotion.emphasis(reduceMotion: reduceMotion), value: entry != nil)
        }
    }

    private var timerDivider: some View {
        Rectangle()
            .fill(AppColor.borderSubtle)
            .frame(width: AppBorder.hairline,
                   height: baseControlHeight * readingSize.multiplier(for: .callout) * 0.58)
            .accessibilityHidden(true)
            .transition(.opacity)
    }

    private func clockText(_ seconds: Int) -> String {
        let hours = seconds / 3_600
        let minutes = (seconds % 3_600) / 60
        let remainder = seconds % 60
        if hours > 0 {
            return String(format: "%02d:%02d:%02d", hours, minutes, remainder)
        }
        return String(format: "%02d:%02d", minutes, remainder)
    }
}
