/**
 * [INPUT]: 依赖原文校验规则、菜谱生成器和菜谱仓库。
 * [OUTPUT]: 提供入谱草稿生成、编辑与保存状态。
 * [POS]: 遗留草稿流程与现行入谱页面共用原文校验规则。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation
import Observation

enum RecipeEntryInputError: Equatable {
    case empty
    case tooShort
    case tooLong

    var localizationKey: String {
        switch self {
        case .empty: "recipeEntry.input.error.empty"
        case .tooShort: "recipeEntry.footer.tooShort"
        case .tooLong: "recipeEntry.footer.tooLong"
        }
    }
}

enum RecipeEntryState: Equatable {
    case idle
    case generating(previousDraft: RecipeDraft?)
    case draft(RecipeDraft)
    case failed(error: QiShiAIError, previousDraft: RecipeDraft?)

    var draft: RecipeDraft? {
        switch self {
        case .idle: nil
        case .generating(let draft), .failed(_, let draft): draft
        case .draft(let draft): draft
        }
    }

    var isGenerating: Bool {
        if case .generating = self { return true }
        return false
    }
}

@MainActor
@Observable
final class RecipeEntryViewModel {
    static let minimumSourceLength = RecipeSourceValidation.minimumLength

    var sourceText = "" {
        didSet { inputError = nil }
    }
    private(set) var state: RecipeEntryState = .idle
    private(set) var inputError: RecipeEntryInputError?
    private(set) var saveError: RecipeRepositoryError?
    private(set) var isSaving = false

    private let generator: any RecipeDraftGenerating
    private let repository: any RecipeRepository
    private var generationTask: Task<Void, Never>?
    private var activeRequestID = UUID()
    private var generatedDraft: RecipeDraft?
    private var didConfirm = false

    init(
        generator: any RecipeDraftGenerating,
        repository: any RecipeRepository = InMemoryRecipeRepository()
    ) {
        self.generator = generator
        self.repository = repository
    }

    var currentDraft: RecipeDraft? { state.draft }

    var isDraftEdited: Bool {
        guard let generatedDraft, let currentDraft else { return false }
        return generatedDraft != currentDraft
    }

    var requiresRegenerationConfirmation: Bool {
        currentDraft != nil && isDraftEdited
    }

    /// 返回 false 表示当前草稿已编辑，需要调用方先向用户确认整体替换。
    @discardableResult
    func generate(replacingEditedDraft: Bool = false) -> Bool {
        let source: String
        switch RecipeSourceValidation.validate(sourceText) {
        case .valid(let normalized):
            source = normalized
        case .empty:
            inputError = .empty
            return false
        case .tooShort:
            inputError = .tooShort
            return false
        case .tooLong:
            inputError = .tooLong
            return false
        }
        guard replacingEditedDraft || !requiresRegenerationConfirmation else {
            QiShiLogger.notice(.recipeGeneration, "entry.generateNeedsReplacementConfirmation")
            return false
        }

        sourceText = source
        inputError = nil
        saveError = nil
        generationTask?.cancel()
        let requestID = UUID()
        activeRequestID = requestID
        let previousDraft = currentDraft
        state = .generating(previousDraft: previousDraft)
        QiShiLogger.info(
            .recipeGeneration,
            "entry.generationStarted request=\(requestID) sourceCharacters=\(source.count) replacingDraft=\(previousDraft != nil)"
        )

        generationTask = Task { [weak self, generator] in
            do {
                let draft = try await generator.generateDraft(from: source)
                guard let self, self.activeRequestID == requestID, !Task.isCancelled else {
                    QiShiLogger.notice(.recipeGeneration, "entry.generationResultIgnored request=\(requestID) cancelled=\(Task.isCancelled)")
                    return
                }
                self.generatedDraft = draft
                self.state = .draft(draft)
                QiShiLogger.info(
                    .recipeGeneration,
                    "entry.generationCompleted request=\(requestID) ingredients=\(draft.ingredients.count) steps=\(draft.steps.count)"
                )
            } catch {
                guard let self, self.activeRequestID == requestID, !Task.isCancelled else {
                    QiShiLogger.notice(.recipeGeneration, "entry.generationFailureIgnored request=\(requestID) error=\(QiShiLogger.describe(error))")
                    return
                }
                let aiError = error as? QiShiAIError ?? .unknown
                self.state = .failed(error: aiError, previousDraft: previousDraft)
                QiShiLogger.error(
                    .recipeGeneration,
                    "entry.generationFailed request=\(requestID) errorKey=\(aiError.localizationKey) error=\(QiShiLogger.describe(error))"
                )
            }
        }
        return true
    }

    func cancelGeneration() {
        guard case .generating(let previousDraft) = state else {
            QiShiLogger.warning(.recipeGeneration, "entry.cancelIgnored reason=noActiveGeneration")
            return
        }
        let cancelledRequestID = activeRequestID
        activeRequestID = UUID()
        generationTask?.cancel()
        generationTask = nil
        state = previousDraft.map(RecipeEntryState.draft) ?? .idle
        QiShiLogger.notice(.recipeGeneration, "entry.generationCancelled request=\(cancelledRequestID)")
    }

    func updateDraft(_ draft: RecipeDraft) {
        guard !state.isGenerating else {
            QiShiLogger.warning(.recipeGeneration, "entry.draftEditIgnored reason=generationInProgress")
            return
        }
        saveError = nil
        state = .draft(draft)
    }

    func confirmDraft() -> Recipe? {
        guard !didConfirm else {
            QiShiLogger.warning(.recipeGeneration, "entry.saveRejected reason=alreadyConfirmed")
            return nil
        }
        guard !isSaving else {
            QiShiLogger.warning(.recipeGeneration, "entry.saveRejected reason=saveInProgress")
            return nil
        }
        guard let currentDraft else {
            QiShiLogger.warning(.recipeGeneration, "entry.saveRejected reason=noDraft")
            return nil
        }
        isSaving = true
        defer { isSaving = false }

        do {
            let validated = try currentDraft.validated()
            let recipe = try Recipe(confirmedDraft: validated)
            try repository.save(recipe)
            QiShiLogger.logCompletedRecipe(recipe)
            didConfirm = true
            saveError = nil
            state = .draft(validated)
            QiShiLogger.info(.recipeGeneration, "entry.recipeSaved recipe=\(recipe.id) ingredients=\(validated.ingredients.count) steps=\(validated.steps.count)")
            return recipe
        } catch let error as RecipeRepositoryError {
            saveError = error
            state = .draft(currentDraft)
            QiShiLogger.error(.recipeGeneration, "entry.recipeSaveFailed error=\(QiShiLogger.describe(error))")
            return nil
        } catch {
            state = .failed(error: .validationFailed, previousDraft: currentDraft)
            QiShiLogger.error(.recipeGeneration, "entry.draftValidationFailed error=\(QiShiLogger.describe(error))")
            return nil
        }
    }

    func waitForCurrentOperation() async {
        await generationTask?.value
    }
}
