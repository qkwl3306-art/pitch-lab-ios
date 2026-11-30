import CoreGraphics
import Foundation
import XCTest

final class PitchLabUITests: XCTestCase {
    @MainActor
    func testAcademyAssessmentAndSettingsAreAccessibleWithoutPurchase() {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        XCTAssertEqual(app.tabBars.buttons.count, 5)
        let assessment = app.buttons["academy-assessment"]
        XCTAssertTrue(assessment.waitForExistence(timeout: 5))
        app.buttons["support-settings"].tap()
        chooseLanguage("English", in: app)
        XCTAssertTrue(app.tabBars.buttons["Academy"].waitForExistence(timeout: 5))
        XCTAssertEqual(assessment.label, "Start Placement Assessment")

        app.buttons["support-settings"].tap()
        chooseLanguage("Follow System", in: app)
        XCTAssertTrue(app.tabBars.buttons["学院"].waitForExistence(timeout: 5))
        XCTAssertEqual(assessment.label, "开始入学测评")
        assessment.tap()
        XCTAssertTrue(app.buttons["academy-record"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testClosureLabOpensGuidedPractice() {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        app.buttons["闭合实验室"].tap()
        XCTAssertTrue(app.navigationBars["闭合实验室"].waitForExistence(timeout: 5))

        let demo = app.buttons["closure-play-demo"]
        if !demo.isHittable { app.swipeUp() }
        XCTAssertTrue(demo.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["closure-pitch-down"].exists)
        XCTAssertTrue(app.buttons["closure-pitch-up"].exists)
        XCTAssertTrue(app.buttons["academy-record"].exists)
    }

    @MainActor
    func testBreathGymOpensDrillDirectly() {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        app.buttons["呼吸与音准训练"].tap()
        app.buttons["呼吸与 sss 气流"].tap()
        XCTAssertTrue(app.buttons["academy-record"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testExamListRemainsReachableFromEarTrainingTab() {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        app.tabBars.buttons["听音测试"].tap()
        XCTAssertTrue(app.staticTexts["你听到了哪个音？"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["support-settings"].exists)
        app.buttons["academy-quiz-exams"].tap()
        XCTAssertTrue(app.navigationBars["视唱练耳考级"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testPianoOpensAndPlays() {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        app.tabBars.buttons["钢琴"].tap()
        XCTAssertTrue(app.staticTexts["触摸琴键，听见标准音"].waitForExistence(timeout: 5))
        saveScreenshot(app, name: "钢琴")
        app.scrollViews.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)).press(forDuration: 0.3)
        XCTAssertTrue(app.exists)
    }

    @MainActor
    func testQuizOpensAndReplays() {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        app.tabBars.buttons["听音测试"].tap()
        XCTAssertTrue(app.staticTexts["你听到了哪个音？"].waitForExistence(timeout: 5))
        saveScreenshot(app, name: "听音测试")
        app.buttons["再听一次"].tap()
        XCTAssertTrue(app.exists)
    }

    @MainActor
    func testPracticeLibraryOpens() {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        app.tabBars.buttons["练唱"].tap()
        XCTAssertTrue(app.staticTexts["导入乐谱，开始练唱"].waitForExistence(timeout: 5))
        saveScreenshot(app, name: "练唱")
    }

    @MainActor
    func testVocalPhrasePracticeOpensAndChangesPhrase() {
        let app = XCUIApplication()
        app.launchArguments.append("--ui-test-vocal-score")
        app.launchArguments += ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        app.tabBars.buttons["练唱"].tap()
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Vocal UI Test")).firstMatch.tap()
        XCTAssertTrue(app.staticTexts["第一句"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["听示范"].exists)
        let modePicker = app.segmentedControls["self-paced-mode-picker"]
        XCTAssertTrue(modePicker.waitForExistence(timeout: 3))
        XCTAssertTrue(modePicker.buttons["逐音练习"].exists)
        XCTAssertTrue(modePicker.buttons["递进练句"].exists)
        XCTAssertTrue(modePicker.buttons["整句跟唱"].exists)
        XCTAssertTrue(app.buttons["准备好了"].exists)
        XCTAssertTrue(app.scrollViews["self-paced-note-strip"].exists)
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "倒数")).firstMatch.exists)
        saveScreenshot(app, name: "逐句练唱")
        app.buttons["下句"].tap()
        XCTAssertTrue(app.staticTexts["第二句"].waitForExistence(timeout: 3))
    }

    @MainActor
    func testEnglishSingingLibraryStaysAvailableWithoutAccess() {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        app.tabBars.buttons["Singing"].tap()
        XCTAssertTrue(app.staticTexts["Import a Score to Start Singing"].waitForExistence(timeout: 5))
        app.tabBars.buttons["Pitch"].tap()
        XCTAssertTrue(app.buttons["Start Measuring"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.navigationBars["Pitch"].exists)
        app.buttons["support-settings"].tap()
        XCTAssertTrue(languagePicker(in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Send Feedback"].exists)
        app.buttons["support-settings-done"].tap()
    }

    @MainActor
    private func languagePicker(in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "settings-language-picker").firstMatch
    }

    @MainActor
    private func chooseLanguage(_ title: String, in app: XCUIApplication) {
        let picker = languagePicker(in: app)
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        picker.tap()
        let option = app.buttons[title].firstMatch
        XCTAssertTrue(option.waitForExistence(timeout: 5))
        option.tap()
        let dismissed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: picker)
        if XCTWaiter.wait(for: [dismissed], timeout: 2) != .completed {
            let done = app.buttons["support-settings-done"]
            if done.waitForExistence(timeout: 2) && done.isHittable {
                done.tap()
            }
            let finalDismissed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: picker)
            XCTAssertEqual(XCTWaiter.wait(for: [finalDismissed], timeout: 5), .completed)
        }
    }

    @MainActor
    private func saveScreenshot(_ app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    func testContinuousPracticeModeRetryAndPhraseContext() {
        let app = XCUIApplication()
        app.launchArguments += ["--ui-test-vocal-score", "--ui-test-practice-capture"]
        app.launchArguments += ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        app.tabBars.buttons["练唱"].tap()
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Vocal UI Test")).firstMatch.tap()
        app.buttons["准备好了"].tap()
        XCTAssertTrue(app.staticTexts["持续识别中"].waitForExistence(timeout: 3))
        XCTAssertEqual(app.staticTexts["practice-target-note"].label, "C4")
        app.segmentedControls["self-paced-mode-picker"].buttons["整句跟唱"].tap()
        XCTAssertFalse(app.buttons["下一个音"].exists)
        app.buttons["跳过"].tap()
        XCTAssertEqual(app.staticTexts["practice-target-note"].label, "D4")
        app.buttons["跳过"].tap()
        XCTAssertTrue(app.buttons["准备好了"].exists)
        app.buttons["准备好了"].tap()
        XCTAssertEqual(app.staticTexts["practice-target-note"].label, "C4")
        app.buttons["跳过"].tap()
        app.buttons["跳过"].tap()
        app.buttons["停止"].tap()
        XCTAssertFalse(app.staticTexts["practice-target-note"].exists)
        app.buttons["重练"].firstMatch.tap()
        XCTAssertEqual(app.staticTexts["practice-target-note"].label, "C4")
        saveScreenshot(app, name: "持续补练")
        app.buttons["下句"].tap()
        XCTAssertFalse(app.staticTexts["practice-target-note"].exists)
        app.buttons["准备好了"].tap()
        XCTAssertEqual(app.staticTexts["practice-target-note"].label, "E4")
        app.buttons["停止"].tap()
    }

}
