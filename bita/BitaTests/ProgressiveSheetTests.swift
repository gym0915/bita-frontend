/**
 * [INPUT]: 依赖 Testing、SwiftUI PresentationDetent 与 ProgressiveSheetDetentPolicy。
 * [OUTPUT]: 验证渐进披露抽屉在 SE、标准屏、Pro、Pro Max、横屏与异常高度下的半屏计算及阶段映射。
 * [POS]: BitaTests 设计系统组件单测，固化跨设备半屏高度边界。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import CoreGraphics
import SwiftUI
import Testing
@testable import Bita

struct ProgressiveSheetTests {
    private let policy = ProgressiveSheetDetentPolicy.standard

    @Test func compactScreenLiftsToSafeUpperRatio() throws {
        // iPhone SE (667pt) 有效抽屉高度约 637pt：按 maxRatio=0.68 托底，保证 8 类概览卡不裁切。
        let height = try #require(policy.peekHeight(for: 637))
        #expect(abs(height - 637 * 0.68) < 0.01)
        #expect(height > 430)
        #expect(height < 637)
    }

    @Test func standardAndProScreensStayNearHalfHeight() throws {
        // iPhone 15/16 (maxDetentValue ≈ 783) 与 iPhone 16 Pro (≈ 802) 维持约 56% 抽屉高度（约半屏）。
        let standard = try #require(policy.peekHeight(for: 783))
        let pro = try #require(policy.peekHeight(for: 802))

        #expect(abs(standard - 783 * 0.56) < 0.01)
        #expect(abs(pro - 802 * 0.56) < 0.01)
        #expect(standard >= policy.minHeight)
        #expect(pro <= policy.maxHeight)
    }

    @Test func proMaxScreenCapsAtMaxPeekHeight() throws {
        // iPhone 16 Pro Max (maxDetentValue ≈ 884) 触发 480pt 上限，避免大屏半屏过高。
        let height = try #require(policy.peekHeight(for: 884))
        #expect(height == policy.maxHeight)
    }

    @Test func landscapeHeightNeverExceedsMaxRatio() throws {
        let height = try #require(policy.peekHeight(for: 360))
        #expect(abs(height - 360 * 0.68) < 0.01)
        #expect(height < 360)
    }

    @Test func invalidHeightsReturnNil() {
        #expect(policy.peekHeight(for: 0) == nil)
        #expect(policy.peekHeight(for: -120) == nil)
        #expect(policy.peekHeight(for: .nan) == nil)
        #expect(policy.peekHeight(for: .infinity) == nil)
    }

    @Test func stageAndDetentBidirectionalMapping() {
        #expect(ProgressiveSheetDetentPolicy.detent(for: .peek) == .progressivePeek)
        #expect(ProgressiveSheetDetentPolicy.detent(for: .expanded) == .large)
        #expect(ProgressiveSheetDetentPolicy.stage(for: .progressivePeek) == .peek)
        #expect(ProgressiveSheetDetentPolicy.stage(for: .large) == .expanded)
        #expect(ProgressiveSheetDetentPolicy.stage(for: .medium) == .peek)
    }
}
