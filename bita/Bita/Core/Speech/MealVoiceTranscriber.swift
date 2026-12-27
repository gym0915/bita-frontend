/**
 * [INPUT]: 依赖 Speech、AVFAudio 和简体中文语音模型。
 * [OUTPUT]: 提供 MealVoiceTranscribing 协议（含静默预热与就绪状态）及端侧语音转写实现。
 * [POS]: 食记语音输入的音频采集和识别边界；先启麦克风流缓冲再装配分析器以消除吞字。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import AVFoundation
import Speech
import QuartzCore

@MainActor
protocol MealVoiceTranscribing: AnyObject {
    var onText: ((String) -> Void)? { get set }
    var onLevel: ((Float) -> Void)? { get set }
    var isReady: Bool { get }
    func prewarm() async
    func prepare() async throws -> Bool
    func start() async throws
    func finish() async throws -> String
    func cancel() async
}

extension MealVoiceTranscribing {
    var isReady: Bool { false }
    func prewarm() async { }
}

@MainActor
final class MealVoiceTranscriber: MealVoiceTranscribing {
    var onText: ((String) -> Void)?
    var onLevel: ((Float) -> Void)?
    var isReady: Bool {
        resolvedLocale != nil && cachedAudioFormat != nil && modelInstalled
    }

    private var resolvedLocale: Locale?
    private var cachedAudioFormat: AVAudioFormat?
    private var modelInstalled = false
    private var isPrewarming = false
    private var analyzer: SpeechAnalyzer?
    private var engine: AVAudioEngine?
    private var continuation: AsyncStream<AnalyzerInput>.Continuation?
    private var resultTask: Task<Void, Never>?
    private var tapInstalled = false
    private var sessionActive = false
    private var finalText = ""
    private var volatileText = ""

    /// 静默检查已安装的端侧模型并缓存音频格式，不触发网络下载，用于消除按下时的冷启动耗时。
    func prewarm() async {
        guard !isReady, !isPrewarming else { return }
        isPrewarming = true
        defer { isPrewarming = false }
        guard SpeechTranscriber.isAvailable,
              let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "zh-Hans-CN")) else {
            return
        }
        let module = SpeechTranscriber(locale: locale, preset: .progressiveTranscription)
        guard await AssetInventory.status(forModules: [module]) == .installed else {
            resolvedLocale = locale
            return
        }
        let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module])
        resolvedLocale = locale
        modelInstalled = true
        cachedAudioFormat = format
    }

    func prepare() async throws -> Bool {
        if isReady { return false }
        guard SpeechTranscriber.isAvailable else {
            throw VoiceError.unavailable
        }
        let locale: Locale
        if let cached = resolvedLocale {
            locale = cached
        } else if let supported = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "zh-Hans-CN")) {
            locale = supported
        } else {
            throw VoiceError.unavailable
        }
        let module = SpeechTranscriber(locale: locale, preset: .progressiveTranscription)
        let needsDownload = await AssetInventory.status(forModules: [module]) != .installed
        if needsDownload {
            guard let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) else {
                throw VoiceError.unavailable
            }
            try await request.downloadAndInstall()
        }
        resolvedLocale = locale
        modelInstalled = true
        cachedAudioFormat = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module])
        return needsDownload
    }

    func start() async throws {
        guard let locale = resolvedLocale else {
            throw VoiceError.unavailable
        }
        let module = SpeechTranscriber(locale: locale, preset: .progressiveTranscription)
        let format: AVAudioFormat
        if let cached = cachedAudioFormat {
            format = cached
        } else if let resolved = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module]) {
            cachedAudioFormat = resolved
            format = resolved
        } else {
            throw VoiceError.unavailable
        }
        finalText = ""
        volatileText = ""

        do {
            // 先激活音频会话并启动麦克风采集，将首段音频先缓冲进 AsyncStream，
            // 再装配 SpeechAnalyzer，避免开口第一个字在模型预热期间被吞掉。
            try await Self.activateAudioSession()
            sessionActive = true

            let stream = AsyncStream<AnalyzerInput> { self.continuation = $0 }
            let engine = AVAudioEngine()
            self.engine = engine
            let input = engine.inputNode
            let sourceFormat = input.outputFormat(forBus: 0)
            guard let converter = AVAudioConverter(from: sourceFormat, to: format), let continuation else {
                throw VoiceError.unavailable
            }
            let emitLevel: @Sendable (Float) -> Void = { [weak self] level in
                Task { @MainActor [weak self] in self?.onLevel?(level) }
            }
            Self.installAudioTap(
                on: input,
                sourceFormat: sourceFormat,
                targetFormat: format,
                converter: converter,
                continuation: continuation,
                onLevel: emitLevel
            )
            tapInstalled = true
            engine.prepare()
            try engine.start()

            let analyzer = SpeechAnalyzer(modules: [module])
            self.analyzer = analyzer
            resultTask = Task { [weak self] in
                do {
                    for try await result in module.results {
                        guard let self else { return }
                        let text = String(result.text.characters)
                        if result.isFinal { self.finalText += text; self.volatileText = "" }
                        else { self.volatileText = text }
                        self.onText?(self.finalText + self.volatileText)
                    }
                } catch { }
            }
            try await analyzer.prepareToAnalyze(in: format)
            try await analyzer.start(inputSequence: stream)
        } catch {
            stopAudio()
            await analyzer?.cancelAndFinishNow()
            resultTask?.cancel()
            await reset()
            throw error
        }
    }

    func finish() async throws -> String {
        stopAudio()
        guard let analyzer else { throw VoiceError.unavailable }
        let timeout = Task {
            try? await Task.sleep(for: .milliseconds(1500))
            guard !Task.isCancelled else { return }
            await analyzer.cancelAndFinishNow()
        }
        defer { timeout.cancel() }
        try await analyzer.finalizeAndFinishThroughEndOfInput()
        await resultTask?.value
        let text = finalText.isEmpty ? volatileText : finalText
        await reset()
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func cancel() async {
        stopAudio()
        await analyzer?.cancelAndFinishNow()
        resultTask?.cancel()
        await reset()
    }

    private func stopAudio() {
        if let engine {
            engine.stop()
            if tapInstalled { engine.inputNode.removeTap(onBus: 0) }
        }
        tapInstalled = false
        engine = nil
        continuation?.finish()
        continuation = nil
        if sessionActive {
            sessionActive = false
            Self.deactivateAudioSession()
        }
    }

    private func reset() async {
        analyzer = nil
        resultTask = nil
        finalText = ""
        volatileText = ""
    }

    /// 在非 MainActor 隔离上下文中安装音频 Tap，避免 Swift 6 对音频后台线程注入 MainActor 队列断言导致崩溃。
    private nonisolated static func installAudioTap(
        on input: AVAudioInputNode,
        sourceFormat: AVAudioFormat,
        targetFormat: AVAudioFormat,
        converter: AVAudioConverter,
        continuation: AsyncStream<AnalyzerInput>.Continuation,
        onLevel: @escaping @Sendable (Float) -> Void
    ) {
        var lastLevelTime: CFTimeInterval = 0
        input.installTap(onBus: 0, bufferSize: 1024, format: sourceFormat) { buffer, _ in
            if let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 {
                let count = Int(buffer.frameLength)
                var sum: Float = 0
                for index in 0..<count { sum += samples[index] * samples[index] }
                let level = min(1, sqrt(sum / Float(count)) * 8)
                let now = CACurrentMediaTime()
                if now - lastLevelTime >= 0.05 {
                    lastLevelTime = now
                    onLevel(level)
                }
            }
            let capacity = AVAudioFrameCount(Double(buffer.frameLength) * targetFormat.sampleRate / sourceFormat.sampleRate) + 32
            guard let output = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: capacity) else { return }
            var used = false
            var error: NSError?
            converter.convert(to: output, error: &error) { _, status in
                if used { status.pointee = .noDataNow; return nil }
                used = true
                status.pointee = .haveData
                return buffer
            }
            if error == nil, output.frameLength > 0 {
                continuation.yield(AnalyzerInput(buffer: output))
            }
        }
    }

    /// 在后台线程激活音频会话，消除主线程同步调用 AVAudioSession 导致的 UI 卡顿告警。
    private nonisolated static func activateAudioSession() async throws {
        try await Task.detached(priority: .userInitiated) {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement, options: [.duckOthers])
            try session.setActive(true)
        }.value
    }

    /// 在后台线程反激活音频会话并通知恢复后台音乐播放。
    private nonisolated static func deactivateAudioSession() {
        Task.detached(priority: .utility) {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    enum VoiceError: Error { case unavailable }
}
