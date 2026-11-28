import XCTest
@testable import PitchLab

final class AppLanguageStoreTests: XCTestCase {
    @MainActor
    func testNormalLaunchDefaultsToSimplifiedChinese() {
        let defaults = isolatedDefaults()
        let store = AppLanguageStore(defaults: defaults, arguments: [])

        XCTAssertEqual(store.selection, .zhHans)
        XCTAssertEqual(store.effectiveLanguageCode, "zh-Hans")
        XCTAssertEqual(store.locale, Locale(identifier: "zh-Hans"))
        XCTAssertNil(defaults.string(forKey: "app-language"))
    }

    @MainActor
    func testAppleLanguagesLaunchArgumentsDefaultToFollowingSystem() {
        let defaults = isolatedDefaults()
        for code in ["en", "zh-Hans"] {
            let store = AppLanguageStore(defaults: defaults, arguments: ["-AppleLanguages", "(\(code))"])
            XCTAssertEqual(store.selection, .system)
            XCTAssertEqual(store.effectiveLanguageCode, code)
            XCTAssertEqual(store.locale, Locale(identifier: code))
        }

        let regionalEnglish = AppLanguageStore(defaults: defaults, arguments: ["-AppleLanguages", "(en-US, zh-Hans)"])
        XCTAssertEqual(regionalEnglish.effectiveLanguageCode, "en")
    }

    @MainActor
    func testSelectionsPersistAndResolveTheirOwnBundles() {
        let defaults = isolatedDefaults()
        let arguments = ["-AppleLanguages", "(en)"]
        let store = AppLanguageStore(defaults: defaults, arguments: arguments)

        for (language, academy, system) in [
            (AppLanguage.en, "Academy", "Follow System"),
            (AppLanguage.zhHans, "学院", "跟随系统")
        ] {
            store.selection = language
            XCTAssertEqual(defaults.string(forKey: "app-language"), language.rawValue)
            XCTAssertEqual(store.effectiveLanguageCode, language.rawValue)
            XCTAssertEqual(store.locale, Locale(identifier: language.rawValue))
            XCTAssertEqual(AppLanguageStore(defaults: defaults, arguments: arguments).selection, language)

            let bundle = AppLanguageStore.bundle(for: store.effectiveLanguageCode)
            XCTAssertEqual(bundle.bundleURL.lastPathComponent, "\(language.rawValue).lproj")
            XCTAssertEqual(bundle.localizedString(forKey: "学院", value: nil, table: nil), academy)
            XCTAssertEqual(bundle.localizedString(forKey: "settings.language.system", value: nil, table: nil), system)
        }

        store.selection = .system
        XCTAssertEqual(AppLanguageStore(defaults: defaults, arguments: arguments).selection, .system)
        XCTAssertEqual(store.effectiveLanguageCode, "en")
    }

    @MainActor
    func testInvalidPersistedSelectionFallsBackToLaunchLanguage() {
        let defaults = isolatedDefaults()
        defaults.set("invalid", forKey: "app-language")

        let store = AppLanguageStore(defaults: defaults, arguments: ["-AppleLanguages", "(fr-FR, en)"])
        XCTAssertEqual(store.selection, .system)
        XCTAssertEqual(store.effectiveLanguageCode, "zh-Hans")
    }

    func testProgrammaticStringsFollowTheCurrentSelection() throws {
        let defaults = UserDefaults.standard
        let key = "app-language"
        let original = defaults.object(forKey: key)
        defer { defaults.set(original, forKey: key) }

        defaults.set("en", forKey: key)
        let level = AcademyCurriculum.levels[0]
        let question = AcademyCurriculum.assessmentQuestions[0]
        XCTAssertEqual(level.title, "First steps")
        XCTAssertEqual(question.options, ["Higher", "Lower", "Same"])
        XCTAssertEqual(AppLanguage.system.displayTitle, "Follow System")
        XCTAssertEqual(AppLanguageStore.localizedFormat("%lld 分钟", 3), "3 min")

        let photo = StoredScore(id: UUID(), name: "Score Photo", fileName: "score.jpg",
                                kind: .image, notes: [], defaultName: .photo)
        let savedPhoto = try JSONDecoder().decode(StoredScore.self, from: JSONEncoder().encode(photo))
        XCTAssertEqual(savedPhoto.displayName, "Score Photo")

        defaults.set("zh-Hans", forKey: key)
        XCTAssertEqual(level.title, "零基础入门")
        XCTAssertEqual(question.options, ["更高", "更低", "相同"])
        XCTAssertEqual(AppLanguage.system.displayTitle, "跟随系统")
        XCTAssertEqual(AppLanguageStore.localizedFormat("%lld 分钟", 3), "3 分钟")
        XCTAssertEqual(savedPhoto.displayName, "照片乐谱")
    }

    private func isolatedDefaults() -> UserDefaults {
        let suite = "PitchLabTests.AppLanguage.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }
}
