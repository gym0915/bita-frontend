/**
 * [INPUT]: 依赖 SwiftUI、设计系统色彩/圆角/字体令牌以及 Assets.xcassets 中的瓷盘素材。
 * [OUTPUT]: 提供引导示意舞台基础容器、点击波纹组件与屏 1 食记拍照落盘微动效（OnboardingMealDemoStage）。
 * [POS]: Features/Onboarding 的纯 SwiftUI 动效基础与屏 1 舞台；由 OnboardingView 与 OnboardingFlowDemos 复用。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

// =============================================================================
// 通用示意舞台容器与交互波纹
// =============================================================================

struct OnboardingStageFrame<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(QiShiColor.surfaceRaised)
                .overlay {
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .stroke(QiShiColor.borderSubtle, lineWidth: 1)
                }
                .shadow(color: QiShiColor.shadowPrimary.opacity(0.07), radius: 22, y: 12)
                .shadow(color: QiShiColor.shadowPrimary.opacity(0.03), radius: 4, y: 2)

            content()
                .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        }
        .frame(width: 286, height: 344)
    }
}

struct OnboardingTapRipple: View {
    let active: Bool
    var color: Color = QiShiColor.brandPrimary
    var baseSize: CGFloat = 46

    var body: some View {
        Circle()
            .stroke(color.opacity(active ? 0 : 0.45), lineWidth: active ? 1 : 2.5)
            .frame(width: baseSize, height: baseSize)
            .scaleEffect(active ? 1.85 : 0.85)
            .opacity(active ? 0 : 1)
            .allowsHitTesting(false)
    }
}

private struct OnboardingPlateSticker: View {
    let assetName: String
    let label: LocalizedStringKey
    let size: CGFloat
    let tilt: Double

    var body: some View {
        VStack(spacing: -8) {
            Image(assetName)
                .resizable()
                .scaledToFit()
                .frame(width: size, height: size)
                .padding(4)
                .background(QiShiColor.surfaceRaised, in: Circle())
                .shadow(color: QiShiColor.shadowPrimary.opacity(0.14), radius: 8, y: 4)

            Text(label)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(QiShiColor.textPrimary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(QiShiColor.surfaceRaised, in: Capsule())
                .overlay {
                    Capsule().stroke(QiShiColor.borderSubtle, lineWidth: 0.75)
                }
                .shadow(color: QiShiColor.shadowPrimary.opacity(0.08), radius: 4, y: 2)
        }
        .rotationEffect(.degrees(tilt))
    }
}

// =============================================================================
// 屏 1 · 随手拍食记（相机按钮特写轻点 → 瓷盘贴纸依次落盘 → 彩虹营养展开）
// =============================================================================

struct OnboardingMealDemoStage: View {
    let isActive: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase: Phase = .idle
    @State private var rippleFired = false
    @State private var isResetting = false

    private enum Phase: Int {
        case idle
        case focusCamera
        case tapCamera
        case firstPlate
        case wallFilled
        case nutritionCard
    }

    private var effectivePhase: Phase {
        reduceMotion ? .nutritionCard : phase
    }

    var body: some View {
        let current = effectivePhase
        let showsFirstPlate = current.rawValue >= Phase.firstPlate.rawValue
        let showsExtraPlates = current.rawValue >= Phase.wallFilled.rawValue
        let showsNutrition = current.rawValue >= Phase.nutritionCard.rawValue
        let cameraScale: CGFloat = switch current {
        case .focusCamera: 1.22
        case .tapCamera: 0.92
        default: 1.0
        }

        OnboardingStageFrame {
            ZStack {
                pegboardGrid

                VStack(spacing: 0) {
                    topBar(showsRainbow: showsNutrition)
                        .padding(.horizontal, 18)
                        .padding(.top, 18)

                    Spacer(minLength: 0)
                }

                // 3 枚示意瓷盘贴纸错落落盘
                OnboardingPlateSticker(
                    assetName: "RecipeOrganizingPlateKoi",
                    label: "onboarding.demo.meal.dish1",
                    size: 92,
                    tilt: -5
                )
                .offset(x: -44, y: -18)
                .scaleEffect(showsFirstPlate ? 1 : 0.35)
                .opacity(showsFirstPlate ? 1 : 0)

                OnboardingPlateSticker(
                    assetName: "RecipeOrganizingPlateLemon",
                    label: "onboarding.demo.meal.dish2",
                    size: 76,
                    tilt: 6
                )
                .offset(x: 62, y: -30)
                .scaleEffect(showsExtraPlates ? 1 : 0.35)
                .opacity(showsExtraPlates ? 1 : 0)

                OnboardingPlateSticker(
                    assetName: "vessel_builtin_000002",
                    label: "onboarding.demo.meal.dish3",
                    size: 68,
                    tilt: -3
                )
                .offset(x: 16, y: 50)
                .scaleEffect(showsExtraPlates ? 1 : 0.35)
                .opacity(showsExtraPlates ? 1 : 0)

                // 营养均衡微卡从顶部滑落
                if showsNutrition {
                    nutritionMiniCard
                        .padding(.horizontal, 16)
                        .frame(maxHeight: .infinity, alignment: .bottom)
                        .padding(.bottom, 76)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }

                // 右下角特写相机按钮 + 模拟点击波纹
                ZStack {
                    if current == .tapCamera {
                        OnboardingTapRipple(active: rippleFired, color: QiShiColor.brandPrimary, baseSize: 52)
                    }
                    Circle()
                        .fill(QiShiColor.brandPrimary)
                        .frame(width: 52, height: 52)
                        .overlay {
                            QiShiIconView(icon: .capture, size: 22, isDecorative: true, tint: QiShiColor.textInverse)
                        }
                        .shadow(
                            color: QiShiColor.brandPrimary.opacity(current == .focusCamera ? 0.36 : 0.20),
                            radius: current == .focusCamera ? 14 : 8,
                            y: 5
                        )
                        .scaleEffect(cameraScale)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .padding(.trailing, 18)
                .padding(.bottom, 18)

                // 快门瞬间柔闪
                Color.white
                    .opacity(current == .tapCamera && !rippleFired ? 0.45 : 0)
                    .allowsHitTesting(false)
            }
            .opacity(isResetting ? 0.15 : 1)
        }
        .task(id: isActive) {
            guard isActive, !reduceMotion else {
                phase = .idle
                rippleFired = false
                isResetting = false
                return
            }
            await runLoop()
        }
    }

    private var pegboardGrid: some View {
        Canvas { context, size in
            let spacing: CGFloat = 18
            let dotSize: CGFloat = 2.6
            var y: CGFloat = 16
            while y < size.height - 10 {
                var x: CGFloat = 16
                while x < size.width - 10 {
                    let rect = CGRect(x: x, y: y, width: dotSize, height: dotSize)
                    context.fill(Path(ellipseIn: rect), with: .color(QiShiColor.borderSubtle.opacity(0.9)))
                    x += spacing
                }
                y += spacing
            }
        }
        .background(Color(.sRGB, red: 0.985, green: 0.982, blue: 0.976))
    }

    private func topBar(showsRainbow: Bool) -> some View {
        HStack {
            Text("onboarding.demo.meal.todayTag")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(QiShiColor.textPrimary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(QiShiColor.surfaceRaised, in: Capsule())
                .overlay {
                    Capsule().stroke(QiShiColor.borderSubtle, lineWidth: 0.75)
                }

            Spacer(minLength: 0)

            miniRainbowBadge
                .scaleEffect(showsRainbow ? 1 : 0.65)
                .opacity(showsRainbow ? 1 : 0.25)
        }
    }

    private var miniRainbowBadge: some View {
        let colors: [Color] = [
            QiShiColor.mealBalanceFruits,
            QiShiColor.mealBalanceMeat,
            QiShiColor.mealBalanceEggs,
            QiShiColor.mealBalanceVegetables,
            QiShiColor.mealBalanceDairy,
            QiShiColor.mealBalanceGrains,
        ]
        return HStack(spacing: 3) {
            ForEach(Array(colors.enumerated()), id: \.offset) { _, color in
                Circle()
                    .fill(color)
                    .frame(width: 6.5, height: 6.5)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(QiShiColor.surfaceRaised, in: Capsule())
        .overlay {
            Capsule().stroke(QiShiColor.borderSubtle, lineWidth: 0.75)
        }
        .shadow(color: QiShiColor.shadowPrimary.opacity(0.06), radius: 5, y: 2)
    }

    private var nutritionMiniCard: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text("onboarding.demo.meal.nutritionTitle")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(QiShiColor.textPrimary)
                HStack(spacing: 4) {
                    Capsule().fill(QiShiColor.mealBalanceVegetables).frame(width: 28, height: 4)
                    Capsule().fill(QiShiColor.mealBalanceMeat).frame(width: 22, height: 4)
                    Capsule().fill(QiShiColor.mealBalanceGrains).frame(width: 24, height: 4)
                    Capsule().fill(QiShiColor.mealBalanceFruits).frame(width: 14, height: 4)
                }
            }
            Spacer(minLength: 0)
            Text("520 kcal")
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(QiShiColor.brandPrimary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(QiShiColor.surfaceRaised.opacity(0.96), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(QiShiColor.borderSubtle, lineWidth: 0.75)
        }
        .shadow(color: QiShiColor.shadowPrimary.opacity(0.08), radius: 10, y: 4)
    }

    private func runLoop() async {
        while !Task.isCancelled {
            withAnimation(.easeOut(duration: 0.25)) {
                isResetting = false
                phase = .idle
                rippleFired = false
            }
            guard await onboardingDemoSleep(milliseconds: 450) else { return }

            withAnimation(.spring(response: 0.42, dampingFraction: 0.72)) {
                phase = .focusCamera
            }
            guard await onboardingDemoSleep(milliseconds: 420) else { return }

            withAnimation(.spring(response: 0.22, dampingFraction: 0.75)) {
                phase = .tapCamera
            }
            withAnimation(.easeOut(duration: 0.45)) {
                rippleFired = true
            }
            guard await onboardingDemoSleep(milliseconds: 280) else { return }

            withAnimation(.spring(response: 0.52, dampingFraction: 0.72)) {
                phase = .firstPlate
            }
            guard await onboardingDemoSleep(milliseconds: 520) else { return }

            withAnimation(.spring(response: 0.52, dampingFraction: 0.76)) {
                phase = .wallFilled
            }
            guard await onboardingDemoSleep(milliseconds: 580) else { return }

            withAnimation(.spring(response: 0.48, dampingFraction: 0.80)) {
                phase = .nutritionCard
            }
            guard await onboardingDemoSleep(milliseconds: 1400) else { return }

            withAnimation(.easeInOut(duration: 0.30)) {
                isResetting = true
            }
            guard await onboardingDemoSleep(milliseconds: 320) else { return }
        }
    }
}

func onboardingDemoSleep(milliseconds: Int) async -> Bool {
    do {
        try await Task.sleep(for: .milliseconds(milliseconds))
        return !Task.isCancelled
    } catch {
        return false
    }
}
