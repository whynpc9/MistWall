import Foundation
import Observation
import WallpaperCore

@MainActor @Observable final class Localization {
    static let shared = Localization()

    var language = InterfaceLanguage.current {
        didSet {
            UserDefaults.standard.set(language.rawValue, forKey: InterfaceLanguage.preferenceKey)
            onChange?()
        }
    }

    @ObservationIgnored var onChange: (() -> Void)?
}

// Reading the observable preference here also refreshes nested SwiftUI views
// that use computed display names, status messages, or accessibility labels.
@MainActor func localized(_ value: String.LocalizationValue) -> String {
    Localization.shared.language.text(value)
}
