import AVFoundation
import Combine
import Foundation
import XCTest
@testable import JapaneseLanguageTools

final class Wave14JapaneseLanguageToolsRegressionTests: XCTestCase {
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

#if DEBUG
    @MainActor
    func testJ2SpeakJapaneseIfUnmutedDoesNotClobberReentrantReplacementTask() async throws {
        let defaults = UserDefaults.standard
        let oldEnabled = defaults.object(forKey: "ttsEnabled")
        let oldPaused = defaults.object(forKey: "ttsTemporarilyPaused")
        ManabiSpokenAudioSession.resetForTesting()
        ManabiSpokenAudioSession.activationOverrideForTesting = { _ in }
        ManabiSpokenAudioSession.deactivationOverrideForTesting = {}
        let tts = JapaneseTTS()
        tts.synthesizedSpeechVoiceResolverOverride = { nil }
        defer {
            tts.cancelSpeechRequestForTesting()
            defaults.set(oldEnabled, forKey: "ttsEnabled")
            defaults.set(oldPaused, forKey: "ttsTemporarilyPaused")
            ManabiSpokenAudioSession.resetForTesting()
        }
        defaults.set(true, forKey: "ttsEnabled")
        defaults.set(false, forKey: "ttsTemporarilyPaused")

        var utterances = [AVSpeechUtterance]()
        tts.synthesizedSpeechStartOverride = { utterances.append($0) }
        await tts.speakJapaneseIfUnmuted(expression: "さいしょ")
        XCTAssertTrue(tts.isPlaying)

        var startedReplacement = false
        var replacementID: UUID?
        let replacementFinished = expectation(description: "replacement request finished")
        let observer = tts.$isPlaying.sink { playing in
            guard !playing, !startedReplacement else { return }
            startedReplacement = true
            replacementID = tts.startPronunciation(expression: "あたらしい") { _ in
                replacementFinished.fulfill()
            }
        }
        defer { observer.cancel() }

        await tts.speakJapaneseIfUnmuted(expression: "ふるい")
        XCTAssertTrue(startedReplacement)
        let activeID = try XCTUnwrap(replacementID)
        let ownedTask = try XCTUnwrap(tts.speechRequestTaskForTesting)
        XCTAssertFalse(ownedTask.isCancelled)
        tts.cancelPronunciation(activeID)
        XCTAssertTrue(ownedTask.isCancelled)
        await fulfillment(of: [replacementFinished], timeout: 1)
    }

    @MainActor
    func testJ2URLErrorCancelledDownloadClearsOwnershipWithoutSynthesizing() async throws {
        ManabiSpokenAudioSession.resetForTesting()
        ManabiSpokenAudioSession.activationOverrideForTesting = { _ in }
        ManabiSpokenAudioSession.deactivationOverrideForTesting = {}
        let tts = JapaneseTTS()
        tts.synthesizedSpeechVoiceResolverOverride = { nil }
        defer {
            tts.cancelSpeechRequestForTesting()
            ManabiSpokenAudioSession.resetForTesting()
        }
        var utterances = [AVSpeechUtterance]()
        tts.synthesizedSpeechStartOverride = { utterances.append($0) }
        let finished = expectation(description: "cancelled download finishes request")
        var finishedIDs = [UUID]()
        let requestID = tts.startPronunciation(expression: "よみ") {
            finishedIDs.append($0)
            finished.fulfill()
        }
        let task = try XCTUnwrap(tts.speechRequestTaskForTesting)
        task.cancel()
        await task.value
        await fulfillment(of: [finished], timeout: 1)
        XCTAssertEqual(finishedIDs, [requestID])
        XCTAssertTrue(utterances.isEmpty)
        XCTAssertFalse(tts.isPlaying)
    }
#endif
}
