#if DEBUG
import AVFoundation
import Combine
import Foundation
import XCTest
@testable import JapaneseLanguageTools

final class Wave14JapaneseTTSRegressionTests: XCTestCase {
    @MainActor
    func testSpeakJapaneseIfUnmutedHandlesReentrantReplacementWithoutTrapping() async {
        let defaults = UserDefaults.standard
        let oldEnabled = defaults.object(forKey: "ttsEnabled")
        let oldPaused = defaults.object(forKey: "ttsTemporarilyPaused")
        ManabiSpokenAudioSession.resetForTesting()
        ManabiSpokenAudioSession.activationOverrideForTesting = { _ in }
        ManabiSpokenAudioSession.deactivationOverrideForTesting = {}
        let tts = JapaneseTTS()
        tts.synthesizedSpeechVoiceResolverOverride = { nil }
        defer {
            tts.speechRequestCompletionOverride = nil
            defaults.set(oldEnabled, forKey: "ttsEnabled")
            defaults.set(oldPaused, forKey: "ttsTemporarilyPaused")
            ManabiSpokenAudioSession.resetForTesting()
        }
        defaults.set(true, forKey: "ttsEnabled")
        defaults.set(false, forKey: "ttsTemporarilyPaused")

        var utterances = [String]()
        tts.synthesizedSpeechStartOverride = { utterances.append($0.speechString) }
        await tts.speakJapaneseIfUnmuted(expression: "さいしょ")
        XCTAssertTrue(tts.isPlaying)

        let replacementCompleted = expectation(description: "replacement request completed")
        var startedReplacement = false
        let observer = tts.$isPlaying.sink { playing in
            guard !playing, !startedReplacement else { return }
            startedReplacement = true
            tts.speechRequestCompletionOverride = {
                tts.speechRequestCompletionOverride = nil
                replacementCompleted.fulfill()
            }
            tts.speakJapanese(expression: "あたらしい")
        }
        defer { observer.cancel() }

        await tts.speakJapaneseIfUnmuted(expression: "ふるい")
        await fulfillment(of: [replacementCompleted], timeout: 2)
        XCTAssertTrue(startedReplacement)
        XCTAssertFalse(utterances.contains("フルイ"))
        XCTAssertTrue(utterances.contains("アタラシー"))
    }
}
#endif
