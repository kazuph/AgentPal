import XCTest
@testable import AgentPalCore

final class LocalizationTests: XCTestCase {
    func testSystemLanguageResolution() {
        XCTAssertEqual(AppLanguage.system.resolved(preferredLanguages: ["ja-JP", "en-US"]), .japanese)
        XCTAssertEqual(AppLanguage.system.resolved(preferredLanguages: ["ja"]), .japanese)
        XCTAssertEqual(AppLanguage.system.resolved(preferredLanguages: ["JA-JP"]), .japanese)
        XCTAssertEqual(AppLanguage.system.resolved(preferredLanguages: ["en-US", "ja-JP"]), .english)
        XCTAssertEqual(AppLanguage.system.resolved(preferredLanguages: ["fr-FR"]), .english)
        XCTAssertEqual(AppLanguage.system.resolved(preferredLanguages: []), .english)
    }

    func testExplicitLanguageOverridesIgnorePreferredLanguages() {
        XCTAssertEqual(AppLanguage.japanese.resolved(preferredLanguages: ["en-US"]), .japanese)
        XCTAssertEqual(AppLanguage.english.resolved(preferredLanguages: ["ja-JP"]), .english)
    }

    func testJapaneseAndEnglishStringsArePopulatedAndDistinct() {
        let japanese = AppStrings(language: .japanese)
        let english = AppStrings(language: .english)

        XCTAssertEqual(japanese.languageMenuTitle, "言語 / Language")
        XCTAssertEqual(english.languageMenuTitle, "言語 / Language")

        let pairs: [(String, String)] = [
            (japanese.sectionUsage, english.sectionUsage),
            (japanese.sectionDesktop, english.sectionDesktop),
            (japanese.sectionPal, english.sectionPal),
            (japanese.sectionPreferences, english.sectionPreferences),
            (japanese.hidePal, english.hidePal),
            (japanese.showPal, english.showPal),
            (japanese.refreshNow, english.refreshNow),
            (japanese.alwaysOnTop, english.alwaysOnTop),
            (japanese.usageDisplayStyle, english.usageDisplayStyle),
            (japanese.usageModeBars, english.usageModeBars),
            (japanese.usageModeLabeled, english.usageModeLabeled),
            (japanese.usageModeRings, english.usageModeRings),
            (japanese.usageModeOff, english.usageModeOff),
            (japanese.character, english.character),
            (japanese.size, english.size),
            (japanese.sizeSmall, english.sizeSmall),
            (japanese.sizeMedium, english.sizeMedium),
            (japanese.sizeLarge, english.sizeLarge),
            (japanese.launchAtLogin, english.launchAtLogin),
            (japanese.advancedAndTools, english.advancedAndTools),
            (japanese.quitAgentPal, english.quitAgentPal),
            (japanese.waitingForTmuxPanes, english.waitingForTmuxPanes),
            (
                japanese.remainingSummary(percent: 72, reset: "12/15 09:00"),
                english.remainingSummary(percent: 72, reset: "12/15 09:00")
            ),
            (japanese.unavailableSummary, english.unavailableSummary)
        ]

        for (jpText, enText) in pairs {
            XCTAssertFalse(jpText.isEmpty)
            XCTAssertFalse(enText.isEmpty)
            XCTAssertNotEqual(jpText, enText)
        }
    }
}
