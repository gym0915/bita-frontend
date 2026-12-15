/**
 * [INPUT]: 依赖食记仓储、SwiftData 模型和图片文件。
 * [OUTPUT]: 保存营养修订、对话草稿、服务端编辑绑定、摆盘和贴纸。
 * [POS]: 按展示图版本保护换图。换成原图时移除摆盘引用。调整摆盘参数时复用食物资产。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation
import SwiftData
import UIKit

// 食记营养分析、对话修订版本与摆盘资产持久化扩展。
extension SwiftDataMealPhotoStore {
    func recipeNutritionAnalysis(for id: UUID) throws -> RecipeMealAnalysis? {
        guard let meal = try record(for: id), let input = meal.initialInputs.first, input.sourceKind == "recipe" else { return nil }
        let source = try JSONDecoder().decode(MealSnapshot.self, from: input.payload)
        let result = meal.nutritionAnalyses.first { $0.id == meal.currentSnapshotID }
        return RecipeMealAnalysis(status: input.status, inputJSON: try source.recipeNutritionInputJSON(), inputRevision: 1,
                                  requestID: input.requestID, resultJSON: nil,
                                  promptVersion: result?.promptVersion, provider: result?.provider, model: result?.modelName)
    }

    func startRecipeNutritionAnalysis(for id: UUID, requestID: UUID) throws -> RecipeMealAnalysis? {
        guard let meal = try record(for: id), let input = meal.initialInputs.first,
              input.sourceKind == "recipe", meal.currentSnapshotID == nil,
              input.status == "pending" || input.status == "failed" else { return nil }
        do {
            let source = try JSONDecoder().decode(MealSnapshot.self, from: input.payload)
            let json = try source.recipeNutritionInputJSON()
            input.status = "analyzing"; input.requestID = requestID; input.errorCode = nil
            try saveContext(context)
            return RecipeMealAnalysis(status: input.status, inputJSON: json, inputRevision: 1,
                                      requestID: requestID, resultJSON: nil, promptVersion: nil, provider: nil, model: nil)
        } catch {
            let startError = error
            rollbackChanges()
            if let current = try? record(for: id), let input = current.initialInputs.first,
               current.currentSnapshotID == nil {
                input.status = "failed"; input.requestID = nil; input.errorCode = "startFailed"
                do { try saveContext(context) } catch { rollbackChanges() }
            }
            throw startError
        }
    }

    func finishRecipeNutritionAnalysis(for id: UUID, requestID: UUID, inputRevision: Int,
        rawJSON: String, promptVersion: String, provider: String, model: String) throws -> Bool {
        guard let meal = try record(for: id), let input = meal.initialInputs.first,
              input.status == "analyzing", input.requestID == requestID, inputRevision == 1,
              meal.currentSnapshotID == nil else { return false }
        do {
            let source = try JSONDecoder().decode(MealSnapshot.self, from: input.payload)
            let result = try JSONDecoder().decode(RecipeMealNutritionResult.self, from: Data(rawJSON.utf8))
            let snapshot = try MealNutritionSnapshot.fromRecipe(result, source: source)
            guard snapshot.isValid else { throw CocoaError(.fileReadCorruptFile) }
            let revision = MealNutritionAnalysisRecord(version: 1, previousSnapshotID: nil,
                payload: try JSONEncoder().encode(snapshot), provider: provider, modelName: model, promptVersion: promptVersion)
            meal.nutritionAnalyses.append(revision); meal.currentSnapshotID = revision.id
            input.status = "succeeded"; input.requestID = nil; meal.updatedAt = .now
            try saveContext(context)
            onMealChanged?(id, nil)
            return true
        } catch { rollbackChanges(); throw error }
    }

    func failRecipeNutritionAnalysis(for id: UUID, requestID: UUID, inputRevision: Int, errorCode: String) throws -> Bool {
        guard let meal = try record(for: id), let input = meal.initialInputs.first,
              input.status == "analyzing", input.requestID == requestID, inputRevision == 1,
              meal.currentSnapshotID == nil else { return false }
        input.status = "failed"; input.errorCode = errorCode; input.requestID = nil
        do { try saveContext(context); return true } catch { rollbackChanges(); throw error }
    }

    func recognitionStatus(for id: UUID) throws -> String? { try record(for: id)?.imageRecognitionStatus }
    func setRecognitionStatus(_ status: String, for id: UUID) throws {
        guard let meal = try record(for: id) else { return }
        meal.imageRecognitionStatus = status
        do { try saveContext(context) } catch { rollbackChanges(); throw error }
    }
    func platingRecord(for id: UUID) throws -> MealPlatingRecord? {
        guard let meal = try record(for: id),
              let saved = meal.recognitions.first(where: { $0.kind == "mealPhotoPlating" }) else { return nil }
        return try JSONDecoder().decode(MealPlatingRecord.self, from: saved.payload)
    }

    func platingForegroundPath(for id: UUID) throws -> String {
        guard let meal = try record(for: id), let state = try platingRecord(for: id),
              !state.disabled, let image = platingForegroundImage(in: meal, state: state),
              state.foregroundID == image.id else { throw CocoaError(.fileNoSuchFile) }
        return imageDirectory.appending(path: image.fileName).path
    }

    func platingForeground(for id: UUID) async throws -> (UUID, Data) {
        guard let meal = try record(for: id), let state = try platingRecord(for: id), !state.disabled,
              let image = platingForegroundImage(in: meal, state: state) else { throw CocoaError(.fileNoSuchFile) }
        let imageID = image.id
        let url = imageDirectory.appending(path: image.fileName)
        let data = try await Task.detached(priority: .userInitiated) { try Data(contentsOf: url) }.value
        guard let current = try record(for: id), let latest = try platingRecord(for: id), !latest.disabled,
              platingForegroundImage(in: current, state: latest)?.id == imageID else { throw CocoaError(.fileNoSuchFile) }
        return (imageID, data)
    }

    func platingForegroundRole(for id: UUID) throws -> String? {
        guard let meal = try record(for: id), let state = try platingRecord(for: id), !state.disabled else { return nil }
        return platingForegroundImage(in: meal, state: state)?.role
    }

    private func platingForegroundImage(in meal: MealRecord, state: MealPlatingRecord) -> MealImageRecord? {
        guard meal.recognitionInputRole != "original" else { return nil }
        if let id = state.foregroundID {
            return meal.images.first { image in
                image.id == id && (image.role == "platingForeground" || image.role == "foreground")
            }
        }
        return meal.images.first { $0.role == "platingForeground" } ?? meal.images.first { $0.role == "foreground" }
    }

    func savePlatingRecognition(_ recognition: ObjectRecognition, foregroundID: UUID, for id: UUID) throws -> Bool {
        guard let meal = try record(for: id),
              (meal.images.first(where: { $0.role == "platingForeground" })
                ?? meal.images.first(where: { $0.role == "foreground" }))?.id == foregroundID,
              try platingRecord(for: id)?.disabled != true else { return false }
        let base = try mealSyncPayload(for: id).map(MealMergeSnapshot.init)
        let value = MealPlatingRecord(recognition: recognition, foregroundID: foregroundID)
        do {
            let previous = meal.recognitions.filter { $0.kind == "mealPhotoPlating" }
            meal.recognitions.removeAll { $0.kind == "mealPhotoPlating" }
            for old in previous { context.delete(old) }
            let result = MealRecognitionRecord(payload: try JSONEncoder().encode(value))
            result.kind = "mealPhotoPlating"; result.imageID = foregroundID
            meal.recognitions.append(result)
            try saveContext(context)
            onMealChanged?(id, base)
            return true
        } catch { rollbackChanges(); throw error }
    }

    func replacePlatingPhoto(display: Data, foreground: Data?, for id: UUID) async throws {
        guard UIImage(data: display) != nil, foreground.map({ UIImage(data: $0) != nil }) ?? true,
              let meal = try record(for: id) else { throw CocoaError(.fileReadCorruptFile) }
        let previousDisplay = displayImage(in: meal)?.fileName ?? imageName("edible", in: meal)
        let temporary = MealRecord(id: id, mealDate: meal.mealDate)
        var written: [URL] = []
        defer { Self.activeImagePaths.subtract(written.map(\.path)) }
        do {
            let images = foreground.map { ["display": display, "platingForeground": $0] } ?? ["original": display]
            written = try await writeImages(images, meal: temporary)
            try Task.checkCancellation()
            guard let current = try record(for: id),
                  (displayImage(in: current)?.fileName ?? imageName("edible", in: current)) == previousDisplay else {
                throw CocoaError(.fileWriteUnknown)
            }
            let base = try mealSyncPayload(for: id).map(MealMergeSnapshot.init)
            let oldImages = current.images.filter {
                foreground == nil || ["display", "platingForeground", "edible"].contains($0.role)
            }
            let oldIDs = Set(oldImages.map(\.id))
            let oldURLs = oldImages.map { imageDirectory.appending(path: $0.fileName) }
            current.images.removeAll { oldIDs.contains($0.id) }
            for image in oldImages { context.delete(image) }
            for image in temporary.images { current.images.append(image) }
            let platingKinds = foreground == nil ? ["mealPhotoPlating", "objectPlating"] : ["mealPhotoPlating"]
            let previous = current.recognitions.filter { platingKinds.contains($0.kind) }
            current.recognitions.removeAll { platingKinds.contains($0.kind) }
            for item in previous { context.delete(item) }
            if foreground != nil {
                let pending = MealRecognitionRecord(payload: try JSONEncoder().encode(MealPlatingRecord()))
                pending.kind = "mealPhotoPlating"
                current.recognitions.append(pending)
            }
            current.pendingStickerBounds = nil
            current.recognitionInputRole = foreground == nil ? "original" : nil
            if foreground == nil, let input = current.initialInputs.first(where: { $0.sourceKind == "image" }) {
                input.imageID = current.images.first(where: { $0.role == "original" })?.id
            }
            current.updatedAt = .now
            try saveContext(context)
            removeUnreferenced(oldURLs)
            onMealChanged?(id, base)
        } catch { rollbackChanges(); remove(written); throw error }
    }

    private func platingImageName(in meal: MealRecord) -> String? {
        imageName("edible", in: meal) ?? displayImage(in: meal)?.fileName
    }

    func platingAssets(for id: UUID) async throws -> (String, Data?) {
        guard let meal = try record(for: id), let display = platingImageName(in: meal),
              try platingRecord(for: id)?.recognition?.isPlatable == true else { throw CocoaError(.fileNoSuchFile) }
        let food = try? await imageData(role: "edible", id: id)
        guard let current = try record(for: id), platingImageName(in: current) == display,
              try platingRecord(for: id)?.recognition?.isPlatable == true else { throw CocoaError(.fileReadUnknown) }
        return (display, food)
    }

    func savePlating(_ result: PhotoCaptureResult, expectedDisplay: String, for id: UUID) async throws {
        guard let composite = result.compositedImage, let food = result.editableFoodImage,
              UIImage(data: composite) != nil, UIImage(data: food) != nil,
              let vesselID = result.vesselID, let platePlacement = result.platePlacement,
              let meal = try record(for: id), platingImageName(in: meal) == expectedDisplay,
              let state = try platingRecord(for: id), state.recognition?.isPlatable == true else { throw CocoaError(.fileWriteUnknown) }
        let currentFood = try? await imageData(role: "edible", id: id)
        let reusesFood = currentFood == food
        let images = reusesFood ? [:] : ["edible": food]
        let temporary = MealRecord(id: id, mealDate: meal.mealDate)
        var written: [URL] = []
        defer { Self.activeImagePaths.subtract(written.map(\.path)) }
        do {
            written = try await writeImages(images, meal: temporary)
            try Task.checkCancellation()
            guard let current = try record(for: id), platingImageName(in: current) == expectedDisplay,
                  var latest = try platingRecord(for: id), latest.foregroundID == state.foregroundID,
                  latest.recognition?.isPlatable == true,
                  latest.disabled == false else { throw CocoaError(.fileWriteUnknown) }
            let base = try mealSyncPayload(for: id).map(MealMergeSnapshot.init)
            let oldImages = current.images.filter { $0.role == "display" || (!reusesFood && $0.role == "edible") }
            let oldURLs = oldImages.map { imageDirectory.appending(path: $0.fileName) }
            current.images.removeAll { $0.role == "display" || (!reusesFood && $0.role == "edible") }
            for old in oldImages { context.delete(old) }
            for image in temporary.images { current.images.append(image) }
            latest.vesselID = vesselID; latest.placement = platePlacement
            guard let record = current.recognitions.first(where: { $0.kind == "mealPhotoPlating" }) else { throw CocoaError(.fileWriteUnknown) }
            record.payload = try JSONEncoder().encode(latest)
            current.pendingStickerBounds = nil
            current.updatedAt = .now
            try saveContext(context)
            removeUnreferenced(oldURLs)
            onMealChanged?(id, base)
        } catch { rollbackChanges(); remove(written); throw error }
    }

    func foregroundData(for id: UUID) async throws -> Data { try await imageData(role: "foreground", id: id) }
    func recognitionData(for id: UUID) async throws -> Data {
        guard let meal = try record(for: id) else { throw CocoaError(.fileNoSuchFile) }
        return try await imageData(role: meal.recognitionInputRole ?? "foreground", id: id)
    }
    private func imageData(role: String, id: UUID) async throws -> Data {
        guard let meal = try record(for: id), let name = imageName(role, in: meal) else { throw CocoaError(.fileNoSuchFile) }
        let url = imageDirectory.appending(path: name)
        return try await Task.detached(priority: .userInitiated) { try Data(contentsOf: url) }.value
    }
    func pendingSticker(for id: UUID) async throws -> (Data, CGRect)? {
        guard let meal = try record(for: id), let payload = meal.pendingStickerBounds else { return nil }
        return (try await imageData(role: "foreground", id: id), try JSONDecoder().decode(CGRect.self, from: payload))
    }
    func replaceDisplayPhoto(_ data: Data, for id: UUID) async throws {
        guard UIImage(data: data) != nil, let meal = try record(for: id) else { throw CocoaError(.fileReadCorruptFile) }
        let previousName = imageName("display", in: meal)
        let newName = "\(id.uuidString)-\(UUID().uuidString).display"
        let url = imageDirectory.appending(path: newName)
        Self.activeImagePaths.insert(url.path)
        defer { Self.activeImagePaths.remove(url.path) }
        do {
            try await Task.detached(priority: .userInitiated) { try data.write(to: url, options: .atomic) }.value
            try Task.checkCancellation()
            guard let current = try record(for: id), imageName("display", in: current) == previousName else {
                throw CocoaError(.fileWriteUnknown)
            }
            let base = try mealSyncPayload(for: id).map(MealMergeSnapshot.init)
            let obsoleteImages = current.images.filter {
                ($0.role == "display" && $0.fileName == previousName) ||
                (current.sourceKind == "image" && $0.role == "edible")
            }
            let obsoleteURLs = obsoleteImages.map { imageDirectory.appending(path: $0.fileName) }
            let obsoleteIDs = Set(obsoleteImages.map(\.id))
            current.images.removeAll { obsoleteIDs.contains($0.id) }
            for old in obsoleteImages { context.delete(old) }
            current.images.append(MealImageRecord(role: "display", fileName: newName))
            current.recognitionInputRole = nil
            if current.sourceKind == "image" {
                let previous = current.recognitions.filter { $0.kind == "mealPhotoPlating" }
                current.recognitions.removeAll { $0.kind == "mealPhotoPlating" }
                for old in previous { context.delete(old) }
                let disabled = MealRecognitionRecord(payload: try JSONEncoder().encode(MealPlatingRecord(disabled: true)))
                disabled.kind = "mealPhotoPlating"
                current.recognitions.append(disabled)
            }
            current.pendingStickerBounds = nil
            current.updatedAt = .now
            try saveContext(context)
            removeUnreferenced(obsoleteURLs)
            onMealChanged?(id, base)
        } catch {
            rollbackChanges()
            remove([url])
            throw error
        }
    }

    func saveSticker(_ data: Data, for id: UUID) async throws {
        guard UIImage(data: data) != nil, let meal = try record(for: id), meal.pendingStickerBounds != nil else { return }
        let oldName = imageName("display", in: meal)
        let newName = "\(id.uuidString)-\(UUID().uuidString).display"
        let url = imageDirectory.appending(path: newName)
        Self.activeImagePaths.insert(url.path)
        defer { Self.activeImagePaths.remove(url.path) }
        do {
            try await Task.detached(priority: .userInitiated) { try data.write(to: url, options: .atomic) }.value
            try Task.checkCancellation()
            guard let current = try record(for: id), current.pendingStickerBounds != nil,
                  imageName("display", in: current) == oldName else { remove([url]); return }
            let base = try mealSyncPayload(for: id).map(MealMergeSnapshot.init)
            if let old = current.images.first(where: { $0.role == "display" && $0.fileName == oldName }) {
                context.delete(old)
            }
            current.images.append(MealImageRecord(role: "display", fileName: newName))
            current.pendingStickerBounds = nil
            try saveContext(context)
            if let oldName { removeUnreferenced([imageDirectory.appending(path: oldName)]) }
            onMealChanged?(id, base)
        } catch { rollbackChanges(); remove([url]); throw error }
    }
    func snapshot(for id: UUID) throws -> MealSnapshot? {
        guard let meal = try record(for: id), let input = meal.initialInputs.first else { return nil }
        return try JSONDecoder().decode(MealSnapshot.self, from: input.payload)
    }

    func saveSnapshot(_ snapshot: MealSnapshot, for id: UUID) throws {
        guard let meal = try record(for: id), let recognition = snapshot.recognition else { throw CocoaError(.fileNoSuchFile) }
        guard meal.currentSnapshotID == nil else { return }
        do {
            if meal.initialInputs.isEmpty {
                let input = MealInitialInputRecord(sourceKind: "image", payload: try JSONEncoder().encode(snapshot))
                input.status = "succeeded"; meal.initialInputs.append(input)
            } else {
                meal.initialInputs[0].payload = try JSONEncoder().encode(snapshot)
                meal.initialInputs[0].status = "succeeded"
            }
            let first = MealNutritionSnapshot.fromRecognition(recognition)
            guard first.isValid else { throw CocoaError(.fileReadCorruptFile) }
            let revision = MealNutritionAnalysisRecord(version: 1, previousSnapshotID: nil,
                payload: try JSONEncoder().encode(first), provider: nil, modelName: nil, promptVersion: nil)
            meal.nutritionAnalyses.append(revision); meal.currentSnapshotID = revision.id
            meal.imageRecognitionStatus = "succeeded"; meal.updatedAt = .now
            try saveContext(context)
            onMealChanged?(id, nil)
        } catch { rollbackChanges(); throw error }
    }
    private func storedRevision(_ model: MealNutritionAnalysisRecord) -> MealStoredRevision {
        MealStoredRevision(id: model.id, version: model.version, payload: model.payload, createdAt: model.createdAt)
    }

    func currentRevision(for mealID: UUID) throws -> MealStoredRevision? {
        guard let meal = try record(for: mealID), let id = meal.currentSnapshotID,
              let revision = meal.nutritionAnalyses.first(where: { $0.id == id }) else { return nil }
        return storedRevision(revision)
    }

    func initialRevision(for mealID: UUID) throws -> MealStoredRevision? {
        guard let meal = try record(for: mealID),
              let initial = meal.nutritionAnalyses.first(where: { $0.version == 1 }) else { return nil }
        return storedRevision(initial)
    }

    func revision(for mealID: UUID, id: UUID) throws -> MealStoredRevision? {
        guard let meal = try record(for: mealID),
              let revision = meal.nutritionAnalyses.first(where: { $0.id == id }) else { return nil }
        return storedRevision(revision)
    }

    func edits(for mealID: UUID) throws -> [MealStoredEdit] {
        guard let meal = try record(for: mealID) else { return [] }
        return meal.edits.sorted { ($0.createdAt, $0.id.uuidString) < ($1.createdAt, $1.id.uuidString) }.map {
            MealStoredEdit(id: $0.id, text: $0.text, status: $0.status, baseSnapshotID: $0.baseSnapshotID,
                           resultSnapshotID: $0.resultSnapshotID, requestID: $0.requestID,
                           response: $0.response, errorCode: $0.errorCode, failureMessage: $0.failureMessage, createdAt: $0.createdAt, updatedAt: $0.updatedAt)
        }
    }

    func bindServerEdit(mealID: UUID, editID: UUID, requestID: UUID, serverEditID: UUID, serverJobID: UUID) throws {
        guard let meal = try record(for: mealID),
              let edit = meal.edits.first(where: { $0.id == editID && $0.requestID == requestID }),
              edit.status == "running" else { return }
        do {
            if let synced = meal.edits.first(where: { $0 !== edit && $0.isSyncedFromRemote &&
                ($0.serverEditID ?? $0.id) == serverEditID }) {
                edit.status = synced.status
                edit.baseSnapshotID = synced.baseSnapshotID
                edit.resultSnapshotID = synced.resultSnapshotID
                edit.response = synced.response
                edit.requestID = nil
                edit.createdAt = synced.createdAt
                edit.updatedAt = synced.updatedAt
                edit.isSyncedFromRemote = true
                meal.edits.removeAll { $0 === synced }
                context.delete(synced)
            }
            edit.serverEditID = serverEditID
            edit.serverJobID = serverJobID
            try saveContext(context)
        } catch { rollbackChanges(); throw error }
    }

    func hasSyncedEdit(mealID: UUID, serverEditID: UUID, snapshotID: UUID?) throws -> Bool {
        guard let meal = try record(for: mealID) else { return true }
        return meal.edits.contains {
            $0.isSyncedFromRemote && ($0.serverEditID ?? $0.id) == serverEditID
        } && (snapshotID == nil || meal.nutritionAnalyses.contains { $0.id == snapshotID })
    }

    func beginEdit(mealID: UUID, text: String) throws -> MealEditRequest {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let meal = try record(for: mealID), let base = try currentRevision(for: mealID),
              !meal.edits.contains(where: { $0.status == "running" }) else {
            QiShiLogger.error(.mealArchive, "mealEdit.beginRejected meal=\(mealID) reason=empty_text_missing_meal_or_snapshot_or_running_edit")
            throw CocoaError(.fileWriteUnknown)
        }
        let requestID = UUID()
        let edit = MealEditRecord(text: text, baseSnapshotID: base.id, requestID: requestID)
        do {
            meal.edits.append(edit)
            try saveContext(context)
            return MealEditRequest(editID: edit.id, requestID: requestID, base: base, text: text)
        } catch { rollbackChanges(); throw error }
    }

    func retryEdit(mealID: UUID, editID: UUID) throws -> MealEditRequest {
        guard let meal = try record(for: mealID), let edit = meal.edits.first(where: { $0.id == editID }),
              edit.status == "failed", !meal.edits.contains(where: { $0.status == "running" }),
              let base = try currentRevision(for: mealID) else {
            QiShiLogger.error(.mealArchive, "mealEdit.retryRejected meal=\(mealID) edit=\(editID) reason=missing_or_stale_edit_or_snapshot_or_running_edit")
            throw CocoaError(.fileWriteUnknown)
        }
        let requestID = UUID()
        do {
            edit.status = "running"; edit.requestID = requestID; edit.baseSnapshotID = base.id
            edit.errorCode = nil; edit.failureMessage = nil; edit.updatedAt = .now
            try saveContext(context)
            return MealEditRequest(editID: edit.id, requestID: requestID, base: base, text: edit.text)
        } catch { rollbackChanges(); throw error }
    }

    func finishEdit(mealID: UUID, editID: UUID, requestID: UUID, baseSnapshotID: UUID,
                    response: Data, snapshot: Data?, provider: String?, model: String?, promptVersion: String?) throws -> Bool {
        guard let meal = try record(for: mealID) else {
            QiShiLogger.error(.mealArchive, "mealEdit.finishRejected meal=\(mealID) request=\(requestID) reason=missing_meal")
            return false
        }
        let existingEdit = meal.edits.first(where: { $0.id == editID })
        guard meal.currentSnapshotID == baseSnapshotID,
              let base = meal.nutritionAnalyses.first(where: { $0.id == baseSnapshotID }),
              let edit = existingEdit, edit.status == "running",
              edit.requestID == requestID, edit.baseSnapshotID == baseSnapshotID else {
            QiShiLogger.error(.mealArchive, "mealEdit.finishRejected meal=\(mealID) edit=\(editID) request=\(requestID) base=\(baseSnapshotID) current=\(String(describing: meal.currentSnapshotID)) baseExists=\(meal.nutritionAnalyses.contains(where: { $0.id == baseSnapshotID })) editStatus=\(existingEdit?.status ?? "missing") editRequest=\(String(describing: existingEdit?.requestID)) editBase=\(String(describing: existingEdit?.baseSnapshotID))")
            return false
        }
        do {
            if let snapshot {
                let decoded = try JSONDecoder().decode(MealNutritionSnapshot.self, from: snapshot)
                guard decoded.isValid else {
                    QiShiLogger.error(.mealArchive, "mealEdit.saveValidationFailed meal=\(mealID) request=\(requestID) issues=\(decoded.validationIssues)")
                    throw CocoaError(.fileReadCorruptFile)
                }
                let revision = MealNutritionAnalysisRecord(version: base.version + 1, previousSnapshotID: base.id,
                    payload: snapshot, provider: provider, modelName: model, promptVersion: promptVersion)
                meal.nutritionAnalyses.append(revision)
                meal.currentSnapshotID = revision.id; edit.resultSnapshotID = revision.id
            }
            edit.response = response; edit.status = snapshot == nil ? "unchanged" : "succeeded"
            edit.requestID = nil; edit.updatedAt = .now; meal.updatedAt = .now
            try saveContext(context)
            onMealChanged?(mealID, nil)
            return true
        } catch {
            QiShiLogger.error(.mealArchive, "mealEdit.finishSaveFailed meal=\(mealID) edit=\(editID) request=\(requestID) error=\(QiShiLogger.describe(error))")
            rollbackChanges(); throw error
        }
    }

    func failEdit(mealID: UUID, editID: UUID, requestID: UUID, baseSnapshotID: UUID, errorCode: String) throws -> Bool {
        try failServerEdit(mealID: mealID, editID: editID, requestID: requestID, errorCode: errorCode)
    }

    func failServerEdit(mealID: UUID, editID: UUID, requestID: UUID, errorCode: String,
                        failureMessage: String? = nil) throws -> Bool {
        guard let meal = try record(for: mealID),
              let edit = meal.edits.first(where: { $0.id == editID && $0.requestID == requestID }),
              edit.status == "running" else { return false }
        do {
            edit.status = "failed"; edit.requestID = nil; edit.errorCode = errorCode; edit.updatedAt = .now
            edit.failureMessage = failureMessage
            try saveContext(context); return true
        } catch { rollbackChanges(); throw error }
    }

    func saveInitialRevision(mealID: UUID, payload: Data, provider: String?, model: String?, promptVersion: String?) throws -> Bool {
        guard let meal = try record(for: mealID), let input = meal.initialInputs.first,
              meal.currentSnapshotID == nil else { return false }
        do {
            let decoded = try JSONDecoder().decode(MealNutritionSnapshot.self, from: payload)
            guard decoded.isValid else { throw CocoaError(.fileReadCorruptFile) }
            let revision = MealNutritionAnalysisRecord(version: 1, previousSnapshotID: nil, payload: payload,
                                                        provider: provider, modelName: model, promptVersion: promptVersion)
            meal.nutritionAnalyses.append(revision); meal.currentSnapshotID = revision.id
            input.status = "succeeded"; input.requestID = nil; meal.updatedAt = .now
            try saveContext(context); return true
        } catch { rollbackChanges(); throw error }
    }

}
