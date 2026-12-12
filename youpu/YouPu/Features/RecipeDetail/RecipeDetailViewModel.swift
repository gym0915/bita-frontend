/**
 * [INPUT]: 依赖食谱、灶单、图片、食记仓库、账号同步和食谱摆盘任务。
 * [OUTPUT]: 提供食谱详情状态、操作与食记快照写入器。
 * [POS]: 详情将实拍前景交给账号任务协调器，将本机删除交给共用灶单与同步规则。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation
import Observation
import UIKit

extension Notification.Name {
    static let recipePlatableAnalysisSaved = Notification.Name("youpu.recipePlatableAnalysisSaved")
}

enum RecipeDetailPhase: Equatable {
    case idle
    case loading
    case content
    case notFound
    case failure
}

enum RecipeDetailSection: Hashable {
    case foodGroups
    case album
    case ingredients
    case seasonings
    case sauces
    case tools
    case preparation
    case tips
    case cooking
}

enum RecipeDetailFeedback: String, Identifiable {
    case cookingListAdded
    case cookingListAlreadyAdded
    case cookingListSourceMissing
    case cookingListSaveFailed
    case cookingListRemoveFailed
    case mealRecordAdded
    case mealRecordUnavailable
    case deletionFailed

    var id: Self { self }
}

@MainActor
@Observable
final class RecipeStickerCoordinator {
    private let repository: any RecipeRepository
    private let imageStore: any RecipeImageStoring
    private var tasks: [UUID: Task<Void, Never>] = [:]
    private var tokens: [UUID: UUID] = [:]
    private(set) var states: [UUID: MealStickerGenerationState] = [:]
    private(set) var revision = 0

    init(repository: any RecipeRepository, imageStore: any RecipeImageStoring = LocalRecipeImageStore()) {
        self.repository = repository
        self.imageStore = imageStore
    }

    func cancelAll() {
        for id in Array(tasks.keys) { cancel(id) }
    }

    func cancel(_ id: UUID) {
        tasks[id]?.cancel()
        tasks[id] = nil
        tokens[id] = nil
        states[id] = nil
    }

    func start(_ source: Recipe, onUpdate: ((Recipe) -> Void)? = nil) {
        guard let bounds = source.pendingStickerBounds, let foreground = source.foregroundImagePath else {
            if tasks[source.id] == nil { states[source.id] = .completed }
            return
        }
        guard tasks[source.id] == nil else { return }
        let id = source.id
        let token = UUID()
        tokens[id] = token
        states[id] = .pending
        tasks[id] = Task { [self] in
            states[id] = .generating
            var generated: String?
            defer {
                if tokens[id] == token {
                    tasks[id] = nil
                    tokens[id] = nil
                }
            }
            do {
                let data = try await imageStore.read(foreground)
                try Task.checkCancellation()
                let path = try await imageStore.saveSubject(data, bounds: bounds)
                generated = path
                try Task.checkCancellation()
                guard var current = try repository.recipe(id: id),
                      current.foregroundImagePath == foreground,
                      current.pendingStickerBounds == bounds else {
                    await imageStore.remove(path)
                    if tokens[id] == token { states[id] = nil }
                    return
                }
                if current.imagePath == foreground { current.imagePath = path }
                current.visionStickerImagePath = path
                current.pendingStickerBounds = nil
                try repository.save(current)
                generated = nil
                states[id] = .completed
                onUpdate?(current)
                revision += 1
            } catch {
                if let generated { await imageStore.remove(generated) }
                if !Task.isCancelled, tokens[id] == token {
                    states[id] = .failed
                    QiShiLogger.error(.photoCapture, "贴纸生成失败，保留主体并在下次打开时重试")
                }
            }
        }
    }
}

@MainActor
@Observable
final class RecipeDetailViewModel {
    private(set) var recipeID: UUID
    let repository: any RecipeRepository
    let recipeSync: SyncCoordinator?
    private let imageStore: any RecipeImageStoring
    private let objectRecognizer: any ObjectRecognizing
    private let mealJobs: MealAnalysisJobCoordinator?
    private let usesServerAnalysis: Bool
    private let segmenter: any BoxPromptSegmenting
    private var platableTask: Task<Void, Never>?
    private var loadTask: Task<Void, Never>?
    private var loadGeneration: UInt64 = 0
    let stickerCoordinator: RecipeStickerCoordinator
    private(set) var isSavingPhoto = false
    private let cookingListRepository: any CookingListRepository
    private let mealStore: (any MealRecipeStoring)?
    private(set) var isAddingMeal = false
    private(set) var lastAddedMealID: UUID?
    var isMealDuplicateConfirmationPresented = false

    private(set) var phase: RecipeDetailPhase = .idle
    var recipe: Recipe?
    private(set) var isInCookingList = false
    var feedback: RecipeDetailFeedback?
    var saveError: String?
    var isDeleteConfirmationPresented = false
    var isRecognitionCoordinateErrorPresented = false

#if DEBUG
    init(
        recipeID: UUID,
        repository: any RecipeRepository,
        cookingListRepository: any CookingListRepository,
        mealStore: (any MealRecipeStoring)? = nil,
        imageStore: any RecipeImageStoring = LocalRecipeImageStore(),
        objectRecognizer: any ObjectRecognizing = FixtureObjectRecognizer(),
        segmenter: any BoxPromptSegmenting = MobileSAMBoxSegmenter.shared,
        stickerCoordinator: RecipeStickerCoordinator? = nil,
        recipeSync: SyncCoordinator? = nil,
        mealJobs: MealAnalysisJobCoordinator? = nil,
        usesServerAnalysis: Bool = false
    ) {
        self.imageStore = imageStore
        self.objectRecognizer = objectRecognizer
        self.mealJobs = mealJobs
        self.usesServerAnalysis = usesServerAnalysis || mealJobs != nil
        self.segmenter = segmenter
        self.recipeID = recipeID
        self.repository = repository
        self.stickerCoordinator = stickerCoordinator ?? RecipeStickerCoordinator(repository: repository, imageStore: imageStore)
        self.cookingListRepository = cookingListRepository
        self.mealStore = mealStore
        self.recipeSync = recipeSync
    }
#else
    init(
        recipeID: UUID,
        repository: any RecipeRepository,
        cookingListRepository: any CookingListRepository,
        mealStore: (any MealRecipeStoring)? = nil,
        imageStore: any RecipeImageStoring = LocalRecipeImageStore(),
        objectRecognizer: any ObjectRecognizing,
        segmenter: any BoxPromptSegmenting = MobileSAMBoxSegmenter.shared,
        stickerCoordinator: RecipeStickerCoordinator? = nil,
        recipeSync: SyncCoordinator? = nil,
        mealJobs: MealAnalysisJobCoordinator? = nil,
        usesServerAnalysis: Bool = false
    ) {
        self.imageStore = imageStore
        self.objectRecognizer = objectRecognizer
        self.mealJobs = mealJobs
        self.usesServerAnalysis = usesServerAnalysis || mealJobs != nil
        self.segmenter = segmenter
        self.recipeID = recipeID
        self.repository = repository
        self.stickerCoordinator = stickerCoordinator ?? RecipeStickerCoordinator(repository: repository, imageStore: imageStore)
        self.cookingListRepository = cookingListRepository
        self.mealStore = mealStore
        self.recipeSync = recipeSync
    }
#endif

    func checkMealDuplicate() -> Bool? {
        guard !isAddingMeal, let recipe, let mealStore else { return nil }
        do {
            return try mealStore.hasRecipe(sourceRecipeID: recipe.id, on: .now, calendar: .autoupdatingCurrent)
        } catch {
            feedback = .mealRecordUnavailable
            return nil
        }
    }

    func addToMealRecord() async -> Bool {
        guard !isAddingMeal else { return false }
        guard let recipe, let mealStore else {
            feedback = .mealRecordUnavailable
            return false
        }
        isAddingMeal = true
        defer { isAddingMeal = false }
        do {
            lastAddedMealID = try await RecipeMealRecorder(store: mealStore, imageStore: imageStore).record(recipe: recipe, on: .now)
            return true
        } catch {
            feedback = .mealRecordUnavailable
            return false
        }
    }

    /// 默认插图使用独立主题；已有照片不会误用蒸笼主题。
    private var displayVessel: VesselTemplate? {
        guard let recipe else { return nil }
        return displayVessel(for: recipe)
    }

    private func displayVessel(for recipe: Recipe) -> VesselTemplate? {
        guard recipe.imagePath?.isEmpty == false else { return VesselTemplate.defaultArtwork }
        guard let id = recipe.vesselID else { return nil }
        return VesselTemplate.options.first { $0.id == id }
    }

    var vesselTheme: VesselTemplate.ThemeColor? {
        displayVessel?.themePrimaryColor
    }

    var savedPlateSelection: PlateSelection {
        let fallback = PlateTemplate.defaultOption()
        guard let recipe, let vesselID = recipe.vesselID,
              let vessel = PlateTemplate.options.first(where: { $0.id == vesselID }) else {
            return PlateSelection(template: fallback)
        }
        guard let placement = recipe.platePlacement else { return PlateSelection(template: vessel) }
        return PlateSelection(template: vessel, placement: placement)
    }

    func vesselTheme(for recipe: Recipe) -> VesselTemplate.ThemeColor? {
        displayVessel(for: recipe)?.themePrimaryColor
    }

    var sortedIngredients: [Recipe.Ingredient] {
        sortedIngredients(for: recipe?.ingredients ?? [])
    }

    func sortedIngredients(for ingredients: [Recipe.Ingredient]) -> [Recipe.Ingredient] {
        let order = Recipe.Ingredient.categoryOrder
        let ranks = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($0.element, $0.offset) })
        return ingredients.enumerated().sorted { lhs, rhs in
            let leftRank = ranks[Recipe.Ingredient.normalizedCategory(lhs.element.category)] ?? order.count - 1
            let rightRank = ranks[Recipe.Ingredient.normalizedCategory(rhs.element.category)] ?? order.count - 1
            return leftRank == rightRank ? lhs.offset < rhs.offset : leftRank < rightRank
        }.map(\.element)
    }

    /// 次级色按目录顺序取首项，不根据名称推测颜色用途。
    var vesselSecondaryColor: VesselTemplate.SecondaryColor? {
        displayVessel?.secondaryColors.first
    }

    var visibleSections: [RecipeDetailSection] {
        guard let recipe else { return [] }
        var sections: [RecipeDetailSection] = []
        if !recipe.ingredients.isEmpty { sections.append(.ingredients) }
        if !recipe.equipment.isEmpty || !recipe.tools.isEmpty { sections.append(.tools) }
        if !recipe.preparation.isEmpty { sections.append(.preparation) }
        if !recipe.steps.isEmpty { sections.append(.cooking) }
        if !recipe.tips.isEmpty { sections.append(.tips) }
        sections.append(.album)
        return sections
    }

    func load() {
        if repository.prefersAsyncQueries {
            loadTask?.cancel()
            loadGeneration &+= 1
            let generation = loadGeneration
            if recipe == nil {
                phase = .loading
            }
            loadTask = Task { [weak self] in
                guard let self else { return }
                await self.performAsyncLoad(generation: generation)
            }
            return
        }

        phase = .loading
        do {
            recipe = try repository.recipe(id: recipeID)
            phase = recipe == nil ? .notFound : .content
            if let recipe { startPendingSticker(recipe) }
            isInCookingList = recipe != nil
                && ((try? cookingListRepository.load().contains(recipeID: recipeID)) ?? false)
        } catch {
            recipe = nil
            phase = .failure
        }
    }

    func loadAsync() async {
        loadTask?.cancel()
        loadGeneration &+= 1
        let generation = loadGeneration
        if recipe == nil {
            phase = .loading
        }
        await performAsyncLoad(generation: generation)
    }

    private func performAsyncLoad(generation: UInt64) async {
        do {
            let loaded = try await repository.recipeAsync(id: recipeID)
            guard !Task.isCancelled, generation == loadGeneration else { return }
            recipe = loaded
            phase = loaded == nil ? .notFound : .content
            if let loaded { startPendingSticker(loaded) }
            isInCookingList = loaded != nil
                && ((try? cookingListRepository.load().contains(recipeID: recipeID)) ?? false)
        } catch {
            guard !Task.isCancelled, generation == loadGeneration else { return }
            recipe = nil
            phase = .failure
        }
    }

    /// 文件先原子落盘，数据库成功后才更新界面；失败清理新文件并保留旧图片。
    func savePhoto(_ result: PhotoCaptureResult, language: String = "zh-CN") async throws {
        guard !isSavingPhoto, result.subject != nil || result.compositedImage != nil || result.visionSticker != nil else { throw RecipeImageError.invalidSubject }
        isSavingPhoto = true
        defer { isSavingPhoto = false }
        guard try repository.recipe(id: recipeID) != nil else { throw RecipeImageError.sourceMissing }
        let paths = try await imageStore.savePhoto(result)
        do {
            try Task.checkCancellation()
            guard var updated = try repository.recipe(id: recipeID) else { throw RecipeImageError.sourceMissing }
            let previousPaths = [updated.imagePath, updated.originalImagePath, updated.croppedImagePath,
                                 updated.foodImagePath, updated.foregroundImagePath, updated.visionStickerImagePath].compactMap { $0 }
            updated.platableAnalysis = nil
            updated.vesselID = result.vesselID
            updated.platePlacement = result.platePlacement
            updated.foodImagePath = paths.food
            updated.imagePath = paths.sticker
            updated.originalImagePath = paths.original
            updated.croppedImagePath = paths.cropped
            updated.foregroundImagePath = paths.foreground
            updated.visionStickerImagePath = paths.visionSticker
            updated.pendingStickerBounds = result.visionSticker == nil && result.compositedImage == nil
                ? result.subject?.bounds : nil
            try repository.save(updated)
            stickerCoordinator.cancel(recipeID)
            recipe = updated
            startPlatableAnalysis(subject: result.recognitionImage, imagePath: paths.foreground ?? paths.sticker, language: language, usesOriginal: result.useOriginalForRecognition)
            for path in previousPaths { await imageStore.remove(path) }
        } catch {
            for path in paths.all { await imageStore.remove(path) }
            throw error
        }
    }

    func processPendingSticker() {
        guard let recipe else { return }
        startPendingSticker(recipe)
    }

    /// 先提交前景引用；贴纸可以在页面关闭后生成，也可以在下次打开时恢复。
    private func startPendingSticker(_ source: Recipe) {
        stickerCoordinator.start(source) { [weak self] current in
            if self?.recipeID == current.id { self?.recipe = current }
        }
    }

    func refreshSticker() {
        guard let current = try? repository.recipe(id: recipeID) else { return }
        recipe = current
    }

    private func startPlatableAnalysis(subject: Data?, imagePath: String, language: String, usesOriginal: Bool = false) {
        if usesServerAnalysis {
            guard !usesOriginal, recipe?.foregroundImagePath == imagePath else { return }
            mealJobs?.startRecipePlating(id: recipeID, foregroundFileName: imagePath, language: language)
            return
        }
#if DEBUG
        platableTask?.cancel()
        guard let subject else { return }
        let analyzer = objectRecognizer
        let sourceRecipeID = recipeID
        platableTask = Task { [self] in
            do {
                let recognition = try await analyzer.recognizeForeground(subject, language: language, source: "食谱详情", recordID: sourceRecipeID)
                try Task.checkCancellation()
                guard self.recipeID == sourceRecipeID,
                      var stored = try self.repository.recipe(id: sourceRecipeID),
                      stored.foregroundImagePath == imagePath else {
                    QiShiLogger.info(.llm, "食谱识别结果已过期，跳过保存 recipeID=\(sourceRecipeID)")
                    return
                }
                guard !usesOriginal else { return }
                guard let isPlatable = recognition.isPlatable,
                      let edible = recognition.edible,
                      let coordinates = recognition.foregroundCoordinates
                else { return }
                stored.platableAnalysis = .init(isPlatable: isPlatable, subjectPoints: coordinates.subjectPoints,
                                                imageWidth: coordinates.imageWidth, imageHeight: coordinates.imageHeight,
                                                promptVersion: "object-recognition-and-plating-prompt-v1.1.0",
                                                name: recognition.name, language: language,
                                                coordinateSpace: "foreground_pixels_v1",
                                                normalizedSubjectPoints: recognition.subjectPoints,
                                                edible: edible, negativePoints: recognition.negativePoints)
                try self.repository.save(stored)
                self.recipe = stored
                QiShiLogger.info(.llm, "食谱识别结果保存成功 recipeID=\(sourceRecipeID) 可摆盘=\(isPlatable)")
                NotificationCenter.default.post(name: .recipePlatableAnalysisSaved, object: nil,
                                                userInfo: ["recipeID": sourceRecipeID])
            } catch {
                // 识别失败不改变已保存的贴纸，也不伪装成不可摆盘。
                if !Task.isCancelled, error is ObjectRecognitionCoordinateError,
                   self.recipeID == sourceRecipeID, self.recipe?.foregroundImagePath == imagePath {
                    QiShiLogger.warning(.llm, "食谱识别坐标无效，显示失败提示 recipeID=\(sourceRecipeID)")
                    self.isRecognitionCoordinateErrorPresented = true
                }
                if !Task.isCancelled {
                    QiShiLogger.error(.llm, "platability.backgroundFailed error=\(QiShiLogger.describe(error))")
                }
            }
        }
#endif
    }

    /// 返回保存的模型字段；不包含内部尺寸或提示词元数据。
    var platableResponseJSON: String? {
        guard let analysis = recipe?.platableAnalysis else { return nil }
        var object: [String: Any] = [
            "is_platable": analysis.isPlatable,
            "subject_points": (analysis.normalizedSubjectPoints ?? analysis.subjectPoints).flatMap { points -> [Int]? in
                guard points.count == 4, points[0].count == 2, points[2].count == 2 else { return nil }
                return [points[0][0], points[0][1], points[2][0], points[2][1]]
            } as Any? ?? NSNull()
        ]
        if let name = analysis.name { object["name"] = name }
        object["edible"] = analysis.edible
        object["negative_points"] = analysis.negativePoints
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]),
              let json = String(data: data, encoding: .utf8) else { return nil }
        return json
    }

    func refreshPlatableAnalysis(recipeID: UUID) {
        guard recipeID == self.recipeID, let current = recipe,
              let latest = try? repository.recipe(id: recipeID),
              latest.imagePath == current.imagePath else { return }
        recipe = latest
    }

    /// 仅在已保存食物图可读取时直接进入选盘。
    func loadSavedPlating() async throws -> PhotoCaptureResult? {
        guard let recipe, recipe.platableAnalysis?.isPlatable == true,
              let foodPath = recipe.foodImagePath else { return nil }
        let foodURL = RecipeImageReference.url(for: foodPath)
        let food = await Task.detached(priority: .userInitiated) { () -> Data? in
            guard let food = try? Data(contentsOf: foodURL), UIImage(data: food) != nil else { return nil }
            return food
        }.value
        try Task.checkCancellation()
        guard let food else { return nil }
        guard let latest = try repository.recipe(id: recipeID), latest.imagePath == recipe.imagePath,
              latest.foodImagePath == foodPath else {
            throw RecipeImageError.sourceMissing
        }
        var result = PhotoCaptureResult(id: UUID(), originalData: Data(), workingImage: Data())
        result.editableFoodImage = food
        return result
    }

    /// 在用户确认前只在内存中处理，不更新已保存图片。
    func preparePlating() async throws -> PhotoCaptureResult {
        QiShiLogger.info(.plating, "准备开始 recipeID=\(recipeID) 菜谱存在=\(recipe != nil) 判断结果存在=\(recipe?.platableAnalysis != nil) 可摆盘=\(String(describing: recipe?.platableAnalysis?.isPlatable))")
        guard let recipe, let analysis = recipe.platableAnalysis, analysis.isPlatable else {
            QiShiLogger.error(.plating, "准备失败：菜谱不存在、没有识别结果或不可摆盘 recipeID=\(recipeID)")
            throw RecipeImageError.sourceMissing
        }
        let imagePath = recipe.imagePath
        let directory = RecipeImageReference.defaultDirectory
        var result = PhotoCaptureResult(id: UUID(), originalData: Data(), workingImage: Data())
        QiShiLogger.info(.plating, "当前数据 recipeID=\(recipeID) 请求照片ID=\(result.id) 顶图路径=\(String(describing: imagePath)) 食物图路径=\(String(describing: recipe.foodImagePath)) 前景图路径=\(String(describing: recipe.foregroundImagePath)) 盘子ID=\(String(describing: recipe.vesselID)) 摆放参数=\(String(describing: recipe.platePlacement)) 坐标空间=\(String(describing: analysis.coordinateSpace)) 前景尺寸=\(analysis.imageWidth)x\(analysis.imageHeight) 像素坐标=\(String(describing: analysis.subjectPoints))")
        if let path = recipe.foodImagePath {
            let url = RecipeImageReference.url(for: path, directory: directory)
            do {
                let data = try await Task.detached { try Data(contentsOf: url) }.value
                if let image = UIImage(data: data) {
                    result.editableFoodImage = data
                    QiShiLogger.info(.plating, "复用食物图成功 路径=\(url.path) 字节数=\(data.count) 尺寸=\(image.size) 不调用 MobileSAM")
                } else {
                    QiShiLogger.error(.plating, "食物图解码失败，将调用 MobileSAM 路径=\(url.path) 字节数=\(data.count)")
                }
            } catch {
                QiShiLogger.error(.plating, "食物图读取失败，将调用 MobileSAM 路径=\(url.path) 错误=\(QiShiLogger.describe(error))")
            }
        } else {
            QiShiLogger.info(.plating, "没有已保存的食物图路径，将调用 MobileSAM")
        }
        if result.editableFoodImage == nil {
            guard let sourcePath = recipe.foregroundImagePath else {
                QiShiLogger.error(.plating, "MobileSAM 处理失败：没有前景图路径")
                throw RecipeImageError.sourceMissing
            }
            let sourceURL = RecipeImageReference.url(for: sourcePath, directory: directory)
            QiShiLogger.info(.plating, "MobileSAM 读取前景 路径=\(sourceURL.path)")
            let foreground = try await Task.detached {
                try Data(contentsOf: sourceURL)
            }.value
            QiShiLogger.info(.plating, "MobileSAM 前景读取成功 字节数=\(foreground.count) 坐标空间=\(String(describing: analysis.coordinateSpace)) 坐标=\(String(describing: analysis.subjectPoints))")
            guard analysis.coordinateSpace == "foreground_pixels_v1", let points = analysis.subjectPoints,
                  points.count == 4, points.allSatisfy({ $0.count == 2 }) else {
                QiShiLogger.error(.plating, "MobileSAM 处理失败：坐标空间或坐标格式无效")
                throw RecipeImageError.invalidSubject
            }
            let photo = try await Task.detached { try PhotoSubjectExtractor.prepareImage(foreground) }.value
            QiShiLogger.info(.plating, "MobileSAM 前景尺寸检查 实际=\(photo.pixelWidth)x\(photo.pixelHeight) 识别结果=\(analysis.imageWidth)x\(analysis.imageHeight)")
            guard photo.pixelWidth == analysis.imageWidth, photo.pixelHeight == analysis.imageHeight else {
                QiShiLogger.error(.plating, "MobileSAM 处理失败：前景尺寸不一致")
                throw RecipeImageError.invalidSubject
            }
            let box = MobileSAMBox(x0: points[0][0], y0: points[0][1], x1: points[2][0], y1: points[2][1])
            QiShiLogger.info(.plating, "调用 MobileSAM 图片尺寸=\(photo.pixelWidth)x\(photo.pixelHeight) 框=[\(box.x0),\(box.y0),\(box.x1),\(box.y1)]")
            let segmentation = try await segmenter.segment(photo, box: box, id: result.id, negativePoints: analysis.negativePoints)
            QiShiLogger.info(.plating, "MobileSAM 返回 掩码尺寸=\(segmentation.pixelSize.width)x\(segmentation.pixelSize.height) 分数=\(segmentation.selectedScore) 候选分数=\(segmentation.candidateScores)")
            try Task.checkCancellation()
            let subject = try await Task.detached { try PhotoSubjectBuilder.build(photo: photo, segmentation: segmentation) }.value
            guard let food = PlateImageComposer.croppedFood(subject)?.pngData() else {
                QiShiLogger.error(.plating, "MobileSAM 处理失败：食物图裁切或编码失败")
                throw RecipeImageError.invalidSubject
            }
            result.editableFoodImage = food
            QiShiLogger.info(.plating, "MobileSAM 食物图生成成功 字节数=\(food.count) 主体范围=\(subject.bounds)")
        }
        try Task.checkCancellation()
        let latestImagePath = try repository.recipe(id: recipeID)?.imagePath
        QiShiLogger.info(.plating, "检查顶图是否变化 原路径=\(String(describing: imagePath)) 当前路径=\(String(describing: latestImagePath)) 一致=\(latestImagePath == imagePath)")
        guard latestImagePath == imagePath else { throw RecipeImageError.sourceMissing }
        QiShiLogger.info(.plating, "准备完成 recipeID=\(recipeID) 食物图存在=\(result.editableFoodImage != nil) 贴纸存在=\(result.visionSticker != nil)")
        return result
    }

    func savePlating(_ result: PhotoCaptureResult, expectedImagePath: String?) async throws {
        guard let composite = result.compositedImage, let food = result.editableFoodImage,
              let vesselID = result.vesselID, let platePlacement = result.platePlacement else {
            throw RecipeImageError.invalidSubject
        }
        let foodPath = try await imageStore.saveComposite(food)
        var compositePath: String?
        do {
            let path = try await imageStore.saveComposite(composite)
            compositePath = path
            try Task.checkCancellation()
            guard var updated = try repository.recipe(id: recipeID), updated.imagePath == expectedImagePath else { throw RecipeImageError.sourceMissing }
            let oldFood = updated.foodImagePath
            let oldImage = updated.imagePath
            let oldVisionSticker = updated.visionStickerImagePath
            updated.foodImagePath = foodPath
            updated.imagePath = path
            updated.visionStickerImagePath = nil
            updated.vesselID = vesselID
            updated.platePlacement = platePlacement
            try repository.save(updated)
            recipe = updated
            if let oldFood { await imageStore.remove(oldFood) }
            for obsolete in Set([oldImage, oldVisionSticker].compactMap { $0 }) where obsolete != path {
                await imageStore.remove(obsolete)
            }
        } catch {
            await imageStore.remove(foodPath)
            if let compositePath { await imageStore.remove(compositePath) }
            throw error
        }
    }

    func addToCookingList() -> CookingListAddResult {
        do {
            guard let result = try cookingListRepository.addRecipe(id: recipeID, from: repository) else {
                feedback = .cookingListSourceMissing
                return .sourceMissing
            }
            isInCookingList = true
            feedback = result.added ? .cookingListAdded : .cookingListAlreadyAdded
            return result.added ? .added : .alreadyAdded
        } catch {
            feedback = .cookingListSaveFailed
            return .failed
        }
    }

    func removeFromCookingList() -> Bool {
        do {
            _ = try cookingListRepository.removeRecipe(id: recipeID)
            isInCookingList = false
            feedback = nil
            return true
        } catch {
            feedback = .cookingListRemoveFailed
            return false
        }
    }

    func showMealRecordUnavailable() {
        feedback = .mealRecordUnavailable
    }

    func requestDeletion() {
        isDeleteConfirmationPresented = true
    }

    func cancelDeletion() {
        isDeleteConfirmationPresented = false
    }

    func confirmDeletion() -> Bool {
        isDeleteConfirmationPresented = false
        do {
            let deleted = try repository.deleteRecipe(id: recipeID, cookingListRepository: cookingListRepository) {
                try recipeSync?.recordRecipeDelete($0)
            }
            isInCookingList = false
            stickerCoordinator.cancel(recipeID)
            platableTask?.cancel()
            mealJobs?.cancel(targetID: recipeID, targetType: .recipe)
            if let deleted { Task { [imageStore] in await imageStore.removeImages(of: deleted) } }
            return true
        } catch {
            feedback = .deletionFailed
            return false
        }
    }
}

@MainActor
struct RecipeMealRecorder {
    let store: any MealRecipeStoring
    let imageStore: any RecipeImageStoring

    func unrecorded(_ dishes: [CookingList.DishSnapshot], on date: Date, calendar: Calendar) throws -> [CookingList.DishSnapshot] {
        try dishes.filter { try !store.hasRecipe(sourceRecipeID: $0.sourceRecipeID, on: date, calendar: calendar) }
    }

    func record(dishes: [CookingList.DishSnapshot], repository: any RecipeRepository, on date: Date) async -> [UUID] {
        var ids: [UUID] = []
        for dish in dishes {
            do {
                let recipe = try repository.recipe(id: dish.sourceRecipeID)
                if let recipe { ids.append(try await record(recipe: recipe, on: date)) }
                else { ids.append(try await record(dish: dish, on: date)) }
            } catch { continue }
        }
        return ids
    }

    func record(recipe: Recipe, on date: Date) async throws -> UUID {
        try await write(snapshot: snapshot(from: recipe), paths: [("display", recipe.imagePath), ("original", recipe.originalImagePath), ("foreground", recipe.foregroundImagePath), ("edible", recipe.foodImagePath), ("crop", recipe.croppedImagePath)], date: date, plating: recipe.platableAnalysis.flatMap { try? JSONEncoder().encode($0) }, promptVersion: recipe.platableAnalysis?.promptVersion, vesselID: recipe.vesselID, placement: recipe.platePlacement)
    }

    func record(dish: CookingList.DishSnapshot, on date: Date) async throws -> UUID {
        try await write(snapshot: snapshot(from: dish), paths: [("display", dish.imagePath)], date: date, plating: nil, promptVersion: nil, vesselID: nil, placement: nil)
    }

    private func write(snapshot: MealSnapshot, paths: [(String, String?)], date: Date, plating: Data?, promptVersion: String?, vesselID: String?, placement: PlatePlacement?) async throws -> UUID {
        var images: [String: Data] = [:]
        for (role, path) in paths {
            if let path, let data = try? await imageStore.read(path), UIImage(data: data) != nil { images[role] = data }
        }
        return try await store.createRecipe(snapshot: snapshot, images: images, on: date, platingPayload: plating, promptVersion: promptVersion, vesselID: vesselID, platePlacement: placement)
    }

    func snapshot(from recipe: Recipe) -> MealSnapshot {
        snapshot(name: recipe.name, id: recipe.id, updatedAt: recipe.updatedAt, ingredients: recipe.ingredients, preparation: recipe.preparation, cooking: recipe.orderedSteps, servings: recipe.servings.stated, people: recipe.servings.estimatedPeople, methods: recipe.cookingMethods, category: recipe.category, emoji: recipe.emoji)
    }

    func snapshot(from dish: CookingList.DishSnapshot) -> MealSnapshot {
        snapshot(name: dish.name, id: dish.sourceRecipeID, updatedAt: nil, ingredients: dish.ingredients, preparation: dish.preparation, cooking: dish.orderedCookingSteps, servings: nil, people: nil, methods: nil, category: dish.category, emoji: nil)
    }

    private func snapshot(name: String, id: UUID, updatedAt: Date?, ingredients sourceIngredients: [Recipe.Ingredient], preparation sourcePreparation: [Recipe.Preparation], cooking sourceCooking: [Recipe.CookingStep], servings: String?, people: Double?, methods: [String]?, category: String?, emoji: String?) -> MealSnapshot {
        let preparation = sourcePreparation.enumerated().map { index, step in
            MealSnapshot.Step(id: UUID(), phase: "preparation", sortOrder: index,
                              sourceStepID: step.id, sourceStepCode: step.step, details: step.details)
        }
        let cooking = sourceCooking.enumerated().map { index, step in
            MealSnapshot.Step(id: UUID(), phase: "cooking", sortOrder: index,
                              sourceStepID: step.id, sourceStepCode: step.step, details: step.details)
        }
        let steps = preparation + cooking
        let byCode = Dictionary(grouping: steps.filter { !($0.sourceStepCode ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty },
                                by: { $0.sourceStepCode! })
        let ingredients = sourceIngredients.map { ingredient in
            MealSnapshot.Ingredient(
                id: UUID(), name: ingredient.name, category: ingredient.category,
                amounts: ingredient.uses.map { use in
                    let matches = byCode[use.at] ?? []
                    return MealSnapshot.Amount(value: use.quantityValue, unit: use.unit,
                                               modifier: use.quantityModifier, sourceStepCode: use.at,
                                               sourceAnchor: use.anchor, stepID: matches.count == 1 ? matches[0].id : nil)
                }, sourceRecipeIngredientID: ingredient.id, isEstimated: ingredient.isEstimated, emoji: ingredient.emoji, role: ingredient.role
            )
        }
        return MealSnapshot(name: name, source: .recipe, ingredients: ingredients,
                            recipeServingsText: servings,
                            recipeEstimatedPeople: people,
                            consumedAmountText: nil, consumedMultiplier: nil,
                            sourceRecipeID: id, sourceRecipeName: name,
                            sourceRecipeUpdatedAt: updatedAt, steps: steps,
                            cookingMethods: methods, category: category, emoji: emoji)
    }

}
