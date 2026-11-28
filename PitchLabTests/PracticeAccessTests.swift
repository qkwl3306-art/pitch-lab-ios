import XCTest
@testable import PitchLab

final class PracticeAccessTests: XCTestCase {
    func testEvaluationAlwaysAllowsPractice() {
        let now = Date(timeIntervalSince1970: 1_780_000_000)
        let trialStarts: [Date?] = [
            nil,
            now.addingTimeInterval(-8 * 24 * 60 * 60),
            now.addingTimeInterval(-7 * 24 * 60 * 60),
            now.addingTimeInterval(-1),
            now,
            now.addingTimeInterval(1)
        ]

        for trialStarted in trialStarts {
            for purchased in [false, true] {
                let access = PracticeAccess.evaluate(trialStarted: trialStarted, purchased: purchased, now: now)
                XCTAssertEqual(access, .unlocked)
                XCTAssertTrue(access.allowsPractice)
            }
        }
    }

    @MainActor
    func testStoreAlwaysAllowsPractice() async {
        let store = PracticeAccessStore()
        XCTAssertEqual(store.access, .unlocked)
        XCTAssertTrue(store.access.allowsPractice)
        await store.run()
        store.updateAccess()
        XCTAssertEqual(store.access, .unlocked)
        XCTAssertTrue(store.access.allowsPractice)
    }
}
