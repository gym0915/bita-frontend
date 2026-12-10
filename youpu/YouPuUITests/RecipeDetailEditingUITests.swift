/**
 * [INPUT]: 依赖标准食谱样本和步骤用量胶囊。
 * [OUTPUT]: 验证单条用量编辑与详情刷新。
 * [POS]: 食谱详情用量编辑的界面测试。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import XCTest

final class RecipeDetailEditingUITests: XCTestCase {
    @MainActor
    func testEditUsageFromStep() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--fixture", "standard", "--reset-store", "--reset-preferences", "--section", "home", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let card = app.buttons["recipe-library-card-10000000-0000-0000-0000-000000000001"]
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        card.tap()
        let menu = app.buttons["recipe-detail-more"]
        XCTAssertTrue(menu.waitForExistence(timeout: 10))
        menu.tap()
        XCTAssertFalse(app.buttons["编辑"].exists)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let usage = app.links.matching(NSPredicate(format: "label CONTAINS '400'")).firstMatch
        for _ in 0..<6 where !usage.isHittable { app.swipeUp() }
        XCTAssertTrue(usage.waitForExistence(timeout: 5))
        usage.tap()
        let quantity = app.textFields["recipe-edit-quantity"]
        XCTAssertTrue(quantity.waitForExistence(timeout: 5))
        app.buttons["recipe-edit-increase"].tap()
        XCTAssertEqual(quantity.value as? String, "400.5")
        app.buttons["保存"].tap()
        XCTAssertFalse(quantity.waitForExistence(timeout: 2))
        let updated = app.links.matching(NSPredicate(format: "label CONTAINS '400.5'")).firstMatch
        XCTAssertTrue(updated.waitForExistence(timeout: 5))
        app.swipeDown()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '400.5' AND label CONTAINS 'g'")).firstMatch.waitForExistence(timeout: 5))
    }
}
