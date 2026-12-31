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
}
#endif
