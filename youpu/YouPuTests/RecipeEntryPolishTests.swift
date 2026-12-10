/**
 * [INPUT]: 依赖草稿存储、失败卡格式、完成提示和中英文资源。
 * [OUTPUT]: 验证草稿、原文摘录、完成提示和文案。
 * [POS]: 覆盖提交附近的界面规则。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation
import SwiftUI
import Testing
@testable import YouPu

struct RecipeEntryPolishTests {
    @Test("失败卡折叠空白并按字符截断删除摘要")
    @MainActor
    func failedRecipeSourceExcerpt() {
        let source = "  菠菜\n\t焯水   后拌入芝麻油和少量盐，最后装盘  "
        let excerpt = "菠菜 焯水 后拌入芝麻油和少量…"
        #expect(RecipeLibraryGenerationCardPresentation.sourceExcerpt(source, limit: 15) == excerpt)
        #expect(RecipeLibraryGenerationCardPresentation.sourceExcerpt("👩‍🍳\n盐", limit: 1) == "👩‍🍳…")
        #expect(RecipeLibraryGenerationCardPresentation.sourceExcerpt(" 菠菜\n焯水 ", limit: 15) == "菠菜 焯水")
        #expect(RecipeLibraryGenerationCardPresentation.discardMessage(source: source, locale: Locale(identifier: "zh-Hans")) ==
                "删除后会移除“\(excerpt)”的原文，无法恢复。")
        #expect(RecipeLibraryGenerationCardPresentation.discardMessage(source: source, locale: Locale(identifier: "en")) ==
                "Deleting removes \"\(excerpt)\" and cannot be undone.")
    }

    @Test("普通入谱防抖暂存、恢复和清空，失败任务不接入存储")
    @MainActor
    func recipeEntryDraftPersistence() async throws {
        let suiteName = "RecipeEntryPolishTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = try #require(RecipeEntryDraftStore(replacingFailedTaskID: nil, defaults: defaults))
        let first = store.scheduleSave("旧输入")
        let last = store.scheduleSave("  新输入\n保留换行  ")
        #expect(store.restore() == nil)
        await first.value
        await last.value

        let reopened = try #require(RecipeEntryDraftStore(replacingFailedTaskID: nil, defaults: defaults))
        #expect(reopened.restore() == "  新输入\n保留换行  ")
        let failure = RecipeEntryDraftStore(replacingFailedTaskID: UUID(), defaults: defaults)
        #expect(failure == nil)
        failure?.flush("失败任务编辑")
        failure?.flush("")
        #expect(reopened.restore() == "  新输入\n保留换行  ")

        let interrupted = reopened.scheduleSave("待防抖")
        reopened.flush("离开页面")
        await interrupted.value
        #expect(store.restore() == "离开页面")

        let pendingSubmit = reopened.scheduleSave("已提交但等待写入")
        reopened.flush("")
        await pendingSubmit.value
        #expect(store.restore() == nil)
    }

    @Test("完成轻提示仅在前台且未拍照时显示")
    @MainActor
    func recipeCompletionToastVisibility() {
        #expect(RecipeCompletionToastView.shouldShow(scenePhase: .active, isCapturing: false))
        #expect(!RecipeCompletionToastView.shouldShow(scenePhase: .active, isCapturing: true))
        #expect(!RecipeCompletionToastView.shouldShow(scenePhase: .inactive, isCapturing: false))
        #expect(!RecipeCompletionToastView.shouldShow(scenePhase: .background, isCapturing: false))
    }

    @Test("入谱体验新增词条在中英文资源中存在")
    func recipeEntryPolishLocalizations() throws {
        let expected = [
            ("recipeGeneration.card.failedCount", "共 %lld 道", "%lld failed"),
            ("recipeGeneration.card.discardConfirmMessageWithExcerpt", "删除后会移除“%@”的原文，无法恢复。", "Deleting removes \"%@\" and cannot be undone."),
            ("recipeEntry.footer.draftRestored", "已恢复上次草稿", "Draft restored"),
            ("recipeGeneration.toast.completed", "「%@」已整理好", "\"%@\" is ready"),
            ("recipeGeneration.toast.view", "查看", "View"),
        ]
        for language in ["zh-Hans", "en"] {
            let path = try #require(Bundle.main.path(forResource: language, ofType: "lproj"))
            let bundle = try #require(Bundle(path: path))
            for (key, chinese, english) in expected {
                #expect(bundle.localizedString(forKey: key, value: nil, table: nil) == (language == "en" ? english : chinese))
            }
        }
    }
}
