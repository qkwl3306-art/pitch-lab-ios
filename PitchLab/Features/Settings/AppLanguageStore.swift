import Combine
import Foundation

enum AppLanguage: String, CaseIterable, Identifiable {
    case zhHans = "zh-Hans"
    case en = "en"
    case system = "system"

    var id: String { rawValue }

    var displayTitle: String {
        switch self {
        case .zhHans: "简体中文"
        case .en: "English"
        case .system: AppLanguageStore.localized("settings.language.system")
        }
    }
}

@MainActor
final class AppLanguageStore: ObservableObject {
    static let shared = AppLanguageStore()
    private nonisolated static let storageKey = "app-language"

    private let defaults: UserDefaults
    private let arguments: [String]

    @Published var selection: AppLanguage {
        didSet { defaults.set(selection.rawValue, forKey: Self.storageKey) }
    }

    init(defaults: UserDefaults = .standard, arguments: [String] = ProcessInfo.processInfo.arguments) {
        self.defaults = defaults
        self.arguments = arguments
        selection = Self.initialSelection(defaults: defaults, arguments: arguments)
    }

    var effectiveLanguageCode: String { Self.languageCode(for: selection, arguments: arguments) }
    var locale: Locale { Locale(identifier: effectiveLanguageCode) }

    nonisolated static func bundle(for code: String) -> Bundle {
        Bundle.main.path(forResource: code, ofType: "lproj").flatMap(Bundle.init(path:)) ?? .main
    }

    nonisolated static func localized(_ key: String) -> String {
        bundle(for: currentCode).localizedString(forKey: key, value: key, table: nil)
    }

    nonisolated static func localizedFormat(_ key: String, _ arguments: CVarArg...) -> String {
        let code = currentCode
        let format = bundle(for: code).localizedString(forKey: key, value: key, table: nil)
        return String(format: format, locale: Locale(identifier: code), arguments: arguments)
    }

    private nonisolated static var currentCode: String {
        let arguments = ProcessInfo.processInfo.arguments
        return languageCode(for: initialSelection(defaults: .standard, arguments: arguments), arguments: arguments)
    }

    private nonisolated static func initialSelection(defaults: UserDefaults, arguments: [String]) -> AppLanguage {
        if let stored = defaults.string(forKey: storageKey).flatMap(AppLanguage.init(rawValue:)) {
            return stored
        }
        return arguments.contains("-AppleLanguages") ? .system : .zhHans
    }

    private nonisolated static func languageCode(for selection: AppLanguage, arguments: [String]) -> String {
        guard selection == .system else { return selection.rawValue }
        let preferred = launchLanguage(in: arguments) ?? Locale.preferredLanguages.first
        return preferred?.lowercased().hasPrefix("en") == true ? AppLanguage.en.rawValue : AppLanguage.zhHans.rawValue
    }

    private nonisolated static func launchLanguage(in arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: "-AppleLanguages"),
              let value = arguments.dropFirst(index + 1).first, !value.hasPrefix("-") else { return nil }
        return value.split { $0.isWhitespace || "(),\"'".contains($0) }.first.map(String.init)
    }
}
