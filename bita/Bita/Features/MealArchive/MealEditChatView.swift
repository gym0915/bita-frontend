/**
 * [INPUT]: 依赖共享缩放转场。依赖 SwiftUI、食记营养快照、编辑结果和语音状态。
 * [OUTPUT]: 提供编辑状态模型、营养对比、即时语音输入、进度条倒计时胶囊、上滑取消反馈和无变更提示。
 * [POS]: 食记详情使用语音按钮提交分量调整。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI
import AVFoundation

struct MealEditChatItem: Identifiable, Equatable {
    enum Status: Equatable {
        case processing
        case completed
        case failed
    }

    let id: UUID
    let userText: String
    let sentAt: Date
    let repliedAt: Date?
    struct Feedback: Equatable {
        let text: String
        let isWarning: Bool

        static func rows(from result: MealEditResult) -> [Feedback] {
            let active = result.changes.filter { $0.status != "keep" }
            let foodDeletes = active.filter { $0.ingredientID == nil && $0.status == "delete" }
            let foodAdds = active.filter { $0.ingredientID == nil && $0.status == "add" }
            var merged: [Feedback] = []
            var consumedIndexes = Set<Int>()
            if foodDeletes.count == foodAdds.count && !foodDeletes.isEmpty {
                for (deleted, added) in zip(foodDeletes, foodAdds) {
                    let beforeText = (deleted.before ?? deleted.displayText).trimmingCharacters(in: .whitespacesAndNewlines)
                    let afterText = added.after.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !beforeText.isEmpty && !afterText.isEmpty {
                        merged.append(Feedback(text: "\(beforeText) → \(afterText)", isWarning: false))
                        if let i = active.firstIndex(where: { $0 == deleted }) { consumedIndexes.insert(i) }
                        if let j = active.firstIndex(where: { $0 == added }) { consumedIndexes.insert(j) }
                    }
                }
            }
            var shown = Set(merged.map(\.text))
            var completed = merged
            for (index, change) in active.enumerated() where !consumedIndexes.contains(index) {
                let text = change.displayText.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty, shown.insert(text).inserted else { continue }
                completed.append(Feedback(text: text, isWarning: false))
            }
            return completed + result.unresolved.map { Feedback(text: $0, isWarning: true) }
        }
    }

    static func verifiedFeedback(before: MealNutritionSnapshot, after: MealNutritionSnapshot, unresolved: [String]) -> [Feedback] {
        func grams(_ value: Double?) -> String {
            value.map { " \($0.formatted(.number.precision(.fractionLength(0)))) g" } ?? ""
        }
        func foodLabel(_ food: MealNutritionSnapshot.Food) -> String {
            (food.quantityText ?? "") + food.name
        }
        func ingredientLabel(_ ingredient: MealNutritionSnapshot.Ingredient) -> String {
            ingredient.name + grams(ingredient.estimatedEatenGrams)
        }
        let addedFoods = after.foods.filter { current in
            !current.isDeleted && !before.foods.contains(where: { $0.id == current.id })
        }
        let removedFoods = after.foods.compactMap { current -> MealNutritionSnapshot.Food? in
            guard let old = before.foods.first(where: { $0.id == current.id }),
                  !old.isDeleted, current.isDeleted else { return nil }
            return old
        }
        let isSingleReplacement = removedFoods.count == 1 && addedFoods.count == 1
        var rows: [Feedback] = []
        if isSingleReplacement {
            rows.append(Feedback(text: "\(foodLabel(removedFoods[0])) → \(foodLabel(addedFoods[0]))", isWarning: false))
        } else if before.name != after.name {
            rows.append(Feedback(text: "\(before.name) → \(after.name)", isWarning: false))
        }
        for current in after.foods {
            guard let old = before.foods.first(where: { $0.id == current.id }) else {
                if !current.isDeleted && !isSingleReplacement {
                    rows.append(Feedback(text: String(localized: "mealEdit.addedPrefix") + foodLabel(current), isWarning: false))
                }
                continue
            }
            guard old != current else { continue }
            let foodChanged = old.name != current.name || old.quantityText != current.quantityText ||
                old.eaten != current.eaten || old.isDeleted != current.isDeleted
            if foodChanged {
                if current.isDeleted && isSingleReplacement { continue }
                let text: String
                if current.isDeleted {
                    text = String(localized: "mealEdit.removedPrefix") + old.name
                } else if !current.eaten {
                    text = current.name + String(localized: "mealEdit.notEatenSuffix")
                } else {
                    text = "\(foodLabel(old)) → \(foodLabel(current))"
                }
                rows.append(Feedback(text: text, isWarning: false))
            }
            for ingredient in current.eaten && !current.isDeleted ? current.ingredients : [] {
                guard let previous = old.ingredients.first(where: { $0.id == ingredient.id }) else {
                    if !ingredient.isDeleted {
                        rows.append(Feedback(text: String(localized: "mealEdit.addedPrefix") + ingredientLabel(ingredient), isWarning: false))
                    }
                    continue
                }
                guard previous.name != ingredient.name || previous.estimatedEatenGrams != ingredient.estimatedEatenGrams ||
                    previous.eaten != ingredient.eaten || previous.isDeleted != ingredient.isDeleted else { continue }
                let text: String
                if ingredient.isDeleted {
                    text = String(localized: "mealEdit.removedPrefix") + previous.name
                } else if !ingredient.eaten {
                    text = ingredient.name + String(localized: "mealEdit.notEatenSuffix")
                } else {
                    text = "\(ingredientLabel(previous)) → \(ingredientLabel(ingredient))"
                }
                rows.append(Feedback(text: text, isWarning: false))
            }
            if !foodChanged && old.ingredients == current.ingredients &&
                (old.estimatedEatenGrams != current.estimatedEatenGrams || old.nutrition != current.nutrition) {
                let text = old.estimatedEatenGrams != current.estimatedEatenGrams
                    ? "\(old.name)\(grams(old.estimatedEatenGrams)) → \(current.name)\(grams(current.estimatedEatenGrams))"
                    : current.name + String(localized: "mealEdit.updatedSuffix")
                rows.append(Feedback(text: text, isWarning: false))
            }
        }
        return rows + unresolved.map { Feedback(text: $0, isWarning: true) }
    }

    let feedback: [Feedback]
    let nutritionUpdate: MealNutritionUpdate?
    let status: Status
    let canRetry: Bool
    let failureMessage: String?
    let outcome: String
    var needsFollowUp: Bool = false

    var unchangedToast: String {
        let text = feedback.first?.text.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return text.isEmpty ? "未识别到分量调整信息" : text
    }
}

struct MealNutritionUpdate: Equatable {
    struct Totals: Equatable {
        let energy: Double?
        let protein: Double?
        let fat: Double?
        let carbs: Double?
        let fiber: Double?
        let isPartial: Bool

        init(snapshot: MealNutritionSnapshot) {
            let foods = snapshot.foods.filter { !$0.isDeleted && $0.eaten }
            func total(_ values: [Double?]) -> Double? {
                if values.isEmpty { return 0 }
                let known = values.compactMap { $0 }
                return known.isEmpty ? nil : known.reduce(0, +)
            }
            energy = total(foods.map { $0.nutrition.energyKcal })
            protein = total(foods.map { $0.nutrition.proteinG })
            fat = total(foods.map { $0.nutrition.fatG })
            carbs = total(foods.map { $0.nutrition.carbsG })
            fiber = total(foods.map { $0.nutrition.fiberG })
            isPartial = foods.contains { food in
                [food.nutrition.energyKcal, food.nutrition.proteinG, food.nutrition.fatG,
                 food.nutrition.carbsG, food.nutrition.fiberG].contains { $0 == nil }
            }
        }
    }

    private struct IngredientConsumption: Equatable {
        let id: UUID
        let name: String
        let eaten: Bool
        let isDeleted: Bool
        let grams: Double?
    }

    private struct FoodConsumption: Equatable {
        let id: UUID
        let name: String
        let quantity: String?
        let eaten: Bool
        let isDeleted: Bool
        let grams: Double?
        let ingredients: [IngredientConsumption]
    }

    private static func consumption(in snapshot: MealNutritionSnapshot) -> [FoodConsumption] {
        snapshot.foods.map { food in
            FoodConsumption(id: food.id, name: food.name, quantity: food.quantityText, eaten: food.eaten, isDeleted: food.isDeleted,
                            grams: food.estimatedEatenGrams,
                            ingredients: food.ingredients.map { ingredient in
                IngredientConsumption(id: ingredient.id, name: ingredient.name, eaten: ingredient.eaten,
                                      isDeleted: ingredient.isDeleted, grams: ingredient.estimatedEatenGrams)
            })
        }
    }

    let totals: Totals

    init?(before: MealNutritionSnapshot, after: MealNutritionSnapshot) {
        let previous = Totals(snapshot: before)
        let current = Totals(snapshot: after)
        guard previous != current || Self.consumption(in: before) != Self.consumption(in: after) else { return nil }
        totals = current
    }
}

/// 食记修改输入与反馈。消息和保存由调用方负责。
struct MealEditComposer: View {
    let isCorrection: Bool
    let isProcessing: Bool
    let items: [MealEditChatItem]
    let onSubmit: (String) -> Bool
    let onCamera: () -> Void
    let cameraPresentationNamespace: Namespace.ID
    @Binding var liveTranscript: MealRecordingFeedback?
    @StateObject private var voice = MealVoiceInputController()
    @State private var tracking = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var recording: Bool { voice.state == .recording }

    private var isCountdownUrgent: Bool {
        voice.secondsRemaining <= 5
    }

    private func recordingProgress(at date: Date) -> CGFloat {
        let total = Double(voice.maxDuration)
        guard total > 0 else { return 0 }
        if reduceMotion {
            return CGFloat(min(1, max(0, Double(voice.maxDuration - voice.secondsRemaining) / total)))
        }
        guard let startedAt = voice.recordingStartedAt else { return 0 }
        return CGFloat(min(1, max(0, date.timeIntervalSince(startedAt) / total)))
    }

    private var recordingProgressCapsule: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: reduceMotion || voice.cancelling)) { context in
            let progress = recordingProgress(at: context.date)
            ZStack {
                Capsule()
                    .fill(Color.black.opacity(voice.cancelling ? 0.34 : 0.28))
                Capsule()
                    .fill(
                        voice.cancelling
                            ? AppColor.statusError.opacity(0.28)
                            : AppColor.brandPrimary.opacity(0.45)
                    )
                GeometryReader { proxy in
                    Rectangle()
                        .fill(
                            isCountdownUrgent
                                ? AppColor.statusWarning.opacity(0.92)
                                : AppColor.brandPrimary
                        )
                        .overlay(Color.white.opacity(isCountdownUrgent ? 0.08 : 0.14))
                        .frame(width: max(0, proxy.size.width * progress), alignment: .leading)
                        .opacity(voice.cancelling ? 0.16 : 1)
                }
                .clipShape(Capsule())
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: isCountdownUrgent)

                Capsule()
                    .strokeBorder(.white.opacity(0.18), lineWidth: 1)

                Group {
                    if voice.cancelling {
                        Image(systemName: "xmark")
                            .font(.title2.weight(.medium))
                    } else if voice.secondsRemaining <= MealVoiceInputController.countdownHapticThreshold {
                        Text("还可说 \(voice.secondsRemaining) 秒")
                            .font(.body.weight(.semibold))
                            .monospacedDigit()
                            .contentTransition(.numericText(countsDown: true))
                            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: voice.secondsRemaining)
                    } else {
                        Text("松开发送")
                            .font(.body.weight(.semibold))
                    }
                }
                .foregroundStyle(AppColor.textInverse)
            }
        }
    }

    private var recordingFeedback: MealRecordingFeedback? {
        guard recording else { return nil }
        return MealRecordingFeedback(text: voice.text, cancelling: voice.cancelling)
    }

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 8) {
                ZStack {
                    if recording {
                        recordingProgressCapsule
                    } else {
                        HStack(spacing: 8) {
                            if isProcessing || voice.state == .finishing {
                                ProgressView().controlSize(.small)
                                Text("正在更新数据…")
                            } else if voice.state == .preparing {
                                ProgressView().controlSize(.small)
                                Text("正在准备语音模型…")
                            } else {
                                AppIconView(icon: .microphone, size: AppIconSize.medium, isDecorative: true)
                                    .foregroundStyle(AppColor.brandPrimary)
                                Text(isCorrection ? "按住说这是什么" : "按住说分量")
                            }
                        }
                        .appTypography(.body)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .appNavigationCapsuleSurface(interactive: true)
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: recording ? 60 : 56)
                .contentShape(Capsule())
                .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                    .onChanged { value in
                        if !tracking {
                            tracking = true
                            if !isProcessing {
                                voice.toast = nil
                                voice.press()
                            }
                        }
                        voice.drag(value.translation.height)
                    }
                    .onEnded { value in
                        tracking = false
                        voice.drag(value.translation.height)
                        voice.release()
                    })
                if !recording {
                    AppCircularNavigationControl {
                        Button(action: onCamera) {
                            AppIconView(icon: .capture, size: AppIconSize.medium, isDecorative: true)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text("action.mealCapture"))
                        .accessibilityIdentifier("meal-edit-camera")
                    }
                    .zoomTransitionSource(in: cameraPresentationNamespace)
                    .transition(.opacity)
                }
            }
        }
        .animation(reduceMotion ? nil : .spring(duration: 0.25, bounce: 0.08), value: recording)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: voice.cancelling)
        .padding(.horizontal, AppSpacing.regular)
        .padding(.vertical, AppSpacing.xSmall)
        .background {
            if !recording {
                Color.clear.appBottomBarBackdrop()
            }
        }
        .onChange(of: recordingFeedback) { _, feedback in
            liveTranscript = feedback
        }
        .overlay(alignment: .top) {
            if let toast = voice.toast {
                Text(toast).font(.caption)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.1)
                    .padding(10)
                    .background(.regularMaterial, in: Capsule()).offset(y: -55)
                    .task(id: toast) {
                        try? await Task.sleep(for: .seconds(2))
                        if voice.toast == toast { voice.toast = nil }
                    }
            }
        }
        .onChange(of: items) { previous, current in
            guard previous.contains(where: { $0.status == .processing }),
                  !current.contains(where: { $0.status == .processing }),
                  let item = current.last else { return }
            switch item.outcome {
            case "succeeded": voice.toast = "已更新分量记录"
            case "unchanged": voice.toast = item.unchangedToast
            case "failed": voice.toast = item.failureMessage ?? "服务繁忙，请稍后重试"
            default: break
            }
        }
        .onAppear {
            voice.onSubmit = { [weak voice] text in if !onSubmit(text) { voice?.toast = "服务繁忙，请稍后重试" } }
            voice.prewarm()
        }
        .onDisappear { liveTranscript = nil; voice.cancel() }
        .onChange(of: scenePhase) { _, phase in if phase != .active { voice.cancel() } }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { _ in voice.cancel() }
        .alert("需要麦克风权限才能通过语音调整分量", isPresented: $voice.showSettings) {
            Button("去设置") { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } }
            Button("取消", role: .cancel) { }
        }
    }
}

/// 食记详情页的极简语音调整记录（仅展示用户原话与右侧状态/重试）。
struct MealAdjustmentLogView: View {
    let items: [MealEditChatItem]
    let onRetry: (UUID) -> Void

    private var visibleItems: [MealEditChatItem] {
        items.filter { item in
            let hasPrompt = !item.userText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            guard hasPrompt else { return false }
            switch item.status {
            case .processing, .completed:
                return true
            case .failed:
                return item.canRetry
            }
        }
    }

    var body: some View {
        if !visibleItems.isEmpty {
            VStack(alignment: .leading, spacing: AppSpacing.small) {
                Text("调整记录")
                    .appTypography(.caption)
                    .foregroundStyle(AppColor.textSecondary)

                VStack(alignment: .leading, spacing: AppSpacing.small) {
                    ForEach(visibleItems) { item in
                        let trimmedPrompt = item.userText.trimmingCharacters(in: .whitespacesAndNewlines)
                        HStack(alignment: .center, spacing: AppSpacing.small) {
                            Circle()
                                .fill(dotColor(for: item))
                                .frame(width: 5, height: 5)

                            Text(verbatim: "“\(trimmedPrompt)”")
                                .appTypography(.callout)
                                .foregroundStyle(AppColor.textPrimary)
                                .lineLimit(2)
                                .frame(maxWidth: .infinity, alignment: .leading)

                            trailingStatus(for: item)
                                .fixedSize()
                        }
                    }
                }
            }
            .padding(AppSpacing.regular)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AppColor.surfaceRaised)
            .clipShape(RoundedRectangle(cornerRadius: AppRadius.card))
            .appShadow(.surfaceFloating)
        }
    }

    private func dotColor(for item: MealEditChatItem) -> Color {
        switch item.status {
        case .failed:
            return AppColor.textSecondary.opacity(0.6)
        case .processing:
            return AppColor.brandPrimary.opacity(0.55)
        case .completed:
            return item.needsFollowUp ? AppColor.brandPrimary.opacity(0.85) : AppColor.textSecondary.opacity(0.65)
        }
    }

    @ViewBuilder
    private func trailingStatus(for item: MealEditChatItem) -> some View {
        switch item.status {
        case .processing:
            HStack(spacing: 4) {
                ProgressView()
                    .controlSize(.mini)
                Text("处理中")
                    .appTypography(.caption)
                    .foregroundStyle(AppColor.textSecondary)
            }
        case .failed:
            Button("重试") { onRetry(item.id) }
                .buttonStyle(.plain)
                .appTypography(.caption)
                .fontWeight(.medium)
                .foregroundStyle(AppColor.textPrimary)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(AppColor.surfaceSubtle, in: Capsule())
                .overlay(Capsule().strokeBorder(AppColor.borderSubtle, lineWidth: 1))
        case .completed:
            if item.needsFollowUp {
                Text("请确认")
                    .appTypography(.caption)
                    .fontWeight(.medium)
                    .foregroundStyle(AppColor.brandPrimary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(AppColor.brandPrimary.opacity(0.10), in: Capsule())
            } else {
                let darkGreen = Color(red: 0.16, green: 0.36, blue: 0.24)
                Text("已修改")
                    .appTypography(.caption)
                    .fontWeight(.medium)
                    .foregroundStyle(darkGreen)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(darkGreen.opacity(0.11), in: Capsule())
            }
        }
    }
}
