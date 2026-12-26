/**
 * [INPUT]: 依赖 SwiftUI、OnboardingMicroDemos 与设计系统按钮、色彩、字体和间距令牌。
 * [OUTPUT]: 提供 OnboardingPage 与 OnboardingView（3 屏抽象微动效新客引导与底部登录入口）。
 * [POS]: 登录页前置的一次性引导视图；由 AppStartupView 在首次安装未登录时展示，点击底部登录按钮后切入 LoginView。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

enum OnboardingPage: Int, CaseIterable, Identifiable {
    case mealWall
    case recipeEntry
    case cookingList

    var id: Int { rawValue }

    var titleKey: LocalizedStringKey {
        switch self {
        case .mealWall: "onboarding.mealWall.title"
        case .recipeEntry: "onboarding.recipeEntry.title"
        case .cookingList: "onboarding.cookingList.title"
        }
    }

    var subtitleKey: LocalizedStringKey {
        switch self {
        case .mealWall: "onboarding.mealWall.subtitle"
        case .recipeEntry: "onboarding.recipeEntry.subtitle"
        case .cookingList: "onboarding.cookingList.subtitle"
        }
    }
}

struct OnboardingView: View {
    let onLogin: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var currentPage: OnboardingPage = .mealWall

    var body: some View {
        VStack(spacing: 0) {
            TabView(selection: $currentPage) {
                ForEach(OnboardingPage.allCases) { page in
                    pageSlide(page)
                        .tag(page)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .accessibilityIdentifier("onboarding-pager")

            bottomChrome
        }
        .background(QiShiColor.surfaceCanvas.ignoresSafeArea())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("onboarding-screen")
    }

    // =========================================================================
    // 单屏内容（上舞台微动效 + 下极简标题副文案）
    // =========================================================================

    private func pageSlide(_ page: OnboardingPage) -> some View {
        let isActive = currentPage == page
        return VStack(spacing: QiShiSpacing.large) {
            Spacer(minLength: QiShiSpacing.regular)

            stageView(for: page, isActive: isActive)
                .frame(maxWidth: 320)
                .frame(height: 368)
                .accessibilityHidden(true)

            VStack(spacing: QiShiSpacing.xSmall) {
                Text(page.titleKey)
                    .qiShiTypography(.displayMedium)
                    .foregroundStyle(QiShiColor.textPrimary)
                    .multilineTextAlignment(.center)
                Text(page.subtitleKey)
                    .qiShiTypography(.callout)
                    .foregroundStyle(QiShiColor.textSecondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(3)
            }
            .frame(maxWidth: 300)
            .padding(.horizontal, QiShiSpacing.large)

            Spacer(minLength: QiShiSpacing.medium)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func stageView(for page: OnboardingPage, isActive: Bool) -> some View {
        switch page {
        case .mealWall:
            OnboardingMealDemoStage(isActive: isActive)
        case .recipeEntry:
            OnboardingRecipeDemoStage(isActive: isActive)
        case .cookingList:
            OnboardingCookingDemoStage(isActive: isActive)
        }
    }

    // =========================================================================
    // 底部固定区（页码指示点 + 品牌主色登录按钮）
    // =========================================================================

    private var bottomChrome: some View {
        VStack(spacing: QiShiSpacing.large) {
            pageIndicator

            QiShiButton(role: .primary, background: .brand, fillsWidth: true, action: onLogin) {
                Text("onboarding.loginAction")
            }
            .accessibilityIdentifier("onboarding-login-button")
        }
        .frame(maxWidth: 400)
        .padding(.horizontal, QiShiSpacing.large)
        .padding(.top, QiShiSpacing.small)
        .padding(.bottom, QiShiSpacing.large)
    }

    private var pageIndicator: some View {
        HStack(spacing: QiShiSpacing.xSmall) {
            ForEach(OnboardingPage.allCases) { page in
                let isSelected = currentPage == page
                Button {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.84)) {
                        currentPage = page
                    }
                } label: {
                    Capsule()
                        .fill(isSelected ? QiShiColor.brandPrimary : QiShiColor.borderSubtle)
                        .frame(width: isSelected ? 22 : 7, height: 7)
                        .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.82), value: isSelected)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(page.titleKey)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("onboarding-page-indicator")
    }
}

#if DEBUG
#Preview("Onboarding") {
    OnboardingView(onLogin: {})
        .environment(\.locale, Locale(identifier: "zh-Hans"))
}
#endif
