/**
 * [INPUT]: 依赖语音输入控制器与模拟转写服务。
 * [OUTPUT]: 验证预热即按即录、短按阈值、超时自动提交、上滑取消、提交与中断行为。
 * [POS]: 食记语音状态机单元测试。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation
import Testing
@testable import Bita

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
        time.addTimeInterval(0.15)
        controller.release()
        await Task.yield()
        #expect(submitted.isEmpty)
        #expect(controller.toast == "按住时间太短，请重试")
        #expect(mock.cancellations > 0)
    }

    @Test func quickPressAboveShortenedThresholdSubmits() async {
        let mock = MockTranscriber()
        var time = Date()
        let controller = MealVoiceInputController(transcriber: mock, permission: { .granted }, now: { time })
        var submitted: [String] = []
        controller.onSubmit = { submitted.append($0) }
        controller.press()
        await waitForRecording(controller)
        time.addTimeInterval(0.25)
        controller.release()
        for _ in 0..<40 where submitted.isEmpty { await Task.yield() }
        #expect(submitted == ["汤只喝了一半"])
        #expect(mock.finishes == 1)
    }

    @Test func prewarmedTranscriberEntersRecordingSynchronously() async {
        let mock = MockTranscriber()
        mock.isReady = true
        var time = Date()
        let controller = MealVoiceInputController(transcriber: mock, permission: { .granted }, now: { time })
        controller.press()
        // 预热就绪后同步切入录音态，无 preparing 闪烁，且跳过重复 prepare。
        #expect(controller.state == .recording)
        #expect(controller.recordingStartedAt == time)
        #expect(controller.secondsRemaining == MealVoiceInputController.defaultMaxDuration)
        #expect(mock.prepares == 0)
        controller.cancel()
        for _ in 0..<20 where controller.state != .idle { await Task.yield() }
    }

    @Test func reachingMaxDurationAutoSubmits() async {
        let mock = MockTranscriber()
        mock.isReady = true
        var time = Date()
        let controller = MealVoiceInputController(
            transcriber: mock,
            maxDuration: 30,
            permission: { .granted },
            now: { time }
        )
        var submitted: [String] = []
        controller.onSubmit = { submitted.append($0) }
        controller.press()
        #expect(controller.state == .recording)
        time.addTimeInterval(30)
        for _ in 0..<40 where submitted.isEmpty {
            try? await Task.sleep(for: .milliseconds(50))
        }
        #expect(submitted == ["汤只喝了一半"])
        #expect(mock.finishes == 1)
        #expect(controller.state == .idle)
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
        for _ in 0..<40 where submitted.isEmpty { await Task.yield() }
        #expect(submitted == ["汤只喝了一半"])
        #expect(mock.finishes == 1)
    }

    @Test func interruptionCancelsRecording() async {
        let mock = MockTranscriber()
        let controller = MealVoiceInputController(transcriber: mock, permission: { .granted })
        controller.press()
        await waitForRecording(controller)
        controller.cancel()
        for _ in 0..<40 where controller.state != .idle { await Task.yield() }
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
        for _ in 0..<40 where controller.state != .idle { await Task.yield() }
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
    var isReady = false
    var prepares = 0
    var cancellations = 0
    var finishes = 0
    var result = "汤只喝了一半"
    func prewarm() async { isReady = true }
    func prepare() async throws -> Bool { prepares += 1; isReady = true; return false }
    func start() async throws { }
    func finish() async throws -> String { finishes += 1; return result }
    func cancel() async { cancellations += 1 }
}
