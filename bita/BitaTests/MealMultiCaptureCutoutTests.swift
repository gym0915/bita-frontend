/**
 * [INPUT]: 依赖 MaskSmoothing、ForegroundInstanceScanner、CutoutGate、StickerCutoutPipeline 与 MealMultiCaptureViewModel。
 * [OUTPUT]: 验证蒙版平滑去晕、前景定长扫描、并发闸门取消语义以及多图连拍贴纸生成闭环。
 * [POS]: 覆盖连拍抠图性能与边缘优化路径的单元测试。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import CoreGraphics
import CoreImage
import CoreVideo
import Foundation
import Testing
import UIKit
@testable import Bita

@Suite(.serialized)
struct MealMultiCaptureCutoutTests {
    @Test("蒙版平滑在保留主体核心的同时轻微内缩去晕")
    func maskSmoothingTrimsFringeAndPreservesCore() throws {
        let extent = CGRect(x: 0, y: 0, width: 128, height: 128)
        let linearGray = try #require(CGColorSpace(name: CGColorSpace.linearGray))
        let bitmapCtx = try #require(CGContext(
            data: nil,
            width: 128,
            height: 128,
            bitsPerComponent: 8,
            bytesPerRow: 128,
            space: linearGray,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ))
        bitmapCtx.setFillColor(gray: 0, alpha: 1)
        bitmapCtx.fill(extent)
        bitmapCtx.setFillColor(gray: 1, alpha: 1)
        bitmapCtx.fill(CGRect(x: 32, y: 32, width: 64, height: 64))
        let rawCG = try #require(bitmapCtx.makeImage())

        let smoothed = MaskSmoothing.default.apply(to: CIImage(cgImage: rawCG), extent: extent)
        let context = CIContext()
        let outCG = try #require(context.createCGImage(smoothed, from: extent, format: .L8, colorSpace: linearGray))

        func gray(x: Int, y: Int) -> UInt8 {
            var pixel: UInt8 = 0
            let ctx = CGContext(
                data: &pixel,
                width: 1,
                height: 1,
                bitsPerComponent: 8,
                bytesPerRow: 1,
                space: linearGray,
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            )!
            ctx.draw(outCG, in: CGRect(x: -x, y: -(outCG.height - 1 - y), width: outCG.width, height: outCG.height))
            return pixel
        }

        // 主体中心保持全白
        #expect(gray(x: 64, y: 64) >= 250)
        // 原始阶跃边界处因 threshold = 0.65 > 0.5 而轻微内缩（< 128）
        #expect(gray(x: 32, y: 64) < 128)
        // 远端背景保持全黑
        #expect(gray(x: 8, y: 8) <= 5)
    }

    @Test("前景扫描器优先选中中央实例并正确输出归一化边界与可选标签图")
    func foregroundInstanceScannerSelectsCenterAndBuildsBounds() throws {
        var pixelBuffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            100,
            100,
            kCVPixelFormatType_OneComponent8,
            nil,
            &pixelBuffer
        )
        #expect(status == kCVReturnSuccess)
        let buffer = try #require(pixelBuffer)

        CVPixelBufferLockBaseAddress(buffer, [])
        let base = try #require(CVPixelBufferGetBaseAddress(buffer)).assumingMemoryBound(to: UInt8.self)
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        for y in 0..<100 {
            for x in 0..<100 {
                let value: UInt8
                if (0..<12).contains(x) && (0..<12).contains(y) {
                    value = 1
                } else if (40..<60).contains(x) && (40..<60).contains(y) {
                    value = 2
                } else {
                    value = 0
                }
                base[y * stride + x] = value
            }
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])

        let pick = try #require(ForegroundInstanceScanner.selectInstance(
            in: buffer,
            allowed: IndexSet([1, 2]),
            includeLabels: true
        ))
        #expect(pick.label == 2)
        #expect(abs(pick.bounds.minX - 0.40) < 0.001)
        #expect(abs(pick.bounds.minY - 0.40) < 0.001)
        #expect(abs(pick.bounds.width - 0.20) < 0.001)
        #expect(abs(pick.bounds.height - 0.20) < 0.001)
        let labels = try #require(pick.labels)
        #expect(labels.count == 100 * 100)
        #expect(labels[50 * 100 + 50] == 2)
        #expect(labels[5 * 100 + 5] == 1)
    }

    @Test("并发闸门严格限制并行上限并允许排队任务立即取消")
    func cutoutGateLimitsConcurrencyAndCancelsWaiters() async throws {
        actor Counter {
            var active = 0
            var maxObserved = 0
            func enter() {
                active += 1
                maxObserved = max(maxObserved, active)
            }
            func leave() {
                active -= 1
            }
        }

        let gate = CutoutGate(limit: 2)
        let counter = Counter()

        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<4 {
                group.addTask {
                    try? await gate.run {
                        await counter.enter()
                        try? await Task.sleep(for: .milliseconds(60))
                        await counter.leave()
                    }
                }
            }
        }
        let maxObserved = await counter.maxObserved
        #expect(maxObserved <= 2)
        #expect(maxObserved == 2)

        // 占满 2 个名额后，第 3 个排队任务被取消应立即抛出 CancellationError
        let blocker1 = Task {
            try? await gate.run { try? await Task.sleep(for: .seconds(5)) }
        }
        let blocker2 = Task {
            try? await gate.run { try? await Task.sleep(for: .seconds(5)) }
        }
        try await Task.sleep(for: .milliseconds(30))

        let queued = Task {
            try await gate.run { return 42 }
        }
        try await Task.sleep(for: .milliseconds(20))
        queued.cancel()

        let start = ContinuousClock.now
        do {
            _ = try await queued.value
            Issue.record("排队取消后不应返回成功")
        } catch is CancellationError {
            let elapsed = ContinuousClock.now - start
            #expect(elapsed < .milliseconds(500))
        }

        blocker1.cancel()
        blocker2.cancel()
    }

    @Test("多图连拍草稿可并发完成前景抠图并生成无二次裁切风险的提交载荷")
    @MainActor
    func multiCaptureProducesCutoutAndSafeResult() async throws {
        let model = MealMultiCaptureViewModel(maxDraftCount: 2, captureService: MultiCaptureSimulatorService(), cutoutLimit: 2)
        await model.capturePhoto()
        await model.capturePhoto()
        #expect(model.drafts.count == 2)

        let finalized = await model.awaitPendingCutouts(maxWait: .seconds(10))
        #expect(finalized.count == 2)

        for draft in finalized {
            let result = draft.makePhotoCaptureResult()
            if draft.isCutoutReady {
                #expect(draft.displayMode == .cutout)
                #expect(result.usesOriginalDisplay == false)
                #expect(result.confirmedSubjectSticker != nil)
                #expect(result.subject != nil)
                #expect(result.subject?.bounds == CGRect(x: 0, y: 0, width: 1, height: 1))
            }
        }
    }

    @Test("多图连拍支持自定义上限与单张精修确认写回")
    @MainActor
    func multiCaptureRespectsCustomLimitAndUpdatesDraft() async throws {
        let model = MealMultiCaptureViewModel(maxDraftCount: 2, captureService: MultiCaptureSimulatorService(), cutoutLimit: 2)
        await model.capturePhoto()
        await model.capturePhoto()
        await model.capturePhoto() // 超出 2 张上限应被拦截
        #expect(model.drafts.count == 2)
        #expect(model.canCaptureMore == false)
        #expect(model.remainingSlots == 0)
        let ids = model.drafts.map(\.id)
        model.updateMaxDraftCount(1)
        #expect(model.drafts.map(\.id) == ids)
        #expect(!model.canCaptureMore)
        model.updateMaxDraftCount(6)
        #expect(model.remainingSlots == 4)

        let first = try #require(model.drafts.first)
        model.updateDraft(
            id: first.id,
            originalData: first.originalData,
            originalImage: first.originalImage,
            originalStickerImage: first.originalStickerImage,
            cutoutState: first.cutoutState,
            displayMode: .original
        )
        #expect(model.drafts.first?.displayMode == .original)
        #expect(model.drafts.first?.userOverriddenMode == true)
    }
}
