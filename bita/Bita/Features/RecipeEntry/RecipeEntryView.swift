/**
 * [INPUT]: 依赖 SwiftUI、UIKit、设计系统、草稿存储和原文校验。
 * [OUTPUT]: 提供入谱编辑器和异步提交结果反馈。
 * [POS]: 仅在提交被接收后清空草稿并关页；遇计费拦截时保留草稿并留在当前页。失败或拒绝任务可独立编辑原文。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI
import UIKit

struct RecipeEntryView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppSession.self) private var session: AppSession?
    @Environment(\.scenePhase) private var scenePhase
    @State private var draftStore: RecipeEntryDraftStore?
    @State private var didLoadDraft = false
    @State private var sourceText: String
    @State private var isSubmitting = false
    @State private var didSubmit = false
    @State private var submitTask: Task<Void, Never>?
    @State private var isKeyboardVisible = false
    @State private var clearedSource: String?
    @State private var notice: FooterNotice?

    private enum FooterNotice: String {
        case tooShort = "recipeEntry.footer.tooShort"
        case tooLong = "recipeEntry.footer.tooLong"
        case duplicateActive = "recipeEntry.footer.duplicateActive"
        case duplicateFailed = "recipeEntry.footer.duplicateFailed"
        case draftRestored = "recipeEntry.footer.draftRestored"
        case clipboardEmpty = "recipeEntry.footer.clipboardEmpty"
    }

    private enum FooterSlot: Hashable {
        case notice(FooterNotice)
        case undo
        case paste
        case clear
    }

    private enum SampleRecipe: String, CaseIterable, Identifiable {
        case scallionBeef
        case tomatoEgg

        var id: String { rawValue }
        var titleKey: String { "recipeEntry.samples.\(rawValue).title" }
        var textKey: String { "recipeEntry.samples.\(rawValue).text" }
    }

    let replacingFailedTaskID: UUID?
    let allowsSampleSuggestions: Bool
    let onConfirm: (String, UUID?) async -> RecipeGenerationSubmitResult

    init(
        initialSourceText: String = "",
        replacingFailedTaskID: UUID? = nil,
        accountStorageKey: String? = nil,
        allowsSampleSuggestions: Bool = true,
        onConfirm: @escaping (String, UUID?) async -> RecipeGenerationSubmitResult
    ) {
        _draftStore = State(initialValue: RecipeEntryDraftStore(
            replacingFailedTaskID: replacingFailedTaskID, accountStorageKey: accountStorageKey
        ))
        _sourceText = State(initialValue: initialSourceText)
        self.replacingFailedTaskID = replacingFailedTaskID
        self.allowsSampleSuggestions = allowsSampleSuggestions
        self.onConfirm = onConfirm
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            RecipePaperEditor(text: Binding(get: { sourceText }, set: { replaceSource($0) }))
                .padding(.horizontal, AppSpacing.regular)
            if showsSampleSuggestions {
                sampleSuggestions
                    .transition(.opacity)
            }
            footer
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: showsSampleSuggestions)
        .background(AppPaperTextureBackground())
        .membershipPromptHost()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("recipe-entry-screen")
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            isKeyboardVisible = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            isKeyboardVisible = false
        }
        .onAppear {
            guard !didLoadDraft else { return }
            didLoadDraft = true
            if let restored = draftStore?.restore() {
                sourceText = restored
                notice = .draftRestored
            }
        }
        .interactiveDismissDisabled(isSubmitting)
        .onDisappear {
            submitTask?.cancel()
            flushDraft(closing: true)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { flushDraft(closing: false) }
        }
        .task(id: clearedSource) {
            guard clearedSource != nil else { return }
            do {
                try await Task.sleep(for: .seconds(4))
                guard !Task.isCancelled else { return }
                clearedSource = nil
                flushDraft(closing: false)
            } catch { }
        }
        .task(id: notice) {
            guard notice == .clipboardEmpty || notice == .draftRestored else { return }
            do {
                try await Task.sleep(for: .seconds(2.5))
                if !Task.isCancelled { notice = nil }
            } catch { }
        }
    }

    private var showsSampleSuggestions: Bool {
        allowsSampleSuggestions
            && replacingFailedTaskID == nil
            && trimmedSourceLength == 0
            && clearedSource == nil
    }

    private var sampleSuggestions: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: AppSpacing.xSmall) {
                Text("recipeEntry.samples.label")
                    .foregroundStyle(AppColor.textMuted)
                ForEach(SampleRecipe.allCases) { sample in
                    Button {
                        applySample(sample)
                    } label: {
                        Text(LocalizedStringKey(sample.titleKey))
                            .foregroundStyle(AppColor.textSecondary)
                            .padding(.horizontal, AppSpacing.small)
                            .padding(.vertical, AppSpacing.xxSmall + 2)
                            .background(AppColor.surfaceSubtle, in: Capsule())
                            .overlay {
                                Capsule()
                                    .stroke(AppColor.borderSubtle, lineWidth: AppBorder.hairline)
                            }
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("recipe-entry-sample-\(sample.rawValue)")
                }
            }
            .padding(.leading, AppRecipePaperLayout.textInset + AppSpacing.regular)
            .padding(.trailing, AppSpacing.large)
            .padding(.vertical, AppSpacing.xSmall)
        }
        .appTypography(.metadata, lineSpacing: 0)
        .accessibilityIdentifier("recipe-entry-samples")
    }

    private var footer: some View {
        HStack(spacing: AppSpacing.xSmall) {
            footerAction
                .id(footerSlot)
                .transition(.opacity)
            if notice == .draftRestored {
                Button("recipeEntry.footer.clear", action: clearSource)
                    .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
            characterCount
            if isKeyboardVisible {
                Button {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                } label: {
                    Image(systemName: "keyboard.chevron.compact.down")
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("recipeEntry.footer.dismissKeyboard")
                .transition(.opacity)
            }
        }
        .appTypography(.metadata, lineSpacing: 0)
        .foregroundStyle(AppColor.textSecondary)
        .frame(minHeight: 44)
        .padding(.leading, AppRecipePaperLayout.textInset + AppSpacing.regular)
        .padding(.trailing, AppSpacing.large)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(AppColor.borderSubtle.opacity(0.6))
                .frame(height: 0.5)
                .allowsHitTesting(false)
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: footerSlot)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: isKeyboardVisible)
    }

    private var footerSlot: FooterSlot {
        if let notice { return .notice(notice) }
        if clearedSource != nil { return .undo }
        return trimmedSourceLength == 0 ? .paste : .clear
    }

    @ViewBuilder
    private var footerAction: some View {
        switch footerSlot {
        case .notice(let notice):
            let isAlert = notice != .clipboardEmpty && notice != .draftRestored
            let tint = isAlert ? AppColor.statusError : AppColor.textSecondary
            HStack(spacing: AppSpacing.xxSmall) {
                Image(systemName: noticeIcon(notice, isAlert: isAlert))
                    .font(AppTypography.symbolFont(12, weight: .semibold))
                    .accessibilityHidden(true)
                Text(LocalizedStringKey(notice.rawValue))
                    .fontWeight(.medium)
                    .lineLimit(1)
            }
            .foregroundStyle(tint)
            .padding(.horizontal, AppSpacing.small)
            .padding(.vertical, AppSpacing.xxSmall + 2)
            .background(isAlert ? tint.opacity(0.10) : AppColor.surfaceSubtle, in: Capsule())
        case .undo:
            Button("recipeEntry.footer.undo") {
                if let clearedSource { replaceSource(clearedSource) }
            }
            .buttonStyle(.plain)
        case .paste:
            Button(action: paste) {
                HStack(spacing: AppSpacing.xxSmall) {
                    Image(systemName: "doc.on.clipboard")
                        .font(AppTypography.symbolFont(12, weight: .semibold))
                        .accessibilityHidden(true)
                    Text("recipeEntry.footer.paste")
                        .fontWeight(.medium)
                }
                .foregroundStyle(AppColor.textInverse)
                .padding(.horizontal, AppSpacing.regular)
                .padding(.vertical, AppSpacing.xSmall)
                .background(AppColor.brandPrimary, in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
        case .clear:
            Button("recipeEntry.footer.clear", action: clearSource)
            .buttonStyle(.plain)
        }
    }

    private func clearSource() {
        guard !isSubmitting else { return }
        notice = nil
        draftStore?.flush(sourceText)
        clearedSource = sourceText
        sourceText = ""
    }

    private func noticeIcon(_ notice: FooterNotice, isAlert: Bool) -> String {
        if isAlert { return "exclamationmark.circle.fill" }
        return notice == .draftRestored ? "checkmark" : "doc.on.clipboard"
    }

    private var characterCount: some View {
        HStack(spacing: AppSpacing.xxSmall) {
            if trimmedSourceLength >= RecipeSourceValidation.warningThreshold {
                Text(verbatim: "\(trimmedSourceLength.formatted()) / \(RecipeSourceValidation.maximumLength.formatted())")
            } else {
                Text(trimmedSourceLength.formatted())
                Text("recipeEntry.input.characterUnit")
            }
        }
        .monospacedDigit()
        .foregroundStyle(trimmedSourceLength > RecipeSourceValidation.maximumLength ? AppColor.statusError : AppColor.textSecondary)
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("recipe-entry-character-count")
    }

    private var header: some View {
        HStack(alignment: .center) {
            Text("recipeEntry.title")
                .appTypography(.titleEditorial, lineSpacing: 0)
                .foregroundStyle(AppColor.textPrimary)
            Spacer(minLength: AppSpacing.regular)
            AppButton(background: .color(AppColor.brandPrimary), size: .icon, isLoading: isSubmitting, fillsWidth: false, action: confirm) {
                AppIconView(icon: .check, size: AppIconSize.regular, isDecorative: true, tint: AppColor.textInverse)
            }
            .opacity(isOutsideLengthRange ? 0.38 : 1)
            .disabled(trimmedSourceLength == 0 || isSubmitting)
            .accessibilityLabel("recipeEntry.confirm")
            .accessibilityIdentifier("recipe-entry-confirm")
        }
        .padding(.leading, AppRecipePaperLayout.textInset + AppSpacing.regular)
        .padding(.trailing, AppSpacing.large)
        .padding(.top, AppSpacing.medium)
        .padding(.bottom, AppSpacing.regular)
    }

    private var trimmedSourceLength: Int {
        RecipeSourceValidation.normalizedForSubmission(sourceText).utf16.count
    }

    private var isOutsideLengthRange: Bool {
        (1..<RecipeSourceValidation.minimumLength).contains(trimmedSourceLength)
            || trimmedSourceLength > RecipeSourceValidation.maximumLength
    }

    private func replaceSource(_ text: String) {
        guard !isSubmitting, text != sourceText else { return }
        sourceText = text
        clearedSource = nil
        draftStore?.scheduleSave(text)
        switch (notice, RecipeSourceValidation.validate(text)) {
        case (.tooShort, .tooShort), (.tooLong, .tooLong): break
        default: notice = nil
        }
    }

    private func flushDraft(closing: Bool) {
        guard didLoadDraft, !didSubmit else { return }
        draftStore?.flush(closing ? sourceText : clearedSource ?? sourceText)
    }

    private func paste() {
        guard !isSubmitting else { return }
        guard let text = UIPasteboard.general.string, !text.isEmpty else {
            notice = .clipboardEmpty
            return
        }
        replaceSource(text)
        session?.emitFeedback(.selection)
    }

    private func applySample(_ sample: SampleRecipe) {
        guard !isSubmitting else { return }
        let text = String(localized: String.LocalizationValue(sample.textKey), locale: locale)
        replaceSource(text)
        session?.emitFeedback(.selection)
    }

    private func showWarning(_ notice: FooterNotice) {
        self.notice = notice
        session?.emitFeedback(.warning)
    }

    private func confirm() {
        guard !isSubmitting else { return }
        let source: String
        switch RecipeSourceValidation.validate(sourceText) {
        case .valid(let normalized): source = normalized
        case .empty: return
        case .tooShort:
            showWarning(.tooShort)
            return
        case .tooLong:
            showWarning(.tooLong)
            return
        }

        isSubmitting = true
        submitTask = Task { @MainActor in
            defer { submitTask = nil }
            let result = await onConfirm(source, replacingFailedTaskID)
            if result == .submitted {
                didSubmit = true
                sourceText = ""
                draftStore?.flush("")
                dismiss()
                return
            }

            isSubmitting = false
            guard !Task.isCancelled else { return }
            switch result {
            case .duplicateInActiveQueue: showWarning(.duplicateActive)
            case .duplicateInFailedQueue: showWarning(.duplicateFailed)
            case .billingBlocked: break
            case .invalidInput, .saveFailed: session?.emitFeedback(.warning)
            case .submitted: break
            }
        }
    }
}

/// 保留系统选区、输入法与撤销；固定段落行高让自动折行也落在同一纸张网格上。
private struct RecipePaperEditor: UIViewRepresentable {
    @Environment(\.locale) private var locale
    @ScaledMetric(relativeTo: .body) private var lineHeight = AppRecipePaperLayout.lineHeight
    @ScaledMetric(relativeTo: .body) private var fontSize = AppRecipePaperLayout.fontSize
    @Binding var text: String

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> RecipePaperEditorContainer {
        let view = RecipePaperEditorContainer()
        view.editor.delegate = context.coordinator
        view.editor.accessibilityIdentifier = "recipe-entry-source"
        return view
    }

    func updateUIView(_ view: RecipePaperEditorContainer, context: Context) {
        context.coordinator.parent = self
        let font = AppTypography.bodyUIFont(locale: locale, size: fontSize)
        let paragraph = NSMutableParagraphStyle()
        let height = max(lineHeight, font.lineHeight + AppSpacing.regular)
        paragraph.minimumLineHeight = height
        paragraph.maximumLineHeight = height
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: UIColor(AppColor.textPrimary),
            .paragraphStyle: paragraph,
            .kern: fontSize * AppRecipePaperLayout.trackingRatio,
        ]
        // 组合输入期间不重写 attributedText，避免打断中文输入法的候选状态。
        if view.editor.markedTextRange == nil,
           view.editor.text != text || view.lineHeight != height || view.editor.font != font {
            let selection = view.editor.selectedRange
            view.editor.attributedText = NSAttributedString(string: text, attributes: attributes)
            view.editor.selectedRange = NSRange(location: min(selection.location, (text as NSString).length), length: 0)
        }
        view.editor.typingAttributes = attributes
        view.editor.tintColor = UIColor(AppColor.textPrimary)
        view.editor.accessibilityLabel = String(localized: "recipeEntry.input.label", locale: locale)
        var hintAttributes = attributes
        hintAttributes[.foregroundColor] = UIColor(AppColor.textSecondary)
        view.placeholder.attributedText = NSAttributedString(
            string: String(localized: "recipeEntry.input.hint", locale: locale),
            attributes: hintAttributes
        )
        view.placeholder.isHidden = !text.isEmpty
        view.lineHeight = height
        view.paper.lineHeight = height
        view.paper.setNeedsDisplay()
        view.setNeedsLayout()
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: RecipePaperEditor
        init(_ parent: RecipePaperEditor) { self.parent = parent }

        func textViewDidChange(_ textView: UITextView) {
            parent.text = textView.text
            (textView.superview as? RecipePaperEditorContainer)?.placeholder.isHidden = !textView.text.isEmpty
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            guard let view = scrollView.superview as? RecipePaperEditorContainer else { return }
            view.paper.scrollOffset = scrollView.contentOffset.y
            view.paper.setNeedsDisplay()
        }
    }
}

private final class RecipePaperEditorContainer: UIView {
    let paper = RecipePaperRulingView()
    let editor = UITextView()
    let placeholder = UILabel()
    var lineHeight = AppRecipePaperLayout.lineHeight

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        paper.backgroundColor = .clear
        paper.isUserInteractionEnabled = false
        paper.isAccessibilityElement = false
        editor.backgroundColor = .clear
        editor.textContainerInset = UIEdgeInsets(top: 0, left: AppRecipePaperLayout.textInset, bottom: AppSpacing.regular, right: AppSpacing.xSmall)
        editor.textContainer.lineFragmentPadding = 0
        editor.keyboardDismissMode = .interactive
        editor.alwaysBounceVertical = true
        editor.showsVerticalScrollIndicator = false
        editor.showsHorizontalScrollIndicator = false
        placeholder.numberOfLines = 0
        placeholder.isUserInteractionEnabled = false
        placeholder.isAccessibilityElement = false
        addSubview(paper)
        addSubview(editor)
        addSubview(placeholder)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        paper.frame = bounds
        // 只移动编辑视口，不修改段落基线，避免 TextKit 改变每行的实际高度。
        let textOffset = AppRecipePaperLayout.textVerticalOffset
        editor.frame = CGRect(x: 0, y: textOffset, width: bounds.width, height: bounds.height - textOffset)
        let inset = AppRecipePaperLayout.textInset
        let width = max(0, bounds.width - inset - AppSpacing.xSmall)
        let size = placeholder.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        placeholder.frame = CGRect(x: inset, y: textOffset, width: width, height: size.height)
        paper.setNeedsDisplay()
    }
}

/// 网格按内容偏移绘制，键盘出现及滚动时都不改变文字与横线的相位。
private final class RecipePaperRulingView: UIView {
    var lineHeight = AppRecipePaperLayout.lineHeight
    var scrollOffset: CGFloat = 0

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        let layout = AppRecipePaperLayout.self
        let first = floor(scrollOffset / lineHeight)
        let rows = Int(ceil(bounds.height / lineHeight)) + 2
        for row in 0..<rows {
            let y = (first + CGFloat(row)) * lineHeight + lineHeight * layout.rulePositionRatio - scrollOffset
            context.setStrokeColor(UIColor(AppColor.textMuted).withAlphaComponent(layout.ruleOpacity).cgColor)
            context.setLineWidth(AppBorder.hairline)
            context.setLineDash(phase: 0, lengths: [layout.dashLength, layout.dashGap])
            context.move(to: CGPoint(x: layout.ruleInset, y: y))
            context.addLine(to: CGPoint(x: bounds.width, y: y))
            context.strokePath()
            context.setLineDash(phase: 0, lengths: [])
            let hole = CGRect(x: layout.holeCenter - layout.holeRadius, y: y - layout.holeRadius, width: layout.holeRadius * 2, height: layout.holeRadius * 2)
            context.setFillColor(UIColor(AppColor.surfaceSubtle).withAlphaComponent(layout.holeOpacity).cgColor)
            context.fillEllipse(in: hole)
            context.setStrokeColor(UIColor(AppColor.shadowPrimary).withAlphaComponent(layout.holeBorderOpacity).cgColor)
            context.strokeEllipse(in: hole)
        }
    }
}

/// 确定性的透明纤维贴图只生成一次，浅深色共用纹理并透出语义纸色。
private enum RecipePaperTexture {
    static let tile: UIImage = {
        let size = AppRecipePaperLayout.textureSize
        return UIGraphicsImageRenderer(size: CGSize(width: size, height: size)).image { renderer in
            var seed: UInt64 = 14
            func random() -> CGFloat {
                seed = seed &* 6364136223846793005 &+ 1
                return CGFloat((seed >> 32) % 10000) / 10000
            }
            let context = renderer.cgContext
            context.setLineWidth(AppBorder.hairline)
            for _ in 0..<AppRecipePaperLayout.fiberCount {
                let x = random() * size
                let y = random() * size
                let length = 1 + random() * 4
                let rise = random() * 3 - 1.5
                context.setStrokeColor(UIColor.black.withAlphaComponent(0.025 + random() * 0.055).cgColor)
                context.move(to: CGPoint(x: x, y: y))
                context.addLine(to: CGPoint(x: x + length, y: y + rise))
                context.strokePath()
                context.setStrokeColor(UIColor.white.withAlphaComponent(0.15).cgColor)
                context.move(to: CGPoint(x: x, y: y + 0.5))
                context.addLine(to: CGPoint(x: x + length, y: y + rise + 0.5))
                context.strokePath()
            }
        }
    }()
}

#if DEBUG
#Preview("Recipe entry") {
    RecipeEntryView(onConfirm: { _, _ in .submitted })
}

extension RecipeDraft {
    static let fixture = RecipeDraft(
        name: "葱爆牛肉", cuisineTags: ["粤菜"], category: "red_meat",
        season: ["四季"], cookingMethods: ["炒"], difficulty: "中等",
        time: .init(prepActiveMinutes: 15, prepWaitMinutes: 0, stepsActiveMinutes: 8, stepsWaitMinutes: 0, basis: "全部估算"),
        servings: .init(estimatedPeople: 2), equipment: [.init(name: "炒锅", required: true)],
        ingredients: [
            .init(name: "新鲜嫩牛肉", uses: [.init(at: "切牛肉", quantityValue: 300, unit: "g", anchor: "嫩牛肉")]),
            .init(name: "大葱", uses: [.init(at: "切葱", quantityValue: 80, unit: "g", anchor: "大葱")]),
            .init(name: "洋葱", uses: [.init(at: "处理配料", quantityValue: 0.5, unit: "个", anchor: "洋葱")]),
            .init(name: "大蒜", uses: [.init(at: "处理配料", quantityValue: 3, unit: "瓣", anchor: "大蒜")]),
            .init(name: "黑胡椒", uses: [.init(at: "处理黑胡椒", quantityValue: 2, unit: "g", anchor: "黑胡椒")]),
            .init(name: "料酒", uses: [.init(at: "牛肉回锅", quantityValue: 15, unit: "ml", anchor: "料酒")]),
            .init(name: "玉米油", uses: [.init(at: "炒牛肉", quantityValue: 15, unit: "ml", anchor: "玉米油"), .init(at: "炒香料头", quantityValue: 5, unit: "ml", anchor: "补油")]),
            .init(name: "淀粉", uses: [.init(at: "调碗芡", quantityValue: 5, unit: "g", anchor: "淀粉")]),
            .init(name: "味精", uses: [.init(at: "调碗芡", quantityValue: 0.5, unit: "g", anchor: "味精")]),
            .init(name: "盐", uses: [.init(at: "调碗芡", quantityValue: 2, unit: "g", anchor: "盐")]),
            .init(name: "白胡椒", uses: [.init(at: "调碗芡", quantityValue: 0.5, unit: "g", anchor: "白胡椒")]),
            .init(name: "生抽", uses: [.init(at: "调碗芡", quantityValue: 15, unit: "ml", anchor: "生抽")]),
            .init(name: "水", uses: [.init(at: "调碗芡", quantityValue: 30, unit: "ml", anchor: "清水")]),
        ],
        flavor: .init(taste: "咸鲜", mouthfeel: "嫩滑"),
        tools: [.init(name: "刀"), .init(name: "案板"), .init(name: "碗")],
        preparation: [
            .init(step: "处理配料", details: "洋葱切好备用，大蒜拍裂。"),
            .init(step: "切葱", details: "大葱切斜刀，另切葱段备用。"),
            .init(step: "切牛肉", details: "嫩牛肉逆纹尽量切成薄片，不做腌制。"),
            .init(step: "调碗芡", details: "淀粉、味精、盐、白胡椒、生抽加清水调成碗芡。"),
            .init(step: "处理黑胡椒", details: "黑胡椒处理成大颗粒备用。"),
        ],
        steps: [
            .init(order: 1, step: "炒牛肉", details: "炒锅烧热后加玉米油润锅，稍微放凉后下牛肉片划散。"),
            .init(order: 2, step: "盛出牛肉", details: "加入大颗粒黑胡椒，将牛肉炒到七分熟后盛出，让余温继续加热。", tips: ["不要炒老"]),
            .init(order: 3, step: "炒香料头", details: "锅中补油，下葱、蒜和洋葱组成的料头炒香，避开析出的血水。"),
            .init(order: 4, step: "牛肉回锅", details: "牛肉回锅翻炒，烹入料酒，下葱段炒匀。"),
            .init(order: 5, step: "加入碗芡", details: "倒入碗芡快速炒匀，做出明油亮芡，让汁水紧裹在牛肉表面。"),
        ],
        tips: ["爆炒讲究火候，所有配料应提前备好。"]
    )
}
#endif
