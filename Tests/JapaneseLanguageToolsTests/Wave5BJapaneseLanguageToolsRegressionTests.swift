import XCTest
@testable import JapaneseLanguageTools

final class Wave5BJapaneseLanguageToolsRegressionTests: XCTestCase {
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

#if os(macOS)
    @MainActor
    func testToggleTtsAndAutomaticSpeechPauseKeepIsEnabledConsistent() async {
        let defaults = UserDefaults.standard
        let savedEnabled = defaults.object(forKey: "ttsEnabled")
        let savedPaused = defaults.object(forKey: "ttsTemporarilyPaused")
        defer {
            defaults.set(savedEnabled, forKey: "ttsEnabled")
            defaults.set(savedPaused, forKey: "ttsTemporarilyPaused")
            ManabiSpokenAudioSession.resetForTesting()
        }

        defaults.set(true, forKey: "ttsEnabled")
        defaults.set(false, forKey: "ttsTemporarilyPaused")
        let tts = JapaneseTTS()
        let owner = NSObject()

        tts.setAutomaticSpeechPaused(true, by: owner)
        XCTAssertTrue(tts.isAutomaticSpeechPaused)
        XCTAssertFalse(tts.isEnabled)

        await tts.toggleTts()
        XCTAssertFalse(tts.isEnabled)

        await tts.toggleTts()
        XCTAssertTrue(defaults.bool(forKey: "ttsEnabled"))
        XCTAssertFalse(defaults.bool(forKey: "ttsTemporarilyPaused"))
        XCTAssertFalse(tts.isEnabled)

        tts.setAutomaticSpeechPaused(false, by: owner)
        XCTAssertTrue(tts.isEnabled)

        tts.setAutomaticSpeechPaused(true, by: owner)
        XCTAssertFalse(tts.isEnabled)
    }
#endif
}
