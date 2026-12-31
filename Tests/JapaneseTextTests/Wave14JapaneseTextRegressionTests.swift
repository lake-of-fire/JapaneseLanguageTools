import XCTest
@testable import JapaneseText

final class Wave14JapaneseTextRegressionTests: XCTestCase {
    func testJ1SurfaceScriptMaskMatchesKanaAndKatakanaClassification() {
        let samples = [
            "か\u{3099}",
            "カ\u{3099}",
            "ｶﾞ",
            "ﾊﾟ",
            "ㇱ",
            "\u{3099}",
            "ﾞ",
            "かﾞ",
            "ｶ\u{3099}",
            "か\u{3099}\u{3099}",
            "漢か\u{3099}",
            "漢",
            "カタカナ",
            "ひらがな",
        ]
        for sample in samples {
            let expected: UInt8 =
                (sample.hasKanji ? 0x1 : 0)
                | (sample.isKana ? 0x2 : 0)
                | (sample.isKatakana ? 0x4 : 0)
            XCTAssertEqual(
                japaneseSurfaceScriptMask(sample),
                expected,
                "Mismatch for \(sample.unicodeScalars.map { String(format: "U+%04X", $0.value) }.joined(separator: " "))"
            )
        }
        XCTAssertTrue("ㇱ".isKatakana)
        XCTAssertTrue(containsCJKCharacters(text: "ㇱ", includingKana: true, includingNumbers: false))
        XCTAssertEqual(japaneseSurfaceScriptMask("か\u{3099}"), 0x2)
        XCTAssertEqual(japaneseSurfaceScriptMask("カ\u{3099}"), 0x6)
        XCTAssertEqual(japaneseSurfaceScriptMask("ｶﾞ"), 0x6)
        XCTAssertEqual(japaneseSurfaceScriptMask("ㇱ"), 0x6)
    }
}
