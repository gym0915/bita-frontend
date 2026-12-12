/**
 * [INPUT]: 依赖食记 SwiftData 仓库、照片元数据和拍照审核替身。
 * [OUTPUT]: 验证跨时区日期、日周汇总、固定时分与裁剪保留拍摄时刻。
 * [POS]: 食记日期和照片拍摄时间的单元测试。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation
import ImageIO
import Testing
import UIKit
import UniformTypeIdentifiers
@testable import YouPu

@MainActor
struct MealTimezoneAndMetadataTests {
    @Test func archiveDayAndBalanceStayFixedAcrossTimezones() async throws {
        let store = try SwiftDataMealPhotoStore(inMemory: true)
        let shanghai = try #require(TimeZone(identifier: "Asia/Shanghai"))
        let localDate = "2026-06-08"
        let imageTime = try timestamp("2026-06-08T15:30:00Z")
        let recipeTime = try timestamp("2026-06-07T16:15:00Z")
        let takenAt = try timestamp("2026-04-20T08:00:00Z")
        let image = MealRecord(mealDate: imageTime, mealLocalDate: localDate,
                               mealTimezone: shanghai.identifier, photoTakenAt: takenAt)
        let recipe = MealRecord(mealDate: recipeTime, sourceKind: "recipe",
                                mealLocalDate: localDate, mealTimezone: shanghai.identifier)
        let recipeID = UUID()
        let input = MealSnapshot(name: "番茄", source: .recipe, ingredients: [],
                                 recipeServingsText: nil, recipeEstimatedPeople: nil, consumedAmountText: nil,
                                 consumedMultiplier: nil, sourceRecipeID: recipeID, sourceRecipeName: nil,
                                 sourceRecipeUpdatedAt: nil)
        recipe.initialInputs.append(MealInitialInputRecord(sourceKind: "recipe", payload: try JSONEncoder().encode(input)))
        let ingredient = MealNutritionSnapshot.Ingredient(id: UUID(), name: "番茄", category: "vegetables",
                                                           emoji: nil, estimatedRetainedGrams: nil,
                                                           estimatedEatenGrams: nil, eaten: true, isDeleted: false,
                                                           nutrition: .unknown, assumption: nil, role: "main")
        let food = MealNutritionSnapshot.Food(id: UUID(), name: "番茄", category: "vegetables",
                                              emoji: nil, quantityText: nil, estimatedGrams: nil,
                                              estimatedEatenGrams: nil, eaten: true, isDeleted: false,
                                              ingredients: [ingredient], nutrition: .unknown, assumption: nil)
        let nutrition = MealNutritionSnapshot(name: "番茄", foods: [food], summary: "")
        let analysis = MealNutritionAnalysisRecord(version: 1, previousSnapshotID: nil,
                                                   payload: try JSONEncoder().encode(nutrition),
                                                   provider: nil, modelName: nil, promptVersion: nil)
        recipe.nutritionAnalyses.append(analysis)
        recipe.currentSnapshotID = analysis.id
        store.context.insert(image)
        store.context.insert(recipe)
        try store.context.save()
        let viewModel = MealArchiveViewModel(store: store)
        var baseline: MealBalanceSummary?

        for identifier in ["Asia/Shanghai", "America/Los_Angeles", "UTC"] {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = try #require(TimeZone(identifier: identifier))
            let date = try #require(MealLocalDateFormatter.date(fromLocalDate: localDate, in: calendar))
            let previous = try #require(calendar.date(byAdding: .day, value: -1, to: date))
            let page = try await store.photoPage(on: date, calendar: calendar, offset: 0, limit: 20)
            #expect(page.photos.map(\.id) == [image.id, recipe.id])
            #expect(try await store.photos(on: previous, calendar: calendar).isEmpty)
            #expect(try store.recordedDates(in: calendar) == [date])
            #expect(try store.hasRecipe(sourceRecipeID: recipeID, on: date, calendar: calendar))
            #expect(try !store.hasRecipe(sourceRecipeID: recipeID, on: previous, calendar: calendar))
            #expect(try store.balanceSources(fromLocalDate: "2026-06-08", toExclusiveLocalDate: "2026-06-09")
                .map(\.mealID) == [recipe.id])
            let photo = try #require(page.photos.first)
            #expect(photo.mealLocalDate == localDate)
            #expect(photo.photoTakenAt == takenAt)
            #expect(photo.savedAt == imageTime)
            #expect(MealLocalDateFormatter.formatMealTime(photo.savedAt, timezoneIdentifier: photo.mealTimezone) == "23:30")

            await viewModel.load(date: date, calendar: calendar)
            #expect(viewModel.recordedDates == [date])
            #expect(viewModel.cachedDayCount == 1)
            #expect(!viewModel.dailyBalance.isEmpty)
            #expect(viewModel.dailyBalance == viewModel.weeklyBalance(containing: date, calendar: calendar))
            if let baseline {
                #expect(viewModel.dailyBalance == baseline)
            } else {
                baseline = viewModel.dailyBalance
            }
        }
    }

    @Test func readsOffsetAndFallsBackToDeviceTimezone() throws {
        let shanghai = try #require(TimeZone(identifier: "Asia/Shanghai"))
        let utc = try #require(TimeZone(identifier: "UTC"))
        let offsetData = try photoData(exif: [
            kCGImagePropertyExifDateTimeOriginal as String: "2025:07:08 23:12:10",
            kCGImagePropertyExifOffsetTimeOriginal as String: "+08:00"
        ])
        let localData = try photoData(exif: [
            kCGImagePropertyExifDateTimeOriginal as String: "2025:07:08 23:12:10"
        ])
        let expected = try timestamp("2025-07-08T15:12:10Z")
        #expect(PhotoMetadataExtractor.extractTakenAt(from: offsetData, timeZone: utc) == expected)
        #expect(PhotoMetadataExtractor.extractTakenAt(from: localData, timeZone: shanghai) == expected)
        #expect(PhotoMetadataExtractor.extractTakenAt(from: try photoData(exif: [:]), timeZone: shanghai) == nil)
    }

    @Test func cropAndSaveRetainOriginalCaptureDate() async throws {
        let data = try photoData(exif: [
            kCGImagePropertyExifDateTimeOriginal as String: "2025:07:08 23:12:10",
            kCGImagePropertyExifOffsetTimeOriginal as String: "+08:00"
        ])
        let takenAt = try timestamp("2025-07-08T15:12:10Z")
        let viewModel = PhotoCaptureViewModel(selectionLimit: 1, service: FixturePhotoCaptureService(),
                                              extractor: FixtureFoodSubjectExtractor())
        await viewModel.selectPhoto { data }
        #expect(viewModel.result?.photoTakenAt == takenAt)
        try await finishExtraction(viewModel)
        try await viewModel.applyCrop(CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5))
        let cropped = try #require(viewModel.result)
        #expect(PhotoMetadataExtractor.extractTakenAt(from: cropped.originalData) == nil)
        #expect(cropped.photoTakenAt == takenAt)
        try await finishExtraction(viewModel)

        let result = try #require(viewModel.confirm())
        let store = try SwiftDataMealPhotoStore(inMemory: true)
        let date = Date()
        try await store.save(result, on: date)
        let photos = try await store.photos(on: date, calendar: .current)
        #expect(photos.first?.photoTakenAt == takenAt)
        #expect(try store.record(for: result.id)?.photoTakenAt == takenAt)
        await viewModel.close()
    }

    private func finishExtraction(_ viewModel: PhotoCaptureViewModel) async throws {
        viewModel.previewPresented()
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(2)
        while viewModel.reviewPhase == .extracting, clock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        let id = try #require(viewModel.result?.id)
        viewModel.dissolveCompleted(id: id)
        try #require(viewModel.reviewPhase == .review)
    }

    private func timestamp(_ value: String) throws -> Date {
        try #require(ISO8601DateFormatter().date(from: value))
    }

    private func photoData(exif: [String: String]) throws -> Data {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 16, height: 16)).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
        }
        let cgImage = try #require(image.cgImage)
        let output = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, cgImage, [kCGImagePropertyExifDictionary: exif] as CFDictionary)
        try #require(CGImageDestinationFinalize(destination))
        return output as Data
    }
}
