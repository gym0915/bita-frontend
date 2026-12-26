/**
 * [INPUT]: 依赖 SwiftUI、Observation、Recipe 模型、设计系统颜色/间距/排版令牌与完成轻提示组件。
 * [OUTPUT]: 提供应用顶层轻提示状态中心 RootToastCenter 与统一顶部浮层视图 RootTopToastOverlay。
 * [POS]: 集中管理 RootView 的 5 类顶层 Toast 生命周期与自动隐藏任务，消除根视图分散状态。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Observation
import SwiftUI

/// 应用顶层轻提示统一状态中心：托管完成提示、同步异常、入谱提交、加灶单与推送缺失 5 类 Toast。
@MainActor
@Observable
final class RootToastCenter {
    private(set) var completedRecipe: Recipe?
    private(set) var showsSyncError = false
    private(set) var showsRecipeSubmit = false
    private(set) var showsCookingMeal = false
    private(set) var pushRouteNotice: String?

    @ObservationIgnored private var completionTask: Task<Void, Never>?
    @ObservationIgnored private var syncErrorTask: Task<Void, Never>?
    @ObservationIgnored private var recipeSubmitTask: Task<Void, Never>?
    @ObservationIgnored private var cookingMealTask: Task<Void, Never>?
    @ObservationIgnored private var pushNoticeTask: Task<Void, Never>?

    func showCompletedRecipe(_ recipe: Recipe, reduceMotion: Bool) {
        completionTask?.cancel()
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) {
            completedRecipe = recipe
        }
        let targetID = recipe.id
        completionTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(3.5)) } catch { return }
            guard let self, self.completedRecipe?.id == targetID else { return }
            self.dismissCompletedRecipe(reduceMotion: reduceMotion)
        }
    }

    func dismissCompletedRecipe(reduceMotion: Bool) {
        completionTask?.cancel()
        completionTask = nil
        guard completedRecipe != nil else { return }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) {
            completedRecipe = nil
        }
    }

    func showSyncError() {
        showsSyncError = true
        syncErrorTask?.cancel()
        syncErrorTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(2.5)) } catch { return }
            self?.showsSyncError = false
        }
    }

    func showRecipeSubmitted() {
        showsRecipeSubmit = true
        recipeSubmitTask?.cancel()
        recipeSubmitTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(2.5)) } catch { return }
            self?.showsRecipeSubmit = false
        }
    }

    func showCookingMealAdded() {
        showsCookingMeal = true
        cookingMealTask?.cancel()
        cookingMealTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            self?.showsCookingMeal = false
        }
    }

    func showPushRouteNotice(_ message: String) {
        pushRouteNotice = message
        pushNoticeTask?.cancel()
        pushNoticeTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(2.5)) } catch { return }
            self?.pushRouteNotice = nil
        }
    }

    func cancelAll() {
        completionTask?.cancel()
        syncErrorTask?.cancel()
        recipeSubmitTask?.cancel()
        cookingMealTask?.cancel()
        pushNoticeTask?.cancel()
    }
}

/// 根视图顶部轻提示叠层。
struct RootTopToastOverlay: View {
    let center: RootToastCenter
    let suppressesRecipeEntryToasts: Bool
    let reduceMotion: Bool
    let onOpenCompletedRecipe: (Recipe) -> Void

    var body: some View {
        VStack(spacing: QiShiSpacing.small) {
            if !suppressesRecipeEntryToasts {
                RootCompletedRecipeToastSlot(
                    center: center,
                    reduceMotion: reduceMotion,
                    onOpen: onOpenCompletedRecipe
                )
            }
            if center.showsSyncError {
                capsuleToast(Text(verbatim: "网络异常，下拉刷新重试"))
            }
            if center.showsRecipeSubmit && !suppressesRecipeEntryToasts {
                capsuleToast(Text("整理中，请稍等"))
            }
            if center.showsCookingMeal {
                capsuleToast(Text("recipeDetail.mealAdded.toast"))
                    .accessibilityIdentifier("cooking-list-meal-added-toast")
            }
            if let notice = center.pushRouteNotice {
                capsuleToast(Text(notice))
                    .allowsHitTesting(false)
                    .accessibilityIdentifier("push-route-notice-toast")
            }
        }
        .padding(.horizontal, QiShiSpacing.regular)
        .padding(.top, QiShiSpacing.large)
    }

    private func capsuleToast(_ text: Text) -> some View {
        text
            .qiShiTypography(.bodyEmphasized)
            .padding(QiShiSpacing.regular)
            .background(.regularMaterial, in: Capsule())
    }
}

/// 入谱完成轻提示插槽（供根视图与入谱弹窗顶部复用）。
struct RootCompletedRecipeToastSlot: View {
    let center: RootToastCenter
    let reduceMotion: Bool
    let onOpen: (Recipe) -> Void

    var body: some View {
        if let recipe = center.completedRecipe {
            RecipeCompletionToastView(
                recipe: recipe,
                onOpen: {
                    center.dismissCompletedRecipe(reduceMotion: reduceMotion)
                    onOpen(recipe)
                },
                onDismiss: {
                    center.dismissCompletedRecipe(reduceMotion: reduceMotion)
                }
            )
            .transition(reduceMotion ? .opacity : .offset(y: -12).combined(with: .opacity))
        }
    }
}
