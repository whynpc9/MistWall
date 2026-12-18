import Foundation
import Testing
@testable import MistWall
@testable import WallpaperCore

@Test func languageSelectionUsesFirstSupportedPreference() {
    #expect(InterfaceLanguage.system.resolved(preferences: ["ja", "zh-Hans-CN", "en"]) == .simplifiedChinese)
    #expect(InterfaceLanguage.system.resolved(preferences: ["zh-TW", "en"]) == .simplifiedChinese)
    #expect(InterfaceLanguage.system.resolved(preferences: ["en-GB", "zh"]) == .english)
    #expect(InterfaceLanguage.system.resolved(preferences: ["de"]) == .english)
    #expect(InterfaceLanguage.english.resolved(preferences: ["zh"]) == .english)
    #expect(InterfaceLanguage.simplifiedChinese.resolved(preferences: ["en"]) == .simplifiedChinese)
}

@Test func languageBundlesRenderInterpolatedLabels() {
    let en = InterfaceLanguage.english
    let zh = InterfaceLanguage.simplifiedChinese
    #expect(en.text("Settings") == "Settings")
    #expect(zh.text("Settings") == "设置")
    #expect(zh.text("Displays · \(3)") == "显示器 · 3")
    #expect(zh.text("Creating copy · \(42)%") == "正在生成副本 42%")
    let name = "夜景 100%.mov"
    #expect(en.text("Current: \(name)") == "Current: 夜景 100%.mov")
    #expect(zh.text("Current: \(name)") == "当前：夜景 100%.mov")
    #expect(zh.text("\(name) · \(2) in rotation · \("随机") · \("唤醒时切")") == "轮播 夜景 100%.mov · 2 支 · 随机 · 唤醒时切")
}

@Test func localizedTablesHaveMatchingKeysAndPlaceholders() throws {
    let resources = URL(filePath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appending(path: "Resources")
    func table(_ url: URL) throws -> [String: String] {
        let data = try Data(contentsOf: url)
        let plist = try PropertyListSerialization.propertyList(from: data, format: nil)
        return try #require(plist as? [String: String])
    }
    func placeholders(_ text: String) -> [String] {
        text.matches(of: /%(@|lld|%|\.[01]f)|\$\{applicationName\}/).map { String($0.output.0) }
    }
    let appTables = ["AppShortcuts", "Localizable", "InfoPlist"].map { name in
        (resources.appending(path: "en.lproj/\(name).strings"),
         resources.appending(path: "zh-Hans.lproj/\(name).strings"))
    }
    let ui = (InterfaceLanguage.english.bundle.bundleURL.appending(path: "Localizable.strings"),
              InterfaceLanguage.simplifiedChinese.bundle.bundleURL.appending(path: "Localizable.strings"))
    for (english, chinese) in appTables + [ui] {
        let en = try table(english)
        let zh = try table(chinese)
        #expect(!en.isEmpty)
        #expect(en.keys == zh.keys)
        for (key, value) in en {
            let translation = try #require(zh[key])
            #expect(!translation.isEmpty)
            #expect(placeholders(value) == placeholders(translation), "Format mismatch for \(key)")
        }
    }
}

@Test @MainActor func translatedTitlesKeepLegacySettingsValues() throws {
    let decoder = JSONDecoder()
    #expect(try decoder.decode(Sizing.self, from: Data(#""适应""#.utf8)) == .fit)
    #expect(try decoder.decode(EconomyPreset.self, from: Data(#""均衡默认""#.utf8)) == .balanced)
    #expect(try decoder.decode(MultiScreenSyncMode.self, from: Data(#""联动同切""#.utf8)) == .linkedAdvance)
    #expect(Sizing.fit.title == localized("Fit"))
    #expect(PauseReason.battery.title == localized("On battery"))
    #expect(EconomyPreset.balanced.title == localized("Balanced"))
    #expect(MultiScreenSyncMode.linkedAdvance.title == localized("Linked Advance"))
    #expect(Source.file(URL(filePath: "/tmp/视频 1.mov")).label == "视频 1.mov")
}
