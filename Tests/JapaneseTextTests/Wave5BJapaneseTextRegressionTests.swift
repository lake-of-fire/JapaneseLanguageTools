import XCTest
@testable import JapaneseText

final class Wave5BJapaneseTextRegressionTests: XCTestCase {
    func testRomanizedKanaClearsLastVowelAcrossNasal() {
        XCTAssertEqual("あんー".withKanaToRomaji, "an")
        XCTAssertEqual("かんー".withKanaToRomaji, "kan")
        XCTAssertEqual("ほんー".withKanaToRomaji, "hon")
        XCTAssertEqual("あんー".withKanaToBeginnerHepburnRomaji, "an")
        XCTAssertEqual("かんー".withKanaToBeginnerHepburnRomaji, "kan")
        XCTAssertEqual("ほんー".withKanaToBeginnerHepburnRomaji, "hon")
        XCTAssertEqual("かー".withKanaToRomaji, "kaa")
    }

    func testKanaClassificationHandlesNFDAndHalfWidthVoicedMarks() {
        XCTAssertTrue("か\u{3099}".isKana)
        XCTAssertFalse("か\u{3099}".isKatakana)
        XCTAssertTrue(isJapaneseKanaCharacterFast("か\u{3099}"))

        XCTAssertTrue("カ\u{3099}".isKana)
        XCTAssertTrue("カ\u{3099}".isKatakana)
        XCTAssertTrue(isJapaneseKanaCharacterFast("カ\u{3099}"))

        XCTAssertTrue("ｶﾞ".isKana)
        XCTAssertTrue("ｶﾞ".isKatakana)
        XCTAssertTrue("ﾊﾟ".isKatakana)
        XCTAssertTrue(isJapaneseKanaCharacterFast("ｶﾞ"))

        XCTAssertFalse("\u{3099}".isKana)
        XCTAssertFalse("a\u{3099}".isKana)
        XCTAssertFalse("ﾞ".isKana)
        XCTAssertFalse("ﾞ".isKatakana)
        XCTAssertFalse("aﾞ".isKatakana)
        XCTAssertFalse("か\u{3099}\u{3099}".isKana)
        XCTAssertFalse("かﾞ".isKana)
        XCTAssertFalse("ｶ\u{3099}".isKatakana)
        XCTAssertFalse(isJapaneseKanaCharacterFast("a\u{3099}"))
    }
}
