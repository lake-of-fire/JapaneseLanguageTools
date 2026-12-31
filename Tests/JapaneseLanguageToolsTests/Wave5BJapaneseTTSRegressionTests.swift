import XCTest
@testable import JapaneseLanguageTools

final class Wave5BJapaneseTTSRegressionTests: XCTestCase {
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
