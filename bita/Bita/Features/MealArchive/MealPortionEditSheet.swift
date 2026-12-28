/**
 * [INPUT]: 依赖食物与食材快照、MealPortionStepPolicy、AppSession 和设计系统。
 * [OUTPUT]: 提供 MealPortionEditTarget 和半屏分量编辑器。确认时回传食用状态与克重。
 * [POS]: 食记详情持有编辑对象。抽屉在本地修改草稿，关闭时丢弃未确认变更。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI
import UIKit

struct MealPortionEditTarget: Identifiable {
    let food: MealNutritionSnapshot.Food
    let ingredient: MealNutritionSnapshot.Ingredient?

    var id: UUID { ingredient?.id ?? food.id }
    var name: String { ingredient?.name ?? food.name }
    var eaten: Bool { food.eaten && (ingredient?.eaten ?? true) }

    var reference: Double {
        let value = ingredient == nil ? food.estimatedGrams : ingredient?.estimatedRetainedGrams
        guard let value, value > 0 else { return 10 }
        return min(value, 50_000)
    }

    var grams: Double {
        let value = ingredient == nil ? food.estimatedEatenGrams : ingredient?.estimatedEatenGrams
        return value ?? reference
    }
}

struct MealPortionEditSheet: View {
    let target: MealPortionEditTarget
    let onConfirm: (Bool, Double) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppSession.self) private var session: AppSession?
    @Namespace private var segmentNamespace
    @State private var height: CGFloat = 460
    @State private var eaten: Bool
    @State private var grams: Double
    @State private var input = ""
    @State private var editing = false
    @State private var selection: TextSelection?
    @FocusState private var focused: Bool
    @State private var highlighted: Int?
    @State private var pulse: Task<Void, Never>?
    @State private var feedback = UISelectionFeedbackGenerator()

    private static let maximum = 50_000.0

    init(target: MealPortionEditTarget, onConfirm: @escaping (Bool, Double) -> Void) {
        self.target = target
        self.onConfirm = onConfirm
        _grams = State(initialValue: target.grams)
        _eaten = State(initialValue: target.eaten)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: AppSpacing.medium) {
                header
                status
                amount
                AppButton(role: .primary, background: .brand, action: confirm) {
                    Text("common.confirm")
                }
                .accessibilityIdentifier("meal-portion-confirm")
            }
            .foregroundStyle(AppColor.textPrimary)
            .padding(.horizontal, AppSpacing.large)
            .padding(.top, AppSpacing.large + AppSpacing.xxSmall)
            .padding(.bottom, AppSpacing.large)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0.rounded(.up) }
            .background { Color.clear.contentShape(Rectangle()).onTapGesture { commitInput() } }
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.immediately)
        .presentationDetents(typeSize.isAccessibilitySize || height > 560 ? [.medium, .large] : [.height(max(390, height))])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(AppRadius.sheet)
        .presentationBackground { AppPaperTextureBackground() }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("common.done", action: commitInput)
                    .fontWeight(.semibold)
                    .foregroundStyle(AppColor.brandPrimary)
            }
        }
        .onChange(of: focused) { _, isFocused in
            if isFocused {
                selection = TextSelection(range: input.startIndex..<input.endIndex)
            } else {
                commitInput()
            }
        }
        .onDisappear { pulse?.cancel() }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: AppSpacing.regular) {
            VStack(alignment: .leading, spacing: AppSpacing.xxSmall) {
                Text("mealPortion.title \(target.name)")
                    .font(AppTypography.numericSheetTitle)
                    .lineLimit(1).minimumScaleFactor(0.82)
                Group {
                    if target.ingredient != nil {
                        Text(verbatim: (target.food.quantityText ?? "") + target.food.name)
                    } else if let weight = target.food.estimatedEatenGrams ?? target.food.estimatedGrams {
                        Text("mealPortion.whole \(formatted(weight))")
                    } else {
                        Text("mealPortion.dish")
                    }
                }
                .appTypography(.caption)
                .foregroundStyle(AppColor.textSecondary)
                .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button { dismiss() } label: {
                AppIconView(icon: .close, size: AppIconSize.small, isDecorative: true, tint: AppColor.iconSecondary)
                    .frame(width: 32, height: 32)
                    .background(AppColor.surfaceSubtle, in: Circle())
                    .overlay { Circle().strokeBorder(AppColor.borderSubtle, lineWidth: AppBorder.hairline) }
                    .frame(width: AppTouchTarget.minimum, height: AppTouchTarget.minimum)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .offset(x: 6, y: -6)
            .accessibilityLabel("common.close")
        }
    }

    private var status: some View {
        VStack(alignment: .leading, spacing: AppSpacing.xSmall) {
            Text("mealPortion.status").appTypography(.caption).foregroundStyle(AppColor.textSecondary)
            HStack(spacing: 0) {
                segment(true)
                segment(false)
            }
            .padding(.horizontal, AppSpacing.xxSmall)
            .frame(height: 48)
            .background(AppColor.surfaceSubtle, in: Capsule())
            .overlay { Capsule().strokeBorder(AppColor.borderSubtle, lineWidth: AppBorder.hairline) }
            .animation(AppMotion.emphasis(reduceMotion: reduceMotion), value: eaten)
        }
    }

    private func segment(_ value: Bool) -> some View {
        let selected = value == eaten
        let color = value ? AppColor.brandPrimary : AppColor.textPrimary
        return Button {
            commitInput()
            guard eaten != value else { return }
            session?.emitFeedback(.selection)
            eaten = value
            if value && grams == 0 { grams = target.reference }
        } label: {
            HStack(spacing: 6) {
                if value && selected {
                    AppIconView(icon: .check, size: 14, isDecorative: true, tint: AppColor.brandPrimary)
                }
                Text(value ? "mealPortion.eaten" : "mealPortion.uneaten")
                    .appTypography(.buttonLabel)
                    .fontWeight(selected ? .semibold : .medium)
                    .foregroundStyle(selected ? color : AppColor.textSecondary)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 40)
            .background {
                if selected {
                    Capsule().fill(AppColor.surfaceRaised)
                        .overlay { Capsule().fill(AppColor.brandPrimary.opacity(value ? 0.11 : 0)) }
                        .overlay {
                            Capsule().strokeBorder(value ? AppColor.brandPrimary.opacity(0.28) : AppColor.borderSubtle,
                                                   lineWidth: value ? AppBorder.standard : AppBorder.hairline)
                        }
                        .appShadow(.recipeListCard)
                        .matchedGeometryEffect(id: "portion-eaten-segment", in: segmentNamespace)
                }
            }
            .frame(height: AppTouchTarget.minimum)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(value ? "meal-portion-status-eaten" : "meal-portion-status-uneaten")
    }

    private var amount: some View {
        VStack(alignment: .leading, spacing: AppSpacing.xSmall) {
            HStack {
                Text("mealPortion.amount").appTypography(.caption).foregroundStyle(AppColor.textSecondary)
                Spacer()
                if !eaten {
                    Text("mealPortion.restore")
                        .font(AppTypography.microLabel(weight: .regular))
                        .foregroundStyle(AppColor.textMuted)
                }
            }
            VStack(spacing: AppSpacing.small) {
                HStack(spacing: AppSpacing.xSmall) {
                    stepButton(increasing: false)
                    numericValue
                    stepButton(increasing: true)
                }
                .padding(18)
                .background(AppColor.reliefFace, in: RoundedRectangle(cornerRadius: AppRadius.card))
                .overlay {
                    RoundedRectangle(cornerRadius: AppRadius.card)
                        .strokeBorder(focused ? AppColor.brandPrimary.opacity(0.55) : AppColor.borderSubtle,
                                      lineWidth: focused ? 1.5 : AppBorder.standard)
                }
                .animation(AppMotion.feedback(reduceMotion: reduceMotion), value: focused)
                HStack(spacing: AppSpacing.xSmall) {
                    ForEach(MealPortionStepPolicy.chips(target.grams > 0 ? target.grams : target.reference), id: \.self) { delta in
                        chip(delta)
                    }
                }
            }
            .opacity(eaten ? 1 : 0.42)
            .disabled(!eaten)
            .allowsHitTesting(eaten)
        }
        .animation(AppMotion.transition(reduceMotion: reduceMotion), value: eaten)
    }

    private var numericValue: some View {
        VStack(spacing: AppSpacing.xxSmall) {
            HStack(alignment: .firstTextBaseline, spacing: AppSpacing.xxSmall) {
                Group {
                    if editing {
                        TextField("", text: $input, selection: $selection)
                            .multilineTextAlignment(.center)
                            .keyboardType(.decimalPad)
                            .tint(AppColor.brandPrimary)
                            .focused($focused)
                            .onAppear { focused = true }
                    } else {
                        Text(verbatim: formatted(grams)).contentTransition(.numericText())
                    }
                }
                .font(AppTypography.numericInputHero).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.5)
                Text(verbatim: "g").appTypography(.callout).foregroundStyle(AppColor.textSecondary)
            }
            Text(editing ? "mealPortion.range" : "mealPortion.input")
                .font(AppTypography.microLabel(weight: .regular))
                .foregroundStyle(AppColor.textMuted)
                .lineLimit(1).minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, minHeight: AppTouchTarget.minimum)
        .contentShape(Rectangle())
        .onTapGesture { beginInput() }
        .accessibilityElement(children: editing ? .contain : .ignore)
        .accessibilityLabel(Text("mealPortion.value \(formatted(grams))"))
        .accessibilityAddTraits(editing ? [] : .isButton)
        .accessibilityAction { beginInput() }
        .accessibilityIdentifier("meal-portion-value")
        .animation(AppMotion.feedback(reduceMotion: reduceMotion), value: grams)
    }

    private func beginInput() {
        guard !editing, eaten else { return }
        session?.emitFeedback(.selection)
        input = grams.formatted(.number.grouping(.never).precision(.fractionLength(0...2)))
        editing = true
    }

    private func commitInput() {
        guard editing else { return }
        editing = false
        focused = false
        let raw = input.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
        guard raw.allSatisfy({ $0.isNumber || $0 == "." }), let value = Double(raw), value.isFinite else { return }
        setGrams(value)
    }

    private func formatted(_ value: Double) -> String {
        value.formatted(.number.grouping(.never).precision(.fractionLength(0...1)))
    }

    private func setGrams(_ value: Double) {
        grams = MealNutritionCalculator.round2(min(Self.maximum, max(0, value)))
        if grams == 0 {
            eaten = false
            session?.emitFeedback(.impactLight)
        } else if value >= Self.maximum {
            session?.emitFeedback(.warning)
        }
    }

    private func confirm() {
        commitInput()
        if eaten != target.eaten || grams != target.grams {
            session?.emitFeedback(.impactSoft)
            onConfirm(eaten, grams)
        }
        dismiss()
    }

    private func stepButton(increasing: Bool) -> some View {
        let sign: Double = increasing ? 1 : -1
        let disabled = increasing ? grams >= Self.maximum : grams == 0
        return PortionRepeatControl(increasing: increasing, step: Int(MealPortionStepPolicy.step(grams))) { tick in
            commitInput()
            guard eaten else { return false }
            if tick && session?.hapticsEnabled == true {
                feedback.prepare()
                feedback.selectionChanged()
            }
            setGrams(grams + sign * MealPortionStepPolicy.step(grams))
            return grams > 0 && grams < Self.maximum
        }
        .disabled(disabled)
        .opacity(disabled ? 0.38 : 1)
    }

    private func chip(_ delta: Int) -> some View {
        let active = highlighted == delta
        let label = delta > 0 ? "+\(delta)" : "\(delta)"
        return Button {
            commitInput()
            guard eaten else { return }
            session?.emitFeedback(.selection)
            setGrams(grams + Double(delta))
            highlighted = delta
            pulse?.cancel()
            pulse = Task {
                try? await Task.sleep(for: .milliseconds(180))
                if !Task.isCancelled { highlighted = nil }
            }
        } label: {
            Text(verbatim: label + "g")
                .appTypography(.quantity)
                .lineLimit(1).minimumScaleFactor(0.75)
                .foregroundStyle(active ? AppColor.brandPrimary : AppColor.textPrimary)
                .frame(maxWidth: .infinity)
                .frame(height: 38)
                .background(active ? AppColor.brandPrimary.opacity(0.12) : AppColor.surfaceRaised, in: Capsule())
                .overlay {
                    Capsule().strokeBorder(active ? AppColor.brandPrimary.opacity(0.35) : AppColor.borderSubtle,
                                           lineWidth: AppBorder.standard)
                }
                .scaleEffect(active && !reduceMotion ? 0.95 : 1)
                .animation(AppMotion.feedback(reduceMotion: reduceMotion), value: active)
                .frame(height: AppTouchTarget.minimum)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(portionChangeLabel(delta))
        .accessibilityIdentifier("meal-portion-chip-\(label)")
    }
}

private func portionChangeLabel(_ delta: Int) -> Text {
    delta > 0 ? Text("mealPortion.increase \(String(delta))") : Text("mealPortion.decrease \(String(-delta))")
}

private struct PortionRepeatControl: View {
    let increasing: Bool
    let step: Int
    let advance: (Bool) -> Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var enabled
    @GestureState private var touching = false
    @State private var repeating: Task<Void, Never>?
    @State private var cancelled = false
    private let diameter: CGFloat = 46

    var body: some View {
        AppIconView(icon: increasing ? .plus : .minus, size: AppIconSize.regular,
                    isDecorative: true, tint: AppColor.iconPrimary)
            .frame(width: diameter, height: diameter)
            .background(repeating == nil ? AppColor.surfaceRaised : AppColor.surfaceSubtle, in: Circle())
            .overlay { Circle().strokeBorder(AppColor.borderSubtle, lineWidth: AppBorder.standard) }
            .shadow(color: AppColor.shadowPrimary.opacity(0.06), radius: 4, y: 2)
            .scaleEffect(repeating != nil && !reduceMotion ? 0.93 : 1)
            .animation(AppMotion.feedback(reduceMotion: reduceMotion), value: repeating != nil)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .updating($touching) { _, state, _ in state = true }
                .onChanged { event in
                    let bounds = CGRect(x: 0, y: 0, width: diameter, height: diameter).insetBy(dx: -28, dy: -28)
                    guard bounds.contains(event.location) else {
                        cancelled = true
                        stop()
                        return
                    }
                    guard enabled, !cancelled, repeating == nil else { return }
                    start()
                }
                .onEnded { _ in reset() })
            .onChange(of: touching) { _, down in if !down { reset() } }
            .onDisappear { reset() }
            .accessibilityElement(children: .ignore)
            .accessibilityHidden(false)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(portionChangeLabel(increasing ? step : -step))
            .accessibilityAction { _ = advance(true) }
            .accessibilityIdentifier(increasing ? "meal-portion-increase" : "meal-portion-decrease")
    }

    private func start() {
        guard advance(true) else {
            cancelled = true
            return
        }
        repeating = Task {
            let start = ContinuousClock.now
            try? await Task.sleep(for: .milliseconds(350))
            var tick = 0
            while !Task.isCancelled {
                let fast = start.duration(to: .now) >= .milliseconds(1200)
                guard advance(!fast || tick.isMultiple(of: 2)) else {
                    cancelled = true
                    stop()
                    return
                }
                tick += 1
                try? await Task.sleep(for: .milliseconds(fast ? 60 : 120))
            }
        }
    }

    private func stop() {
        repeating?.cancel()
        repeating = nil
    }

    private func reset() {
        stop()
        cancelled = false
    }
}
