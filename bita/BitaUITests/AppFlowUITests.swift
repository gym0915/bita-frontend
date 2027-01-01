/**
 * [INPUT]: 依赖 XCTest 和 Bita 调试启动配置。
 * [OUTPUT]: 验证应用导航、食记盘图手势、分量面板与菜单、一级导航 Logo 设置入口、连拍预览安全区、换图切换与转场、注销确认和入谱状态卡。
 * [POS]: AppFlowUITests 的端到端界面测试入口。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import XCTest

final class AppFlowUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testLaunchShowsRootView() {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--fixture", "standard", "--reset-store"]
        app.launch()

        XCTAssertTrue(
            app.otherElements["root-view"].waitForExistence(timeout: 5),
            "App 启动后应显示根视图"
        )
        XCTAssertTrue(element("section-calendar", in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["context-action-meal-capture"].exists)
    }

    @MainActor
    func testSwitchesAllMainSectionsAndUpdatesContextAction() {
        let app = launchUITestApp()

        XCTAssertTrue(element("section-home", in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["context-action-recipe-entry"].exists)
        let calendarButton = app.buttons["app-section-calendar"]
        let homeButton = app.buttons["app-section-home"]
        let cookingButton = app.buttons["app-section-cookingList"]
        XCTAssertLessThan(calendarButton.frame.midX, homeButton.frame.midX)
        XCTAssertLessThan(homeButton.frame.midX, cookingButton.frame.midX)
        XCTAssertTrue(homeButton.isSelected)

        cookingButton.tap()
        XCTAssertTrue(element("section-cookingList", in: app).waitForExistence(timeout: 2))
        XCTAssertTrue(app.buttons["app-section-cookingList"].isSelected)
        XCTAssertTrue(app.staticTexts["锅还是空的"].waitForExistence(timeout: 2))
        XCTAssertFalse(app.buttons["cooking-list-tab-preparation"].exists)
        XCTAssertFalse(app.buttons["context-action-recipe-entry"].exists)

        calendarButton.tap()
        XCTAssertTrue(element("section-calendar", in: app).waitForExistence(timeout: 2))
        XCTAssertTrue(app.buttons["app-section-calendar"].isSelected)
        XCTAssertFalse(app.buttons["context-action-recipe-entry"].exists)
        XCTAssertTrue(app.buttons["context-action-meal-capture"].exists)
        app.buttons["app-section-home"].tap()
        XCTAssertTrue(element("section-home", in: app).waitForExistence(timeout: 2))
    }

    @MainActor
    func testRecipeLibraryTogglesCookingListAndUpdatesBadge() {
        let app = launchUITestApp(fixture: "standard", language: "zh-Hans")
        let toggle = app.buttons["recipe-library-cooking-list-10000000-0000-0000-0000-000000000001"]
        let cookingButton = app.buttons["app-section-cookingList"]

        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.label, "添加到备餐")
        toggle.tap()
        XCTAssertEqual(toggle.label, "移除")
        XCTAssertEqual(cookingButton.value as? String, "1")

        cookingButton.tap()
        XCTAssertTrue(app.buttons["cooking-shopping-item-西冷牛排"].waitForExistence(timeout: 3))
        app.buttons["app-section-home"].tap()
        XCTAssertTrue(toggle.waitForExistence(timeout: 3))
        XCTAssertEqual(toggle.label, "移除")
        toggle.tap()
        XCTAssertEqual(toggle.label, "添加到备餐")
        XCTAssertEqual(cookingButton.value as? String ?? "", "")

        cookingButton.tap()
        XCTAssertTrue(app.staticTexts["锅还是空的"].waitForExistence(timeout: 3))
    }

    @MainActor
    func testHomeAndCookingListNavigationStayAligned() {
        let app = launchUITestApp(fixture: "standard")
        let recipe = app.buttons["recipe-library-card-10000000-0000-0000-0000-000000000001"]
        XCTAssertTrue(recipe.waitForExistence(timeout: 5))
        recipe.tap()
        let add = app.buttons["recipe-detail-add-to-cooking-list"]
        XCTAssertTrue(add.waitForExistence(timeout: 3))
        add.tap()
        app.buttons["recipe-detail-back"].tap()

        let homeTitle = app.buttons["app-section-home"]
        let settings = app.buttons["home-settings"]
        XCTAssertTrue(homeTitle.waitForExistence(timeout: 5))
        XCTAssertTrue(settings.exists)
        let homeTitleCenter = CGPoint(x: homeTitle.frame.midX, y: homeTitle.frame.midY)
        let settingsCenter = CGPoint(x: settings.frame.midX, y: settings.frame.midY)
        XCTAssertLessThan(settingsCenter.x, homeTitleCenter.x)

        app.buttons["app-section-cookingList"].tap()
        let cookingTitle = app.buttons["app-section-cookingList"]
        let textSize = app.buttons["cooking-list-text-size-toggle"]
        XCTAssertTrue(cookingTitle.waitForExistence(timeout: 5))
        XCTAssertTrue(textSize.waitForExistence(timeout: 5))
        XCTAssertEqual(cookingTitle.frame.midX, homeTitleCenter.x, accuracy: 2)
        XCTAssertEqual(cookingTitle.frame.midY, homeTitleCenter.y, accuracy: 2)
        XCTAssertGreaterThan(textSize.frame.midX, cookingTitle.frame.midX)
        XCTAssertEqual(textSize.frame.midY, settingsCenter.y, accuracy: 2)
    }

    @MainActor
    func testDeletionRequiresConsentAndAllowsCancellation() {
        let app = launchUITestApp()
        openSettings(in: app)
        let settings = XCTAttachment(screenshot: app.screenshot())
        settings.name = "账号设置"
        settings.lifetime = .keepAlways
        add(settings)
        let deletion = element("settings-delete-account", in: app)
        if !deletion.isHittable { app.swipeUp() }
        deletion.tap()
        let submit = element("deletion-submit", in: app)
        XCTAssertTrue(submit.waitForExistence(timeout: 5))
        XCTAssertFalse(submit.isEnabled)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "注销说明"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        let consent = app.buttons["我已了解，注销后个人内容和活动券无法恢复"]
        if !consent.isHittable { app.swipeUp() }
        consent.tap()
        XCTAssertTrue(submit.wait(for: \.isEnabled, toEqual: true, timeout: 8))
        submit.tap()
        app.alerts.buttons["取消"].tap()
        XCTAssertTrue(submit.exists)
    }

    @MainActor
    func testOpensSettingsFromHomeAndReturns() {
        let app = launchUITestApp()
        let logo = app.buttons["home-settings"]
        XCTAssertTrue(logo.waitForExistence(timeout: 5))
        XCTAssertLessThan(logo.frame.midX, app.buttons["app-section-calendar"].frame.midX)
        openSettings(in: app)
        XCTAssertTrue(app.staticTexts["settings-membership-status"].exists)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(element("section-home", in: app).waitForExistence(timeout: 2))
    }

    @MainActor
    func testOpensSettingsFromDefaultCalendarAndCookingList() {
        let app = launchUITestApp(initialSection: nil)
        XCTAssertTrue(element("section-calendar", in: app).waitForExistence(timeout: 5))

        openSettings(in: app)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(element("section-calendar", in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["app-section-calendar"].isSelected)

        app.buttons["app-section-cookingList"].tap()
        XCTAssertTrue(element("section-cookingList", in: app).waitForExistence(timeout: 5))
        openSettings(in: app)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(element("section-cookingList", in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["app-section-cookingList"].isSelected)
    }

    @MainActor
    func testSettingsStorageSummaryPersistsAfterRelaunch() {
        let app = launchUITestApp(fixture: "standard")
        openSettings(in: app)

        let recipeCount = app.staticTexts["settings-storage-recipe-count"]
        let databaseSize = app.staticTexts["settings-storage-database-size"]
        XCTAssertTrue(recipeCount.label.contains("3"))
        XCTAssertFalse(databaseSize.label.contains("暂不可用"))

        app.terminate()
        let relaunched = launchUITestApp(resetsStore: false, resetsPreferences: false)
        openSettings(in: relaunched)
        XCTAssertTrue(relaunched.staticTexts["settings-storage-recipe-count"].label.contains("3"))
    }

    @MainActor
    func testSettingsPreferencesApplyAndPersistAfterRelaunch() {
        let app = launchUITestApp(fixture: "standard")
        openSettings(in: app)
        XCTAssertFalse(element("settings-appearance-row", in: app).exists)
        XCTAssertFalse(element("settings-language-row", in: app).exists)
        let keepScreenAwake = app.switches["settings-keep-screen-awake"]
        XCTAssertEqual(keepScreenAwake.value as? String, "1")
        keepScreenAwake.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertEqual(keepScreenAwake.value as? String, "0")

        let haptics = app.switches["settings-haptics"]
        XCTAssertTrue(haptics.isHittable)
        haptics.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertEqual(haptics.value as? String, "0")

        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["home-settings"].waitForExistence(timeout: 2))
        app.terminate()

        let relaunched = launchUITestApp(resetsStore: false, resetsPreferences: false)
        XCTAssertTrue(relaunched.buttons["home-settings"].waitForExistence(timeout: 5))
        openSettings(in: relaunched)


        XCTAssertEqual(relaunched.switches["settings-keep-screen-awake"].value as? String, "0")
        XCTAssertEqual(relaunched.switches["settings-haptics"].value as? String, "0")
    }

    @MainActor
    func testSettingsOmitsModelKeyAndShowsDebugSyncControls() {
        let app = launchUITestApp(settingsSyncFixture: true)
        openSettings(in: app)

        let legacyRow = element("settings-deepseek-row", in: app)
        let verifySession = app.buttons["settings-debug-verify-session"]
        for _ in 0..<6 {
            XCTAssertFalse(legacyRow.exists)
            if verifySession.isHittable { break }
            app.swipeUp()
        }

        XCTAssertFalse(legacyRow.exists)
        XCTAssertTrue(verifySession.isHittable)
        XCTAssertTrue(app.buttons["settings-debug-reset-sync-cursor"].exists)
    }

    @MainActor
    func testRecipePaperEntryMultilineConfirmsAndSaves() {
        let app = launchUITestApp(fixture: "success")
        app.buttons["context-action-recipe-entry"].tap()
        let source = app.textViews["recipe-entry-source"]
        XCTAssertTrue(source.waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["recipe-entry-confirm"].isEnabled)
        source.tap()
        let text = "Tomato eggs\nTomatoes 2, eggs 3\nScramble eggs, add tomatoes and salt."
        source.typeText(text)
        XCTAssertEqual(source.value as? String, text)
        XCTAssertTrue(app.buttons["recipe-entry-confirm"].isEnabled)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Recipe paper Chinese light multiline"
        attachment.lifetime = .keepAlways
        add(attachment)
        app.buttons["recipe-entry-confirm"].tap()
        XCTAssertTrue(element("home-recipe-title-0", in: app).waitForExistence(timeout: 5))
        XCTAssertFalse(source.exists)
    }

    @MainActor
    func testRecipePaperSubmissionHasNoInAppGenerationBanner() {
        let app = launchUITestApp(fixture: "slow")
        app.buttons["context-action-recipe-entry"].tap()
        let source = app.textViews["recipe-entry-source"]
        XCTAssertTrue(source.waitForExistence(timeout: 3))
        source.tap()
        source.typeText("Tomatoes 2, eggs 3. Scramble and season.")
        app.buttons["recipe-entry-confirm"].tap()

        XCTAssertTrue(element("section-home", in: app).waitForExistence(timeout: 3))
        XCTAssertFalse(element("recipe-generation-status", in: app).exists)
        XCTAssertFalse(app.buttons["recipe-generation-cancel"].exists)
    }

    @MainActor
    func testOrganizingCardRetriesFailedTask() {
        let app = launchUITestApp(fixture: "failure")
        app.buttons["context-action-recipe-entry"].tap()
        let source = app.textViews["recipe-entry-source"]
        XCTAssertTrue(source.waitForExistence(timeout: 3))
        source.tap()
        source.typeText("Tomatoes 2, eggs 3. Scramble and season.")
        app.buttons["recipe-entry-confirm"].tap()

        let retryButton = app.buttons["recipe-organizing-primary-action"]
        XCTAssertTrue(retryButton.waitForExistence(timeout: 5))
        let card = element("recipe-organizing-card", in: app)
        XCTAssertTrue(card.exists)
        let doneButton = app.alerts.buttons["完成"]
        if doneButton.exists { doneButton.tap() }
        let title = card.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@", "未能完成整理")).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["整理失败"].exists)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Failed recipe with failure reason"
        attachment.lifetime = .keepAlways
        add(attachment)
        retryButton.tap()
        let savedCard = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "recipe-library-card-")).firstMatch
        XCTAssertTrue(savedCard.waitForExistence(timeout: 5))
        XCTAssertFalse(element("recipe-organizing-card", in: app).exists)
    }

    @MainActor
    func testFailedRecipeSurvivesRelaunchWithoutRecoveryDialog() {
        let app = launchUITestApp(fixture: "failure")
        app.buttons["context-action-recipe-entry"].tap()
        let source = app.textViews["recipe-entry-source"]
        XCTAssertTrue(source.waitForExistence(timeout: 3))
        source.tap()
        source.typeText("Tomatoes 2, eggs 3. Scramble and season.")
        app.buttons["recipe-entry-confirm"].tap()
        XCTAssertTrue(app.buttons["recipe-organizing-primary-action"].waitForExistence(timeout: 5))
        app.terminate()

        let relaunched = launchUITestApp(fixture: "failure", resetsStore: false)
        XCTAssertTrue(relaunched.buttons["recipe-organizing-primary-action"].waitForExistence(timeout: 5))
        XCTAssertFalse(relaunched.sheets["recipeGeneration.recovery.title"].exists)
    }

    @MainActor
    func testFailedRecipeCardEnglishDarkLargeType() {
        let app = launchUITestApp(
            fixture: "failure", appearance: "dark", language: "english",
            contentSizeCategory: "UICTContentSizeCategoryAccessibilityXXXL"
        )
        app.buttons["context-action-recipe-entry"].tap()
        let source = app.textViews["recipe-entry-source"]
        XCTAssertTrue(source.waitForExistence(timeout: 3))
        source.tap()
        source.typeText("Tomatoes 2, eggs 3. Scramble and season.")
        app.buttons["recipe-entry-confirm"].tap()
        let card = element("recipe-organizing-card", in: app)
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        let doneButton = app.alerts.buttons.firstMatch
        if doneButton.exists { doneButton.tap() }
        XCTAssertTrue(app.buttons["recipe-organizing-primary-action"].isHittable)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Unfinished recipe English dark AX XXXL"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    func testActiveRecipeShowsReadOnlyHomeCard() {
        let app = launchUITestApp(fixture: "slow")
        app.buttons["context-action-recipe-entry"].tap()
        let source = app.textViews["recipe-entry-source"]
        XCTAssertTrue(source.waitForExistence(timeout: 3))
        source.tap()
        source.typeText("Tomatoes 2, eggs 3. Scramble and season.")
        app.buttons["recipe-entry-confirm"].tap()
        XCTAssertTrue(element("section-home", in: app).waitForExistence(timeout: 3))
        XCTAssertTrue(element("recipe-organizing-card", in: app).waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["recipe-organizing-primary-action"].exists)
    }

    @MainActor
    func testRecipePaperEntryEnglishDarkLargeTypeScrolls() {
        let app = launchUITestApp(
            fixture: "success", appearance: "dark", language: "english",
            contentSizeCategory: "UICTContentSizeCategoryAccessibilityXXXL"
        )
        app.buttons["context-action-recipe-entry"].tap()
        let source = app.textViews["recipe-entry-source"]
        XCTAssertTrue(source.waitForExistence(timeout: 3))
        source.tap()
        let text = (1...8).map { "Step \($0): mix eggs with tomatoes." }.joined(separator: "\n")
        source.typeText(text)
        XCTAssertEqual(source.value as? String, text)
        source.swipeDown()
        XCTAssertTrue(app.buttons["recipe-entry-confirm"].isHittable)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Recipe paper English dark accessibility XXXL"
        attachment.lifetime = .keepAlways
        add(attachment)
        app.buttons["recipe-entry-confirm"].tap()
        XCTAssertTrue(element("home-recipe-title-0", in: app).waitForExistence(timeout: 5))
    }

    @MainActor
    func testRecipeEntryGeneratesEditsConfirmsAndReturnsHome() {
        let app = launchUITestApp(fixture: "success")
        XCTAssertTrue(app.buttons["context-action-recipe-entry"].waitForExistence(timeout: 5))
        app.buttons["context-action-recipe-entry"].tap()

        let source = app.textViews["recipe-entry-source"]
        XCTAssertTrue(source.waitForExistence(timeout: 2))
        source.tap()
        source.typeText("Tomatoes 2, eggs 3, scramble separately and combine with salt.")
        app.swipeDown()
        app.buttons["recipe-entry-generate"].tap()

        let name = app.textFields["recipe-entry-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 3))
        replaceText(in: name, with: "Edited tomato eggs")
        app.buttons["recipe-entry-confirm"].tap()

        let savedName = element("home-recipe-title-0", in: app)
        XCTAssertTrue(savedName.waitForExistence(timeout: 3))
        XCTAssertEqual(savedName.label, "Edited tomato eggs")
    }

    @MainActor
    func testConfirmedRecipeSurvivesRelaunch() {
        let app = launchUITestApp(fixture: "success")
        app.buttons["context-action-recipe-entry"].tap()
        enterRecipeSource(in: app)
        app.buttons["recipe-entry-confirm"].tap()
        XCTAssertTrue(element("home-recipe-title-0", in: app).waitForExistence(timeout: 5))
        let savedName = element("home-recipe-title-0", in: app).label
        app.terminate()

        let relaunched = launchUITestApp(fixture: "success", resetsStore: false)
        let persistedName = element("home-recipe-title-0", in: relaunched)
        XCTAssertTrue(persistedName.waitForExistence(timeout: 3))
        XCTAssertEqual(persistedName.label, savedName)
    }

    @MainActor
    func testV16UpgradePreservesPreferences() throws {
        let app = launchUITestApp(resetsStore: false, upgradeMode: "prepare")
        XCTAssertTrue(element("home-recipe-title-0", in: app).waitForExistence(timeout: 5))
        XCTAssertEqual(element("home-recipe-title-0", in: app).label, "升级前旧食谱")
        app.buttons["app-section-cookingList"].tap()
        XCTAssertTrue(app.buttons["cooking-list-tab-ingredients"].waitForExistence(timeout: 3))
        attachScreenshot("v16-before-upgrade-cooking", from: app)
        app.buttons["app-section-home"].tap()
        openSettings(in: app)
        let haptics = app.switches["settings-haptics"]
        XCTAssertTrue(haptics.waitForExistence(timeout: 3))
        if haptics.value as? String == "1" {
            let control = haptics.switches.firstMatch
            if control.exists { control.tap() }
            else { haptics.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap() }
        }
        expectation(for: NSPredicate(format: "value == %@", "0"), evaluatedWith: haptics)
        waitForExpectations(timeout: 3)
        app.terminate()

        let upgraded = launchUITestApp(resetsStore: false, resetsPreferences: false, upgradeMode: "upgrade")
        XCTAssertTrue(upgraded.buttons["home-settings"].waitForExistence(timeout: 5))
        XCTAssertFalse(element("home-recipe-title-0", in: upgraded).exists)
        XCTAssertFalse(element("recipe-organizing-card", in: upgraded).exists)
        attachScreenshot("v16-after-upgrade-home", from: upgraded)
        upgraded.buttons["app-section-cookingList"].tap()
        XCTAssertTrue(upgraded.staticTexts["锅还是空的"].waitForExistence(timeout: 3))
        attachScreenshot("v16-after-upgrade-cooking", from: upgraded)
        upgraded.buttons["app-section-home"].tap()
        openSettings(in: upgraded)
        XCTAssertEqual(upgraded.switches["settings-haptics"].value as? String, "0")
        upgraded.terminate()
        let json = String(decoding: try JSONSerialization.data(withJSONObject: v16Objects(["s01-beef"])), as: UTF8.self)
        let seeded = launchUITestApp(resetsStore: false, resetsPreferences: false,
            recipeDraftFixtures: json, upgradeMode: "upgrade")
        XCTAssertTrue(element("home-recipe-title-0", in: seeded).waitForExistence(timeout: 5))
        seeded.terminate()
        let reopened = launchUITestApp(resetsStore: false, resetsPreferences: false, upgradeMode: "upgrade")
        XCTAssertTrue(element("home-recipe-title-0", in: reopened).waitForExistence(timeout: 5))
        XCTAssertEqual(element("home-recipe-title-0", in: reopened).label, "水煮牛肉")
        attachScreenshot("v16-upgraded-store-new-recipe-relaunch", from: reopened)
    }

    @MainActor
    func testV16OriginalSourcesGenerateAndSurviveRelaunch() throws {
        let names = ["s01-beef", "s02-seafood"]
        let objects = try v16Objects(names)
        var responses: [String: String] = [:]
        var sources: [String] = []
        for (index, name) in names.enumerated() {
            let url = try XCTUnwrap(Bundle(for: AppFlowUITests.self).url(forResource: name + "-source", withExtension: "txt", subdirectory: "RecipeV16"))
            let source = try String(contentsOf: url, encoding: .utf8)
            sources.append(source)
            responses[source.trimmingCharacters(in: .whitespacesAndNewlines)] = String(decoding: try JSONSerialization.data(withJSONObject: objects[index]), as: UTF8.self)
        }
        let app = launchUITestApp(recipeResponses: String(decoding: try JSONEncoder().encode(responses), as: UTF8.self))
        for (index, source) in sources.enumerated() {
            app.buttons["context-action-recipe-entry"].tap()
            let field = app.textViews["recipe-entry-source"]
            XCTAssertTrue(field.waitForExistence(timeout: 3))
            field.tap()
            field.typeText(source)
            XCTAssertEqual(field.value as? String, source)
            app.buttons["recipe-entry-confirm"].tap()
            let expectedName = try XCTUnwrap(objects[index]["name"] as? String)
            let card = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "recipe-library-card-", expectedName)).firstMatch
            XCTAssertTrue(card.waitForExistence(timeout: 10))
        }
        attachScreenshot("v16-original-sources-home", from: app)
        app.terminate()
        let reopened = launchUITestApp(resetsStore: false, resetsPreferences: false)
        for object in objects {
            let name = try XCTUnwrap(object["name"] as? String)
            let card = reopened.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "recipe-library-card-", name)).firstMatch
            XCTAssertTrue(card.waitForExistence(timeout: 5))
        }
        attachScreenshot("v16-generated-recipes-after-relaunch", from: reopened)
    }

    @MainActor
    func testV16LongLabelsWithSystemReduceMotion() throws {
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        settings.launch()
        let accessibility = settings.buttons["com.apple.settings.accessibility"]
        for _ in 0..<10 {
            if accessibility.exists, accessibility.isHittable { break }
            settings.swipeUp()
        }
        XCTAssertTrue(accessibility.isHittable)
        accessibility.tap()
        let motion = settings.buttons["MOTION_TITLE"].firstMatch
        XCTAssertTrue(motion.waitForExistence(timeout: 5))
        motion.tap()
        let systemHierarchy = XCTAttachment(string: settings.debugDescription)
        systemHierarchy.name = "v16-system-motion-hierarchy"
        systemHierarchy.lifetime = .keepAlways
        add(systemHierarchy)
        let reduce = settings.switches["REDUCE_MOTION"].switches.firstMatch
        XCTAssertTrue(reduce.waitForExistence(timeout: 5))
        let wasEnabled = reduce.value as? String == "1"
        defer {
            settings.activate()
            if !wasEnabled, reduce.value as? String == "1" { reduce.tap() }
            settings.terminate()
        }
        if !wasEnabled { reduce.tap() }
        expectation(for: NSPredicate(format: "value == %@", "1"), evaluatedWith: reduce)
        waitForExpectations(timeout: 5)
        attachScreenshot("v16-system-reduce-motion-enabled", from: settings)

        var objects = try v16Objects(["s01-beef"])
        let longName = "适合全家分享的嫩滑入味麻辣鲜香家常水煮牛肉与时令配菜"
        let longTexture = "嫩滑入味并保留肉汁的柔软口感与清脆爽口的时令配菜"
        objects[0]["name"] = longName
        var flavor = try XCTUnwrap(objects[0]["flavor"] as? [String: Any])
        flavor["taste"] = NSNull()
        flavor["mouthfeel"] = longTexture
        objects[0]["flavor"] = flavor
        let json = String(decoding: try JSONSerialization.data(withJSONObject: objects), as: UTF8.self)
        let app = launchUITestApp(appearance: "dark", language: "english",
            contentSizeCategory: "UICTContentSizeCategoryAccessibilityXXXL", recipeDraftFixtures: json)
        let card = app.buttons["recipe-library-card-10000000-0000-0000-0000-000000000001"]
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        XCTAssertTrue(card.label.contains(longName))
        card.tap()
        attachScreenshot("v16-long-name-dark-large", from: app)
        let texture = element("recipe-detail-flavor", in: app)
        XCTAssertTrue(scroll(app.scrollViews.firstMatch, untilHittable: texture, maxSwipes: 30))
        XCTAssertEqual(texture.value as? String, longTexture)
        centerForScreenshot(texture, in: app)
        XCTAssertGreaterThanOrEqual(texture.frame.minX, 0)
        XCTAssertLessThanOrEqual(texture.frame.maxX, app.frame.maxX)
        for id in ["recipe-detail-back", "recipe-detail-capture"] {
            XCTAssertFalse(app.buttons[id].label.isEmpty)
        }
        let hierarchy = XCTAttachment(string: app.debugDescription)
        hierarchy.name = "v16-long-labels-accessibility-hierarchy"
        hierarchy.lifetime = .keepAlways
        add(hierarchy)
        attachScreenshot("v16-long-texture-dark-large", from: app)
        app.buttons["recipe-detail-back"].tap()
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        app.terminate()
    }

    @MainActor
    func testShoppingCategoriesAndCheckboxOnlySelection() throws {
        var objects = try v16Objects(["s02-seafood"])
        var ingredients = try XCTUnwrap(objects[0]["ingredients"] as? [[String: Any]])
        for index in ingredients.indices {
            switch ingredients[index]["name"] as? String {
            case "河虾", "小海鲜": ingredients[index]["category"] = "水产类"
            case "干香菇": ingredients[index]["category"] = "菌菇藻类"
            case "咸鸭蛋": ingredients[index]["category"] = "蛋类"
            case "大米": ingredients[index]["category"] = "谷薯类"
            default: ingredients[index]["category"] = "其他"
            }
        }
        objects[0]["ingredients"] = ingredients
        let json = String(decoding: try JSONSerialization.data(withJSONObject: objects), as: UTF8.self)
        let app = launchUITestApp(recipeDraftFixtures: json)
        let card = app.buttons["recipe-library-card-10000000-0000-0000-0000-000000000001"]
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        card.tap()
        app.buttons["recipe-detail-add-to-cooking-list"].tap()
        app.buttons["recipe-detail-back"].tap()
        app.buttons["app-section-cookingList"].tap()

        let seafoodHeader = element("cooking-shopping-category-水产类", in: app)
        XCTAssertTrue(seafoodHeader.waitForExistence(timeout: 3))
        XCTAssertFalse(element("cooking-shopping-category-肉类", in: app).exists)
        let shrimp = app.buttons["cooking-shopping-item-河虾"]
        let otherSeafood = app.buttons["cooking-shopping-item-小海鲜"]
        XCTAssertLessThan(shrimp.frame.minY, otherSeafood.frame.minY)
        app.staticTexts["河虾"].tap()
        XCTAssertEqual(shrimp.value as? String, "未采购")
        shrimp.tap()
        XCTAssertEqual(shrimp.value as? String, "已采购")
        XCTAssertGreaterThan(shrimp.frame.minY, otherSeafood.frame.minY)
        let sources = app.buttons["cooking-shopping-sources-河虾"]
        XCTAssertEqual(sources.value as? String, "")
        sources.tap()
        XCTAssertTrue(element("cooking-shopping-source-list-河虾", in: app).exists)
    }

    @MainActor
    func testV16CookingListTwoDishesAndRelaunch() throws {
        let objects = try v16Objects(["s01-beef", "s02-seafood"])
        let json = String(decoding: try JSONSerialization.data(withJSONObject: objects), as: UTF8.self)
        let app = launchUITestApp(recipeDraftFixtures: json)
        for index in 1...2 {
            let cardID = String(format: "recipe-library-card-10000000-0000-0000-0000-%012d", index)
            XCTAssertTrue(app.buttons[cardID].waitForExistence(timeout: 5))
            app.buttons[cardID].tap()
            app.buttons["recipe-detail-add-to-cooking-list"].tap()
            assertCookingListCount(index, in: app)
            app.buttons["recipe-detail-back"].tap()
        }
        app.buttons["app-section-cookingList"].tap()
        let shoppingScroll = app.scrollViews.firstMatch
        let source = app.buttons["cooking-shopping-sources-牛肉"]
        XCTAssertTrue(source.waitForExistence(timeout: 3))
        source.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "水煮牛肉", "500 g")).firstMatch.exists)
        source.tap()
        let sugar = app.buttons["cooking-shopping-item-糖"]
        XCTAssertTrue(scroll(shoppingScroll, untilHittable: sugar, maxSwipes: 30))
        XCTAssertTrue(sugar.label.contains("1 茶匙 + 1 勺"))
        let soy = app.buttons["cooking-shopping-item-生抽"]
        XCTAssertTrue(scroll(shoppingScroll, untilHittable: soy, maxSwipes: 30))
        XCTAssertTrue(soy.label.contains("4 勺"))
        attachScreenshot("v16-ingredients", from: app)
        for _ in 0..<4 { shoppingScroll.swipeDown() }
        let salt = app.buttons["cooking-shopping-item-盐"]
        XCTAssertTrue(scroll(shoppingScroll, untilHittable: salt, maxSwipes: 30))
        XCTAssertTrue(salt.label.contains("1 勺 + 2 g + 0.5 茶匙"))
        let saltSources = app.buttons["cooking-shopping-sources-盐"]
        XCTAssertTrue(scroll(shoppingScroll, untilHittable: saltSources, maxSwipes: 10))
        saltSources.tap()
        let seafoodAmounts = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "潮汕海鲜粥", "2 g + 0.5 茶匙")).firstMatch
        XCTAssertTrue(scroll(shoppingScroll, untilHittable: seafoodAmounts, maxSwipes: 10))
        attachScreenshot("v16-shopping-mixed-sources", from: app)
        saltSources.tap()
        salt.tap()
        XCTAssertTrue(scroll(shoppingScroll, untilHittable: salt, maxSwipes: 30))
        XCTAssertEqual(salt.value as? String, "已采购")
        app.buttons["cooking-list-tab-preparation"].tap()
        let preparationDuration = app.staticTexts["cooking-preparation-duration-0"]
        XCTAssertTrue(preparationDuration.waitForExistence(timeout: 3))
        XCTAssertEqual(preparationDuration.label, "22 分钟")
        XCTAssertFalse(app.staticTexts["cooking-preparation-duration-1"].exists)
        let prep = element("cooking-preparation-0-0", in: app).staticTexts["切牛肉"]
        XCTAssertTrue(scrollBack(app.scrollViews.firstMatch, untilHittable: prep, maxSwipes: 15))
        let marinade = element("cooking-preparation-0-1", in: app)
        XCTAssertTrue(scroll(app.scrollViews.firstMatch, untilHittable: marinade, maxSwipes: 30))
        let marinadeIngredients = marinade.staticTexts.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "生抽", "2 勺")).firstMatch
        XCTAssertTrue(marinadeIngredients.exists)
        let marinadeDetails = marinade.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "腌制10分钟")).firstMatch
        XCTAssertTrue(marinadeDetails.exists)
        XCTAssertFalse(marinadeDetails.label.contains("2 勺"))
        let marinadeTimer = marinade.buttons.matching(NSPredicate(format: "label CONTAINS %@", "开始倒计时")).firstMatch
        XCTAssertTrue(marinadeTimer.exists)
        marinadeTimer.tap()
        let appPermissionButton = app.alerts.buttons["允许"]
        if appPermissionButton.waitForExistence(timeout: 2) {
            appPermissionButton.tap()
        } else {
            let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            let systemPermissionButton = springboard.alerts.buttons["允许"]
            if systemPermissionButton.waitForExistence(timeout: 2) {
                systemPermissionButton.tap()
            }
        }
        XCTAssertTrue(
            marinade.buttons.matching(NSPredicate(format: "label CONTAINS %@", "暂停"))
                .firstMatch.waitForExistence(timeout: 5)
        )
        app.buttons["cooking-list-tab-cooking"].tap()
        app.buttons["cooking-list-tab-preparation"].tap()
        XCTAssertTrue(marinade.buttons.matching(NSPredicate(format: "label CONTAINS %@", "暂停")).firstMatch.exists)
        marinade.buttons.matching(NSPredicate(format: "label CONTAINS %@", "暂停")).firstMatch.tap()
        XCTAssertTrue(marinade.buttons["重置"].exists)
        marinade.buttons["重置"].tap()
        XCTAssertTrue(marinade.buttons.matching(NSPredicate(format: "label CONTAINS %@", "暂停")).firstMatch.exists)
        XCTAssertFalse(app.staticTexts["cooking-preparation-sauce"].exists)
        attachScreenshot("v16-preparation", from: app)
        let closeTimer = marinade.buttons["关闭倒计时"]
        XCTAssertTrue(closeTimer.exists)
        closeTimer.tap()
        XCTAssertTrue(marinade.buttons.matching(NSPredicate(format: "label CONTAINS %@", "开始倒计时")).firstMatch.exists)
        XCTAssertFalse(closeTimer.exists)
        app.buttons["cooking-list-tab-cooking"].tap()
        let cookingDuration = app.staticTexts["cooking-steps-duration-0"]
        XCTAssertTrue(cookingDuration.waitForExistence(timeout: 3))
        XCTAssertEqual(cookingDuration.label, "18 分钟")
        XCTAssertFalse(app.staticTexts["cooking-steps-duration-1"].exists)
        let step = element("cooking-step-0-0", in: app).staticTexts["爆香配料"]
        XCTAssertTrue(scrollBack(app.scrollViews.firstMatch, untilHittable: step, maxSwipes: 15))
        attachScreenshot("v16-cooking", from: app)
        let seafoodStep = element("cooking-step-1-0", in: app).staticTexts["炒虾油"]
        XCTAssertTrue(scroll(app.scrollViews.firstMatch, untilHittable: seafoodStep, maxSwipes: 30))
        attachScreenshot("v16-seafood-cooking", from: app)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "分钟")).firstMatch.exists)
        app.terminate()
        let reopened = launchUITestApp(resetsStore: false, resetsPreferences: false, initialSection: "cooking-list")
        let restored = reopened.buttons["cooking-shopping-item-盐"]
        XCTAssertTrue(scroll(reopened.scrollViews.firstMatch, untilHittable: restored, maxSwipes: 30))
        XCTAssertEqual(restored.value as? String, "已采购")
        reopened.buttons["cooking-list-tab-cooking"].tap()
        let remove = reopened.buttons["cooking-remove-0"]
        for _ in 0..<20 {
            if remove.exists, remove.isHittable { break }
            reopened.scrollViews.firstMatch.swipeDown()
        }
        XCTAssertTrue(remove.isHittable)
        remove.tap()
        reopened.buttons["cooking-list-tab-ingredients"].tap()
        XCTAssertFalse(reopened.buttons["cooking-shopping-item-牛肉"].exists)
        let remainingSalt = reopened.buttons["cooking-shopping-item-盐"]
        XCTAssertTrue(scroll(reopened.scrollViews.firstMatch, untilHittable: remainingSalt, maxSwipes: 30))
        XCTAssertTrue(remainingSalt.label.contains("2 g + 0.5 茶匙"))
        XCTAssertEqual(remainingSalt.value as? String, "已采购")
        attachScreenshot("v16-cooking-after-removal", from: reopened)
        reopened.terminate()
        let final = launchUITestApp(resetsStore: false, resetsPreferences: false, initialSection: "cooking-list")
        let finalSalt = final.buttons["cooking-shopping-item-盐"]
        XCTAssertTrue(scroll(final.scrollViews.firstMatch, untilHittable: finalSalt, maxSwipes: 30))
        XCTAssertTrue(finalSalt.label.contains("2 g + 0.5 茶匙"))
        XCTAssertEqual(finalSalt.value as? String, "已采购")
        XCTAssertFalse(final.buttons["cooking-shopping-item-牛肉"].exists)
        attachScreenshot("v16-cooking-after-removal-relaunch", from: final)
    }

    @MainActor
    func testV16CookingListMixedUnitsEnglishDarkLargeType() throws {
        let objects = try v16Objects(["s01-beef", "s02-seafood"])
        let json = String(decoding: try JSONSerialization.data(withJSONObject: objects), as: UTF8.self)
        let app = launchUITestApp(appearance: "dark", language: "english",
            contentSizeCategory: "UICTContentSizeCategoryAccessibilityXXXL", recipeDraftFixtures: json)
        for index in 1...2 {
            let cardID = String(format: "recipe-library-card-10000000-0000-0000-0000-%012d", index)
            let card = app.buttons[cardID]
            XCTAssertTrue(card.waitForExistence(timeout: 5))
            for _ in 0..<10 {
                if card.isHittable { break }
                app.swipeUp()
            }
            XCTAssertTrue(card.isHittable)
            card.tap()
            app.buttons["recipe-detail-add-to-cooking-list"].tap()
            assertCookingListCount(index, in: app)
            app.buttons["recipe-detail-back"].tap()
        }
        app.buttons["app-section-cookingList"].tap()
        let scrollView = app.scrollViews.firstMatch
        let salt = app.buttons["cooking-shopping-item-盐"]
        XCTAssertTrue(scroll(scrollView, untilHittable: salt, maxSwipes: 40))
        XCTAssertTrue(salt.label.contains("1 勺 + 2 g + 0.5 茶匙"))
        XCTAssertGreaterThanOrEqual(salt.frame.minX, 0)
        XCTAssertLessThanOrEqual(salt.frame.maxX, app.frame.maxX)
        centerForScreenshot(salt, in: app)
        attachScreenshot("v16-shopping-mixed-dark-large-total", from: app)

        let sources = app.buttons["cooking-shopping-sources-盐"]
        XCTAssertTrue(scroll(scrollView, untilHittable: sources, maxSwipes: 10))
        sources.tap()
        let seafood = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@",
            "潮汕海鲜粥", "2 g + 0.5 茶匙")).firstMatch
        XCTAssertTrue(scroll(scrollView, untilHittable: seafood, maxSwipes: 10))
        XCTAssertGreaterThanOrEqual(seafood.frame.minX, 0)
        XCTAssertLessThanOrEqual(seafood.frame.maxX, app.frame.maxX)
        centerForScreenshot(seafood, in: app)
        attachScreenshot("v16-shopping-mixed-dark-large-sources", from: app)
    }

    @MainActor
    func testV16DetailBeefAndSeafoodFields() throws {
        let objects = try v16Objects(["s01-beef", "s02-seafood"])
        let json = String(decoding: try JSONSerialization.data(withJSONObject: objects), as: UTF8.self)
        let app = launchUITestApp(recipeDraftFixtures: json)
        for (index, object) in objects.enumerated() {
            let cardID = String(format: "recipe-library-card-10000000-0000-0000-0000-%012d", index + 1)
            XCTAssertTrue(app.buttons[cardID].waitForExistence(timeout: 5))
            app.buttons[cardID].tap()
            attachScreenshot("v16-detail-initial-" + String(index), from: app)
            let scrollView = app.scrollViews.firstMatch
            let time = element("recipe-detail-time", in: app)
            XCTAssertTrue(scroll(scrollView, untilHittable: time, maxSwipes: 20))
            XCTAssertEqual(time.value as? String, index == 0 ? "40 分钟" : "约25分钟")
            XCTAssertEqual(element("recipe-detail-servings", in: app).value as? String, index == 0 ? "2 人" : "3–4人")
            XCTAssertEqual(element("recipe-detail-flavor", in: app).value as? String, index == 0 ? "麻辣 · 嫩滑" : "咸鲜 · 绵滑")
            attachScreenshot(index == 0 ? "v16-beef-overview" : "v16-seafood-overview", from: app)
            if index == 0 {
                let sugar = element("recipe-detail-ingredient-糖", in: app)
                XCTAssertTrue(scroll(scrollView, untilHittable: sugar, maxSwipes: 30))
                XCTAssertTrue(sugar.label.contains("1 茶匙 + 1 勺"))
            }
            let ingredient = element("recipe-detail-ingredient-" + (index == 0 ? "生抽" : "芝麻酱"), in: app)
            XCTAssertTrue(scroll(scrollView, untilHittable: ingredient, maxSwipes: 30))
            XCTAssertTrue(ingredient.label.contains(index == 0 ? "4 勺" : "1 勺"))
            let equipment = element("recipe-detail-equipment", in: app)
            XCTAssertTrue(scroll(scrollView, untilHittable: equipment, maxSwipes: 20))
            XCTAssertTrue(equipment.label.contains(index == 0 ? "炒锅" : "砂锅（或普通汤锅）"))
            XCTAssertTrue(equipment.label.contains("刀"))
            let preparations = try XCTUnwrap(object["preparation"] as? [[String: Any]])
            let prepName = try XCTUnwrap(preparations.first?["step"] as? String)
            XCTAssertTrue(scroll(scrollView, untilHittable: app.staticTexts[prepName], maxSwipes: 20))
            if index == 0 {
                let marination = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "10分钟")).firstMatch
                XCTAssertTrue(scroll(scrollView, untilHittable: marination, maxSwipes: 20))
                XCTAssertTrue(marination.label.contains("1 茶匙"))
                XCTAssertTrue(marination.label.contains("2 勺"))
                attachScreenshot("v16-beef-marination", from: app)
            }
            let steps = try XCTUnwrap(object["steps"] as? [[String: Any]])
            let stepName = try XCTUnwrap(steps.first?["step"] as? String)
            XCTAssertTrue(scroll(scrollView, untilHittable: app.staticTexts[stepName], maxSwipes: 20))
            attachScreenshot(index == 0 ? "v16-beef-method" : "v16-seafood-method", from: app)
            if index == 0 {
                for phrase in ["水开3分钟后", "开最大火煮3分钟", "大概10秒"] {
                    let duration = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", phrase)).firstMatch
                    XCTAssertTrue(scroll(scrollView, untilHittable: duration, maxSwipes: 20))
                }
                attachScreenshot("v16-beef-cooking-timers", from: app)
            } else {
                XCTAssertFalse(app.staticTexts["0 分钟"].exists)
                XCTAssertFalse(app.staticTexts["0分钟"].exists)
            }
            let tips = try XCTUnwrap(object["tips"] as? [String])
            let tip = try XCTUnwrap(tips.first)
            let globalTip = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", tip)).firstMatch
            XCTAssertTrue(scroll(scrollView, untilHittable: globalTip, maxSwipes: 30))
            XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "分钟")).firstMatch.exists)
            app.buttons["recipe-detail-back"].tap()
        }
    }

    @MainActor
    func testV16DetailEnglishDarkLargeType() throws {
        var objects = try v16Objects(["s03-anchors"])
        let longTool = "长柄不锈钢耐高温厨房食物夹"
        objects[0]["tools"] = [["name": longTool]]
        let json = String(decoding: try JSONSerialization.data(withJSONObject: objects), as: UTF8.self)
        let app = launchUITestApp(appearance: "dark", language: "english",
            contentSizeCategory: "UICTContentSizeCategoryAccessibilityXXXL", recipeDraftFixtures: json)
        let card = app.buttons["recipe-library-card-10000000-0000-0000-0000-000000000001"]
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        card.tap()
        attachScreenshot("v16-detail-initial-dark-large", from: app)
        let scrollView = app.scrollViews.firstMatch
        let time = element("recipe-detail-time", in: app)
        XCTAssertTrue(scroll(scrollView, untilHittable: time, maxSwipes: 30))
        XCTAssertEqual(time.value as? String, "3 min")
        let mouthfeel = element("recipe-detail-flavor", in: app)
        XCTAssertTrue(scroll(scrollView, untilHittable: mouthfeel, maxSwipes: 10))
        XCTAssertEqual(mouthfeel.value as? String, "Flavor unavailable")
        centerForScreenshot(mouthfeel, in: app)
        attachScreenshot("v16-detail-english-dark-large-summary", from: app)
        let equipment = element("recipe-detail-equipment", in: app)
        XCTAssertTrue(scroll(scrollView, untilHittable: equipment, maxSwipes: 20))
        XCTAssertTrue(equipment.label.contains("炒锅 (or 平底锅)"))
        XCTAssertTrue(equipment.label.contains(longTool))
        XCTAssertGreaterThanOrEqual(equipment.frame.minX, 0)
        XCTAssertLessThanOrEqual(equipment.frame.maxX, app.frame.width)
        let anchorText = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "孜然粉 0.5 g")).firstMatch
        XCTAssertTrue(scroll(scrollView, untilHittable: anchorText, maxSwipes: 20))
        XCTAssertTrue(anchorText.label.contains("全部香料（孜然粉 0.5 g、黑胡椒 1 g）拌匀"))
        centerForScreenshot(anchorText, in: app)
        attachScreenshot("v16-detail-english-dark-large-anchors", from: app)
        let salt = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@ AND label CONTAINS %@", "调味 ", "盐 7 g")).firstMatch
        XCTAssertTrue(scroll(scrollView, untilHittable: salt, maxSwipes: 20))
        scrollView.swipeDown()
        XCTAssertTrue(app.buttons["recipe-detail-capture"].isHittable)
        XCTAssertFalse(app.buttons["recipe-detail-open-cooking-list"].exists)
        app.buttons["recipe-detail-back"].tap()
        XCTAssertTrue(card.waitForExistence(timeout: 3))
    }

    private func v16Objects(_ names: [String]) throws -> [[String: Any]] {
        try names.map { name in
            let url = try XCTUnwrap(Bundle(for: AppFlowUITests.self).url(forResource: name, withExtension: "json", subdirectory: "RecipeV16"))
            return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        }
    }

    @MainActor
    func testV16MasonryOmitsDescriptionsAndOpensBothRecipes() throws {
        let bundle = Bundle(for: AppFlowUITests.self)
        let objects = try ["s01-beef", "s02-seafood"].map { name -> [String: Any] in
            let url = try XCTUnwrap(bundle.url(forResource: name, withExtension: "json", subdirectory: "RecipeV16"))
            return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        }
        let data = try JSONSerialization.data(withJSONObject: objects)
        let app = launchUITestApp(recipeDraftFixtures: String(decoding: data, as: UTF8.self))
        XCTAssertTrue(element("recipe-library-masonry", in: app).waitForExistence(timeout: 5))
        for (index, object) in objects.enumerated() {
            let name = try XCTUnwrap(object["name"] as? String)
            let id = String(format: "10000000-0000-0000-0000-%012d", index + 1)
            let card = app.buttons["recipe-library-card-" + id]
            XCTAssertTrue(card.waitForExistence(timeout: 3))
            // 完整无障碍名称只含菜名，不能从风味描述补写简介。
            XCTAssertEqual(card.label, name)
            card.tap()
            XCTAssertTrue(app.staticTexts[name].waitForExistence(timeout: 3))
            app.buttons["recipe-detail-back"].tap()
            XCTAssertTrue(card.waitForExistence(timeout: 3))
        }
        XCTAssertFalse(app.buttons["home-search"].exists)
        XCTAssertFalse(app.textFields["home-search-field"].exists)
    }

    @MainActor
    func testMasonryOpensRecipeAndReturns() {
        let app = launchUITestApp(fixture: "standard")
        let first = app.buttons["recipe-library-card-10000000-0000-0000-0000-000000000001"]
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        first.tap()
        XCTAssertTrue(app.buttons["recipe-detail-more"].waitForExistence(timeout: 3))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(first.waitForExistence(timeout: 3))
    }

    @MainActor
    func testMasonryLongListLoadsOnDemandAndReturnsToTop() {
        verifyMasonryLongList()
    }

    @MainActor
    func testRecipeCategoriesPinAndKeepPositionWhenSelected() {
        let app = launchUITestApp(fixture: "long-library")
        let scrollView = app.scrollViews["recipe-library-scroll"]
        let categories = element("recipe-library-categories", in: app)
        let title = app.buttons["app-section-home"]
        let category = app.buttons["菜肴"]
        let first = app.buttons["recipe-library-card-20000000-0000-0000-0000-000000000001"]
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        let initialY = categories.frame.minY
        scrollView.swipeUp()
        XCTAssertTrue(category.isHittable)
        XCTAssertFalse(title.isHittable)
        let pinnedY = categories.frame.minY
        XCTAssertLessThan(pinnedY, initialY)
        category.tap()
        XCTAssertTrue(category.isSelected)
        XCTAssertTrue(first.waitForExistence(timeout: 3))
        XCTAssertEqual(categories.frame.minY, pinnedY, accuracy: 2)
        scrollView.swipeDown()
        XCTAssertTrue(title.isHittable)
        XCTAssertEqual(categories.frame.minY, initialY, accuracy: 2)
    }

    @MainActor
    func testMasonryLongListEnglishDarkAccessibilitySize() {
        verifyMasonryLongList(appearance: "dark", language: "english",
                              contentSizeCategory: "UICTContentSizeCategoryAccessibilityXXXL")
    }

    @MainActor
    private func verifyMasonryLongList(appearance: String? = nil, language: String? = nil,
                                       contentSizeCategory: String? = nil) {
        let app = launchUITestApp(fixture: "long-library", appearance: appearance,
                                  language: language, contentSizeCategory: contentSizeCategory)
        let first = app.buttons["recipe-library-card-20000000-0000-0000-0000-000000000001"]
        let last = app.buttons["recipe-library-card-20000000-0000-0000-0000-000000000024"]
        let categories = element("recipe-library-categories", in: app)
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertTrue(categories.waitForExistence(timeout: 2))
        XCTAssertFalse(last.exists)
        let initialFrame = first.frame
        let initialCategoryY = categories.frame.minY
        let scrollView = app.scrollViews["recipe-library-scroll"]
        XCTAssertTrue(scroll(scrollView, untilHittable: last, maxSwipes: 100))
        XCTAssertFalse(first.exists)
        attachScreenshot("masonry-long-list-bottom", from: app)
        for _ in 0..<100 {
            if first.exists, first.isHittable, abs(first.frame.minY - initialFrame.minY) <= 1 { break }
            scrollView.swipeDown()
        }
        XCTAssertTrue(first.isHittable)
        XCTAssertEqual(categories.frame.minY, initialCategoryY, accuracy: 1)
        XCTAssertEqual(first.frame.minY, initialFrame.minY, accuracy: 1)
        XCTAssertEqual(first.frame.height, initialFrame.height, accuracy: 1)
        XCTAssertFalse(last.exists)
        attachScreenshot("masonry-long-list-returned-top", from: app)
    }

    @MainActor
    func testRecipeLibraryDefaultsToMasonryOpensDetailAndReturns() {
        let app = launchUITestApp(fixture: "standard")
        let firstRecipe = app.buttons[
            "recipe-library-card-10000000-0000-0000-0000-000000000001"
        ]

        XCTAssertTrue(firstRecipe.waitForExistence(timeout: 5))

        XCTAssertFalse(app.buttons["recipe-layout-carousel"].exists)
        XCTAssertTrue(element("recipe-library-categories", in: app).exists)
        XCTAssertFalse(app.buttons["home-search"].exists)
        XCTAssertFalse(app.textFields["home-search-field"].exists)
        XCTAssertTrue(app.buttons["app-section-home"].exists)
        attachScreenshot("home-masonry", from: app)

        firstRecipe.tap()
        XCTAssertTrue(app.buttons["recipe-detail-more"].waitForExistence(timeout: 2))
        attachScreenshot("M09-recipe-detail-top", from: app)
        let ingredient = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH %@", "西冷牛排")).firstMatch
        XCTAssertTrue(scroll(app.scrollViews.firstMatch, untilHittable: ingredient))
        attachScreenshot("M09-recipe-detail-ingredients", from: app)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(firstRecipe.waitForExistence(timeout: 2))
    }

    @MainActor
    func testHomeShowsSettingsWithoutTopSearch() {
        let app = launchUITestApp(fixture: "standard", contentSizeCategory: "UICTContentSizeCategoryAccessibilityXXXL")
        XCTAssertTrue(app.buttons["home-settings"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["home-search"].exists)
        XCTAssertTrue(app.buttons["app-section-home"].isSelected)
        XCTAssertTrue(element("recipe-library-categories", in: app).isHittable)
    }

    @MainActor
    func testHomeWithoutInlineSearchEnglishDark() {
        let app = launchUITestApp(fixture: "standard", appearance: "dark", language: "english")
        XCTAssertFalse(app.buttons["home-search"].exists)
        XCTAssertFalse(app.textFields["home-search-field"].exists)
        XCTAssertTrue(app.buttons["app-section-home"].exists)
        XCTAssertTrue(element("recipe-library-categories", in: app).exists)
        XCTAssertTrue(app.buttons["Staples"].exists)
        XCTAssertTrue(app.buttons["Home cooking"].exists)
        attachScreenshot("home-without-inline-search-english-dark", from: app)
    }

    @MainActor
    func testMealCameraCanOpenAndCloseRepeatedly() {
        let app = launchUITestApp(initialSection: "calendar")
        let capture = app.buttons["context-action-meal-capture"]
        for _ in 0..<4 {
            XCTAssertTrue(capture.waitForExistence(timeout: 5))
            expectation(for: NSPredicate(format: "hittable == true"), evaluatedWith: capture)
            waitForExpectations(timeout: 5)
            capture.tap()
            let close = app.buttons["meal-multi-capture-close"]
            let shutter = app.buttons["meal-multi-capture-shutter"]
            XCTAssertTrue(close.waitForExistence(timeout: 3))
            XCTAssertTrue(shutter.waitForExistence(timeout: 3))
            expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: shutter)
            waitForExpectations(timeout: 3)
            XCTAssertTrue(app.buttons["meal-multi-capture-album"].exists)
            close.tap()
            XCTAssertTrue(close.waitForNonExistence(timeout: 3))
        }
        XCTAssertTrue(capture.isHittable)
    }

    @MainActor
    func testMealDraftReviewToggleAvoidsStatusBar() {
        let app = launchUITestApp(initialSection: "calendar")
        let capture = app.buttons["context-action-meal-capture"]
        XCTAssertTrue(capture.waitForExistence(timeout: 5))
        capture.tap()
        let shutter = app.buttons["meal-multi-capture-shutter"]
        XCTAssertTrue(shutter.waitForExistence(timeout: 5))
        XCTAssertTrue(shutter.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        let cameraTop = app.buttons["meal-multi-capture-close"].frame.minY
        shutter.tap()
        let edit = app.buttons["编辑这张照片"]
        XCTAssertTrue(edit.waitForExistence(timeout: 10))
        edit.tap()
        let toggle = app.buttons["meal-draft-review-toggle-original"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        assertReviewToggleAvoidsStatusBar(toggle, cameraTop: cameraTop)
    }

    @MainActor
    private func assertReviewToggleAvoidsStatusBar(_ toggle: XCUIElement, cameraTop: CGFloat) {
        // 取景页关闭按钮与预览按钮共用安全区，顶部间距分别为 12 和 8 点。
        XCTAssertEqual(toggle.frame.minY, cameraTop - 4, accuracy: 2)
        XCTAssertGreaterThanOrEqual(toggle.frame.width, 44)
        XCTAssertGreaterThanOrEqual(toggle.frame.height, 44)
    }

    @MainActor
    func testMealReplacementCameraShowsNameBesideCloseButton() {
        let app = launchUITestApp(initialSection: "calendar", mealDetailFixture: true)
        let meal = app.buttons["meal-photo-92000000-0000-0000-0000-000000000001"]
        XCTAssertTrue(meal.waitForExistence(timeout: 10))
        meal.tap()
        let camera = app.buttons["meal-edit-camera"]
        XCTAssertTrue(camera.waitForExistence(timeout: 5))
        camera.tap()
        let close = app.buttons["photo-capture-close"]
        let name = app.staticTexts["photo-capture-dish-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        XCTAssertEqual(name.label, "米饭")
        XCTAssertGreaterThan(name.frame.minX, close.frame.maxX)
        XCTAssertEqual(name.frame.midY, close.frame.midY, accuracy: 2)
    }

    @MainActor
    func testMealDetailCanOpenReplacementCamera() throws {
        let app = launchUITestApp(initialSection: "calendar", mealDetailFixture: true)
        let meal = app.buttons["meal-photo-92000000-0000-0000-0000-000000000001"]
        XCTAssertTrue(meal.waitForExistence(timeout: 10))
        meal.tap()
        let shutter = app.buttons["photo-capture-shutter"]
        let confirm = app.buttons["photo-capture-confirm"]
        let replacement = app.buttons["meal-edit-camera"]
        XCTAssertTrue(scroll(app.scrollViews.firstMatch, untilHittable: replacement))
        replacement.tap()
        let close = app.buttons["photo-capture-close"]
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        XCTAssertTrue(shutter.waitForExistence(timeout: 5))
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        XCTAssertTrue(replacement.isHittable)
        replacement.tap()
        XCTAssertTrue(shutter.waitForExistence(timeout: 5))
        expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: shutter)
        waitForExpectations(timeout: 5)
        let cameraTop = close.frame.minY
        shutter.tap()
        XCTAssertTrue(confirm.waitForExistence(timeout: 20))
        XCTAssertTrue(confirm.wait(for: \.isEnabled, toEqual: true, timeout: 10))
        let toggle = app.buttons["photo-capture-toggle-original"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        assertReviewToggleAvoidsStatusBar(toggle, cameraTop: cameraTop)
        XCTAssertTrue(toggle.isHittable)
        let initialValue = try XCTUnwrap(toggle.value as? String)
        toggle.tap()
        expectation(for: NSPredicate(format: "value != nil AND value != %@", initialValue), evaluatedWith: toggle)
        waitForExpectations(timeout: 5)
        toggle.tap()
        expectation(for: NSPredicate(format: "value == %@", initialValue), evaluatedWith: toggle)
        waitForExpectations(timeout: 5)
        confirm.tap()
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 10))
        XCTAssertTrue(replacement.isHittable)
        XCTAssertTrue(app.buttons["meal-detail-back"].exists)
    }

    @MainActor
    func testMealReplacementPlatingHeaderAvoidsStatusBar() {
        let app = launchUITestApp(initialSection: "calendar", platableAnalysis: true, mealFoodLayoutFixture: true)
        app.buttons["context-action-meal-capture"].tap()
        let shutter = app.buttons["photo-capture-shutter"]
        XCTAssertTrue(shutter.waitForExistence(timeout: 5))
        expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: shutter)
        waitForExpectations(timeout: 5)
        shutter.tap()
        let confirm = app.buttons["photo-capture-confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 20))
        confirm.tap()
        XCTAssertTrue(app.buttons["meal-detail-food-0-edit"].waitForExistence(timeout: 20))
        let camera = app.buttons["meal-edit-camera"]
        XCTAssertTrue(scroll(app.scrollViews.firstMatch, untilHittable: camera))
        camera.tap()
        XCTAssertTrue(shutter.waitForExistence(timeout: 5))
        expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: shutter)
        waitForExpectations(timeout: 5)
        shutter.tap()
        XCTAssertTrue(confirm.waitForExistence(timeout: 20))
        confirm.tap()
        let palette = app.buttons["meal-detail-platable-button"]
        XCTAssertTrue(palette.waitForExistence(timeout: 20))
        XCTAssertTrue(scroll(app.scrollViews.firstMatch, untilHittable: palette))
        palette.tap()
        let back = app.buttons["plate-picker-back"]
        XCTAssertTrue(back.waitForExistence(timeout: 30))
        let statusBar = app.statusBars.firstMatch
        XCTAssertTrue(statusBar.exists)
        XCTAssertGreaterThanOrEqual(back.frame.minY + 1, statusBar.frame.maxY)
        XCTAssertGreaterThanOrEqual(app.buttons["plate-picker-confirm"].frame.minY + 1, statusBar.frame.maxY)
        attachScreenshot("meal-plating-safe-area", from: app)
    }

    @MainActor
    func testRecipeDetailOpensAndClosesPhotoCapture() throws {
        let app = launchUITestApp(fixture: "standard")
        let recipe = app.buttons["recipe-library-card-10000000-0000-0000-0000-000000000001"]
        XCTAssertTrue(recipe.waitForExistence(timeout: 5))
        recipe.tap()
        let capture = app.buttons["recipe-detail-capture"]
        XCTAssertTrue(scroll(app.scrollViews.firstMatch, untilHittable: capture))
        capture.tap()
        let close = app.buttons["photo-capture-close"]
        XCTAssertTrue(close.waitForExistence(timeout: 3))
        let album = app.buttons["photo-capture-album"]
        XCTAssertTrue(album.exists)
        XCTAssertLessThan(close.frame.midX, album.frame.midX)
        close.tap()
        XCTAssertTrue(capture.waitForExistence(timeout: 3))
        capture.tap()
        let shutter = app.buttons["photo-capture-shutter"]
        XCTAssertTrue(shutter.waitForExistence(timeout: 3))
        expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: shutter)
        waitForExpectations(timeout: 3)
        let cameraTop = close.frame.minY
        shutter.tap()
        let confirm = app.buttons["photo-capture-confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 20))
        XCTAssertTrue(confirm.wait(for: \.isEnabled, toEqual: true, timeout: 10))
        let toggle = app.buttons["photo-capture-toggle-original"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        assertReviewToggleAvoidsStatusBar(toggle, cameraTop: cameraTop)
        XCTAssertTrue(toggle.isHittable)
        confirm.tap()
        XCTAssertTrue(element("recipe-detail-saved-photo", in: app).waitForExistence(timeout: 20))
        XCTAssertFalse(app.buttons["plate-picker-confirm"].exists)
    }

    @MainActor
    func testAnalyzedMealReturnsToListAfterCapture() {
        let app = launchUITestApp(initialSection: "calendar", mealFoodLayoutFixture: true)
        let capture = app.buttons["context-action-meal-capture"]
        XCTAssertTrue(capture.waitForExistence(timeout: 5))
        capture.tap()
        let shutter = app.buttons["photo-capture-shutter"]
        XCTAssertTrue(shutter.waitForExistence(timeout: 5))
        expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: shutter)
        waitForExpectations(timeout: 5)
        shutter.tap()
        let confirm = app.buttons["photo-capture-confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 20))
        confirm.tap()
        XCTAssertTrue(app.buttons["meal-detail-food-0-edit"].waitForExistence(timeout: 20))

        app.buttons["meal-detail-back"].tap()
        XCTAssertTrue(capture.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["meal-detail-back"].exists)

        let photo = app.buttons.matching(NSPredicate(
            format: "identifier MATCHES %@", "meal-photo-[0-9A-Fa-f-]{36}"
        )).firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 5))
        photo.tap()
        let back = app.buttons["meal-detail-back"]
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        back.tap()
        XCTAssertTrue(capture.waitForExistence(timeout: 5))
        XCTAssertTrue(photo.exists)
    }

    @MainActor
    func testConfirmedMealReturnsToListWhileAnalysisContinues() {
        let app = launchUITestApp(initialSection: "calendar", slowMealAnalysis: true)
        let capture = app.buttons["context-action-meal-capture"]
        XCTAssertTrue(capture.waitForExistence(timeout: 5))
        capture.tap()
        let shutter = app.buttons["photo-capture-shutter"]
        XCTAssertTrue(shutter.waitForExistence(timeout: 10))
        expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: shutter)
        waitForExpectations(timeout: 10)
        shutter.tap()
        let confirm = app.buttons["photo-capture-confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 20))
        expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: confirm)
        waitForExpectations(timeout: 10)
        confirm.tap()
        XCTAssertTrue(element("meal-detail-image", in: app).waitForExistence(timeout: 10))
        XCTAssertTrue(element("meal-analysis-loading", in: app).waitForExistence(timeout: 10))
        app.buttons["meal-detail-back"].tap()
        XCTAssertTrue(element("meal-archive-canvas", in: app).waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["食物"].waitForExistence(timeout: 30))
        let photo = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "meal-photo-")).firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 10))
        photo.tap()
        XCTAssertTrue(element("meal-detail-image", in: app).waitForExistence(timeout: 10))
    }

    @MainActor
    func testMealArchiveCaptureSavesPhotoForSelectedDay() {
        let app = launchUITestApp(initialSection: "calendar", slowMealAnalysis: true)
        let strip = app.otherElements["weekly-calendar-strip"]
        XCTAssertTrue(strip.waitForExistence(timeout: 5))
        let selectedDay = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "weekly-calendar-day-"))
            .allElementsBoundByIndex.first { $0.isEnabled && $0.isHittable && !$0.isSelected }!
        let selectedID = selectedDay.identifier
        selectedDay.tap()
        XCTAssertTrue(app.buttons[selectedID].isSelected)
        let capture = app.buttons["context-action-meal-capture"]
        XCTAssertTrue(capture.waitForExistence(timeout: 5))
        capture.tap()
        let shutter = app.buttons["photo-capture-shutter"]
        XCTAssertTrue(shutter.waitForExistence(timeout: 5))
        expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: shutter)
        waitForExpectations(timeout: 5)
        shutter.tap()
        let confirm = app.buttons["photo-capture-confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 20))
        XCTAssertFalse(element("meal-analysis-loading", in: app).exists)
        XCTAssertTrue(element("photo-capture-sticker-preview", in: app).waitForExistence(timeout: 10))
        confirm.tap()
        XCTAssertTrue(element("meal-analysis-loading", in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(element("meal-detail-image", in: app).waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["photo-capture-retake"].exists)
        XCTAssertFalse(app.buttons["photo-capture-crop"].exists)
        XCTAssertFalse(app.buttons["meal-analysis-microphone"].exists)
        XCTAssertFalse(app.buttons["meal-analysis-delete"].exists)
        let back = app.buttons["meal-detail-back"]
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        XCTAssertTrue(back.isEnabled)
        back.tap()
        XCTAssertTrue(element("meal-archive-canvas", in: app).waitForExistence(timeout: 10))
        XCTAssertTrue(element("meal-photo-analyzing", in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier MATCHES %@", "meal-photo-[0-9A-Fa-f-]{36}")).firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["食物"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons[selectedID].isSelected)
        let returnToday = app.buttons["calendar-return-today"]
        if returnToday.exists {
            returnToday.tap()
        } else {
            let today = app.buttons.matching(NSPredicate(format: "value CONTAINS %@", "今天")).firstMatch
            XCTAssertTrue(today.waitForExistence(timeout: 5))
            today.tap()
        }
        let savedPhoto = app.buttons.matching(NSPredicate(format: "identifier MATCHES %@", "meal-photo-[0-9A-Fa-f-]{36}")).firstMatch
        expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: savedPhoto)
        waitForExpectations(timeout: 5)
    }

    @MainActor
    func testMealPortionSheetCopy() {
        let app = launchUITestApp(initialSection: "calendar", language: "zh-Hans", mealDetailFixture: true)
        let meal = app.buttons["meal-photo-92000000-0000-0000-0000-000000000001"]
        XCTAssertTrue(meal.waitForExistence(timeout: 10))
        meal.tap()
        let food = app.buttons["meal-detail-food-0-edit"]
        XCTAssertTrue(food.waitForExistence(timeout: 10))
        app.swipeUp()
        food.tap()
        XCTAssertTrue(app.buttons["meal-portion-confirm"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["米饭"].exists)
        XCTAssertTrue(app.staticTexts["分量"].exists)
        let eaten = app.buttons["meal-portion-status-eaten"]
        let skipped = app.buttons["meal-portion-status-uneaten"]
        XCTAssertEqual(eaten.label, "吃了")
        XCTAssertEqual(skipped.label, "没吃")
        skipped.tap()
        XCTAssertFalse(app.staticTexts["恢复「吃」后可调"].exists)
    }

    @MainActor
    func testPhotoMealFoodRowsExpandIndependently() {
        let app = launchUITestApp(fixture: "standard", initialSection: "calendar", mealFoodLayoutFixture: true)
        app.buttons["context-action-meal-capture"].tap()
        let shutter = app.buttons["photo-capture-shutter"]
        XCTAssertTrue(shutter.waitForExistence(timeout: 5))
        expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: shutter)
        waitForExpectations(timeout: 5)
        shutter.tap()
        let confirm = app.buttons["photo-capture-confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 20))
        confirm.tap()
        let first = app.buttons["meal-analysis-food-0"]
        XCTAssertTrue(first.waitForExistence(timeout: 20))
        app.swipeUp()
        XCTAssertTrue(first.label.contains("1大锅番茄鸡蛋汤"))
        XCTAssertFalse(first.label.contains("煮"))
        let firstIngredient = app.staticTexts["meal-analysis-food-0-ingredient-0"]
        XCTAssertFalse(firstIngredient.exists)
        first.tap()
        XCTAssertTrue(firstIngredient.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["meal-analysis-food-1-ingredient-0"].exists)
        first.tap()
        XCTAssertFalse(firstIngredient.exists)
        app.buttons["meal-analysis-back"].tap()
        app.terminate()
        let reopened = launchUITestApp(fixture: "standard", resetsStore: false, initialSection: "calendar", mealFoodLayoutFixture: true)
        let photo = reopened.buttons.matching(NSPredicate(format: "identifier MATCHES %@", "meal-photo-[0-9A-Fa-f-]{36}")).firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 10))
        photo.tap()
        let detailFood = reopened.buttons["meal-detail-food-0-edit"]
        XCTAssertTrue(detailFood.waitForExistence(timeout: 10))
        reopened.swipeUp()
        XCTAssertTrue(detailFood.label.contains("番茄鸡蛋汤"))
        let detailIngredient = reopened.buttons["meal-detail-food-0-ingredient-0"]
        XCTAssertFalse(detailIngredient.exists)
        detailFood.tap()
        let confirmPortion = reopened.buttons["meal-portion-confirm"]
        XCTAssertTrue(confirmPortion.waitForExistence(timeout: 5))
        confirmPortion.tap()
        XCTAssertFalse(detailIngredient.exists)
        reopened.buttons["meal-detail-food-0-toggle"].tap()
        XCTAssertTrue(detailIngredient.waitForExistence(timeout: 5))
        reopened.buttons["meal-detail-food-0-toggle"].tap()
        XCTAssertFalse(detailIngredient.exists)
    }

    @MainActor
    func testPhotoMealEditPersistsChatAndCurrentNutrition() {
        let app = launchUITestApp(fixture: "standard", initialSection: "calendar", mealFoodLayoutFixture: true)
        let capture = app.buttons["context-action-meal-capture"]
        XCTAssertTrue(capture.waitForExistence(timeout: 10))
        capture.tap()
        let shutter = app.buttons["photo-capture-shutter"]
        XCTAssertTrue(shutter.waitForExistence(timeout: 10))
        expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: shutter)
        waitForExpectations(timeout: 10)
        shutter.tap()
        let confirm = app.buttons["photo-capture-confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 20))
        confirm.tap()

        let firstFood = app.buttons["meal-detail-food-0-edit"]
        XCTAssertTrue(firstFood.waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts["2 kcal"].firstMatch.waitForExistence(timeout: 10))
        let input = element("meal-edit-input", in: app)
        XCTAssertTrue(scroll(app.scrollViews.firstMatch, untilHittable: input), app.debugDescription)
        input.tap()
        input.typeText("番茄没吃")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        let send = app.buttons["meal-edit-send"]
        XCTAssertTrue(send.waitForExistence(timeout: 5))
        send.tap()

        let feedback = app.staticTexts["meal-edit-feedback"].firstMatch
        XCTAssertTrue(feedback.waitForExistence(timeout: 10))
        XCTAssertFalse(app.keyboards.firstMatch.waitForExistence(timeout: 3), "The keyboard should stay hidden after the reply")
        XCTAssertTrue(feedback.label.contains("番茄"))
        XCTAssertTrue(feedback.label.contains("未食用"))
        XCTAssertTrue(app.staticTexts["番茄没吃"].exists)
        XCTAssertFalse(app.staticTexts["2 kcal"].exists)
        XCTAssertTrue(app.staticTexts["1 kcal"].firstMatch.exists)

        input.tap()
        input.typeText("模拟失败")
        send.tap()
        XCTAssertTrue(app.buttons["meal-edit-retry"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.keyboards.firstMatch.waitForExistence(timeout: 3), "The keyboard should stay hidden after a failed reply")
        app.terminate()

        let reopened = launchUITestApp(fixture: "standard", resetsStore: false, resetsPreferences: false,
                                       initialSection: "calendar", mealFoodLayoutFixture: true)
        let photo = reopened.buttons.matching(NSPredicate(format: "identifier MATCHES %@", "meal-photo-[0-9A-Fa-f-]{36}")).firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 10))
        photo.tap()
        XCTAssertTrue(reopened.buttons["meal-detail-food-0-edit"].waitForExistence(timeout: 10))
        XCTAssertFalse(reopened.staticTexts["2 kcal"].exists)
        XCTAssertTrue(reopened.staticTexts["1 kcal"].firstMatch.exists)
        let savedFeedback = reopened.staticTexts["meal-edit-feedback"].firstMatch
        XCTAssertTrue(scroll(reopened.scrollViews.firstMatch, untilHittable: savedFeedback))
        XCTAssertTrue(savedFeedback.label.contains("番茄"))
        XCTAssertTrue(savedFeedback.label.contains("未食用"))
        XCTAssertTrue(reopened.staticTexts["番茄没吃"].exists)
    }

    @MainActor
    func testMealBalanceDayAndWeek() {
        let app = launchUITestApp(initialSection: "calendar", mealDetailFixture: true, balanceIngredients: true)
        let rainbow = app.buttons["meal-archive-rainbow-sticker"]
        XCTAssertTrue(rainbow.waitForExistence(timeout: 10))
        rainbow.tap()
        let sheet = app.otherElements["meal-balance-sheet"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        let dayButton = app.buttons["meal-balance-scope-day"]
        let weekButton = app.buttons["meal-balance-scope-week"]
        XCTAssertTrue(dayButton.waitForExistence(timeout: 5))
        XCTAssertTrue(weekButton.waitForExistence(timeout: 5))
        XCTAssertGreaterThan(weekButton.frame.minY, app.frame.height * 0.4)
        XCTAssertLessThan(weekButton.frame.minY, app.frame.height * 0.65)
        XCTAssertTrue(app.staticTexts["营养估算"].waitForExistence(timeout: 5))
        attachScreenshot("balance-day", from: app)
        let nuts = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "坚果种子")).firstMatch
        nuts.tap()
        XCTAssertLessThan(weekButton.frame.minY, app.frame.height * 0.25)
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "核桃")).firstMatch.tap()
        XCTAssertTrue(app.staticTexts["约 10 g"].waitForExistence(timeout: 3))
        nuts.tap()
        weekButton.tap()
        let energy = app.staticTexts["每日热量（kcal）"]
        XCTAssertTrue(energy.waitForExistence(timeout: 5))
        let protein = app.buttons["meal-metric-protein"]
        if !protein.isHittable { app.swipeUp() }
        protein.tap()
        XCTAssertTrue(app.staticTexts["每日蛋白质（g）"].waitForExistence(timeout: 3))
        attachScreenshot("balance-week", from: app)
        protein.tap()
        XCTAssertTrue(energy.waitForExistence(timeout: 3))
        app.buttons["meal-metric-fiber"].tap()
        XCTAssertTrue(app.staticTexts["每日膳食纤维（g）"].waitForExistence(timeout: 3))
    }

    @MainActor
    func testMealStickerReturnsAfterSwitchingWeeks() {
        let app = launchUITestApp(initialSection: "calendar", mealDetailFixture: true)
        let meal = app.buttons["meal-photo-92000000-0000-0000-0000-000000000001"]
        XCTAssertTrue(meal.waitForExistence(timeout: 10))
        app.otherElements["weekly-calendar-strip"].swipeRight()
        XCTAssertTrue(meal.waitForNonExistence(timeout: 5))
        let today = app.buttons["calendar-return-today"]
        XCTAssertTrue(today.waitForExistence(timeout: 5))
        today.tap()
        XCTAssertTrue(meal.waitForExistence(timeout: 5))
        meal.tap()
        XCTAssertTrue(app.buttons["meal-detail-more"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testSwipeUpFromMealSticker() {
        let app = launchUITestApp(initialSection: "calendar", mealDetailFixture: true)
        let meal = app.buttons["meal-photo-92000000-0000-0000-0000-000000000001"]
        XCTAssertTrue(meal.waitForExistence(timeout: 10))
        // 单张贴纸默认占不满一屏。先将它移到底部，让洞洞墙可以滚动。
        let handle = element("meal-photo-rotate-92000000-0000-0000-0000-000000000001", in: app)
        let destination = app.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.90))
        meal.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.6, thenDragTo: destination)
        XCTAssertTrue(handle.waitForExistence(timeout: 3))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.55)).tap()
        XCTAssertTrue(handle.waitForNonExistence(timeout: 3))
        let initialY = meal.frame.midY
        XCTAssertGreaterThan(initialY, app.frame.height * 0.75)
        meal.swipeUp()
        XCTAssertLessThan(meal.frame.midY, initialY - 10)
        XCTAssertFalse(app.buttons["meal-detail-more"].exists)
    }

    @MainActor
    func testMealStickerGestures() {
        let app = launchUITestApp(initialSection: "calendar", mealDetailFixture: true)
        let id = "92000000-0000-0000-0000-000000000001"
        let meal = app.buttons["meal-photo-\(id)"]
        let handle = element("meal-photo-rotate-\(id)", in: app)
        let detail = app.buttons["meal-detail-more"]
        XCTAssertTrue(meal.waitForExistence(timeout: 10))
        meal.press(forDuration: 0.6)
        XCTAssertTrue(handle.waitForExistence(timeout: 3))
        XCTAssertFalse(detail.exists)
        let before = handle.frame
        let angle = handle.value as? String
        let start = handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 65, dy: -20)))
        XCTAssertNotEqual(handle.value as? String, angle)
        let rotated = handle.frame
        XCTAssertGreaterThan(rotated.midX, before.midX + 35)
        XCTAssertLessThan(rotated.midY, before.midY - 5)
        let plate = meal.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        plate.press(forDuration: 0.2, thenDragTo: plate.withOffset(CGVector(dx: 60, dy: 80)))
        XCTAssertGreaterThan(handle.frame.midY, rotated.midY + 40)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.75)).tap()
        XCTAssertTrue(handle.waitForNonExistence(timeout: 3))
        meal.tap()
        XCTAssertTrue(detail.waitForExistence(timeout: 5))
    }

    @MainActor
    func testMealDetailMenuOmitsReset() {
        let app = launchUITestApp(initialSection: "calendar", mealDetailFixture: true)
        let meal = app.buttons["meal-photo-92000000-0000-0000-0000-000000000001"]
        XCTAssertTrue(meal.waitForExistence(timeout: 10))
        meal.tap()
        let more = app.buttons["meal-detail-more"]
        XCTAssertTrue(more.waitForExistence(timeout: 5))
        more.tap()
        XCTAssertTrue(app.buttons["meal-detail-delete"].waitForExistence(timeout: 5))
        XCTAssertFalse(element("meal-detail-reset", in: app).exists)
        XCTAssertFalse(app.buttons["重置"].exists)
    }

    @MainActor
    func testRecipeMealCanBeAddedTwiceAndDeleted() {
        let app = launchUITestApp(fixture: "standard")
        let recipe = app.buttons["recipe-library-card-10000000-0000-0000-0000-000000000001"]
        XCTAssertTrue(recipe.waitForExistence(timeout: 5))
        recipe.tap()
        let add = app.buttons["recipe-detail-fork-knife"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))

        add.tap()
        XCTAssertTrue(app.staticTexts["recipe-detail-meal-added-toast"].waitForExistence(timeout: 10))
        add.tap()
        let duplicate = app.alerts["食记中已有该食谱了，是否添加？"]
        XCTAssertTrue(duplicate.waitForExistence(timeout: 5))
        duplicate.buttons["否"].tap()
        add.tap()
        XCTAssertTrue(duplicate.waitForExistence(timeout: 5))
        duplicate.buttons["是"].tap()
        XCTAssertTrue(app.staticTexts["recipe-detail-meal-added-toast"].waitForExistence(timeout: 10))
        app.buttons["recipe-detail-back"].tap()
        app.buttons["app-section-calendar"].tap()
        let photos = app.buttons.matching(NSPredicate(format: "identifier MATCHES %@", "meal-photo-[0-9A-Fa-f-]{36}"))
        XCTAssertTrue(photos.firstMatch.waitForExistence(timeout: 10))
        expectation(for: NSPredicate { _, _ in photos.count == 2 }, evaluatedWith: nil)
        waitForExpectations(timeout: 10)
        let ids = photos.allElementsBoundByIndex.map(\.identifier)
        XCTAssertEqual(Set(ids).count, 2)

        photos.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["黑椒香煎牛排"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["meal-detail-retry"].exists)
        XCTAssertFalse(app.staticTexts["整道食谱估算"].exists)
        XCTAssertTrue(app.buttons["meal-detail-food-0-edit"].waitForExistence(timeout: 5))
        let more = app.buttons["meal-detail-more"]
        XCTAssertTrue(more.waitForExistence(timeout: 5))
        more.tap()
        let delete = app.buttons["meal-detail-delete"]
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        delete.tap()
        expectation(for: NSPredicate { _, _ in photos.count == 1 }, evaluatedWith: nil)
        waitForExpectations(timeout: 5)
        app.terminate()

        let reopened = launchUITestApp(fixture: "empty", resetsStore: false, initialSection: "calendar")
        let remaining = reopened.buttons.matching(NSPredicate(format: "identifier MATCHES %@", "meal-photo-[0-9A-Fa-f-]{36}"))
        XCTAssertTrue(remaining.firstMatch.waitForExistence(timeout: 10))
        XCTAssertEqual(remaining.count, 1)
        XCTAssertEqual(remaining.firstMatch.identifier, ids[1])
    }

    @MainActor
    func testSimulatedKimchiMealRetryAndDuplicate() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "simulator-kimchi", withExtension: "json", subdirectory: "RecipeCurrent"))
        let payload = try String(contentsOf: url, encoding: .utf8)
        let app = launchUITestApp(fixture: "empty", recipeMealFailOnce: true, savedRecipeFixture: payload)
        let recipe = app.buttons["recipe-library-card-B0BEE6A9-F401-470A-BCB0-64765EB4BF2E"]
        XCTAssertTrue(recipe.waitForExistence(timeout: 10))
        recipe.tap()
        let add = app.buttons["recipe-detail-fork-knife"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.tap()
        XCTAssertTrue(app.staticTexts["recipe-detail-meal-added-toast"].waitForExistence(timeout: 10))
        add.tap()
        let duplicate = app.alerts["食记中已有该食谱了，是否添加？"]
        XCTAssertTrue(duplicate.waitForExistence(timeout: 5))
        duplicate.buttons["否"].tap()
        app.buttons["recipe-detail-back"].tap()
        app.buttons["app-section-calendar"].tap()
        let photos = app.buttons.matching(NSPredicate(format: "identifier MATCHES %@", "meal-photo-[0-9A-Fa-f-]{36}"))
        XCTAssertTrue(photos.firstMatch.waitForExistence(timeout: 10))
        let id = photos.firstMatch.identifier
        photos.firstMatch.tap()
        let retry = app.buttons["meal-detail-retry"]
        XCTAssertTrue(retry.waitForExistence(timeout: 10))
        retry.tap()
        XCTAssertTrue(app.buttons["meal-detail-food-0-edit"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["营养"].firstMatch.exists)
        XCTAssertFalse(app.staticTexts["整道食谱估算"].exists)
        XCTAssertTrue(app.staticTexts["韩式辣白菜"].firstMatch.exists)
        let food = app.buttons["meal-detail-food-0-edit"]
        XCTAssertTrue(food.waitForExistence(timeout: 5))
        XCTAssertTrue(food.label.contains("韩式辣白菜"))
        let ingredient = app.buttons["meal-detail-food-0-ingredient-0"]
        XCTAssertFalse(ingredient.exists)
        app.buttons["meal-detail-food-0-toggle"].tap()
        XCTAssertTrue(ingredient.waitForExistence(timeout: 5))
        app.buttons["meal-detail-food-0-toggle"].tap()
        XCTAssertFalse(ingredient.exists)
        XCTAssertTrue(app.staticTexts["—"].firstMatch.exists)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertEqual(photos.count, 1)
        XCTAssertEqual(photos.firstMatch.identifier, id)
    }

    @MainActor
    func testRecipeMealFailedAnalysisRetriesSameRecord() {
        let app = launchUITestApp(fixture: "standard", recipeMealFailOnce: true)
        let recipe = app.buttons["recipe-library-card-10000000-0000-0000-0000-000000000001"]
        XCTAssertTrue(recipe.waitForExistence(timeout: 5))
        recipe.tap()
        let add = app.buttons["recipe-detail-fork-knife"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.tap()
        XCTAssertTrue(app.staticTexts["recipe-detail-meal-added-toast"].waitForExistence(timeout: 10))
        app.buttons["recipe-detail-back"].tap()
        app.buttons["app-section-calendar"].tap()

        let photos = app.buttons.matching(NSPredicate(format: "identifier MATCHES %@", "meal-photo-[0-9A-Fa-f-]{36}"))
        XCTAssertTrue(photos.firstMatch.waitForExistence(timeout: 10))
        let id = photos.firstMatch.identifier
        photos.firstMatch.tap()
        let retry = app.buttons["meal-detail-retry"]
        XCTAssertTrue(retry.waitForExistence(timeout: 10))
        retry.tap()
        XCTAssertTrue(app.buttons["meal-detail-food-0-edit"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["营养"].firstMatch.exists)
        XCTAssertFalse(app.staticTexts["整道食谱估算"].exists)
        XCTAssertTrue(app.buttons["meal-detail-food-0-edit"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["—"].firstMatch.exists)
        XCTAssertFalse(retry.exists)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertEqual(photos.count, 1)
        XCTAssertEqual(photos.firstMatch.identifier, id)
    }

    @MainActor
    func testLongPressMealPhotoDeletesItImmediately() {
        let app = launchUITestApp(initialSection: "calendar", slowMealAnalysis: true)
        let capture = app.buttons["context-action-meal-capture"]
        XCTAssertTrue(capture.waitForExistence(timeout: 5))
        capture.tap()
        let shutter = app.buttons["photo-capture-shutter"]
        XCTAssertTrue(shutter.waitForExistence(timeout: 5))
        expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: shutter)
        waitForExpectations(timeout: 5)
        shutter.tap()
        let confirm = app.buttons["photo-capture-confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 20))
        confirm.tap()
        let back = app.buttons["meal-analysis-back"]
        XCTAssertTrue(back.waitForExistence(timeout: 10))
        back.tap()
        let photo = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "meal-photo-")).firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 10))
        photo.press(forDuration: 1)
        let delete = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "meal-photo-delete-")).firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: delete)
        waitForExpectations(timeout: 7)
        photo.press(forDuration: 1)
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        XCTAssertTrue(delete.isHittable)
        delete.tap()
        XCTAssertTrue(app.staticTexts["这一天还没有食记照片"].waitForExistence(timeout: 5))
        app.terminate()

        let reopened = launchUITestApp(resetsStore: false, initialSection: "calendar")
        XCTAssertTrue(reopened.staticTexts["这一天还没有食记照片"].waitForExistence(timeout: 10))
    }

    @MainActor
    func testMealConfirmationSurvivesExitAndAllowsManualRetry() {
        let app = launchUITestApp(fixture: "standard", initialSection: "calendar", slowMealAnalysis: true, resetMealMicrophoneTip: true)
        let capture = app.buttons["context-action-meal-capture"]
        XCTAssertTrue(capture.waitForExistence(timeout: 5))
        capture.tap()
        let shutter = app.buttons["photo-capture-shutter"]
        XCTAssertTrue(shutter.waitForExistence(timeout: 5))
        expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: shutter)
        waitForExpectations(timeout: 5)
        shutter.tap()
        let confirm = app.buttons["photo-capture-confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 20))
        expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: confirm)
        waitForExpectations(timeout: 10)
        confirm.tap()
        XCTAssertTrue(element("meal-analysis-loading", in: app).waitForExistence(timeout: 10))
        app.terminate()

        let reopened = launchUITestApp(fixture: "standard", resetsStore: false, initialSection: "calendar", slowMealAnalysis: true, resetMealMicrophoneTip: true)
        let photo = reopened.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "meal-photo-")).firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 10))
        photo.tap()
        let retry = reopened.buttons["meal-detail-retry"]
        XCTAssertTrue(retry.waitForExistence(timeout: 10))
        XCTAssertFalse(reopened.buttons["meal-detail-microphone"].exists)
        retry.tap()
        XCTAssertTrue(element("meal-analysis-loading", in: reopened).waitForExistence(timeout: 5))
        XCTAssertFalse(reopened.buttons["meal-detail-microphone"].exists)
        XCTAssertTrue(reopened.staticTexts["食物"].waitForExistence(timeout: 30))
        XCTAssertFalse(reopened.buttons["meal-detail-microphone"].exists)
        reopened.terminate()
        let again = launchUITestApp(fixture: "standard", resetsStore: false, resetsPreferences: false, initialSection: "calendar")
        let savedPhoto = again.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "meal-photo-")).firstMatch
        XCTAssertTrue(savedPhoto.waitForExistence(timeout: 10))
        savedPhoto.tap()
        XCTAssertFalse(again.buttons["meal-detail-microphone"].exists)
    }

    @MainActor
    func testPhotoProcessingDisablesClose() {
        let app = launchUITestApp(fixture: "standard", slowPhotoProcessing: true)
        let recipe = app.buttons["recipe-library-card-10000000-0000-0000-0000-000000000001"]
        XCTAssertTrue(recipe.waitForExistence(timeout: 5))
        recipe.tap()
        let capture = app.buttons["recipe-detail-capture"]
        XCTAssertTrue(capture.waitForExistence(timeout: 3))
        capture.tap()
        let shutter = app.buttons["photo-capture-shutter"]
        expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: shutter)
        waitForExpectations(timeout: 3)
        let shutterY = shutter.frame.midY
        shutter.tap()
        let processing = app.buttons["photo-capture-processing"]
        XCTAssertTrue(processing.waitForExistence(timeout: 3))
        XCTAssertEqual(processing.frame.midY, shutterY, accuracy: 1)
        let album = app.buttons["photo-capture-album-processing"]
        XCTAssertTrue(album.exists)
        XCTAssertFalse(album.isEnabled)
        let close = app.buttons["photo-capture-close"]
        XCTAssertTrue(close.waitForExistence(timeout: 3))
        XCTAssertFalse(close.isEnabled)
        XCTAssertFalse(app.buttons["photo-capture-shutter"].exists)
    }

    @MainActor
    func testCropRemembersSelectionAndRetakeResetsIt() {
        let app = launchUITestApp(fixture: "standard", initialSection: "calendar")
        let capture = app.buttons["context-action-meal-capture"]
        XCTAssertTrue(capture.waitForExistence(timeout: 5))
        capture.tap()
        let shutter = app.buttons["photo-capture-shutter"]
        XCTAssertTrue(shutter.waitForExistence(timeout: 5))
        expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: shutter)
        waitForExpectations(timeout: 5)
        shutter.tap()
        let crop = app.buttons["photo-capture-crop"]
        XCTAssertTrue(crop.waitForExistence(timeout: 20))
        let retake = app.buttons["photo-capture-retake"]
        expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: retake)
        waitForExpectations(timeout: 20)
        crop.tap()
        let handle = app.descendants(matching: .any).matching(identifier: "photo-crop-handle-0").firstMatch
        XCTAssertTrue(handle.waitForExistence(timeout: 5))
        let initialFrame = handle.frame
        let start = handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 45, dy: 45)))
        let selectedFrame = handle.frame
        XCTAssertGreaterThan(selectedFrame.minX, initialFrame.minX + 20)
        app.buttons["photo-crop-confirm"].tap()
        XCTAssertTrue(crop.waitForExistence(timeout: 20))
        expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: retake)
        waitForExpectations(timeout: 20)
        crop.tap()
        XCTAssertTrue(handle.waitForExistence(timeout: 5))
        XCTAssertEqual(handle.frame.minX, selectedFrame.minX, accuracy: 2)
        XCTAssertEqual(handle.frame.minY, selectedFrame.minY, accuracy: 2)
        app.buttons["photo-crop-cancel"].tap()
        retake.tap()
        XCTAssertTrue(shutter.waitForExistence(timeout: 5))
        expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: shutter)
        waitForExpectations(timeout: 5)
        shutter.tap()
        XCTAssertTrue(crop.waitForExistence(timeout: 20))
        expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: retake)
        waitForExpectations(timeout: 20)
        crop.tap()
        XCTAssertTrue(handle.waitForExistence(timeout: 5))
        XCTAssertEqual(handle.frame.minX, initialFrame.minX, accuracy: 2)
        XCTAssertEqual(handle.frame.minY, initialFrame.minY, accuracy: 2)
    }

    @MainActor
    func testPhotoCaptureRetakeAfterCancellingCrop() {
        let app = launchUITestApp(fixture: "standard")
        let recipe = app.buttons["recipe-library-card-10000000-0000-0000-0000-000000000001"]
        XCTAssertTrue(recipe.waitForExistence(timeout: 5))
        recipe.tap()
        let capture = app.buttons["recipe-detail-capture"]
        XCTAssertTrue(scroll(app.scrollViews.firstMatch, untilHittable: capture))
        capture.tap()
        let shutter = app.buttons["photo-capture-shutter"]
        XCTAssertTrue(shutter.waitForExistence(timeout: 5))
        expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: shutter)
        waitForExpectations(timeout: 5)
        shutter.tap()
        let crop = app.buttons["photo-capture-crop"]
        XCTAssertTrue(crop.waitForExistence(timeout: 20))
        let retake = app.buttons["photo-capture-retake"]
        expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: retake)
        waitForExpectations(timeout: 20)
        crop.tap()
        let cancel = app.buttons["photo-crop-cancel"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 5))
        cancel.tap()
        XCTAssertTrue(retake.waitForExistence(timeout: 5))
        retake.tap()
        XCTAssertTrue(shutter.waitForExistence(timeout: 5))
        XCTAssertTrue(shutter.isEnabled)
    }

    @MainActor
    func testPhotoCaptureExtractionFailureAllowsCrop() {
        let app = launchUITestApp(fixture: "standard", photoExtractionFails: true)
        let recipe = app.buttons["recipe-library-card-10000000-0000-0000-0000-000000000001"]
        XCTAssertTrue(recipe.waitForExistence(timeout: 5))
        recipe.tap()
        let capture = app.buttons["recipe-detail-capture"]
        XCTAssertTrue(scroll(app.scrollViews.firstMatch, untilHittable: capture))
        capture.tap()

        let shutter = app.buttons["photo-capture-shutter"]
        expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: shutter)
        waitForExpectations(timeout: 3)
        shutter.tap()

        let crop = app.buttons["photo-capture-crop"]
        XCTAssertTrue(crop.waitForExistence(timeout: 5))
        XCTAssertFalse(element("photo-capture-extraction-failed", in: app).exists)
        XCTAssertFalse(app.buttons["photo-capture-use-original"].exists)
        let confirm = app.buttons["photo-capture-confirm"]
        XCTAssertTrue(confirm.exists)
        XCTAssertFalse(confirm.isEnabled)
        crop.tap()
        XCTAssertTrue(app.buttons["photo-crop-confirm"].waitForExistence(timeout: 3))
        app.buttons["photo-crop-cancel"].tap()
        XCTAssertTrue(crop.waitForExistence(timeout: 3))
        XCTAssertFalse(confirm.isEnabled)
        crop.tap()
        app.buttons["photo-crop-confirm"].tap()
        XCTAssertTrue(crop.waitForExistence(timeout: 8))
        XCTAssertFalse(confirm.isEnabled)
        let retake = app.buttons["photo-capture-retake"]
        XCTAssertTrue(retake.isEnabled)
        retake.tap()
        XCTAssertTrue(shutter.waitForExistence(timeout: 5))
        XCTAssertTrue(shutter.isEnabled)
    }

    @MainActor
    func testPhotoCaptureDoesNotOpenPlatePicker() {
        let app = launchUITestApp(fixture: "standard", photoNotPlatable: true)
        let recipe = app.buttons["recipe-library-card-10000000-0000-0000-0000-000000000001"]
        XCTAssertTrue(recipe.waitForExistence(timeout: 5))
        recipe.tap()
        let capture = app.buttons["recipe-detail-capture"]
        XCTAssertTrue(scroll(app.scrollViews.firstMatch, untilHittable: capture))
        capture.tap()

        let shutter = app.buttons["photo-capture-shutter"]
        expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: shutter)
        waitForExpectations(timeout: 3)
        shutter.tap()
        let confirm = app.buttons["photo-capture-confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 20))
        XCTAssertFalse(element("recipe-detail-saved-photo", in: app).exists)
        confirm.tap()

        XCTAssertTrue(element("recipe-detail-saved-photo", in: app).waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["plate-picker-confirm"].exists)
    }

    @MainActor
    func testPlatePickerReturnsAndPersistsSelection() throws {
        throw XCTSkip("装盘入口将在流程二接回，保留原选盘测试")
    }

    @MainActor
    func testPhotoCaptureStickerSavesAfterConfirmation() {
        let app = launchUITestApp(fixture: "standard")
        let recipe = app.buttons["recipe-library-card-10000000-0000-0000-0000-000000000001"]
        XCTAssertTrue(recipe.waitForExistence(timeout: 5))
        recipe.tap()
        let capture = app.buttons["recipe-detail-capture"]
        XCTAssertTrue(capture.waitForExistence(timeout: 5))
        capture.tap()
        let shutter = app.buttons["photo-capture-shutter"]
        XCTAssertTrue(shutter.waitForExistence(timeout: 5))
        expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: shutter)
        waitForExpectations(timeout: 5)
        shutter.tap()
        let confirm = app.buttons["photo-capture-confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 20))
        XCTAssertFalse(element("recipe-detail-saved-photo", in: app).exists)
        confirm.tap()
        XCTAssertTrue(element("recipe-detail-saved-photo", in: app).waitForExistence(timeout: 20))
        XCTAssertTrue(element("recipe-detail-sticker-styled", in: app).waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["plate-picker-confirm"].exists)
        attachScreenshot("recipe-detail-vision-sticker", from: app)
        app.terminate()
        let reopened = launchUITestApp(fixture: "empty", resetsStore: false)
        let savedRecipe = reopened.buttons["recipe-library-card-10000000-0000-0000-0000-000000000001"]
        XCTAssertTrue(savedRecipe.waitForExistence(timeout: 5))
        savedRecipe.tap()
        XCTAssertTrue(element("recipe-detail-saved-photo", in: reopened).waitForExistence(timeout: 5))
    }

    @MainActor
    func testPlatableResultShownAfterPhotoAndReopen() {
        let app = launchUITestApp(fixture: "standard", platableAnalysis: true)
        let card = app.buttons["recipe-library-card-10000000-0000-0000-0000-000000000001"]
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        card.tap()
        XCTAssertFalse(app.buttons["recipe-detail-platable-button"].exists)
        app.buttons["recipe-detail-capture"].tap()
        let shutter = app.buttons["photo-capture-shutter"]
        XCTAssertTrue(shutter.waitForExistence(timeout: 5))
        expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: shutter)
        waitForExpectations(timeout: 5)
        shutter.tap()
        let confirm = app.buttons["photo-capture-confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 20))
        confirm.tap()
        let button = app.buttons["recipe-detail-platable-button"]
        XCTAssertTrue(button.waitForExistence(timeout: 20))
        let more = app.buttons["recipe-detail-more"]
        XCTAssertTrue(more.waitForExistence(timeout: 5))
        XCTAssertEqual(button.frame.maxX, more.frame.maxX, accuracy: 1)
        button.tap()
        let selectedPlate = app.buttons["plate-picker-option-vessel_builtin_000002"]
        XCTAssertTrue(selectedPlate.waitForExistence(timeout: 30))
        selectedPlate.tap()
        XCTAssertTrue(selectedPlate.isSelected)
        app.buttons["plate-picker-confirm"].tap()
        XCTAssertTrue(button.waitForExistence(timeout: 20))
        button.tap()
        XCTAssertTrue(selectedPlate.waitForExistence(timeout: 30))
        XCTAssertTrue(selectedPlate.isSelected)
        app.buttons["plate-picker-back"].tap()
        app.terminate()

        let reopened = launchUITestApp(fixture: "empty", resetsStore: false)
        let savedCard = reopened.buttons["recipe-library-card-10000000-0000-0000-0000-000000000001"]
        XCTAssertTrue(savedCard.waitForExistence(timeout: 5))
        savedCard.tap()
        let restored = reopened.buttons["recipe-detail-platable-button"]
        XCTAssertTrue(restored.waitForExistence(timeout: 5))
        restored.tap()
        let restoredPlate = reopened.buttons["plate-picker-option-vessel_builtin_000002"]
        XCTAssertTrue(restoredPlate.waitForExistence(timeout: 30))
        XCTAssertTrue(restoredPlate.isSelected)
        XCTAssertFalse(reopened.buttons["plate-picker-category-sticker"].exists)
        let thirdPlate = reopened.buttons["plate-picker-option-vessel_builtin_000003"]
        XCTAssertTrue(thirdPlate.waitForExistence(timeout: 5))
        thirdPlate.tap()
        let plateConfirm = reopened.buttons["plate-picker-confirm"]
        XCTAssertTrue(plateConfirm.isEnabled)
        plateConfirm.tap()
        XCTAssertTrue(restored.waitForExistence(timeout: 20))
        restored.tap()
        XCTAssertTrue(reopened.buttons["plate-picker-option-vessel_builtin_000003"].waitForExistence(timeout: 30))
        XCTAssertTrue(reopened.buttons["plate-picker-option-vessel_builtin_000003"].isSelected)
    }

    @MainActor
    func testPlatePickerDarkEnglish() throws {
        throw XCTSkip("装盘入口将在流程二接回，保留原选盘测试")
    }

    @MainActor
    private func verifyPlatePicker(appearance: String, language: String) {
        let app = launchUITestApp(fixture: "standard", appearance: appearance, language: language)
        let recipe = app.buttons["recipe-library-card-10000000-0000-0000-0000-000000000001"]
        XCTAssertTrue(recipe.waitForExistence(timeout: 5))
        recipe.tap()
        let capture = app.buttons["recipe-detail-capture"]
        XCTAssertTrue(capture.waitForExistence(timeout: 3))
        capture.tap()
        let shutter = app.buttons["photo-capture-shutter"]
        expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: shutter)
        waitForExpectations(timeout: 5)
        shutter.tap()
        XCTAssertFalse(app.buttons["photo-capture-confirm"].exists)
        let confirm = app.buttons["plate-picker-confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 20))
        XCTAssertFalse(app.buttons["photo-capture-confirm"].exists)
        XCTAssertFalse(app.buttons["plate-picker-category-sticker"].exists)
        XCTAssertTrue(app.buttons["plate-picker-category-vessel-plate"].isSelected)
        XCTAssertTrue(app.buttons["plate-picker-option-vessel_builtin_000001"].isSelected)
        XCTAssertTrue(app.buttons["plate-picker-rotate"].isEnabled)
        attachScreenshot("plate-picker-default-plate-" + language, from: app)
        let plateBack = app.buttons["plate-picker-back"]
        expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: plateBack)
        waitForExpectations(timeout: 10)
        plateBack.tap()
        XCTAssertTrue(shutter.waitForExistence(timeout: 10))
        XCTAssertFalse(element("recipe-detail-saved-photo", in: app).exists)
        expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: shutter)
        waitForExpectations(timeout: 5)
        shutter.tap()
        XCTAssertTrue(confirm.waitForExistence(timeout: 20))
        expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: confirm)
        waitForExpectations(timeout: 10)
        XCTAssertTrue(app.buttons["plate-picker-option-vessel_builtin_000001"].isSelected)
        let rotate = app.buttons["plate-picker-rotate"]
        app.buttons["plate-picker-option-vessel_builtin_000001"].tap()
        let anchoredElements = [element("plate-picker-name", in: app), element("plate-picker-dish-name", in: app),
                                app.buttons["plate-picker-option-vessel_builtin_000001"], rotate]
        let anchoredFrames = anchoredElements.map(\.frame)
        rotate.tap()
        XCTAssertEqual(rotate.value as? String, "45")
        verifyPlateLayoutStaysFixed(anchoredElements, frames: anchoredFrames)
        attachScreenshot("plate-picker-floating-45-" + language, from: app)
        for angle in stride(from: 90, through: 405, by: 45) {
            rotate.tap()
            XCTAssertEqual(rotate.value as? String, String(angle))
            verifyPlateLayoutStaysFixed(anchoredElements, frames: anchoredFrames)
        }
        app.buttons["plate-picker-option-vessel_builtin_000001"].tap()
        XCTAssertEqual(rotate.value as? String, "405")
        XCTAssertTrue(rotate.isEnabled)
        attachScreenshot("plate-picker-" + appearance + "-" + language, from: app)
        confirm.tap()
        XCTAssertTrue(capture.waitForExistence(timeout: 5))
        XCTAssertTrue(element("recipe-detail-saved-photo", in: app).exists)
        app.buttons["recipe-detail-back"].tap()
        XCTAssertTrue(recipe.waitForExistence(timeout: 5))
        attachScreenshot("plate-picker-updated-home-" + appearance, from: app)
        app.terminate()
        let reopened = launchUITestApp(fixture: "empty", resetsStore: false)
        let savedRecipe = reopened.buttons["recipe-library-card-10000000-0000-0000-0000-000000000001"]
        XCTAssertTrue(savedRecipe.waitForExistence(timeout: 5))
        savedRecipe.tap()
        XCTAssertTrue(element("recipe-detail-saved-photo", in: reopened).waitForExistence(timeout: 3))
    }

    @MainActor
    private func verifyPlateLayoutStaysFixed(_ elements: [XCUIElement], frames: [CGRect]) {
        for (element, frame) in zip(elements, frames) {
            XCTAssertEqual(element.frame.minX, frame.minX, accuracy: 0.5, "旋转不应移动文字、宫格或旋转按钮")
            XCTAssertEqual(element.frame.minY, frame.minY, accuracy: 0.5, "旋转不应挤开下方内容")
        }
    }

    @MainActor
    func testPhotoSubjectProvidedSample() throws {
        try verifyPhotoSubjectProvidedSample(appearance: "dark", language: "simplifiedChinese")
    }

    @MainActor
    func testPhotoSubjectProvidedSampleLightEnglish() throws {
        try verifyPhotoSubjectProvidedSample(appearance: "light", language: "english")
    }

    @MainActor
    private func verifyPhotoSubjectProvidedSample(appearance: String, language: String) throws {
        guard let path = ProcessInfo.processInfo.environment["TEST_PHOTO_SAMPLE"] else {
            throw XCTSkip("样片验证显式启用，不在源码或资源中保存用户照片")
        }
        let app = launchUITestApp(fixture: "standard", photoSample: path,
                                  photoUsesLiveVision: true, appearance: appearance, language: language)
        let recipe = app.buttons["recipe-library-card-10000000-0000-0000-0000-000000000001"]
        XCTAssertTrue(recipe.waitForExistence(timeout: 5))
        recipe.tap()
        let capture = app.buttons["recipe-detail-capture"]
        XCTAssertTrue(scroll(app.scrollViews.firstMatch, untilHittable: capture))
        capture.tap()
        let shutter = app.buttons["photo-capture-shutter"]
        expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: shutter)
        waitForExpectations(timeout: 3)
        shutter.tap()
        let confirm = app.buttons["photo-capture-confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 20))
        confirm.tap()
        XCTAssertTrue(element("recipe-detail-sticker-styled", in: app).waitForExistence(timeout: 30))
        attachScreenshot("photo-sample-sticker-" + appearance, from: app)
        app.terminate()
        let reopened = launchUITestApp(fixture: "empty", resetsStore: false)
        let savedRecipe = reopened.buttons["recipe-library-card-10000000-0000-0000-0000-000000000001"]
        XCTAssertTrue(savedRecipe.waitForExistence(timeout: 5))
        savedRecipe.tap()
        XCTAssertTrue(scroll(reopened.scrollViews.firstMatch, untilHittable: reopened.buttons["recipe-detail-capture"]))
        XCTAssertTrue(element("recipe-detail-saved-photo", in: reopened).waitForExistence(timeout: 5))
    }

    @MainActor
    func testRecipeDetailScrollsWithoutTabs() {
        let app = launchUITestApp(fixture: "standard")
        let recipe = app.buttons["recipe-library-card-10000000-0000-0000-0000-000000000001"]
        XCTAssertTrue(recipe.waitForExistence(timeout: 5))
        recipe.tap()
        XCTAssertTrue(app.buttons["recipe-detail-capture"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["recipe-detail-capture"].isHittable)
        XCTAssertFalse(element("recipe-detail-navigation", in: app).exists)
        XCTAssertFalse(app.buttons["食材"].exists)
        XCTAssertFalse(app.buttons["做法"].exists)
        XCTAssertFalse(app.buttons["照片"].exists)
        XCTAssertFalse(element("recipe-detail-album", in: app).exists)
        XCTAssertFalse(app.staticTexts["食物类别"].exists)
        attachScreenshot("recipe-detail-without-tabs", from: app)
        XCTAssertTrue(scroll(app.scrollViews.firstMatch, untilHittable: app.staticTexts["制作"]))
        XCTAssertTrue(app.navigationBars.staticTexts["黑椒香煎牛排"].waitForExistence(timeout: 3))
        XCTAssertFalse(element("recipe-detail-navigation", in: app).exists)
        XCTAssertFalse(app.buttons["recipe-detail-capture"].isHittable)
        app.scrollViews.firstMatch.swipeDown()
        XCTAssertTrue(app.buttons["recipe-detail-capture"].isHittable)
        XCTAssertTrue(app.buttons["recipe-detail-more"].isHittable)
        attachScreenshot("recipe-detail-scrolled-without-tabs", from: app)
    }

    @MainActor
    func testRecipeDetailScrollPinsNavigationForLongMaterials() {
        let app = launchUITestApp(fixture: "long-materials")
        let recipe = app.buttons["recipe-library-card-10000000-0000-0000-0000-000000000001"]
        XCTAssertTrue(recipe.waitForExistence(timeout: 5))
        recipe.tap()
        XCTAssertTrue(app.buttons["recipe-detail-capture"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.navigationBars.staticTexts["黑椒香煎牛排"].exists)
        XCTAssertTrue(scroll(app.scrollViews.firstMatch, untilHittable: app.staticTexts["制作"], maxSwipes: 40))
        XCTAssertTrue(app.navigationBars.staticTexts["黑椒香煎牛排"].waitForExistence(timeout: 3))
        XCTAssertFalse(element("recipe-detail-navigation", in: app).exists)
        attachScreenshot("recipe-detail-long-materials-without-tabs", from: app)
    }

    @MainActor
    func testRecipeDetailDarkEnglishHero() {
        let app = launchUITestApp(fixture: "standard", appearance: "dark", language: "english")
        let recipe = app.buttons["recipe-library-card-10000000-0000-0000-0000-000000000001"]
        XCTAssertTrue(recipe.waitForExistence(timeout: 5))
        recipe.tap()
        XCTAssertTrue(app.buttons["recipe-detail-capture"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["recipe-detail-capture"].isHittable)
        XCTAssertFalse(app.buttons["Ingredients"].exists)
        XCTAssertFalse(app.buttons["Method"].exists)
        attachScreenshot("recipe-detail-without-tabs-dark-english", from: app)
        XCTAssertTrue(scroll(app.scrollViews.firstMatch, untilHittable: element("recipe-detail-section-cooking", in: app)))
        XCTAssertTrue(app.navigationBars.staticTexts["黑椒香煎牛排"].waitForExistence(timeout: 3))
        XCTAssertFalse(element("recipe-detail-navigation", in: app).exists)
        app.scrollViews.firstMatch.swipeDown()
        XCTAssertTrue(app.buttons["recipe-detail-capture"].isHittable)
        attachScreenshot("recipe-detail-scrolled-dark-english", from: app)
    }

    @MainActor
    func testRecipeDetailReturnsWithEdgeSwipe() {
        let app = launchUITestApp(fixture: "standard")
        let firstRecipe = app.buttons[
            "recipe-library-card-10000000-0000-0000-0000-000000000001"
        ]
        XCTAssertTrue(firstRecipe.waitForExistence(timeout: 5))
        firstRecipe.tap()
        XCTAssertTrue(app.buttons["recipe-detail-more"].waitForExistence(timeout: 2))
        XCTAssertFalse(app.buttons["app-section-home"].exists)
        XCTAssertFalse(app.buttons["context-action-recipe-entry"].exists)

        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.5))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: end)

        XCTAssertTrue(firstRecipe.waitForExistence(timeout: 2))
        XCTAssertFalse(app.buttons["recipe-detail-more"].exists)
        XCTAssertTrue(app.buttons["app-section-home"].isHittable)
        XCTAssertTrue(app.buttons["context-action-recipe-entry"].isHittable)
    }

    @MainActor
    func testCookingListAddsProcurementTabsChecksAndRemovesWithoutDeletingRecipe() {
        let app = launchUITestApp(fixture: "standard")
        let firstRecipeID = "recipe-library-card-10000000-0000-0000-0000-000000000001"
        app.buttons[firstRecipeID].tap()
        XCTAssertTrue(app.buttons["recipe-detail-more"].waitForExistence(timeout: 2))

        app.buttons["recipe-detail-add-to-cooking-list"].tap()
        assertCookingListCount(1, in: app)
        XCTAssertFalse(app.alerts["已加入备餐"].exists)
        XCTAssertEqual(app.buttons["recipe-detail-add-to-cooking-list"].label, "备餐")
        app.buttons["recipe-detail-add-to-cooking-list"].tap()
        assertCookingListCount(0, in: app)
        XCTAssertEqual(app.buttons["recipe-detail-add-to-cooking-list"].label, "备餐")
        XCTAssertFalse(app.alerts.firstMatch.exists)
        app.buttons["recipe-detail-back"].tap()
        app.buttons[firstRecipeID].tap()
        assertCookingListCount(0, in: app)
        app.buttons["recipe-detail-add-to-cooking-list"].tap()
        assertCookingListCount(1, in: app)

        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons[firstRecipeID].waitForExistence(timeout: 2))

        app.buttons["app-section-cookingList"].tap()
        let shoppingTab = app.buttons["cooking-list-tab-ingredients"]
        XCTAssertTrue(shoppingTab.waitForExistence(timeout: 3))
        XCTAssertEqual(shoppingTab.label, "采购")
        let navigationTitle = app.buttons["app-section-cookingList"]
        XCTAssertTrue(navigationTitle.exists)
        let initialTabPosition = shoppingTab.frame.minY
        app.scrollViews.firstMatch.swipeUp()
        XCTAssertFalse(navigationTitle.isHittable)
        XCTAssertTrue(shoppingTab.isHittable)
        XCTAssertLessThan(shoppingTab.frame.minY, initialTabPosition)
        app.buttons["cooking-list-tab-preparation"].tap()
        XCTAssertFalse(navigationTitle.isHittable)
        app.buttons["cooking-list-tab-cooking"].tap()
        XCTAssertFalse(navigationTitle.isHittable)
        shoppingTab.tap()
        XCTAssertFalse(navigationTitle.isHittable)
        app.scrollViews.firstMatch.swipeDown()
        XCTAssertTrue(navigationTitle.isHittable)
        XCTAssertTrue(app.buttons["app-section-home"].isHittable)
        let shoppingItem = app.buttons["cooking-shopping-item-西冷牛排"]
        XCTAssertTrue(shoppingItem.waitForExistence(timeout: 2))
        XCTAssertTrue(shoppingItem.label.contains("西冷牛排"))
        let sources = app.buttons["cooking-shopping-sources-西冷牛排"]
        XCTAssertTrue(sources.exists)
        XCTAssertEqual(sources.value as? String, "")
        sources.tap()
        let sourceDetail = app.staticTexts.matching(NSPredicate(
            format: "label CONTAINS %@ AND label CONTAINS %@",
            "黑椒香煎牛排", "400 g"
        )).firstMatch
        XCTAssertTrue(sourceDetail.waitForExistence(timeout: 2))
        sources.tap()
        XCTAssertFalse(sourceDetail.exists)
        attachScreenshot("M12-cooking-list-ingredients", from: app)
        shoppingItem.tap()
        XCTAssertGreaterThan(shoppingItem.frame.minY, app.buttons["cooking-shopping-item-黄油"].frame.minY)
        XCTAssertEqual(shoppingItem.value as? String, "已采购")

        app.buttons["cooking-list-tab-preparation"].tap()
        XCTAssertTrue(app.staticTexts["牛排"].exists)
        let preparation = app.descendants(matching: .any)
            .matching(identifier: "cooking-preparation-0-0")
            .firstMatch
        XCTAssertTrue(scroll(app.scrollViews.firstMatch, untilHittable: preparation))
        XCTAssertNotEqual(preparation.elementType, .button)
        XCTAssertFalse(app.staticTexts["cooking-preparation-sauce"].exists)
        attachScreenshot("M12-cooking-list-preparation", from: app)

        app.buttons["cooking-list-tab-cooking"].tap()
        XCTAssertTrue(app.staticTexts["牛排"].exists)
        let cookingStep = app.descendants(matching: .any)
            .matching(identifier: "cooking-step-0-0")
            .firstMatch
        attachScreenshot("M12-cooking-list-cooking", from: app)
        XCTAssertTrue(scroll(app.scrollViews.firstMatch, untilHittable: cookingStep))
        XCTAssertNotEqual(cookingStep.elementType, .button)

        let remove = app.buttons["cooking-remove-0"]
        XCTAssertTrue(scroll(app.scrollViews.firstMatch, untilHittable: remove))
        remove.tap()
        XCTAssertTrue(app.staticTexts["锅还是空的"].waitForExistence(timeout: 2))
        app.buttons["app-section-home"].tap()
        XCTAssertTrue(app.buttons[firstRecipeID].waitForExistence(timeout: 2))
        XCTAssertTrue(app.buttons["app-section-home"].exists)
    }

    @MainActor
    func testCookingListReopensOnShoppingTab() {
        let app = launchUITestApp(fixture: "standard")
        let recipe = app.buttons["recipe-library-card-10000000-0000-0000-0000-000000000001"]
        XCTAssertTrue(recipe.waitForExistence(timeout: 5))
        recipe.tap()
        app.buttons["recipe-detail-add-to-cooking-list"].tap()
        app.buttons["recipe-detail-back"].tap()

        app.buttons["app-section-cookingList"].tap()
        let shoppingTab = app.buttons["cooking-list-tab-ingredients"]
        XCTAssertTrue(shoppingTab.waitForExistence(timeout: 3))
        XCTAssertTrue(shoppingTab.isSelected)

        app.buttons["cooking-list-tab-cooking"].tap()
        XCTAssertTrue(app.buttons["cooking-list-tab-cooking"].isSelected)
        app.buttons["app-section-home"].tap()
        app.buttons["app-section-cookingList"].tap()

        XCTAssertTrue(shoppingTab.waitForExistence(timeout: 3))
        XCTAssertTrue(shoppingTab.isSelected)
        XCTAssertTrue(app.buttons["cooking-shopping-item-西冷牛排"].exists)
    }

    @MainActor
    func testCookingListSectionNavigationFollowsScrollOnEveryTab() {
        let app = launchUITestApp(fixture: "standard")
        app.buttons["recipe-library-card-10000000-0000-0000-0000-000000000001"].tap()
        app.buttons["recipe-detail-add-to-cooking-list"].tap()
        app.buttons["recipe-detail-back"].tap()
        app.buttons["app-section-cookingList"].tap()

        let scrollView = app.scrollViews.firstMatch
        let sectionNavigation = app.buttons["app-section-home"]
        for tab in ["ingredients", "preparation", "cooking"] {
            app.buttons["cooking-list-tab-\(tab)"].tap()
            XCTAssertTrue(sectionNavigation.isHittable, "切换到 \(tab) 后顶部导航应可见")
            scrollView.swipeUp()
            XCTAssertFalse(sectionNavigation.isHittable, "\(tab) 上滑后顶部导航应隐藏")
            scrollView.swipeDown()
            XCTAssertTrue(sectionNavigation.isHittable)
        }
    }

    @MainActor
    func testCookingListTabSwitchReturnsContentToTop() {
        let app = launchUITestApp(fixture: "standard")
        app.buttons["recipe-library-card-10000000-0000-0000-0000-000000000001"].tap()
        app.buttons["recipe-detail-add-to-cooking-list"].tap()
        app.buttons["recipe-detail-back"].tap()
        app.buttons["app-section-cookingList"].tap()

        let scrollView = app.scrollViews["section-cookingList"]
        let preparation = app.buttons["cooking-list-tab-preparation"]
        preparation.tap()
        let title = app.staticTexts["cooking-dish-title-0"]
        XCTAssertTrue(title.waitForExistence(timeout: 3))
        let initialGap = title.frame.minY - preparation.frame.maxY

        app.buttons["cooking-list-tab-ingredients"].tap()
        scrollView.swipeUp()
        preparation.tap()
        XCTAssertTrue(title.waitForExistence(timeout: 3))
        XCTAssertEqual(title.frame.minY - preparation.frame.maxY, initialGap, accuracy: 3)
    }

    @MainActor
    func testCookingListPinnedTabSwitchKeepsSectionNavigationHidden() {
        let app = launchUITestApp(fixture: "standard")
        app.buttons["recipe-library-card-10000000-0000-0000-0000-000000000001"].tap()
        app.buttons["recipe-detail-add-to-cooking-list"].tap()
        app.buttons["recipe-detail-back"].tap()
        app.buttons["app-section-cookingList"].tap()

        let scrollView = app.scrollViews["cooking-list-scroll"]
        let sectionNavigation = app.buttons["app-section-home"]
        scrollView.swipeUp()
        XCTAssertFalse(sectionNavigation.isHittable)

        let preparationTab = app.buttons["cooking-list-tab-preparation"]
        preparationTab.tap()
        XCTAssertFalse(sectionNavigation.isHittable)
        preparationTab.tap()
        XCTAssertFalse(sectionNavigation.isHittable)
        app.buttons["cooking-list-tab-cooking"].tap()
        XCTAssertFalse(sectionNavigation.isHittable)

        scrollView.swipeDown()
        XCTAssertTrue(sectionNavigation.isHittable)
    }

    @MainActor
    func testBottomCountdownOpensItsCookingStep() {
        let app = launchUITestApp(fixture: "standard", inMemoryTimers: true)
        app.buttons["recipe-library-card-10000000-0000-0000-0000-000000000001"].tap()
        app.buttons["recipe-detail-add-to-cooking-list"].tap()
        app.buttons["recipe-detail-back"].tap()
        app.buttons["app-section-cookingList"].tap()
        app.buttons["cooking-list-tab-cooking"].tap()

        let step = element("cooking-step-0-2", in: app)
        XCTAssertTrue(scroll(app.scrollViews["cooking-list-scroll"], untilHittable: step))
        let timer = step.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "cooking-timer-")).firstMatch
        XCTAssertTrue(timer.waitForExistence(timeout: 2))
        timer.tap()
        let bottomTimer = app.buttons["app-running-timer"]
        let timerStarted = expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: bottomTimer)
        XCTAssertEqual(XCTWaiter.wait(for: [timerStarted], timeout: 5), .completed)
        let recipeEntry = app.buttons["context-action-recipe-entry"]
        XCTAssertTrue(recipeEntry.isHittable)
        XCTAssertLessThanOrEqual(recipeEntry.frame.maxX, app.frame.maxX)

        app.buttons["cooking-list-tab-ingredients"].tap()
        app.buttons["app-section-home"].tap()
        bottomTimer.tap()

        let cookingTab = app.buttons["cooking-list-tab-cooking"]
        let correctTab = expectation(for: NSPredicate(format: "selected == true"), evaluatedWith: cookingTab)
        XCTAssertEqual(XCTWaiter.wait(for: [correctTab], timeout: 3), .completed)
        XCTAssertTrue(step.waitForExistence(timeout: 3))
        XCTAssertTrue(step.isHittable)

        let remove = app.buttons["cooking-remove-0"]
        XCTAssertTrue(scroll(app.scrollViews["cooking-list-scroll"], untilHittable: remove))
        remove.tap()
        let timerStopped = expectation(for: NSPredicate(format: "enabled == false"), evaluatedWith: bottomTimer)
        XCTAssertEqual(XCTWaiter.wait(for: [timerStopped], timeout: 5), .completed)
    }

    @MainActor
    func testCookingListHeroTabsInDarkEnglishLargeType() {
        let app = launchUITestApp(
            fixture: "standard", appearance: "dark", language: "english",
            contentSizeCategory: "UICTContentSizeCategoryAccessibilityXXXL"
        )
        let recipe = app.buttons["recipe-library-card-10000000-0000-0000-0000-000000000001"]
        XCTAssertTrue(recipe.waitForExistence(timeout: 5))
        recipe.tap()
        let add = app.buttons["recipe-detail-add-to-cooking-list"]
        XCTAssertTrue(add.waitForExistence(timeout: 3))
        add.tap()
        app.buttons["recipe-detail-back"].tap()
        app.buttons["app-section-cookingList"].tap()
        let ingredients = app.buttons["cooking-list-tab-ingredients"]
        let preparation = app.buttons["cooking-list-tab-preparation"]
        let cooking = app.buttons["cooking-list-tab-cooking"]
        XCTAssertTrue(ingredients.waitForExistence(timeout: 3))
        XCTAssertEqual(ingredients.label, "Shop")
        XCTAssertEqual(preparation.label, "Prep")
        XCTAssertEqual(cooking.label, "Make")
        XCTAssertTrue(ingredients.isSelected)
        for tab in [ingredients, preparation, cooking] {
            XCTAssertTrue(tab.exists)
            XCTAssertGreaterThanOrEqual(tab.frame.height, 44)
        }
        attachScreenshot("cooking-list-hero-dark-english-large-type", from: app)
        let scrollView = app.scrollViews.firstMatch
        let initialTabPosition = ingredients.frame.minY
        scrollView.swipeUp()
        let title = app.buttons["app-section-cookingList"]
        XCTAssertFalse(title.isHittable)
        XCTAssertLessThan(ingredients.frame.minY, initialTabPosition)
        let tabScroll = app.scrollViews["cooking-list-tabs-scroll"]
        tabScroll.swipeLeft()
        XCTAssertTrue(preparation.isHittable)
        preparation.tap()
        XCTAssertTrue(preparation.isSelected)
        XCTAssertFalse(title.isHittable)
        XCTAssertTrue(cooking.isHittable)
        cooking.tap()
        XCTAssertTrue(cooking.isSelected)
        XCTAssertTrue(title.exists)
        XCTAssertEqual(app.buttons.matching(identifier: "cooking-list-tab-cooking").count, 1)
        attachScreenshot("cooking-list-pinned-dark-english-large-type", from: app)
        scrollView.swipeDown()
        XCTAssertTrue(title.isHittable)
        XCTAssertTrue(cooking.isSelected)
    }

    @MainActor
    func testCookingListFirstDishHasSameTabSpacingInPreparationAndCooking() {
        let app = launchUITestApp(fixture: "standard")
        let recipe = app.buttons["recipe-library-card-10000000-0000-0000-0000-000000000001"]
        XCTAssertTrue(recipe.waitForExistence(timeout: 5))
        recipe.tap()
        app.buttons["recipe-detail-add-to-cooking-list"].tap()
        app.buttons["recipe-detail-back"].tap()
        app.buttons["app-section-cookingList"].tap()

        let preparation = app.buttons["cooking-list-tab-preparation"]
        let cooking = app.buttons["cooking-list-tab-cooking"]
        let dishTitle = app.staticTexts["cooking-dish-title-0"]
        XCTAssertTrue(preparation.waitForExistence(timeout: 3))
        preparation.tap()
        XCTAssertTrue(dishTitle.waitForExistence(timeout: 3))
        let preparationGap = dishTitle.frame.minY - preparation.frame.maxY

        cooking.tap()
        XCTAssertTrue(cooking.isSelected)
        XCTAssertTrue(dishTitle.waitForExistence(timeout: 3))
        let cookingGap = dishTitle.frame.minY - cooking.frame.maxY
        XCTAssertEqual(cookingGap, preparationGap, accuracy: 3)
    }

    @MainActor
    func testCookingListReadingSizeControlsAndTimer() {
        let app = launchUITestApp(fixture: "standard", inMemoryTimers: true)
        app.buttons["recipe-library-card-10000000-0000-0000-0000-000000000001"].tap()
        app.buttons["recipe-detail-add-to-cooking-list"].tap()
        app.buttons["recipe-detail-back"].tap()
        app.buttons["app-section-cookingList"].tap()

        let sizeButton = app.buttons["cooking-list-text-size-toggle"]
        let navigationTitle = app.buttons["app-section-cookingList"]
        XCTAssertTrue(sizeButton.waitForExistence(timeout: 3))
        XCTAssertEqual(sizeButton.label, "放大字体")
        XCTAssertEqual(sizeButton.value as? String, "默认字号")

        sizeButton.tap()
        XCTAssertEqual(sizeButton.value as? String, "放大一级")
        XCTAssertEqual(sizeButton.label, "放大字体")
        sizeButton.tap()
        XCTAssertEqual(sizeButton.value as? String, "放大二级")
        XCTAssertEqual(sizeButton.label, "缩小字体")
        attachScreenshot("cooking-list-reading-size-shop-largest", from: app)

        app.buttons["cooking-list-tab-preparation"].tap()
        XCTAssertEqual(sizeButton.value as? String, "放大二级")
        XCTAssertTrue(app.staticTexts["cooking-dish-title-0"].isHittable)
        attachScreenshot("cooking-list-reading-size-prep-largest", from: app)

        let scrollView = app.scrollViews.firstMatch
        scrollView.swipeUp()
        XCTAssertFalse(navigationTitle.isHittable)
        XCTAssertFalse(sizeButton.isHittable)
        scrollView.swipeDown()
        XCTAssertTrue(sizeButton.isHittable)

        app.buttons["cooking-list-tab-cooking"].tap()
        XCTAssertEqual(sizeButton.value as? String, "放大二级")
        attachScreenshot("cooking-list-reading-size-cook-largest", from: app)
        let step = element("cooking-step-0-2", in: app)
        XCTAssertTrue(scroll(scrollView, untilHittable: step))
        let timer = step.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "cooking-timer-")
        ).firstMatch
        XCTAssertTrue(timer.waitForExistence(timeout: 2))
        timer.tap()
        let bottomTimer = app.buttons["app-running-timer"]
        let timerStarted = expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: bottomTimer)
        XCTAssertEqual(XCTWaiter.wait(for: [timerStarted], timeout: 5), .completed)

        scrollView.swipeDown()
        sizeButton.tap()
        XCTAssertEqual(sizeButton.value as? String, "放大一级")
        XCTAssertEqual(sizeButton.label, "缩小字体")
        sizeButton.tap()
        XCTAssertEqual(sizeButton.value as? String, "默认字号")
        XCTAssertEqual(sizeButton.label, "放大字体")
    }

    @MainActor
    func testCookingListCountUpdatesForTwoRecipesInDarkEnglish() {
        let app = launchUITestApp(fixture: "standard", appearance: "dark", language: "english")
        app.buttons["recipe-library-card-10000000-0000-0000-0000-000000000001"].tap()
        app.buttons["recipe-detail-add-to-cooking-list"].tap()
        assertCookingListCount(1, in: app)
        XCTAssertFalse(app.alerts.firstMatch.exists)
        app.buttons["recipe-detail-back"].tap()
        app.buttons["recipe-library-card-10000000-0000-0000-0000-000000000002"].tap()
        assertCookingListCount(1, in: app)
        app.buttons["recipe-detail-add-to-cooking-list"].tap()
        assertCookingListCount(2, in: app)
        XCTAssertFalse(app.alerts.firstMatch.exists)
        attachScreenshot("cooking-list-count-dark-english", from: app)
        XCTAssertEqual(app.buttons["recipe-detail-add-to-cooking-list"].label, "Cooklist")
        app.buttons["recipe-detail-add-to-cooking-list"].tap()
        assertCookingListCount(1, in: app)
        XCTAssertFalse(app.alerts.firstMatch.exists)
    }

    @MainActor
    func testCookingListAndCheckedStateSurviveRelaunch() {
        let app = launchUITestApp(fixture: "standard")
        app.buttons["recipe-library-card-10000000-0000-0000-0000-000000000001"].tap()
        app.buttons["recipe-detail-add-to-cooking-list"].tap()
        assertCookingListCount(1, in: app)
        app.navigationBars.buttons.firstMatch.tap()
        app.buttons["app-section-cookingList"].tap()

        let shoppingItem = app.buttons["cooking-shopping-item-西冷牛排"]
        XCTAssertTrue(shoppingItem.waitForExistence(timeout: 3))
        shoppingItem.tap()
        XCTAssertEqual(shoppingItem.value as? String, "已采购")
        app.terminate()

        let reopened = launchUITestApp(
            fixture: "standard",
            resetsStore: false,
            resetsPreferences: false,
            initialSection: "cooking-list"
        )
        let restoredItem = reopened.buttons["cooking-shopping-item-西冷牛排"]
        XCTAssertTrue(restoredItem.waitForExistence(timeout: 5))
        XCTAssertEqual(restoredItem.value as? String, "已采购")
    }

    @MainActor
    func testDeletingSourceRecipeKeepsCookingListSnapshot() throws {
        let json = String(decoding: try JSONSerialization.data(withJSONObject: v16Objects(["s01-beef", "s02-seafood"])), as: UTF8.self)
        let app = launchUITestApp(recipeDraftFixtures: json)
        let firstRecipeID = "recipe-library-card-10000000-0000-0000-0000-000000000001"
        app.buttons[firstRecipeID].tap()
        app.buttons["recipe-detail-add-to-cooking-list"].tap()
        assertCookingListCount(1, in: app)
        app.navigationBars.buttons.firstMatch.tap()

        app.buttons[firstRecipeID].tap()
        app.buttons["recipe-detail-more"].tap()
        app.buttons["recipe-detail-delete"].tap()
        let confirmDeletion = app.buttons["recipe-detail-delete-confirm"]
        XCTAssertTrue(confirmDeletion.waitForExistence(timeout: 2))
        confirmDeletion.firstMatch.tap()
        XCTAssertTrue(app.buttons["home-settings"].waitForExistence(timeout: 2))
        XCTAssertFalse(app.buttons[firstRecipeID].exists)

        app.buttons["app-section-cookingList"].tap()
        app.buttons["cooking-list-tab-cooking"].tap()
        XCTAssertTrue(element("cooking-source-missing-0", in: app).waitForExistence(timeout: 3))
        app.buttons["cooking-list-tab-ingredients"].tap()
        XCTAssertTrue(app.buttons["cooking-shopping-item-牛肉"].exists)
        let sugar = app.buttons["cooking-shopping-item-糖"]
        XCTAssertTrue(scroll(app.scrollViews.firstMatch, untilHittable: sugar, maxSwipes: 20))
        XCTAssertTrue(sugar.label.contains("1 茶匙 + 1 勺"))
        let soy = app.buttons["cooking-shopping-item-生抽"]
        XCTAssertTrue(scroll(app.scrollViews.firstMatch, untilHittable: soy, maxSwipes: 10))
        XCTAssertTrue(soy.label.contains("4 勺"))
        attachScreenshot("v16-snapshot-after-source-deletion", from: app)
    }

    @MainActor
    func testRecipeDeletionCancelsThenDeletesAndReturnsHome() {
        let app = launchUITestApp(fixture: "standard")
        let firstRecipeID = "recipe-library-card-10000000-0000-0000-0000-000000000001"
        app.buttons[firstRecipeID].tap()
        XCTAssertTrue(app.buttons["recipe-detail-more"].waitForExistence(timeout: 2))

        app.buttons["recipe-detail-more"].tap()
        app.buttons["recipe-detail-delete"].tap()
        XCTAssertTrue(app.staticTexts["删除这份食谱？"].waitForExistence(timeout: 2))
        let cancelDeletion = app.buttons["recipe-detail-delete-cancel"]
        XCTAssertTrue(cancelDeletion.waitForExistence(timeout: 2))
        cancelDeletion.tap()
        XCTAssertTrue(app.buttons["recipe-detail-more"].exists)

        app.buttons["recipe-detail-more"].tap()
        app.buttons["recipe-detail-delete"].tap()
        let confirmDeletion = app.buttons["recipe-detail-delete-confirm"]
        XCTAssertTrue(confirmDeletion.waitForExistence(timeout: 2))
        confirmDeletion.firstMatch.tap()

        let homeTab = app.buttons["app-section-home"]
        XCTAssertTrue(homeTab.waitForExistence(timeout: 2))
        XCTAssertTrue(homeTab.isSelected)
        XCTAssertFalse(app.buttons[firstRecipeID].exists)
    }

    @MainActor
    func testRecipeLibraryEmptyAndReadFailureFixtures() {
        let empty = launchUITestApp(fixture: "empty")
        XCTAssertTrue(empty.staticTexts["还没有食谱"].waitForExistence(timeout: 5))
        empty.terminate()

        let failed = launchUITestApp(fixture: "error")
        XCTAssertTrue(failed.staticTexts["还没有食谱"].waitForExistence(timeout: 5))
        XCTAssertFalse(failed.staticTexts["暂时读不到食谱"].exists)
        failed.buttons["app-section-cookingList"].tap()
        XCTAssertTrue(failed.staticTexts["锅还是空的"].waitForExistence(timeout: 5))
        XCTAssertFalse(failed.staticTexts["备餐暂不可用"].exists)
    }

    @MainActor
    func testRecipeSaveFailureKeepsEditableDraftOpen() {
        let app = launchUITestApp(fixture: "persistence-failure")
        app.buttons["context-action-recipe-entry"].tap()
        enterRecipeSource(in: app)
        app.buttons["recipe-entry-generate"].tap()
        let name = app.textFields["recipe-entry-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 3))
        replaceText(in: name, with: "保存失败仍保留")
        app.buttons["recipe-entry-confirm"].tap()

        XCTAssertTrue(element("recipe-entry-save-error", in: app).waitForExistence(timeout: 2))
        XCTAssertTrue(name.exists)
        XCTAssertEqual(name.value as? String, "保存失败仍保留")
        XCTAssertTrue(element("recipe-entry-screen", in: app).exists)
    }

    @MainActor
    func testRecipeEntryRetriesAfterFailure() {
        let app = launchUITestApp(fixture: "failure")
        app.buttons["context-action-recipe-entry"].tap()
        enterRecipeSource(in: app)
        app.buttons["recipe-entry-generate"].tap()

        XCTAssertTrue(element("recipe-entry-error", in: app).waitForExistence(timeout: 3))
        app.buttons["recipe-entry-retry"].tap()
        XCTAssertTrue(app.textFields["recipe-entry-name"].waitForExistence(timeout: 3))
    }

    @MainActor
    func testRecipeEntryCancelsSlowGeneration() {
        let app = launchUITestApp(fixture: "slow")
        app.buttons["context-action-recipe-entry"].tap()
        enterRecipeSource(in: app)
        app.buttons["recipe-entry-generate"].tap()

        XCTAssertTrue(app.buttons["recipe-entry-cancel-generation"].waitForExistence(timeout: 2))
        app.buttons["recipe-entry-cancel-generation"].tap()
        XCTAssertTrue(app.buttons["recipe-entry-generate"].waitForExistence(timeout: 2))
        XCTAssertFalse(app.textFields["recipe-entry-name"].exists)
    }

    @MainActor
    func testRecipeEntryFromCookingListClosesWithoutAddingHomeRecipe() {
        let app = launchUITestApp(fixture: "success")
        XCTAssertTrue(app.buttons["app-section-cookingList"].waitForExistence(timeout: 5))
        app.buttons["app-section-cookingList"].tap()
        XCTAssertTrue(element("section-cookingList", in: app).waitForExistence(timeout: 2))

        app.buttons["context-action-recipe-entry"].tap()
        enterRecipeSource(in: app)
        app.buttons["recipe-entry-generate"].tap()
        XCTAssertTrue(app.textFields["recipe-entry-name"].waitForExistence(timeout: 3))
        app.buttons["recipe-entry-close"].tap()

        app.buttons["app-section-home"].tap()
        XCTAssertTrue(element("section-home", in: app).waitForExistence(timeout: 2))
        XCTAssertFalse(element("home-recipe-title-0", in: app).exists)
    }

    @MainActor
    func testDebugLaunchArgumentShowsDesignSystemGallery() {
        let app = XCUIApplication()
        app.launchArguments = ["--design-system-gallery"]
        app.launch()

        XCTAssertTrue(
            app.scrollViews["design-system-gallery"].waitForExistence(timeout: 5),
            "Debug 启动参数应直接打开 Design System Gallery"
        )
        XCTAssertFalse(app.otherElements["root-view"].exists)
    }

    @MainActor
    func testSemanticIconExposesLocalizedAccessibilityLabel() {
        let app = XCUIApplication()
        app.launchArguments = [
            "--design-system-gallery",
            "-AppleLanguages", "(zh-Hans)",
            "-AppleLocale", "zh_CN",
        ]
        app.launch()

        let gallery = app.scrollViews["design-system-gallery"]
        XCTAssertTrue(gallery.waitForExistence(timeout: 5))

        let backIcon = app.images["返回"]
        XCTAssertTrue(
            scroll(gallery, untilHittable: backIcon),
            "语义图标应向 VoiceOver 提供本地化 label"
        )
    }

    @MainActor
    func testSharedComponentsExposeSemanticsAndInteractions() {
        let app = XCUIApplication()
        app.launchArguments = [
            "--design-system-gallery",
            "-AppleLanguages", "(zh-Hans)",
            "-AppleLocale", "zh_CN",
        ]
        app.launch()

        let gallery = app.scrollViews["design-system-gallery"]
        XCTAssertTrue(gallery.waitForExistence(timeout: 5))

        let backButton = app.buttons["返回"].firstMatch
        XCTAssertTrue(scroll(gallery, untilHittable: backButton))
        XCTAssertGreaterThanOrEqual(backButton.frame.width, 44)
        XCTAssertGreaterThanOrEqual(backButton.frame.height, 44)

        let favorites = app.buttons["收藏"]
        XCTAssertTrue(scroll(gallery, untilHittable: favorites))
        favorites.tap()
        let selected = expectation(
            for: NSPredicate(format: "isSelected == true"),
            evaluatedWith: favorites
        )
        wait(for: [selected], timeout: 2)

        let haptics = app.switches["触感反馈"]
        XCTAssertTrue(scroll(gallery, untilHittable: haptics))
        XCTAssertEqual(haptics.value as? String, "1")
    }

    @MainActor
    private func scroll(
        _ scrollView: XCUIElement,
        untilHittable element: XCUIElement,
        maxSwipes: Int = 12
    ) -> Bool {
        for _ in 0..<maxSwipes {
            if element.exists, element.isHittable {
                return true
            }
            scrollView.swipeUp()
        }
        return element.exists && element.isHittable
    }

    @MainActor
    private func scrollBack(_ scrollView: XCUIElement, untilHittable element: XCUIElement, maxSwipes: Int) -> Bool {
        for _ in 0..<maxSwipes {
            if element.exists, element.isHittable { return true }
            scrollView.swipeDown()
        }
        return element.exists && element.isHittable
    }

    @MainActor
    private func centerForScreenshot(_ target: XCUIElement, in app: XCUIApplication) {
        // 仅调整证据截图的位置，功能断言仍使用真实元素与无障碍值。
        for _ in 0..<3 {
            guard target.frame.midY > app.frame.height * 0.6 else { break }
            let scrollView = app.scrollViews.firstMatch
            let start = scrollView.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.75))
            let end = scrollView.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.45))
            start.press(forDuration: 0.05, thenDragTo: end)
        }
    }

    @MainActor
    private func attachScreenshot(_ name: String, from app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    private func assertCookingListCount(_ count: Int, in app: XCUIApplication) {
        let button = app.buttons["recipe-detail-add-to-cooking-list"]
        let updated = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", count == 0 ? "" : String(count)),
            object: button
        )
        XCTAssertEqual(XCTWaiter.wait(for: [updated], timeout: 4), .completed)
        XCTAssertTrue(app.buttons["recipe-detail-add-to-cooking-list"].isEnabled)
    }

    @MainActor
    private func launchUITestApp(
        fixture: String = "empty",
        resetsStore: Bool = true,
        resetsPreferences: Bool = true,
        initialSection: String? = "home",
        settingsSyncFixture: Bool = false,
        photoSample: String? = nil,
        photoSubjectDirectory: String? = nil,
        photoUsesLiveVision: Bool = false,
        appearance: String? = nil,
        language: String? = nil,
        contentSizeCategory: String? = nil,
        photoExtractionFails: Bool = false,
        photoNotPlatable: Bool = false,
        platableAnalysis: Bool = false,
        slowPhotoProcessing: Bool = false,
        slowMealAnalysis: Bool = false,
        recipeMealFailOnce: Bool = false,
        mealFoodLayoutFixture: Bool = false,
        mealDetailFixture: Bool = false,
        balanceIngredients: Bool = false,
        resetMealMicrophoneTip: Bool = false,
        inMemoryTimers: Bool = false,
        recipeDraftFixtures: String? = nil,
        savedRecipeFixture: String? = nil,
        recipeResponses: String? = nil,
        upgradeMode: String? = nil
    ) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "--ui-testing",
            "--fixture", fixture,
            "-AppleLanguages", "(zh-Hans)",
            "-AppleLocale", "zh_CN",
        ]
        if let contentSizeCategory {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", contentSizeCategory]
        }
        if resetsStore {
            app.launchArguments.append("--reset-store")
        }
        if resetsPreferences {
            app.launchArguments.append("--reset-preferences")
        }
        if let initialSection {
            app.launchArguments += ["--section", initialSection]
        }
        if settingsSyncFixture { app.launchArguments.append("--settings-sync-fixture") }
        if slowPhotoProcessing { app.launchArguments.append("--photo-processing-slow") }
        if slowMealAnalysis { app.launchArguments.append("--meal-analysis-slow") }
        if recipeMealFailOnce { app.launchArguments.append("--recipe-meal-fail-once") }
        if mealFoodLayoutFixture { app.launchArguments.append("--meal-food-layout-fixture") }
        if balanceIngredients { app.launchArguments.append("--balance-ingredients") }
        if mealDetailFixture { app.launchArguments.append("--meal-detail-fixture") }
        if resetMealMicrophoneTip { app.launchArguments.append("--reset-meal-microphone-tip") }
        if photoUsesLiveVision { app.launchArguments.append("--photo-use-live-vision") }
        if inMemoryTimers { app.launchArguments.append("--in-memory-timers") }
        if photoExtractionFails {
            app.launchArguments.append("--photo-extraction-failure")
        }
        if photoNotPlatable { app.launchArguments.append("--photo-not-platable") }
        if platableAnalysis { app.launchArguments.append("--platable-analysis-true") }
        if let appearance { app.launchArguments += ["-app.preferences.appearance", appearance] }
        if let language { app.launchArguments += ["-app.preferences.language", language] }
        app.launchEnvironment["TEST_RECIPE_DRAFT_FIXTURES"] = recipeDraftFixtures
        app.launchEnvironment["TEST_RECIPE_SAVED_FIXTURE"] = savedRecipeFixture
        app.launchEnvironment["TEST_RECIPE_RESPONSES"] = recipeResponses
        app.launchEnvironment["TEST_PHOTO_SAMPLE"] = photoSample
        app.launchEnvironment["TEST_PHOTO_SUBJECT_DIRECTORY"] = photoSubjectDirectory
        app.launch()
        return app
    }

    @MainActor
    private func enterRecipeSource(in app: XCUIApplication) {
        let source = app.textViews["recipe-entry-source"]
        XCTAssertTrue(source.waitForExistence(timeout: 2))
        source.tap()
        source.typeText("Tomatoes 2, eggs 3, scramble separately and combine with salt.")
    }

    @MainActor
    private func replaceText(in element: XCUIElement, with value: String) {
        element.tap()
        let currentValue = element.value as? String ?? ""
        let deletion = String(repeating: XCUIKeyboardKey.delete.rawValue, count: currentValue.count)
        element.typeText(deletion + value)
    }

    @MainActor
    private func openSettings(in app: XCUIApplication) {
        let logo = app.buttons["home-settings"]
        XCTAssertTrue(logo.waitForExistence(timeout: 5))
        XCTAssertTrue(logo.wait(for: \.isHittable, toEqual: true, timeout: 5))
        logo.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()

        XCTAssertTrue(element("settings-screen", in: app).waitForExistence(timeout: 5))
    }

    @MainActor
    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }
}


extension AppFlowUITests {
    @MainActor
    func testWeeklyCalendarSelectionAndPaging() {
        let app = XCUIApplication()
        app.launchArguments = ["--design-system-gallery", "-AppleLanguages", "(en)"]
        app.launch()
        let wednesday = app.buttons["weekly-calendar-day-2026-10-28"]
        XCTAssertTrue(wednesday.waitForExistence(timeout: 5))
        XCTAssertTrue(wednesday.isSelected)
        attachScreenshot("weekly-calendar-en-light", from: app)
        let thursday = app.buttons["weekly-calendar-day-2026-10-29"]
        thursday.tap()
        XCTAssertTrue(thursday.isSelected)
        thursday.tap()
        XCTAssertTrue(thursday.isSelected)
        let strip = app.otherElements["weekly-calendar-strip"]
        strip.swipeLeft()
        let nextThursday = app.buttons["weekly-calendar-day-2026-11-5"]
        XCTAssertTrue(nextThursday.waitForExistence(timeout: 5))
        XCTAssertTrue(nextThursday.isSelected)
        strip.swipeRight()
        XCTAssertTrue(thursday.waitForExistence(timeout: 5))
        XCTAssertTrue(thursday.isSelected)
        app.buttons["weekly-calendar-today"].tap()
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        let today = app.buttons["weekly-calendar-day-\(parts.year!)-\(parts.month!)-\(parts.day!)"]
        XCTAssertTrue(today.waitForExistence(timeout: 5))
        XCTAssertTrue(today.isSelected)
    }
}


extension AppFlowUITests {
    @MainActor
    func testWeeklyCalendarLargeChineseAndCancelledDrag() {
        let app = XCUIApplication()
        app.launchArguments = ["--design-system-gallery", "-AppleLanguages", "(zh-Hans)",
                               "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        let wednesday = app.buttons["weekly-calendar-day-2026-10-28"]
        let gallery = app.scrollViews["design-system-gallery"]
        XCTAssertTrue(wednesday.waitForExistence(timeout: 5))
        XCTAssertTrue(scroll(gallery, untilHittable: wednesday))
        let strip = app.otherElements["weekly-calendar-strip"]
        let start = strip.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let end = strip.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.5))
        start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
        XCTAssertTrue(wednesday.isSelected)
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "weekly-calendar-day-")).count, 7)
        attachScreenshot("weekly-calendar-zh-large", from: app)
    }
}


extension AppFlowUITests {
    @MainActor
    func testCalendarPinsWeekAndKeepsItPinnedWhenDateChanges() {
        let app = launchUITestApp(initialSection: "calendar")
        let title = app.buttons["app-section-calendar"]
        let scrollView = app.scrollViews["meal-archive-canvas"]
        let strip = app.otherElements["weekly-calendar-strip"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertTrue(strip.waitForExistence(timeout: 5))
        let initialY = strip.frame.minY
        scrollView.swipeUp()
        XCTAssertFalse(title.isHittable)
        let pinnedY = strip.frame.minY
        XCTAssertLessThan(pinnedY, initialY)

        strip.swipeRight()
        let days = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "weekly-calendar-day-"))
        let other = days.allElementsBoundByIndex.first { $0.isEnabled && !$0.isSelected }
        XCTAssertNotNil(other)
        other?.tap()
        XCTAssertTrue(other?.isSelected == true)
        XCTAssertEqual(strip.frame.minY, pinnedY, accuracy: 2)
        scrollView.swipeDown()
        XCTAssertTrue(title.isHittable)
        XCTAssertEqual(strip.frame.minY, initialY, accuracy: 2)
    }

    @MainActor
    func testCalendarPageKeepsDateAcrossSections() {
        let app = launchUITestApp(initialSection: "calendar")
        XCTAssertTrue(app.buttons["app-section-calendar"].waitForExistence(timeout: 5))
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        let todayID = "weekly-calendar-day-\(parts.year!)-\(parts.month!)-\(parts.day!)"
        XCTAssertTrue(app.buttons[todayID].isSelected)
        let days = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "weekly-calendar-day-"))
        XCTAssertEqual(days.count, 7)
        for day in days.allElementsBoundByIndex where day.identifier != todayID {
            let values = day.identifier.replacingOccurrences(of: "weekly-calendar-day-", with: "").split(separator: "-").compactMap { Int($0) }
            let date = Calendar.current.date(from: DateComponents(year: values[0], month: values[1], day: values[2]))!
            if date > Calendar.current.startOfDay(for: Date()) { XCTAssertFalse(day.isEnabled) }
        }
        let strip = app.otherElements["weekly-calendar-strip"]
        strip.swipeRight()
        let historicalDays = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "weekly-calendar-day-"))
        let other = historicalDays.allElementsBoundByIndex.first { !$0.isSelected }!
        let selectedID = other.identifier
        other.tap()
        XCTAssertTrue(app.buttons[selectedID].isSelected)
        XCTAssertFalse(app.staticTexts["calendar-selected-date"].exists)
        app.buttons["app-section-home"].tap()
        app.buttons["app-section-calendar"].tap()
        XCTAssertTrue(app.buttons[selectedID].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons[selectedID].isSelected)
        XCTAssertFalse(app.staticTexts["calendar-selected-date"].exists)
        XCTAssertFalse(app.buttons["weekly-calendar-today"].exists)
        let todayButton = app.buttons["calendar-return-today"]
        let captureButton = app.buttons["context-action-meal-capture"]
        XCTAssertTrue(todayButton.waitForExistence(timeout: 5))
        strip.swipeLeft()
        XCTAssertFalse(todayButton.exists)
        let selectedCurrentDay = days.allElementsBoundByIndex.first { $0.isSelected }!.identifier
        strip.swipeLeft()
        XCTAssertTrue(app.buttons[selectedCurrentDay].isSelected)
        XCTAssertFalse(todayButton.exists)
        strip.swipeRight()
        strip.swipeRight()
        XCTAssertTrue(todayButton.waitForExistence(timeout: 5))
        XCTAssertLessThan(todayButton.frame.maxY, captureButton.frame.minY)
        let dateSticker = element("meal-pegboard-date-sticker", in: app)
        XCTAssertEqual(todayButton.label, "回到今日")
        XCTAssertGreaterThan(todayButton.frame.minX, dateSticker.frame.maxX)
        XCTAssertEqual(todayButton.frame.midY, dateSticker.frame.midY, accuracy: 2)
        todayButton.tap()
        XCTAssertTrue(app.buttons[todayID].isSelected)
        XCTAssertFalse(todayButton.exists)
        attachScreenshot("calendar-page-weekly-strip", from: app)
    }
}

extension AppFlowUITests {
    @MainActor
    func testShellCaptureTextureMovesWithinTwoSeconds() async throws {
        let app = launchUITestApp(initialSection: "calendar")
        let button = app.buttons["context-action-meal-capture"]
        XCTAssertTrue(button.waitForExistence(timeout: 5))

        func samples(_ screenshot: XCUIScreenshot) throws -> [UInt8] {
            let image = try XCTUnwrap(screenshot.image.cgImage)
            var pixels = [UInt8](repeating: 0, count: 32 * 32 * 4)
            try pixels.withUnsafeMutableBytes { bytes in
                let context = try XCTUnwrap(CGContext(
                    data: bytes.baseAddress, width: 32, height: 32,
                    bitsPerComponent: 8, bytesPerRow: 32 * 4,
                    space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                ))
                // 只比较按钮内部，排除固定边框、投影和背景。
                context.draw(image, in: CGRect(x: -16, y: -16, width: 64, height: 64))
            }
            return pixels
        }

        // 等待入口动画结束，再按两秒观察窗口测量真实画面变化。
        try await Task.sleep(for: .seconds(1))
        let first = button.screenshot()
        try await Task.sleep(for: .seconds(2))
        let second = button.screenshot()
        for (name, shot) in [("shell-flow-start", first), ("shell-flow-two-seconds", second)] {
            let attachment = XCTAttachment(screenshot: shot)
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        let a = try samples(first)
        let b = try samples(second)
        let indices = a.indices.filter { $0 % 4 != 3 }
        let difference = indices.reduce(0.0) { $0 + abs(Double(a[$1]) - Double(b[$1])) }
            / Double(indices.count)
        XCTAssertGreaterThan(difference, 4, "两秒内纹理变化过弱，平均 RGB 差值：\(difference)/255")
    }
}
