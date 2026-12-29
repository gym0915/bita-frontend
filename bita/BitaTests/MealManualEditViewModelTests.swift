/**
 * [INPUT]: 复用 ServerMealEditJobTests 的模拟 API、账号同步和 SwiftData 仓储。
 * [OUTPUT]: 验证分量预览、提交互斥、权威版本落盘与错误恢复。
 * [POS]: 覆盖详情页到账号仓储的手动编辑流程。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation
import Testing
@testable import Bita

@MainActor
struct MealManualEditViewModelTests {
    typealias Fixture = ServerMealEditJobTests.Fixture

    private func edit(_ base: MealSyncedNutritionAnalysisDTO, eaten: Bool = false) -> MealManualEdit {
        .init(foodID: base.snapshot.foods[1].id, ingredientID: nil, eaten: eaten, estimatedEatenGrams: nil)
    }

    @Test("无修改不提交，语音处理中不能打开面板")
    func unchangedAndVoice() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let meal = try await fixture.seed()
        let vm = fixture.viewModel
        await vm.load(date: meal.date)
        vm.refreshMealRevision(id: meal.id)
        #expect(vm.canEditPortion(id: meal.id))
        let result = await vm.submitPortion(id: meal.id, baseID: meal.snapshot.id,
                                            edit: edit(meal.snapshot, eaten: true), reduceMotion: true)
        #expect(result == nil)
        _ = try fixture.store.beginEdit(mealID: meal.id, text: "没有吃鸡蛋")
        vm.refreshMealRevision(id: meal.id)
        #expect(!vm.canEditPortion(id: meal.id))
        #expect(await fixture.backend.manualRequests.isEmpty)
    }

    @Test("预览刷新当日汇总，相同修改不重复提交，重开后读取服务端版本")
    func previewAndPersist() async throws {
        let fixture = try Fixture(onDisk: true)
        defer { fixture.close() }
        let meal = try await fixture.seed()
        let vm = fixture.viewModel
        await vm.load(date: meal.date)
        vm.refreshMealRevision(id: meal.id)
        await fixture.backend.holdSubmissionResponse(true)
        let change = edit(meal.snapshot)
        let submission = Task {
            await vm.submitPortion(id: meal.id, baseID: meal.snapshot.id, edit: change, reduceMotion: true)
        }
        let deadline = ContinuousClock.now + .seconds(3)
        while await fixture.backend.manualRequests.isEmpty && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(vm.nutritionSnapshots[meal.id]?.foods[1].eaten == false)
        #expect(vm.dailyBalance.coveredGroups.map(\.group) == [.grainsTubers])
        #expect(try fixture.store.currentRevision(for: meal.id)?.id == meal.snapshot.id)
        #expect(!vm.submitMealEdit(id: meal.id, text: "米饭减半"))
        let duplicate = await vm.submitPortion(id: meal.id, baseID: meal.snapshot.id, edit: change, reduceMotion: true)
        #expect(duplicate == nil)
        await fixture.backend.holdSubmissionResponse(false)
        #expect(await submission.value == .updated)
        let requests = await fixture.backend.manualRequests
        #expect(requests.count == 1)
        #expect(requests.first?.baseSnapshotId == meal.snapshot.id)
        #expect(requests.first?.edits == [change])
        #expect(vm.nutritionSnapshots[meal.id]?.name == "服务端确认的午饭")
        try fixture.reopen()
        let record = try #require(try fixture.store.record(for: meal.id))
        #expect(record.serverRevision == 2)
        #expect(record.serverSyncSeq == 18)
        #expect(record.currentSnapshotID == vm.snapshotIDs[meal.id])
        #expect(record.nutritionAnalyses.count == 2)
    }

    @Test("会话被撤销时沿用账号退出流程")
    func revokedSession() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let meal = try await fixture.seed()
        let vm = fixture.viewModel
        await vm.load(date: meal.date)
        vm.refreshMealRevision(id: meal.id)
        await fixture.backend.failManualEdit(with: .sessionRevoked)
        let result = await vm.submitPortion(id: meal.id, baseID: meal.snapshot.id,
                                            edit: edit(meal.snapshot), reduceMotion: true)
        #expect(result == nil)
        #expect(fixture.revocations == 1)
        #expect(vm.manualPreviews.isEmpty)
    }

    @Test("快照冲突拉取另一台设备的版本")
    func conflict() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let meal = try await fixture.seed()
        let vm = fixture.viewModel
        await vm.load(date: meal.date)
        vm.refreshMealRevision(id: meal.id)
        let newest = try await fixture.backend.publishLatestSnapshot(for: meal.id)
        let result = await vm.submitPortion(id: meal.id, baseID: meal.snapshot.id,
                                            edit: edit(meal.snapshot), reduceMotion: true)
        #expect(result == .conflict)
        #expect(vm.snapshotIDs[meal.id] == newest.id)
        #expect(vm.nutritionSnapshots[meal.id] == newest.snapshot)
    }

    @Test("网络失败和语音冲突回滚详情及当日汇总", arguments: [BackendAPIError.timeout, .networkUnavailable, .mealEditInProgress])
    func rollback(error: BackendAPIError) async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let meal = try await fixture.seed()
        let vm = fixture.viewModel
        await vm.load(date: meal.date)
        vm.refreshMealRevision(id: meal.id)
        await fixture.backend.failManualEdit(with: error)
        let result = await vm.submitPortion(id: meal.id, baseID: meal.snapshot.id,
                                            edit: edit(meal.snapshot), reduceMotion: true)
        #expect(result == (error == .mealEditInProgress ? .voiceBusy : .offline))
        #expect(vm.nutritionSnapshots[meal.id] == meal.snapshot.snapshot)
        #expect(vm.dailyBalance.coveredGroups.map(\.group) == [.grainsTubers, .eggs])
        #expect(vm.canEditPortion(id: meal.id))
    }
}
