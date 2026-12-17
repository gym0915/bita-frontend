/**
 * [INPUT]: 依赖 MealVoiceTranscribing 和系统麦克风授权。
 * [OUTPUT]: 提供长按、取消和提交语音的状态控制。
 * [POS]: 连接食记语音按钮与转写服务。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import AVFoundation
import Combine
import UIKit

@MainActor
final class MealVoiceInputController: ObservableObject {
    enum State { case idle, preparing, recording, finishing }
    @Published private(set) var state: State = .idle
    @Published private(set) var text = ""
    @Published private(set) var level: Float = 0
    @Published private(set) var cancelling = false
    @Published private(set) var secondsRemaining = 30
    @Published var toast: String?
    @Published var showSettings = false
    var onSubmit: ((String) -> Void)?
    private let transcriber: any MealVoiceTranscribing
    private let permission: () -> AVAudioApplication.recordPermission
    private let requestPermission: () async -> Bool
    private let now: () -> Date
    private var startedAt: Date?
    private var held = false
    private var generation = 0
    private var timer: Task<Void, Never>?
    private var operation: Task<Void, Never>?

    init(transcriber: any MealVoiceTranscribing = MealVoiceTranscriber(),
         permission: @escaping () -> AVAudioApplication.recordPermission = { AVAudioApplication.shared.recordPermission },
         requestPermission: @escaping () async -> Bool = { await AVAudioApplication.requestRecordPermission() },
         now: @escaping () -> Date = Date.init) {
        self.transcriber = transcriber
        self.permission = permission
        self.requestPermission = requestPermission
        self.now = now
        transcriber.onText = { [weak self] in self?.text = $0 }
        transcriber.onLevel = { [weak self] in self?.level = $0 }
    }

    func press() {
        guard state == .idle, !held else { return }
        held = true
        text = ""
        level = 0
        cancelling = false
        secondsRemaining = 30
        startedAt = now()
        generation += 1
        let token = generation
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        operation = Task {
            switch permission() {
            case .undetermined:
                let granted = await requestPermission()
                held = false
                if granted { toast = "已开启麦克风权限，按住按钮即可调整分量" }
                else { showSettings = true }
                return
            case .denied:
                held = false
                showSettings = true
                return
            case .granted: break
            @unknown default: held = false; return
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
                try await transcriber.start()
                guard token == generation, held else { await transcriber.cancel(); state = .idle; return }
                state = .recording
                timer = Task { [weak self] in
                    while !Task.isCancelled {
                        try? await Task.sleep(for: .seconds(1))
                        guard let self, !Task.isCancelled, let start = self.startedAt else { return }
                        self.secondsRemaining = max(0, 30 - Int(self.now().timeIntervalSince(start)))
                        if self.secondsRemaining == 0 { self.release() ; return }
                    }
                }
            } catch {
                await transcriber.cancel()
                guard token == generation else { return }
                state = .idle
                held = false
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
        guard held else { return }
        held = false
        timer?.cancel()
        let duration = startedAt.map { now().timeIntervalSince($0) } ?? 0
        if cancelling || duration < 0.4 || state != .recording {
            if !cancelling && duration < 0.4 { toast = "按住时间太短，请重试" }
            cancel()
            return
        }
        state = .finishing
        let token = generation
        Task {
            do {
                let result = try await transcriber.finish()
                guard token == generation else { return }
                state = .idle
                if result.isEmpty { toast = "未识别到语音，请重试" }
                else { onSubmit?(result) }
            } catch {
                await transcriber.cancel()
                guard token == generation else { return }
                state = .idle
                toast = "未识别到语音，请重试"
            }
        }
    }

    func cancel() {
        generation += 1
        held = false
        timer?.cancel()
        cancelling = false
        state = .finishing
        text = ""
        level = 0
        secondsRemaining = 30
        let token = generation
        let pending = operation
        Task {
            await pending?.value
            await transcriber.cancel()
            if token == generation { state = .idle }
        }
    }
}
