// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// Select display copy only. Identifiers, file names and wire values stay unchanged.
public enum PlayportText {
    static func prefersSimplifiedChinese(_ languages: [String]) -> Bool {
        Bundle.preferredLocalizations(from: ["en", "zh-Hans", "zh-Hant"], forPreferences: languages).first == "zh-Hans"
    }

    private static let useChinese = Bundle.main.localizations.contains("zh-Hans")
        && prefersSimplifiedChinese(Locale.preferredLanguages)

    public static func choose(_ english: @autoclosure () -> String, zhHans: @autoclosure () -> String) -> String {
        useChinese ? zhHans() : english()
    }
}
