/**
 * [INPUT]: 依赖 SwiftUI、OnboardingMicroDemos 舞台基础组件及设计系统令牌。
 * [OUTPUT]: 提供屏 2 活页粘贴成谱（OnboardingRecipeDemoStage）与屏 3 灶单勾选计时（OnboardingCookingDemoStage）微动效舞台。
 * [POS]: Features/Onboarding 的流程示意舞台；由 OnboardingView 按分页激活驱动，失活自动复位。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

// =============================================================================
// 屏 2 · 粘贴成食谱（活页纸点击粘贴 → 口语文字流入 → 收敛成结构化食谱卡）
// =============================================================================

struct OnboardingRecipeDemoStage: View {
    let isActive: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase: Phase = .blankPaper
    @State private var pasteRipple = false
    @State private var isResetting = false

    private enum Phase: Int {
        case blankPaper
        case tapPaste
        case textFilled
        case organizing
        case structuredCard
    }

    private var effectivePhase: Phase {
        reduceMotion ? .structuredCard : phase
    }

    var body: some View {
        let current = effectivePhase
        let showsStructured = current == .structuredCard

        OnboardingStageFrame {
            ZStack {
                if showsStructured {
                    structuredRecipeCard
                        .transition(.asymmetric(
                            insertion: .scale(scale: 0.92).combined(with: .opacity),
                            removal: .opacity
                        ))
                } else {
                    looseLeafPaperView(current: current)
                        .transition(.opacity)
                }
            }
            .opacity(isResetting ? 0.15 : 1)
        }
        .task(id: isActive) {
            guard isActive, !reduceMotion else {
                phase = .blankPaper
                pasteRipple = false
                isResetting = false
                return
            }
            await runLoop()
        }
    }

    private func looseLeafPaperView(current: Phase) -> some View {
        let hasText = current.rawValue >= Phase.textFilled.rawValue
        let isOrganizing = current == .organizing

        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("onboarding.demo.recipe.paperTitle")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(QiShiColor.textPrimary)
                Spacer()
                Circle()
                    .fill(QiShiColor.brandPrimary)
                    .frame(width: 28, height: 28)
                    .overlay {
                        if isOrganizing {
                            Image(systemName: "sparkles")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(QiShiColor.textInverse)
                        } else {
                            QiShiIconView(icon: .check, size: 13, isDecorative: true, tint: QiShiColor.textInverse)
                        }
                    }
                    .opacity(hasText ? 1 : 0.32)
                    .scaleEffect(isOrganizing ? 1.16 : 1)
            }
            .padding(.horizontal, 20)
            .padding(.top, 20)
            .padding(.bottom, 14)

            // 模拟活页打孔线与流入的口语文字
            VStack(alignment: .leading, spacing: 18) {
                paperLine(text: hasText ? "onboarding.demo.recipe.line1" : nil, widthRatio: 0.88)
                paperLine(text: hasText ? "onboarding.demo.recipe.line2" : nil, widthRatio: 0.78)
                paperLine(text: hasText ? "onboarding.demo.recipe.line3" : nil, widthRatio: 0.84)
                paperLine(text: nil, widthRatio: 0.60)
            }
            .padding(.horizontal, 20)
            .padding(.top, 6)

            Spacer(minLength: 0)

            Divider().overlay(QiShiColor.borderSubtle.opacity(0.7))

            HStack {
                ZStack {
                    if current == .tapPaste {
                        OnboardingTapRipple(active: pasteRipple, color: QiShiColor.brandPrimary, baseSize: 38)
                    }
                    HStack(spacing: 4) {
                        Image(systemName: "doc.on.clipboard")
                            .font(.system(size: 10, weight: .semibold))
                        Text("recipeEntry.footer.paste")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(QiShiColor.textInverse)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(QiShiColor.brandPrimary, in: Capsule())
                    .scaleEffect(current == .tapPaste ? 1.12 : 1)
                    .opacity(hasText ? 0.25 : 1)
                }

                Spacer()

                HStack(spacing: 2) {
                    Text(verbatim: hasText ? "86" : "0")
                    Text("recipeEntry.input.characterUnit")
                }
                .font(.system(size: 11, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(QiShiColor.textMuted)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 13)
        }
        .background(Color(.sRGB, red: 0.992, green: 0.990, blue: 0.985))
    }

    private func paperLine(text: LocalizedStringKey?, widthRatio: CGFloat) -> some View {
        HStack(spacing: 10) {
            Circle()
                .fill(QiShiColor.surfaceSubtle)
                .overlay(Circle().stroke(QiShiColor.borderSubtle, lineWidth: 0.75))
                .frame(width: 7, height: 7)

            VStack(alignment: .leading, spacing: 6) {
                if let text {
                    Text(text)
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(QiShiColor.textPrimary)
                        .lineLimit(1)
                        .transition(.opacity.combined(with: .move(edge: .leading)))
                } else {
                    Color.clear.frame(height: 14)
                }
                Rectangle()
                    .fill(QiShiColor.borderSubtle.opacity(0.8))
                    .frame(maxWidth: 210 * widthRatio, maxHeight: 0.8)
            }
        }
    }

    private var structuredRecipeCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image("RecipeOrganizingPlateKoi")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 58, height: 58)
                    .padding(3)
                    .background(QiShiColor.surfaceSubtle, in: Circle())

                VStack(alignment: .leading, spacing: 4) {
                    Text("onboarding.demo.recipe.cardTitle")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(QiShiColor.textPrimary)
                    Text("onboarding.demo.recipe.cardMeta")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(QiShiColor.textSecondary)
                }
                Spacer(minLength: 0)
            }

            // 结构化食材胶囊
            HStack(spacing: 6) {
                ingredientChip("onboarding.demo.recipe.ing1")
                ingredientChip("onboarding.demo.recipe.ing2")
                ingredientChip("onboarding.demo.recipe.ing3")
            }

            Divider().overlay(QiShiColor.borderSubtle)

            // 结构化步骤条
            VStack(alignment: .leading, spacing: 10) {
                structuredStepRow(number: "1", title: "onboarding.demo.recipe.step1")
                structuredStepRow(number: "2", title: "onboarding.demo.recipe.step2")
                structuredStepRow(number: "3", title: "onboarding.demo.recipe.step3")
            }

            Spacer(minLength: 0)
        }
        .padding(20)
        .background(QiShiColor.surfaceRaised)
    }

    private func ingredientChip(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(QiShiColor.textPrimary)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(QiShiColor.surfaceSubtle, in: Capsule())
    }

    private func structuredStepRow(number: String, title: LocalizedStringKey) -> some View {
        HStack(spacing: 9) {
            Text(verbatim: number)
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .foregroundStyle(QiShiColor.brandPrimary)
                .frame(width: 20, height: 20)
                .background(QiShiColor.brandPrimary.opacity(0.10), in: Circle())

            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(QiShiColor.textPrimary)
                .lineLimit(1)
        }
    }

    private func runLoop() async {
        while !Task.isCancelled {
            withAnimation(.easeOut(duration: 0.25)) {
                isResetting = false
                phase = .blankPaper
                pasteRipple = false
            }
            guard await onboardingDemoSleep(milliseconds: 450) else { return }

            withAnimation(.spring(response: 0.34, dampingFraction: 0.72)) {
                phase = .tapPaste
            }
            withAnimation(.easeOut(duration: 0.45)) {
                pasteRipple = true
            }
            guard await onboardingDemoSleep(milliseconds: 320) else { return }

            withAnimation(.spring(response: 0.48, dampingFraction: 0.80)) {
                phase = .textFilled
            }
            guard await onboardingDemoSleep(milliseconds: 680) else { return }

            withAnimation(.spring(response: 0.36, dampingFraction: 0.74)) {
                phase = .organizing
            }
            guard await onboardingDemoSleep(milliseconds: 460) else { return }

            withAnimation(.spring(response: 0.54, dampingFraction: 0.78)) {
                phase = .structuredCard
            }
            guard await onboardingDemoSleep(milliseconds: 1450) else { return }

            withAnimation(.easeInOut(duration: 0.30)) {
                isResetting = true
            }
            guard await onboardingDemoSleep(milliseconds: 320) else { return }
        }
    }
}

// =============================================================================
// 屏 3 · 进灶单开灶（采购快速勾选 → 切换制作页签 → 触发步骤倒计时）
// =============================================================================

struct OnboardingCookingDemoStage: View {
    let isActive: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase: Phase = .shoppingIdle
    @State private var timerSeconds: Int = 180
    @State private var timerRipple = false
    @State private var isResetting = false

    private enum Phase: Int {
        case shoppingIdle
        case checkFirst
        case checkSecond
        case cookingStep
        case timerRunning
    }

    private var effectivePhase: Phase {
        reduceMotion ? .timerRunning : phase
    }

    var body: some View {
        let current = effectivePhase
        let isCookingTab = current.rawValue >= Phase.cookingStep.rawValue

        OnboardingStageFrame {
            VStack(alignment: .leading, spacing: 0) {
                miniTabs(isCooking: isCookingTab)
                    .padding(.horizontal, 18)
                    .padding(.top, 18)
                    .padding(.bottom, 12)

                Divider().overlay(QiShiColor.borderSubtle)

                ZStack(alignment: .topLeading) {
                    if isCookingTab {
                        cookingStepStage(isRunning: current == .timerRunning)
                            .transition(.asymmetric(
                                insertion: .move(edge: .trailing).combined(with: .opacity),
                                removal: .move(edge: .leading).combined(with: .opacity)
                            ))
                    } else {
                        shoppingStage(
                            firstChecked: current.rawValue >= Phase.checkFirst.rawValue,
                            secondChecked: current.rawValue >= Phase.checkSecond.rawValue
                        )
                        .transition(.asymmetric(
                            insertion: .move(edge: .leading).combined(with: .opacity),
                            removal: .move(edge: .leading).combined(with: .opacity)
                        ))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(18)
            }
            .background(QiShiColor.surfaceRaised)
            .opacity(isResetting ? 0.15 : 1)
        }
        .task(id: isActive) {
            guard isActive, !reduceMotion else {
                phase = .shoppingIdle
                timerSeconds = reduceMotion ? 177 : 180
                timerRipple = false
                isResetting = false
                return
            }
            await runLoop()
        }
    }

    private func miniTabs(isCooking: Bool) -> some View {
        HStack(spacing: 18) {
            miniTabLabel("onboarding.demo.cooking.tabShop", active: !isCooking)
            miniTabLabel("onboarding.demo.cooking.tabPrep", active: false)
            miniTabLabel("onboarding.demo.cooking.tabCook", active: isCooking)
            Spacer(minLength: 0)
        }
    }

    private func miniTabLabel(_ title: LocalizedStringKey, active: Bool) -> some View {
        VStack(spacing: 5) {
            Text(title)
                .font(.system(size: 12.5, weight: active ? .bold : .medium))
                .foregroundStyle(active ? QiShiColor.textPrimary : QiShiColor.textMuted)
            Capsule()
                .fill(active ? QiShiColor.brandPrimary : Color.clear)
                .frame(width: 22, height: 2.5)
        }
    }

    private func shoppingStage(firstChecked: Bool, secondChecked: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("onboarding.demo.cooking.shopHeader")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(QiShiColor.textMuted)

            shoppingRow(name: "onboarding.demo.cooking.item1", amount: "300g", checked: firstChecked)
            shoppingRow(name: "onboarding.demo.cooking.item2", amount: "1 根", checked: secondChecked)
            shoppingRow(name: "onboarding.demo.cooking.item3", amount: "2 个", checked: false)
        }
    }

    private func shoppingRow(name: LocalizedStringKey, amount: String, checked: Bool) -> some View {
        HStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(checked ? QiShiColor.brandPrimary : Color.clear)
                    .frame(width: 20, height: 20)
                Circle()
                    .stroke(checked ? QiShiColor.brandPrimary : QiShiColor.borderSubtle, lineWidth: 1.5)
                    .frame(width: 20, height: 20)
                if checked {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(QiShiColor.textInverse)
                }
            }

            Text(name)
                .font(.system(size: 13.5, weight: .medium))
                .strikethrough(checked, color: QiShiColor.textMuted)
                .foregroundStyle(checked ? QiShiColor.textMuted : QiShiColor.textPrimary)

            Spacer(minLength: 0)

            Text(verbatim: amount)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(QiShiColor.textSecondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(QiShiColor.surfaceSubtle, in: Capsule())
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(checked ? QiShiColor.surfaceSubtle.opacity(0.6) : QiShiColor.surfaceCanvas)
        )
    }

    private func cookingStepStage(isRunning: Bool) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Text("01")
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(QiShiColor.brandPrimary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(QiShiColor.brandPrimary.opacity(0.10), in: Capsule())
                Text("onboarding.demo.cooking.stepTitle")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(QiShiColor.textPrimary)
            }

            Text("onboarding.demo.cooking.stepBody")
                .font(.system(size: 12.5))
                .foregroundStyle(QiShiColor.textSecondary)
                .lineSpacing(4)

            // 交互式步骤倒计时胶囊
            ZStack {
                if isRunning {
                    OnboardingTapRipple(active: timerRipple, color: QiShiColor.brandPrimary, baseSize: 40)
                }
                HStack(spacing: 6) {
                    Image(systemName: "timer")
                        .font(.system(size: 12, weight: .semibold))
                    Text(verbatim: formattedCountdown(timerSeconds))
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText(countsDown: true))
                }
                .foregroundStyle(isRunning ? QiShiColor.textInverse : QiShiColor.brandPrimary)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(
                    isRunning ? QiShiColor.brandPrimary : QiShiColor.brandPrimary.opacity(0.10),
                    in: Capsule()
                )
                .scaleEffect(isRunning ? 1.05 : 1)
            }

            Spacer(minLength: 0)

            // 底部浮起的实时计时条
            if isRunning {
                HStack(spacing: 8) {
                    Circle()
                        .fill(QiShiColor.statusSuccess)
                        .frame(width: 7, height: 7)
                    Text("onboarding.demo.cooking.timerActive")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(QiShiColor.textPrimary)
                    Spacer(minLength: 0)
                    Text(verbatim: formattedCountdown(timerSeconds))
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(QiShiColor.brandPrimary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(QiShiColor.surfaceSubtle, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
    }

    private func formattedCountdown(_ totalSeconds: Int) -> String {
        let minutes = totalSeconds / 60
        let seconds = totalSeconds % 60
        return String(format: "%02d:%02d", minutes, seconds)
    }

    private func runLoop() async {
        while !Task.isCancelled {
            withAnimation(.easeOut(duration: 0.25)) {
                isResetting = false
                phase = .shoppingIdle
                timerSeconds = 180
                timerRipple = false
            }
            guard await onboardingDemoSleep(milliseconds: 480) else { return }

            withAnimation(.spring(response: 0.36, dampingFraction: 0.78)) {
                phase = .checkFirst
            }
            guard await onboardingDemoSleep(milliseconds: 380) else { return }

            withAnimation(.spring(response: 0.36, dampingFraction: 0.78)) {
                phase = .checkSecond
            }
            guard await onboardingDemoSleep(milliseconds: 560) else { return }

            withAnimation(.spring(response: 0.48, dampingFraction: 0.82)) {
                phase = .cookingStep
            }
            guard await onboardingDemoSleep(milliseconds: 480) else { return }

            withAnimation(.spring(response: 0.42, dampingFraction: 0.75)) {
                phase = .timerRunning
            }
            withAnimation(.easeOut(duration: 0.45)) {
                timerRipple = true
            }

            // 连续跳动 3 秒模拟实时倒计时
            for tick in [179, 178, 177] {
                guard await onboardingDemoSleep(milliseconds: 420) else { return }
                withAnimation(.snappy(duration: 0.22)) {
                    timerSeconds = tick
                }
            }
            guard await onboardingDemoSleep(milliseconds: 850) else { return }

            withAnimation(.easeInOut(duration: 0.30)) {
                isResetting = true
            }
            guard await onboardingDemoSleep(milliseconds: 320) else { return }
        }
    }
}
