/**
 * [INPUT]: 依赖 SwiftUI PresentationDetent 与设计系统圆角令牌 QiShiRadius。
 * [OUTPUT]: 提供 ProgressiveSheetStage、ProgressiveSheetDetentPolicy、PresentationDetent.progressivePeek 与 View.progressiveSheet 修饰器。
 * [POS]: 设计系统渐进披露抽屉规范入口，供食记、食谱、灶单与通用抽屉复用半屏起跳到全屏展开的统一交互。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

// =============================================================================
// 渐进披露抽屉阶段与高度策略
// =============================================================================

/// 渐进披露抽屉的展示阶段：概览半屏（peek）与详情全屏（expanded）。
enum ProgressiveSheetStage: Hashable, Sendable {
    case peek
    case expanded
}

/// 跨屏幕高度的半屏起跳计算策略。
/// 在小屏（如 SE）适度抬高下限以免 8 类概览卡片裁切，在大屏（如 Pro Max）封顶以维持半屏比例。
struct ProgressiveSheetDetentPolicy: Equatable, Sendable {
    let preferredRatio: CGFloat
    let minHeight: CGFloat
    let maxHeight: CGFloat
    let maxRatio: CGFloat

    static let standard = ProgressiveSheetDetentPolicy(
        preferredRatio: 0.56,
        minHeight: 436,
        maxHeight: 480,
        maxRatio: 0.68
    )

    func peekHeight(for maxDetentValue: CGFloat) -> CGFloat? {
        guard maxDetentValue.isFinite, maxDetentValue > 0 else { return nil }
        let upperBound = min(maxHeight, maxDetentValue * maxRatio)
        let lowerBound = min(minHeight, upperBound)
        let target = maxDetentValue * preferredRatio
        return min(max(target, lowerBound), upperBound)
    }

    static func detent(for stage: ProgressiveSheetStage) -> PresentationDetent {
        switch stage {
        case .peek: .progressivePeek
        case .expanded: .large
        }
    }

    static func stage(for detent: PresentationDetent) -> ProgressiveSheetStage {
        detent == .large ? .expanded : .peek
    }
}

/// 标准渐进披露概览挡位。
struct ProgressiveSheetPeekDetent: CustomPresentationDetent {
    static func height(in context: Context) -> CGFloat? {
        ProgressiveSheetDetentPolicy.standard.peekHeight(for: context.maxDetentValue)
    }
}

extension PresentationDetent {
    static let progressivePeek: PresentationDetent = .custom(ProgressiveSheetPeekDetent.self)
}

// =============================================================================
// 统一渐进披露抽屉修饰器
// =============================================================================

private struct ProgressiveSheetModifier: ViewModifier {
    @Binding var stage: ProgressiveSheetStage

    private var detentSelection: Binding<PresentationDetent> {
        Binding(
            get: { ProgressiveSheetDetentPolicy.detent(for: stage) },
            set: { stage = ProgressiveSheetDetentPolicy.stage(for: $0) }
        )
    }

    func body(content: Content) -> some View {
        content
            .presentationDetents([.progressivePeek, .large], selection: detentSelection)
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(QiShiRadius.sheet)
    }
}

private struct UnmanagedProgressiveSheetModifier: ViewModifier {
    @State private var stage: ProgressiveSheetStage

    init(initialStage: ProgressiveSheetStage) {
        _stage = State(initialValue: initialStage)
    }

    func body(content: Content) -> some View {
        content.progressiveSheet(stage: $stage)
    }
}

extension View {
    /// 应用渐进披露抽屉规范：默认半屏起跳，支持交互上拉与业务代码双向同步展开至全屏。
    func progressiveSheet(stage: Binding<ProgressiveSheetStage>) -> some View {
        modifier(ProgressiveSheetModifier(stage: stage))
    }

    /// 应用渐进披露抽屉规范（无需外部编程控制展开状态时使用）。
    func progressiveSheet(initialStage: ProgressiveSheetStage = .peek) -> some View {
        modifier(UnmanagedProgressiveSheetModifier(initialStage: initialStage))
    }
}
