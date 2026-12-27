/**
 * [INPUT]: 依赖 MealVoiceTranscribing 和系统麦克风授权。
 * [OUTPUT]: 提供可配置最大时长、静默预热、即时进入录音态、倒计时与上滑取消的语音状态控制。
 * [POS]: 连接食记语音按钮与转写服务。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import AVFoundation
import Combine
import UIKit

@MainActor
final class MealVoiceInputController: ObservableObject {
    static let defaultMaxDuration = 30
    static let defaultMinimumHoldDuration: TimeInterval = 0.2
    static let countdownHapticThreshold = 10

    enum State { case idle, preparing, recording, finishing }
    @Published private(set) var state: State = .idle
    @Published private(set) var text = ""
    @Published private(set) var level: Float = 0
    @Published private(set) var cancelling = false
    @Published private(set) var secondsRemaining: Int
    @Published private(set) var recordingStartedAt: Date?
    @Published var toast: String?
    @Published var showSettings = false

    let maxDuration: Int
    private let minimumHoldDuration: TimeInterval
    var onSubmit: ((String) -> Void)?
    private let transcriber: any MealVoiceTranscribing
    private let permission: () -> AVAudioApplication.recordPermission
    private let requestPermission: () async -> Bool
    private let now: () -> Date
    private var startedAt: Date?
    private var held = false
    private var generation = 0
    private var didStartRecording = false
    private var didWarnCountdown = false
    private var timer: Task<Void, Never>?
    private var operation: Task<Void, Never>?

    init(transcriber: any MealVoiceTranscribing = MealVoiceTranscriber(),
         maxDuration: Int = MealVoiceInputController.defaultMaxDuration,
         minimumHoldDuration: TimeInterval = MealVoiceInputController.defaultMinimumHoldDuration,
         permission: @escaping () -> AVAudioApplication.recordPermission = { AVAudioApplication.shared.recordPermission },
         requestPermission: @escaping () async -> Bool = { await AVAudioApplication.requestRecordPermission() },
         now: @escaping () -> Date = Date.init) {
        self.transcriber = transcriber
        self.maxDuration = max(1, maxDuration)
        self.minimumHoldDuration = max(0, minimumHoldDuration)
        self.secondsRemaining = self.maxDuration
        self.permission = permission
        self.requestPermission = requestPermission
        self.now = now
        transcriber.onText = { [weak self] in self?.text = $0 }
        transcriber.onLevel = { [weak self] in self?.level = $0 }
    }

    /// 界面出现时后台静默预热端侧模型与音频格式，缩短首次按下触发耗时。
    func prewarm() {
        Task { [weak self] in
            await self?.transcriber.prewarm()
        }
    }

    func press() {
        guard state == .idle, !held else { return }
        held = true
        text = ""
        level = 0
        cancelling = false
        secondsRemaining = maxDuration
        recordingStartedAt = nil
        startedAt = nil
        didStartRecording = false
        didWarnCountdown = false
        generation += 1
        let token = generation
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()

        // 权限已授予且端侧模型已预热完成：同步进入录音态，零准备闪烁。
        if permission() == .granted, transcriber.isReady {
            beginRecordingClock()
            operation = Task {
                await startTranscriber(token: token)
            }
            return
        }

        operation = Task {
            switch permission() {
            case .undetermined:
                let granted = await requestPermission()
                guard token == generation else { return }
                held = false
                if granted {
                    toast = "已开启麦克风权限，按住按钮即可调整分量"
                    await transcriber.prewarm()
                } else {
                    showSettings = true
                }
                return
            case .denied:
                guard token == generation else { return }
                held = false
                showSettings = true
                return
            case .granted: break
            @unknown default:
                held = false
                return
            }

            state = .preparing
            do {
                let downloaded = try await transcriber.prepare()
                guard token == generation else { await transcriber.cancel(); return }
                if downloaded {
                    held = false
                    state = .idle
                    toast = "语音已就绪，按住即可调整分量"
                    return
                }
                guard held else { state = .idle; return }
                beginRecordingClock()
                await startTranscriber(token: token)
            } catch {
                await transcriber.cancel()
                guard token == generation else { return }
                resetToIdle()
                toast = "当前设备暂无法准备语音模型，请联网后重试"
            }
        }
    }

    func drag(_ height: CGFloat) {
        let next = height < -60
        guard held, next != cancelling else { return }
        cancelling = next
        if next, state == .recording { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    }

    func release() {
        release(reachedLimit: false)
    }

    private func release(reachedLimit: Bool) {
        guard held else { return }
        held = false
        timer?.cancel()
        timer = nil

        let duration = startedAt.map { now().timeIntervalSince($0) } ?? 0
        let isTooShort = !reachedLimit && duration < minimumHoldDuration && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if cancelling || isTooShort || state != .recording {
            if !cancelling && isTooShort { toast = "按住时间太短，请重试" }
            cancel()
            return
        }

        state = .finishing
        recordingStartedAt = nil
        let token = generation
        let pendingStart = operation
        Task {
            await pendingStart?.value
            guard token == generation else { return }
            guard didStartRecording else {
                resetToIdle()
                return
            }
            do {
                let result = try await transcriber.finish()
                guard token == generation else { return }
                resetToIdle()
                if result.isEmpty { toast = "未识别到语音，请重试" }
                else { onSubmit?(result) }
            } catch {
                await transcriber.cancel()
                guard token == generation else { return }
                resetToIdle()
                toast = "未识别到语音，请重试"
            }
        }
    }

    func cancel() {
        generation += 1
        held = false
        timer?.cancel()
        timer = nil
        cancelling = false
        state = .finishing
        text = ""
        level = 0
        secondsRemaining = maxDuration
        recordingStartedAt = nil
        startedAt = nil
        didStartRecording = false
        didWarnCountdown = false
        let token = generation
        let pending = operation
        Task {
            await pending?.value
            await transcriber.cancel()
            if token == generation { state = .idle }
        }
    }

    private func beginRecordingClock() {
        let start = now()
        startedAt = start
        recordingStartedAt = start
        secondsRemaining = maxDuration
        state = .recording
        timer?.cancel()
        timer = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(200))
                guard let self, !Task.isCancelled, let start = self.startedAt else { return }
                let remaining = max(0, self.maxDuration - Int(self.now().timeIntervalSince(start)))
                if remaining != self.secondsRemaining {
                    self.secondsRemaining = remaining
                    if remaining <= Self.countdownHapticThreshold && remaining > 0 && !self.didWarnCountdown && !self.cancelling {
                        self.didWarnCountdown = true
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    }
                }
                if remaining == 0 {
                    if self.cancelling {
                        self.cancel()
                    } else {
                        self.release(reachedLimit: true)
                    }
                    return
                }
            }
        }
    }

    private func startTranscriber(token: Int) async {
        do {
            try await transcriber.start()
            guard token == generation else {
                await transcriber.cancel()
                return
            }
            didStartRecording = true
        } catch {
            await transcriber.cancel()
            guard token == generation else { return }
            resetToIdle()
            toast = "当前设备暂无法准备语音模型，请联网后重试"
        }
    }

    private func resetToIdle() {
        timer?.cancel()
        timer = nil
        held = false
        cancelling = false
        recordingStartedAt = nil
        startedAt = nil
        didStartRecording = false
        didWarnCountdown = false
        secondsRemaining = maxDuration
        state = .idle
    }
}
