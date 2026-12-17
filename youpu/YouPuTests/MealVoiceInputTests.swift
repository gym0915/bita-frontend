/**
 * [INPUT]: 依赖语音输入控制器与模拟转写服务。
 * [OUTPUT]: 验证短按、上滑、提交与中断行为。
 * [POS]: 食记语音状态机单元测试。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation
import Testing
@testable import YouPu

@MainActor
struct MealVoiceInputTests {
    @Test func shortPressDoesNotSubmit() async {
        let mock = MockTranscriber()
        var time = Date()
        let controller = MealVoiceInputController(transcriber: mock, permission: { .granted }, now: { time })
        var submitted: [String] = []
        controller.onSubmit = { submitted.append($0) }
        controller.press()
        await waitForRecording(controller)
        time.addTimeInterval(0.3)
        controller.release()
        await Task.yield()
        #expect(submitted.isEmpty)
        #expect(controller.toast == "按住时间太短，请重试")
        #expect(mock.cancellations > 0)
    }

    @Test func slideUpCancels() async {
        let mock = MockTranscriber()
        var time = Date()
        let controller = MealVoiceInputController(transcriber: mock, permission: { .granted }, now: { time })
        var submitted: [String] = []
        controller.onSubmit = { submitted.append($0) }
        controller.press()
        await waitForRecording(controller)
        time.addTimeInterval(1)
        controller.drag(-61)
        controller.release()
        await Task.yield()
        #expect(submitted.isEmpty)
        #expect(mock.cancellations > 0)
    }

    @Test func releaseSubmitsFinalText() async {
        let mock = MockTranscriber()
        var time = Date()
        let controller = MealVoiceInputController(transcriber: mock, permission: { .granted }, now: { time })
        var submitted: [String] = []
        controller.onSubmit = { submitted.append($0) }
        controller.press()
        await waitForRecording(controller)
        time.addTimeInterval(1)
        controller.release()
        for _ in 0..<20 where submitted.isEmpty { await Task.yield() }
        #expect(submitted == ["汤只喝了一半"])
        #expect(mock.finishes == 1)
    }

    @Test func interruptionCancelsRecording() async {
        let mock = MockTranscriber()
        let controller = MealVoiceInputController(transcriber: mock, permission: { .granted })
        controller.press()
        await waitForRecording(controller)
        controller.cancel()
        for _ in 0..<20 where controller.state != .idle { await Task.yield() }
        #expect(controller.state == .idle)
        #expect(mock.cancellations > 0)
    }

    @Test func blankTranscriptDoesNotSubmit() async {
        let mock = MockTranscriber()
        mock.result = ""
        var time = Date()
        let controller = MealVoiceInputController(transcriber: mock, permission: { .granted }, now: { time })
        var submitted = false
        controller.onSubmit = { _ in submitted = true }
        controller.press()
        await waitForRecording(controller)
        time.addTimeInterval(1)
        controller.release()
        for _ in 0..<20 where controller.state != .idle { await Task.yield() }
        #expect(!submitted)
        #expect(controller.toast == "未识别到语音，请重试")
    }

    @Test func deniedPermissionDoesNotStart() async {
        let mock = MockTranscriber()
        let controller = MealVoiceInputController(transcriber: mock, permission: { .denied })
        controller.press()
        for _ in 0..<20 where !controller.showSettings { await Task.yield() }
        #expect(controller.showSettings)
        #expect(mock.finishes == 0)
        #expect(controller.state == .idle)
    }

    private func waitForRecording(_ controller: MealVoiceInputController) async {
        for _ in 0..<100 where controller.state != .recording { await Task.yield() }
    }
}

@MainActor
private final class MockTranscriber: MealVoiceTranscribing {
    var onText: ((String) -> Void)?
    var onLevel: ((Float) -> Void)?
    var cancellations = 0
    var finishes = 0
    var result = "汤只喝了一半"
    func prepare() async throws -> Bool { false }
    func start() async throws { }
    func finish() async throws -> String { finishes += 1; return result }
    func cancel() async { cancellations += 1 }
}
