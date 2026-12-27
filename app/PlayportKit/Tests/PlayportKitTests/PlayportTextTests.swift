// SPDX-License-Identifier: GPL-3.0-or-later
import XCTest
@testable import PlayportKit

final class PlayportTextTests: XCTestCase {
    func testLanguageSelection() {
        XCTAssertTrue(PlayportText.prefersSimplifiedChinese(["zh-Hans-CN", "en"]))
        XCTAssertTrue(PlayportText.prefersSimplifiedChinese(["zh-CN"]))
        XCTAssertFalse(PlayportText.prefersSimplifiedChinese(["en-US", "zh-Hans"]))
        XCTAssertFalse(PlayportText.prefersSimplifiedChinese(["zh-Hant-TW"]))
        XCTAssertFalse(PlayportText.prefersSimplifiedChinese(["fr"]))
    }
}
