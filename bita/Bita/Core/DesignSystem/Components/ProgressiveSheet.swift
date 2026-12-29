/**
 * [INPUT]: 依赖 SwiftUI PresentationDetent、DragGesture、设计令牌与 AppPaperTextureBackground。
 * [OUTPUT]: 提供 ProgressiveSheetStage、ProgressiveSheetDetentPolicy、PresentationDetent.progressivePeek、View.progressiveSheet 与 View.dockedBottomSheet 修饰器。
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
            .presentationCornerRadius(AppRadius.sheet)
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

    /// 贴底无镂空半屏抽屉（左右与底边贴合屏幕，消除 iOS 26 半屏系统 Sheet 悬浮内缩缝隙）。
    func dockedBottomSheet<Item: Identifiable, SheetContent: View>(
        item: Binding<Item?>,
        heightRatio: CGFloat? = nil,
        expandable: Bool = false,
        @ViewBuilder content: @escaping (Item, @escaping () -> Void) -> SheetContent
    ) -> some View {
        modifier(DockedBottomSheetModifier(item: item, heightRatio: heightRatio, expandable: expandable, sheetContent: content))
    }

    /// 贴底无镂空半屏抽屉（布尔绑定版本）。
    func dockedBottomSheet<SheetContent: View>(
        isPresented: Binding<Bool>,
        heightRatio: CGFloat? = nil,
        expandable: Bool = false,
        @ViewBuilder content: @escaping () -> SheetContent
    ) -> some View {
        let itemBinding = Binding<DockedBoolItem?>(
            get: { isPresented.wrappedValue ? DockedBoolItem() : nil },
            set: { if $0 == nil { isPresented.wrappedValue = false } }
        )
        return dockedBottomSheet(item: itemBinding, heightRatio: heightRatio, expandable: expandable) { _, _ in content() }
    }
}

private struct DockedBoolItem: Identifiable {
    let id = 0
}

private struct DockedBottomSheetModifier<Item: Identifiable, SheetContent: View>: ViewModifier {
    @Binding var item: Item?
    let heightRatio: CGFloat?
    let expandable: Bool
    let sheetContent: (Item, @escaping () -> Void) -> SheetContent
    @State private var dragOffset: CGFloat = 0
    @State private var isExpanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var transitionAnimation: Animation {
        reduceMotion ? .easeOut(duration: 0.18) : .spring(duration: 0.34, bounce: 0.12)
    }

    private func close() {
        withAnimation(transitionAnimation) {
            item = nil
            dragOffset = 0
            isExpanded = false
        }
    }

    func body(content: Content) -> some View {
        content.overlay {
            GeometryReader { proxy in
                let totalHeight = proxy.size.height + proxy.safeAreaInsets.bottom
                let activeRatio: CGFloat? = heightRatio.map { isExpanded ? 1.0 : $0 }
                let targetHeight: CGFloat? = activeRatio.map { max(240, totalHeight * $0 - min(0, dragOffset)) }
                ZStack(alignment: .bottom) {
                    if item != nil {
                        Color.black.opacity(0.28)
                            .ignoresSafeArea()
                            .transition(.opacity)
                            .onTapGesture { close() }
                    }
                    if let current = item {
                        VStack(spacing: 0) {
                            Capsule()
                                .fill(AppColor.borderSubtle)
                                .frame(width: 36, height: 4.5)
                                .padding(.top, 10)
                                .padding(.bottom, 4)
                                .frame(maxWidth: .infinity)
                                .contentShape(Rectangle())
                            sheetContent(current, close)
                        }
                        .padding(.bottom, proxy.safeAreaInsets.bottom)
                        .frame(maxWidth: .infinity)
                        .frame(height: targetHeight, alignment: .top)
                        .background { AppPaperTextureBackground() }
                        .clipShape(
                            UnevenRoundedRectangle(
                                topLeadingRadius: AppRadius.sheet,
                                bottomLeadingRadius: 0,
                                bottomTrailingRadius: 0,
                                topTrailingRadius: AppRadius.sheet,
                                style: .continuous
                            )
                        )
                        .shadow(color: AppColor.shadowPrimary.opacity(0.14), radius: 20, y: -4)
                        .offset(y: max(0, dragOffset))
                        .transition(reduceMotion ? .opacity : .move(edge: .bottom))
                        .gesture(sheetDragGesture)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .ignoresSafeArea()
                .animation(transitionAnimation, value: item != nil)
                .animation(transitionAnimation, value: isExpanded)
            }
        }
    }

    private var sheetDragGesture: some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .global)
            .onChanged { value in
                let dy = value.translation.height
                dragOffset = expandable && !isExpanded ? dy : max(0, dy)
            }
            .onEnded { value in
                let dy = value.translation.height
                let predicted = value.predictedEndTranslation.height
                if expandable && !isExpanded && (dy < -60 || predicted < -120) {
                    withAnimation(transitionAnimation) {
                        isExpanded = true
                        dragOffset = 0
                    }
                } else if expandable && isExpanded && (dy > 70 || predicted > 140) {
                    withAnimation(transitionAnimation) {
                        isExpanded = false
                        dragOffset = 0
                    }
                } else if !isExpanded && (dy > 80 || predicted > 140) {
                    close()
                } else {
                    withAnimation(transitionAnimation) { dragOffset = 0 }
                }
            }
    }
}
