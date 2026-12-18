import Foundation

public enum InterfaceLanguage: String, Sendable {
    case system
    case english = "en"
    case simplifiedChinese = "zh-Hans"

    public static let preferenceKey = "interfaceLanguage"

    public static var current: Self {
        UserDefaults.standard.string(forKey: preferenceKey).flatMap(Self.init(rawValue:)) ?? .system
    }

    func resolved(preferences: [String]) -> Self {
        guard self == .system else { return self }
        for preference in preferences {
            switch Locale.Language(identifier: preference).languageCode {
            case "zh": return .simplifiedChinese
            case "en": return .english
            default: continue
            }
        }
        return .english
    }

    // Packaged builds put SwiftPM bundles in Contents/Resources, while swift test
    // and swift run have the bundle alongside the executable.
    private static let resources = Bundle.main.url(forResource: "MistWall_WallpaperCore", withExtension: "bundle")
        .flatMap(Bundle.init(url:)) ?? Bundle.module

    private static let chineseBundle: Bundle = {
        let name = resources.localizations.first { $0.lowercased() == "zh-hans" } ?? "zh-Hans"
        return resources.url(forResource: name, withExtension: "lproj").flatMap(Bundle.init(url:)) ?? resources
    }()
    private static let englishBundle = resources.url(forResource: "en", withExtension: "lproj")
        .flatMap(Bundle.init(url:)) ?? resources
    private static let preferred = Self.system.resolved(preferences: Locale.preferredLanguages)

    var bundle: Bundle {
        let language = self == .system ? Self.preferred : self
        return language == .simplifiedChinese ? Self.chineseBundle : Self.englishBundle
    }

    public func text(_ value: String.LocalizationValue) -> String {
        String(localized: value, bundle: bundle)
    }
}
