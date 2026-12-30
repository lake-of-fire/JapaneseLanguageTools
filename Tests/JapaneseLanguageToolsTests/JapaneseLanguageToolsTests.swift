import XCTest
import AVFoundation
@testable import JapaneseLanguageTools

final class JapaneseLanguageToolsTests: XCTestCase {
    private static let pronunciationTSV = Data("""
    お兄さん\tおにいさん
    人\tにん,ひと
    時\tし\u{3099},とき
    こ\u{3099}飯\tこ\u{3099}はん
    飛ふ\u{3099}\tとふ\u{3099}
    一\tいち
    五\tこ\u{3099}
    """.utf8)

    func testMalformedPronunciationIndexIsRejectedAsAWhole() {
        for invalid in ["", "人", "人\t", "人\tにん\nbroken", "人\tひと\n人\tにん"] {
            XCTAssertNil(TofuguRecordings(tsv: Data(invalid.utf8)))
        }
        XCTAssertNil(TofuguRecordings(tsv: Data([0xff])))
    }

    @MainActor
    func testPronunciationIndexFallsBackCoalescesAndRecovers() async {
        actor Loader {
            var attempts = 0
            func load() -> Data? {
                attempts += 1
                return attempts == 1 ? nil : Data("人\tにん,ひと".utf8)
            }
        }
        let loader = Loader()
        let index = TofuguAudioIndex { await loader.load() }
        let first = index.prepare()
        XCTAssertNil(index.lookup(term: "人", readingKana: "ひと"))
        await first?.value
        XCTAssertNil(index.prepare())
        XCTAssertNil(index.lookup(term: "人", readingKana: "ひと"))
        await index.prepare(now: .infinity)?.value
        XCTAssertNotNil(index.lookup(term: "人", readingKana: "ひと"))
        XCTAssertNil(index.lookup(term: "人", readingKana: "じん"))
        XCTAssertNil(index.prepare(now: .infinity))
        let count = await loader.attempts
        XCTAssertEqual(count, 2)
    }

    func testTofuguAudioIndexMatchesCanonicalTermAndReadingVariants() throws {
        let recordingsIndex = try XCTUnwrap(TofuguRecordings(tsv: Self.pronunciationTSV))
        let recordings = [
            (term: "ご飯", reading: "ごはん", filename: "ご飯【ごはん】.mp3"),
            (term: "飛ぶ", reading: "とぶ", filename: "飛ぶ【とぶ】.mp3")
        ]
        for recording in recordings {
            for term in [recording.term.precomposedStringWithCanonicalMapping,
                         recording.term.decomposedStringWithCanonicalMapping] {
                for reading in [recording.reading.precomposedStringWithCanonicalMapping,
                                recording.reading.decomposedStringWithCanonicalMapping] {
                    let url = try XCTUnwrap(recordingsIndex.audioURL(term: term, readingKana: reading))
                    XCTAssertEqual(url.scheme, "https")
                    XCTAssertEqual(url.host, "manabi.io")
                    // Check bytes: String equality alone accepts either normalization.
                    XCTAssertEqual(Array(url.lastPathComponent.utf8), Array(recording.filename.utf8))
                }
            }
        }
    }

    func testTofuguAudioIndexRetainsSingleAndMultipleReadings() throws {
        let recordingsIndex = try XCTUnwrap(TofuguRecordings(tsv: Self.pronunciationTSV))
        for (term, reading, filename) in [
            ("一", "いち", "一【いち】.mp3"),
            ("五", "ご", "五【ご】.mp3"),
            ("人", "にん", "人【にん】.mp3"),
            ("人", "ひと", "人【ひと】.mp3")
        ] {
            let url = try XCTUnwrap(recordingsIndex.audioURL(term: term, readingKana: reading))
            XCTAssertEqual(Array(url.lastPathComponent.utf8), Array(filename.utf8))
        }
    }

    func testTofuguAudioIndexRejectsUnknownTermsAndMismatchedReadings() throws {
        let recordingsIndex = try XCTUnwrap(TofuguRecordings(tsv: Self.pronunciationTSV))
        XCTAssertNil(recordingsIndex.audioURL(term: "ご飯", readingKana: "めし"))
        XCTAssertNil(recordingsIndex.audioURL(term: "人", readingKana: "じん"))
        XCTAssertNil(recordingsIndex.audioURL(term: "not-an-indexed-term", readingKana: "いち"))
    }

    func testDigitsOnlyIsConsistentAcrossStringProtocolDispatch() {
        func generic<S: StringProtocol>(_ value: S) -> Bool {
            value.isASCIIOrFullWidthDigitsOnly
        }
        for (value, expected) in [("", false), ("123", true), ("１２３", true), ("1２3", true), ("1猫", false)] {
            XCTAssertEqual(value.isASCIIOrFullWidthDigitsOnly, expected)
            XCTAssertEqual(value[...].isASCIIOrFullWidthDigitsOnly, expected)
            XCTAssertEqual(generic(value), expected)
        }
    }

    func testContainsCJKCharactersRecognizesCompatibilityIdeographsAcrossOptions() {
        let cases = [
            ("﨑", true, false, false), ("丽", true, false, false), ("丸", true, false, false),
            ("A﨑B", true, false, false), ("😀丽", true, false, false),
            ("猫", true, false, false), ("𠀀", true, false, false),
            ("あ", false, true, false), ("ア", false, true, false), ("ｱ", false, true, false),
            ("7", false, false, true), ("７", false, false, true),
            ("", false, false, false), ("A", false, false, false), ("😀", false, false, false),
        ]
        for (text, hasCJK, hasKana, hasNumber) in cases {
            for includingKana in [false, true] {
                for includingNumbers in [false, true] {
                    XCTAssertEqual(
                        containsCJKCharacters(text: text, includingKana: includingKana,
                                              includingNumbers: includingNumbers),
                        hasCJK || (includingKana && hasKana) || (includingNumbers && hasNumber),
                        "\(text), kana=\(includingKana), numbers=\(includingNumbers)"
                    )
                }
            }
        }
    }

    func testKanjiClassificationAndExtractionAgreeAtUnicodeBlockBoundaries() {
        // Unicode 17 CJK ideograph blocks: https://www.unicode.org/Public/17.0.0/ucd/Blocks.txt
        let blocks: [ClosedRange<UInt32>] = [
            0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF,
            0x20000...0x2A6DF, 0x2A700...0x2B73F, 0x2B740...0x2B81F,
            0x2B820...0x2CEAF, 0x2CEB0...0x2EBEF, 0x2EBF0...0x2EE5F,
            0x2F800...0x2FA1F, 0x30000...0x3134F, 0x31350...0x323AF,
            0x323B0...0x3347F,
        ]
        func check<S: StringProtocol>(_ text: S, expected: Bool) {
            let diagnostic = Array(text.unicodeScalars).map { String($0.value, radix: 16) }.joined(separator: ",")
            XCTAssertEqual(text.isKanji, expected, diagnostic)
            XCTAssertEqual(text.hasKanji, expected, diagnostic)
            XCTAssertEqual(text.kanjiCount, expected ? 1 : 0, diagnostic)
            let bytes = expected ? [Array(text.utf8)] : []
            XCTAssertEqual(text.distinctKanji.map { Array($0.utf8) }, bytes, diagnostic)
            XCTAssertEqual(text.orderedDistinctKanji.map { Array($0.utf8) }, bytes, diagnostic)
        }
        let candidates = Set(blocks.flatMap {
            [$0.lowerBound - 1, $0.lowerBound, $0.upperBound, $0.upperBound + 1]
        } + [0x4DFF, 0x2A6FF, 0x2FA3F])
        for rawValue in candidates.sorted() {
            let scalar = UnicodeScalar(rawValue)!
            let text = String(scalar)
            let expected = blocks.contains { $0.contains(rawValue) }
            XCTAssertEqual(isJapaneseKanjiScalar(rawValue), expected, text)
            XCTAssertEqual(isJapaneseKanjiScalar(scalar), expected, text)
            check(text, expected: expected)
            check(("A" + text + "Z").dropFirst().dropLast(), expected: expected)
            for includingKana in [false, true] {
                for includingNumbers in [false, true] {
                    XCTAssertEqual(containsCJKCharacters(text: text, includingKana: includingKana,
                                                       includingNumbers: includingNumbers), expected, text)
                }
            }
            let mixed = "A" + text + "あ" + text + "😀"
            XCTAssertFalse(mixed.isKanji, text)
            XCTAssertEqual(mixed.hasKanji, expected, text)
            XCTAssertEqual(mixed.kanjiCount, expected ? 2 : 0, text)
            let bytes = expected ? [Array(text.utf8)] : []
            XCTAssertEqual(mixed.distinctKanji.map { Array($0.utf8) }, bytes, text)
            XCTAssertEqual(mixed.orderedDistinctKanji.map { Array($0.utf8) }, bytes, text)
            XCTAssertEqual(containsCJKCharacters(text: mixed, includingKana: false,
                                               includingNumbers: false), expected, text)
        }
    }

    func testPronunciationDownloadRejectsHTTPErrorBodies() throws {
        let url = URL(string: "https://example.com/audio.mp3")!
        for status in [200, 206] {
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
            XCTAssertNoThrow(try JapanesePronunciationAudioDownloader.validate(response: response))
        }
        for status in [301, 404, 429, 500] {
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
            XCTAssertThrowsError(try JapanesePronunciationAudioDownloader.validate(response: response))
        }
        XCTAssertThrowsError(try JapanesePronunciationAudioDownloader.validate(
            response: URLResponse(url: url, mimeType: nil, expectedContentLength: 0, textEncodingName: nil)
        ))
    }

#if DEBUG
    @MainActor
    func testSupersededAndDuplicateDownloadsCleanUpTemporaryFiles() async throws {
        ManabiSpokenAudioSession.resetForTesting()
        defer { ManabiSpokenAudioSession.resetForTesting() }
        configureAudioSessionForTesting()

        let supersededExpression = "temp-cleanup-superseded-\(UUID().uuidString)"
        let supersededTempURL = try makeTemporaryAudioFile()
        let supersededCacheURL = try pronunciationCacheURL(expression: supersededExpression, reading: "よみ")
        defer {
            try? FileManager.default.removeItem(at: supersededTempURL)
            try? FileManager.default.removeItem(at: supersededCacheURL)
        }

        let tts = JapaneseTTS()
        tts.synthesizedSpeechVoiceResolverOverride = { nil }
        var resumeDownload: CheckedContinuation<URL, Error>?
        let firstDownloadStarted = expectation(description: "superseded download started")
        let replacementStarted = expectation(description: "replacement synthesis started")
        tts.pronunciationAudioURLResolver = { expression, _ in
            URL(string: "https://example.com/\(expression).mp3")
        }
        tts.pronunciationAudioDownloader = .init { _ in
            try await withCheckedThrowingContinuation { continuation in
                resumeDownload = continuation
                firstDownloadStarted.fulfill()
            }
        }
        tts.synthesizedSpeechStartOverride = { _ in replacementStarted.fulfill() }

        tts.speakJapanese(expression: supersededExpression, readingKana: "よみ")
        await fulfillment(of: [firstDownloadStarted], timeout: 1)
        tts.speakJapanese(expression: "replacement", readingKana: nil)
        await fulfillment(of: [replacementStarted], timeout: 1)

        let supersededFinished = expectation(description: "superseded download finished")
        tts.speechRequestCompletionOverride = { supersededFinished.fulfill() }
        try XCTUnwrap(resumeDownload).resume(returning: supersededTempURL)
        await fulfillment(of: [supersededFinished], timeout: 1)
        tts.speechRequestCompletionOverride = nil

        XCTAssertFalse(FileManager.default.fileExists(atPath: supersededTempURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: supersededCacheURL.path))

        // Duplicate download where the cache file already exists before download finishes.
        let duplicateExpression = "temp-cleanup-duplicate-\(UUID().uuidString)"
        let duplicateTempURL = try makeTemporaryAudioFile()
        let duplicateCacheURL = try pronunciationCacheURL(expression: duplicateExpression, reading: "よみ")
        defer {
            try? FileManager.default.removeItem(at: duplicateTempURL)
            try? FileManager.default.removeItem(at: duplicateCacheURL)
        }

        let duplicateDownloadStarted = expectation(description: "duplicate download started")
        let duplicatePlaybackStarted = expectation(description: "duplicate playback started")
        let duplicateRequestFinished = expectation(description: "duplicate request finished")
        tts.pronunciationAudioDownloader = .init { _ in
            try await withCheckedThrowingContinuation { continuation in
                resumeDownload = continuation
                duplicateDownloadStarted.fulfill()
            }
        }
        tts.recordedAudioPlaybackOverride = { url, _, _, _, _ in
            XCTAssertEqual(url, duplicateCacheURL)
            duplicatePlaybackStarted.fulfill()
        }
        tts.speechRequestCompletionOverride = { duplicateRequestFinished.fulfill() }

        tts.speakJapanese(expression: duplicateExpression, readingKana: "よみ")
        await fulfillment(of: [duplicateDownloadStarted], timeout: 1)
        let existingBytes = Data([1, 2, 3])
        try existingBytes.write(to: duplicateCacheURL)
        try XCTUnwrap(resumeDownload).resume(returning: duplicateTempURL)
        await fulfillment(of: [duplicatePlaybackStarted, duplicateRequestFinished], timeout: 1)
        tts.speechRequestCompletionOverride = nil

        XCTAssertFalse(FileManager.default.fileExists(atPath: duplicateTempURL.path))
        XCTAssertEqual(try Data(contentsOf: duplicateCacheURL), existingBytes)
    }

    @MainActor
    func testSpeakJapaneseIfUnmutedReplacesActivePlaybackWithoutDisablingTTS() async throws {
#if targetEnvironment(simulator)
        throw XCTSkip("ttsEnabled() is intentionally disabled on simulator")
#else
        ManabiSpokenAudioSession.resetForTesting()
        defer { ManabiSpokenAudioSession.resetForTesting() }
        configureAudioSessionForTesting()

        let previousEnabled = UserDefaults.standard.object(forKey: "ttsEnabled")
        let previousPaused = UserDefaults.standard.object(forKey: "ttsTemporarilyPaused")
        defer {
            if let previousEnabled {
                UserDefaults.standard.set(previousEnabled, forKey: "ttsEnabled")
            } else {
                UserDefaults.standard.removeObject(forKey: "ttsEnabled")
            }
            if let previousPaused {
                UserDefaults.standard.set(previousPaused, forKey: "ttsTemporarilyPaused")
            } else {
                UserDefaults.standard.removeObject(forKey: "ttsTemporarilyPaused")
            }
        }
        UserDefaults.standard.set(true, forKey: "ttsEnabled")
        UserDefaults.standard.set(false, forKey: "ttsTemporarilyPaused")

        let tts = JapaneseTTS()
        tts.synthesizedSpeechVoiceResolverOverride = { nil }
        var utterances = [AVSpeechUtterance]()
        tts.synthesizedSpeechStartOverride = { utterances.append($0) }

        await tts.speakJapaneseIfUnmuted(expression: "いぬ", readingKana: nil)
        XCTAssertTrue(tts.isPlaying)
        XCTAssertTrue(tts.isEnabled)
        XCTAssertEqual(utterances.map(\.speechString), ["イヌ"])

        // Invoking speakJapaneseIfUnmuted while already playing must replace
        // the active pronunciation instead of dropping it and flipping isEnabled.
        await tts.speakJapaneseIfUnmuted(expression: "ねこ", readingKana: nil)
        XCTAssertTrue(tts.isPlaying)
        XCTAssertTrue(tts.isEnabled)
        XCTAssertEqual(utterances.map(\.speechString), ["イヌ", "ネコ"])

        tts.handleSynthesizedUtteranceEvent(try XCTUnwrap(utterances.last))
        XCTAssertFalse(tts.isPlaying)
        XCTAssertTrue(tts.isEnabled)
#endif
    }

    @MainActor
    func testMissingRecordingUsesSpokenReadingForSynthesis() async throws {
        ManabiSpokenAudioSession.resetForTesting()
        defer { ManabiSpokenAudioSession.resetForTesting() }
        configureAudioSessionForTesting()

        let tts = JapaneseTTS()
        tts.synthesizedSpeechVoiceResolverOverride = { nil }
        let recordingLookup = expectation(description: "Written reading used to look up the recording")
        tts.pronunciationAudioURLResolver = { expression, reading in
            XCTAssertEqual(expression, "静かではない")
            XCTAssertEqual(reading, "しずかではない")
            recordingLookup.fulfill()
            return nil
        }
        let synthesisStarted = expectation(description: "Synthesis started")
        var synthesizedUtterance: AVSpeechUtterance?
        tts.synthesizedSpeechStartOverride = {
            synthesizedUtterance = $0
            synthesisStarted.fulfill()
        }

        tts.speakJapanese(expression: "静かではない", readingKana: "しずかではない",
                          synthesisReadingKana: "しずかでわない")
        await fulfillment(of: [recordingLookup, synthesisStarted], timeout: 1, enforceOrder: true)

        let utterance = try XCTUnwrap(synthesizedUtterance)
        XCTAssertEqual(utterance.speechString, "シズカデワナイ")
        tts.handleSynthesizedUtteranceEvent(utterance)
    }

    @MainActor
    func testCachedRecordingPlaysWithoutAnIndex() async throws {
        ManabiSpokenAudioSession.resetForTesting()
        defer { ManabiSpokenAudioSession.resetForTesting() }
        configureAudioSessionForTesting()
        let term = UUID().uuidString
        let cached = try pronunciationCacheURL(expression: term, reading: "よみ")
        try FileManager.default.createDirectory(at: cached.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data([1]).write(to: cached)
        defer { try? FileManager.default.removeItem(at: cached) }
        let tts = JapaneseTTS()
        tts.pronunciationAudioURLResolver = { _, _ in
            XCTFail("Cached audio should bypass the pronunciation index")
            return nil
        }
        let played = expectation(description: "local audio")
        tts.recordedAudioPlaybackOverride = { url, _, _, finished, _ in
            XCTAssertEqual(url, cached)
            finished()
            played.fulfill()
        }
        tts.speakJapanese(expression: term, readingKana: "よみ")
        await fulfillment(of: [played], timeout: 1)
    }

    @MainActor
    func testFailedRecordedPronunciationEvictsCacheAndFallsBackToSynthesis() async throws {
        ManabiSpokenAudioSession.resetForTesting()
        defer { ManabiSpokenAudioSession.resetForTesting() }
        configureAudioSessionForTesting()

        let expression = "recorded-failure-\(UUID().uuidString)"
        let reading = "しずかではない"
        let spokenReading = "しずかでわない"
        let remoteURL = URL(string: "https://example.com/\(expression).mp3")!
        let downloadedURL = try makeTemporaryAudioFile()
        let cachedURL = try pronunciationCacheURL(expression: expression, reading: reading)
        defer { try? FileManager.default.removeItem(at: cachedURL) }
        let tts = JapaneseTTS()
        tts.synthesizedSpeechVoiceResolverOverride = { nil }
        var recordedReady: (() -> Void)?
        var recordedFailure: (() -> Void)?
        var synthesizedUtterance: AVSpeechUtterance?
        let recordedPlaybackStarted = expectation(description: "recorded playback started")
        let speechFinished = expectation(description: "synthesized speech finished")
        tts.pronunciationAudioURLResolver = { term, lookupReading in
            XCTAssertEqual(term, expression)
            XCTAssertEqual(lookupReading, reading)
            return remoteURL
        }
        tts.pronunciationAudioDownloader = .init { _ in downloadedURL }
        tts.recordedAudioPlaybackOverride = { url, playbackReading, ready, _, failed in
            XCTAssertEqual(url, cachedURL)
            XCTAssertEqual(playbackReading, reading)
            recordedReady = ready
            recordedFailure = failed
            recordedPlaybackStarted.fulfill()
        }
        tts.synthesizedSpeechStartOverride = { utterance in synthesizedUtterance = utterance }

        tts.speakJapanese(expression: expression, readingKana: reading, synthesisReadingKana: spokenReading)
        await fulfillment(of: [recordedPlaybackStarted], timeout: 1)

        XCTAssertTrue(FileManager.default.fileExists(atPath: cachedURL.path))
        try XCTUnwrap(recordedReady)()
        XCTAssertEqual(ManabiSpokenAudioSession.activeLeaseCountForTesting, 1)
        XCTAssertNil(synthesizedUtterance)
        XCTAssertNotNil(recordedFailure)
        recordedFailure?()

        XCTAssertFalse(FileManager.default.fileExists(atPath: cachedURL.path))
        XCTAssertEqual(synthesizedUtterance?.speechString, "シズカデワナイ")
        XCTAssertTrue(tts.isPlaying)
        XCTAssertEqual(ManabiSpokenAudioSession.activeLeaseCountForTesting, 1)

        ManabiSpokenAudioSession.deactivationOverrideForTesting = { speechFinished.fulfill() }
        tts.speechSynthesizer(AVSpeechSynthesizer(), didFinish: try XCTUnwrap(synthesizedUtterance))
        await fulfillment(of: [speechFinished], timeout: 1)
        XCTAssertFalse(tts.isPlaying)
        XCTAssertEqual(ManabiSpokenAudioSession.activeLeaseCountForTesting, 0)
    }

    @MainActor
    func testSupersededDownloadAndRecordedCompletionCannotFinishReplacement() async throws {
        ManabiSpokenAudioSession.resetForTesting()
        configureAudioSessionForTesting()

        let tts = JapaneseTTS()
        tts.synthesizedSpeechVoiceResolverOverride = { nil }
        let firstDownload = PronunciationDownloadGate()
        addTeardownBlock { @MainActor in
            tts.speechRequestCompletionOverride = nil
            ManabiSpokenAudioSession.deactivationOverrideForTesting = {}
            await firstDownload.track(tts.speechRequestTaskForTesting)
            tts.cancelSpeechRequestForTesting()
            await firstDownload.cancelAndJoin()
            await firstDownload.removeFiles()
            ManabiSpokenAudioSession.resetForTesting()
        }
        let firstExpression = "superseded-download-\(UUID().uuidString)"
        let firstDownloadedURL = try makeTemporaryAudioFile()
        await firstDownload.trackFile(firstDownloadedURL)
        let firstCachedURL = try pronunciationCacheURL(expression: firstExpression, reading: "よみ")
        await firstDownload.trackFile(firstCachedURL)
        let secondExpression = "superseded-player-\(UUID().uuidString)"
        let secondDownloadedURL = try makeTemporaryAudioFile()
        await firstDownload.trackFile(secondDownloadedURL)
        let secondCachedURL = try pronunciationCacheURL(expression: secondExpression, reading: "よみ")
        await firstDownload.trackFile(secondCachedURL)
        var recordedReady: (() -> Void)?
        var recordedCompletion: (() -> Void)?
        var recordedFailure: (() -> Void)?
        var synthesizedUtterances = [AVSpeechUtterance]()
        let firstDownloadStarted = expectation(description: "first download started")
        let replacementStarted = expectation(description: "replacement synthesis started")
        let recordedPlaybackStarted = expectation(description: "recorded playback started")
        let finalReplacementStarted = expectation(description: "final replacement synthesis started")
        let finalReplacementFinished = expectation(description: "final replacement synthesis finished")
        tts.pronunciationAudioURLResolver = { expression, _ in
            URL(string: "https://example.com/\(expression).mp3")
        }
        tts.pronunciationAudioDownloader = .init { _ in
            firstDownloadStarted.fulfill()
            return try await firstDownload.value()
        }
        tts.recordedAudioPlaybackOverride = { _, _, ready, finished, failed in
            recordedReady = ready
            recordedCompletion = finished
            recordedFailure = failed
            recordedPlaybackStarted.fulfill()
        }
        tts.synthesizedSpeechStartOverride = { utterance in
            synthesizedUtterances.append(utterance)
            if synthesizedUtterances.count == 1 {
                replacementStarted.fulfill()
            } else {
                finalReplacementStarted.fulfill()
            }
        }

        tts.speakJapanese(expression: firstExpression, readingKana: "よみ")
        await firstDownload.track(tts.speechRequestTaskForTesting)
        await fulfillment(of: [firstDownloadStarted], timeout: 1)
        tts.speakJapanese(expression: "replacement", readingKana: nil)
        await firstDownload.track(tts.speechRequestTaskForTesting)
        await fulfillment(of: [replacementStarted], timeout: 1)
        let replacementUtterance = try XCTUnwrap(synthesizedUtterances.last)

        let supersededDownloadFinished = expectation(description: "superseded download request finished")
        tts.speechRequestCompletionOverride = { supersededDownloadFinished.fulfill() }
        await firstDownload.resolve(.success(firstDownloadedURL))
        await fulfillment(of: [supersededDownloadFinished], timeout: 1)
        tts.speechRequestCompletionOverride = nil
        XCTAssertFalse(FileManager.default.fileExists(atPath: firstCachedURL.path))
        XCTAssertNil(recordedCompletion)
        XCTAssertTrue(tts.isPlaying)

        // Exercise the same request fence after an old player has already started.
        tts.pronunciationAudioDownloader = .init { _ in secondDownloadedURL }
        tts.speakJapanese(expression: secondExpression, readingKana: "よみ")
        await firstDownload.track(tts.speechRequestTaskForTesting)
        await fulfillment(of: [recordedPlaybackStarted], timeout: 1)
        try XCTUnwrap(recordedReady)()
        XCTAssertEqual(ManabiSpokenAudioSession.activeLeaseCountForTesting, 1)
        let oldRecordedCompletion = try XCTUnwrap(recordedCompletion)
        let oldRecordedFailure = try XCTUnwrap(recordedFailure)
        tts.speakJapanese(expression: "replacement-again", readingKana: nil)
        await firstDownload.track(tts.speechRequestTaskForTesting)
        await fulfillment(of: [finalReplacementStarted], timeout: 1)
        let finalUtterance = try XCTUnwrap(synthesizedUtterances.last)

        oldRecordedCompletion()
        oldRecordedFailure()
        XCTAssertTrue(tts.isPlaying)
        XCTAssertEqual(ManabiSpokenAudioSession.activeLeaseCountForTesting, 1)
        ManabiSpokenAudioSession.deactivationOverrideForTesting = { finalReplacementFinished.fulfill() }
        tts.speechSynthesizer(AVSpeechSynthesizer(), didFinish: finalUtterance)
        await fulfillment(of: [finalReplacementFinished], timeout: 1)
        XCTAssertFalse(tts.isPlaying)
        XCTAssertEqual(ManabiSpokenAudioSession.activeLeaseCountForTesting, 0)
        XCTAssertFalse(replacementUtterance === finalUtterance)
    }

    @MainActor
    func testObsoleteSynthesizedFinishAndCancelDoNotReleaseCurrentRequestLease() async throws {
        ManabiSpokenAudioSession.resetForTesting()
        defer { ManabiSpokenAudioSession.resetForTesting() }
        configureAudioSessionForTesting()

        let tts = JapaneseTTS()
        tts.synthesizedSpeechVoiceResolverOverride = { nil }
        var utterances = [AVSpeechUtterance]()
        let firstStarted = expectation(description: "first synthesis started")
        let secondStarted = expectation(description: "second synthesis started")
        let secondFinished = expectation(description: "second synthesis finished")
        tts.synthesizedSpeechStartOverride = { utterance in
            utterances.append(utterance)
            if utterances.count == 1 {
                firstStarted.fulfill()
            } else {
                secondStarted.fulfill()
            }
        }

        tts.speakJapanese(expression: "first", readingKana: nil)
        await fulfillment(of: [firstStarted], timeout: 1)
        let first = try XCTUnwrap(utterances.last)
        tts.speakJapanese(expression: "second", readingKana: nil)
        await fulfillment(of: [secondStarted], timeout: 1)
        let second = try XCTUnwrap(utterances.last)

        tts.handleSynthesizedUtteranceEvent(first)
        tts.handleSynthesizedUtteranceEvent(first)
        XCTAssertTrue(tts.isPlaying)
        XCTAssertEqual(ManabiSpokenAudioSession.activeLeaseCountForTesting, 1)

        ManabiSpokenAudioSession.deactivationOverrideForTesting = { secondFinished.fulfill() }
        tts.speechSynthesizer(AVSpeechSynthesizer(), didCancel: second)
        await fulfillment(of: [secondFinished], timeout: 1)
        XCTAssertFalse(tts.isPlaying)
        XCTAssertEqual(ManabiSpokenAudioSession.activeLeaseCountForTesting, 0)
    }

    @MainActor
    func testRecordedReadyAndFinishAcquireAndReleaseExactlyOneLease() async throws {
        ManabiSpokenAudioSession.resetForTesting()
        defer { ManabiSpokenAudioSession.resetForTesting() }
        var activations = 0
        var deactivations = 0
        ManabiSpokenAudioSession.activationOverrideForTesting = { _ in activations += 1 }
        ManabiSpokenAudioSession.deactivationOverrideForTesting = { deactivations += 1 }
        let expression = "recorded-success-\(UUID().uuidString)"
        let downloaded = try makeTemporaryAudioFile()
        let cached = try pronunciationCacheURL(expression: expression, reading: "よみ")
        defer {
            try? FileManager.default.removeItem(at: downloaded)
            try? FileManager.default.removeItem(at: cached)
        }
        let tts = JapaneseTTS()
        tts.synthesizedSpeechVoiceResolverOverride = { nil }
        let started = expectation(description: "recorded item loaded")
        var ready: (() -> Void)?
        var finished: (() -> Void)?
        tts.pronunciationAudioURLResolver = { _, _ in URL(string: "https://example.com/audio.mp3") }
        tts.pronunciationAudioDownloader = .init { _ in downloaded }
        tts.recordedAudioPlaybackOverride = { _, _, onReady, onFinish, _ in
            ready = onReady
            finished = onFinish
            started.fulfill()
        }
        tts.speakJapanese(expression: expression, readingKana: "よみ")
        await fulfillment(of: [started], timeout: 1)
        XCTAssertEqual(ManabiSpokenAudioSession.activeLeaseCountForTesting, 0)
        try XCTUnwrap(ready)()
        try XCTUnwrap(ready)()
        XCTAssertTrue(tts.isPlaying)
        XCTAssertEqual(activations, 1)
        XCTAssertEqual(ManabiSpokenAudioSession.activeLeaseCountForTesting, 1)
        try XCTUnwrap(finished)()
        try XCTUnwrap(finished)()
        try XCTUnwrap(ready)()
        XCTAssertFalse(tts.isPlaying)
        XCTAssertEqual(activations, 1)
        XCTAssertEqual(deactivations, 1)
        XCTAssertEqual(ManabiSpokenAudioSession.activeLeaseCountForTesting, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: cached.path))
    }

    @MainActor
    func testSynthesizedSessionActivationFailureStopsRequestAndAllowsRecovery() async throws {
        ManabiSpokenAudioSession.resetForTesting()
        defer { ManabiSpokenAudioSession.resetForTesting() }
        struct ExpectedFailure: Error {}
        var activationCount = 0
        var deactivationCount = 0
        ManabiSpokenAudioSession.activationOverrideForTesting = { intent in
            XCTAssertEqual(intent, .pronunciation)
            activationCount += 1
            throw ExpectedFailure()
        }
        ManabiSpokenAudioSession.deactivationOverrideForTesting = { deactivationCount += 1 }
        let tts = JapaneseTTS()
        var voiceResolutionCount = 0
        tts.synthesizedSpeechVoiceResolverOverride = {
            voiceResolutionCount += 1
            return nil
        }
        var utterances = [AVSpeechUtterance]()
        tts.synthesizedSpeechStartOverride = { utterances.append($0) }
        let failedRequestFinished = expectation(description: "failed synthesized request finished")
        tts.speechRequestCompletionOverride = { failedRequestFinished.fulfill() }

        tts.speakJapanese(expression: "よみ")
        await fulfillment(of: [failedRequestFinished], timeout: 1)
        XCTAssertTrue(utterances.isEmpty)
        XCTAssertFalse(tts.isPlaying)
        XCTAssertEqual(activationCount, 1)
        XCTAssertEqual(deactivationCount, 0)
        XCTAssertEqual(ManabiSpokenAudioSession.activeLeaseCountForTesting, 0)

        ManabiSpokenAudioSession.activationOverrideForTesting = { _ in activationCount += 1 }
        let recoveryStarted = expectation(description: "replacement synthesized request started")
        tts.speechRequestCompletionOverride = { recoveryStarted.fulfill() }
        tts.speakJapanese(expression: "よみ")
        await fulfillment(of: [recoveryStarted], timeout: 1)
        XCTAssertEqual(utterances.count, 1)
        XCTAssertTrue(tts.isPlaying)
        XCTAssertEqual(activationCount, 2)
        XCTAssertEqual(voiceResolutionCount, 1,
            "A missing voice is resolved once across failed and recovered speech requests")
        XCTAssertEqual(ManabiSpokenAudioSession.activeLeaseCountForTesting, 1)
        tts.handleSynthesizedUtteranceEvent(try XCTUnwrap(utterances.last))
        XCTAssertFalse(tts.isPlaying)
        XCTAssertEqual(deactivationCount, 1)
        XCTAssertEqual(ManabiSpokenAudioSession.activeLeaseCountForTesting, 0)
    }

    @MainActor
    func testRecordedSessionActivationFailureRetainsCacheAndRejectsObsoleteEvents() async throws {
        ManabiSpokenAudioSession.resetForTesting()
        defer { ManabiSpokenAudioSession.resetForTesting() }
        struct ExpectedFailure: Error {}
        var activationCount = 0
        var deactivationCount = 0
        ManabiSpokenAudioSession.activationOverrideForTesting = { intent in
            XCTAssertEqual(intent, .pronunciation)
            activationCount += 1
            throw ExpectedFailure()
        }
        ManabiSpokenAudioSession.deactivationOverrideForTesting = { deactivationCount += 1 }
        let expression = "recorded-activation-failure-\(UUID().uuidString)"
        let downloaded = try makeTemporaryAudioFile()
        let cached = try pronunciationCacheURL(expression: expression, reading: "よみ")
        defer {
            try? FileManager.default.removeItem(at: downloaded)
            try? FileManager.default.removeItem(at: cached)
        }
        let tts = JapaneseTTS()
        tts.synthesizedSpeechVoiceResolverOverride = { nil }
        var playbackStarts = 0
        var synthesizedStarts = 0
        var downloadCount = 0
        var ready: (() -> Void)?
        var finished: (() -> Void)?
        var failed: (() -> Void)?
        tts.pronunciationAudioURLResolver = { _, _ in URL(string: "https://example.com/audio.mp3") }
        tts.pronunciationAudioDownloader = .init { _ in
            downloadCount += 1
            return downloaded
        }
        tts.recordedAudioStartOverride = { playbackStarts += 1 }
        tts.synthesizedSpeechStartOverride = { _ in synthesizedStarts += 1 }
        let firstLoaded = expectation(description: "first recorded item loaded")
        tts.recordedAudioPlaybackOverride = { _, _, onReady, onFinish, onFailure in
            ready = onReady
            finished = onFinish
            failed = onFailure
            firstLoaded.fulfill()
        }
        tts.speakJapanese(expression: expression, readingKana: "よみ")
        await fulfillment(of: [firstLoaded], timeout: 1)
        let oldReady = try XCTUnwrap(ready)
        let oldFinished = try XCTUnwrap(finished)
        let oldFailed = try XCTUnwrap(failed)
        oldReady()
        oldReady()
        oldFinished()
        oldFailed()
        XCTAssertEqual(playbackStarts, 0)
        XCTAssertEqual(synthesizedStarts, 0)
        XCTAssertFalse(tts.isPlaying)
        XCTAssertEqual(activationCount, 1)
        XCTAssertEqual(deactivationCount, 0)
        XCTAssertEqual(ManabiSpokenAudioSession.activeLeaseCountForTesting, 0)
        XCTAssertEqual(try Data(contentsOf: cached), Data([0]))

        ManabiSpokenAudioSession.activationOverrideForTesting = { _ in activationCount += 1 }
        let recoveryLoaded = expectation(description: "replacement recorded item loaded")
        tts.recordedAudioPlaybackOverride = { _, _, onReady, onFinish, _ in
            ready = onReady
            finished = onFinish
            recoveryLoaded.fulfill()
        }
        tts.speakJapanese(expression: expression, readingKana: "よみ")
        await fulfillment(of: [recoveryLoaded], timeout: 1)
        try XCTUnwrap(ready)()
        oldReady()
        oldFinished()
        oldFailed()
        XCTAssertEqual(playbackStarts, 1)
        XCTAssertEqual(synthesizedStarts, 0)
        XCTAssertTrue(tts.isPlaying)
        XCTAssertEqual(activationCount, 2)
        XCTAssertEqual(downloadCount, 1)
        XCTAssertEqual(ManabiSpokenAudioSession.activeLeaseCountForTesting, 1)
        XCTAssertEqual(try Data(contentsOf: cached), Data([0]))
        try XCTUnwrap(finished)()
        XCTAssertFalse(tts.isPlaying)
        XCTAssertEqual(deactivationCount, 1)
        XCTAssertEqual(ManabiSpokenAudioSession.activeLeaseCountForTesting, 0)
    }

    #if os(macOS)
    @MainActor
    func testCancelledAutomaticPronunciationDoesNotPublishAndAllowsReplacement() async throws {
        let defaults = UserDefaults.standard
        let previousEnabled = defaults.object(forKey: "ttsEnabled")
        let previousPaused = defaults.object(forKey: "ttsTemporarilyPaused")
        let tts = JapaneseTTS()
        let download = PronunciationDownloadGate()
        addTeardownBlock { @MainActor in
            tts.speechRequestCompletionOverride = nil
            ManabiSpokenAudioSession.deactivationOverrideForTesting = {}
            await download.track(tts.speechRequestTaskForTesting)
            tts.cancelSpeechRequestForTesting()
            await download.cancelAndJoin()
            await download.removeFiles()
            defaults.set(previousEnabled, forKey: "ttsEnabled")
            defaults.set(previousPaused, forKey: "ttsTemporarilyPaused")
            ManabiSpokenAudioSession.resetForTesting()
        }
        ManabiSpokenAudioSession.resetForTesting()
        configureAudioSessionForTesting()
        defaults.set(true, forKey: "ttsEnabled")
        defaults.set(false, forKey: "ttsTemporarilyPaused")

        let expression = "cancelled-automatic-\(UUID().uuidString)"
        let temporaryURL = try makeTemporaryAudioFile()
        await download.trackFile(temporaryURL)
        let cachedURL = try pronunciationCacheURL(expression: expression, reading: "よみ")
        await download.trackFile(cachedURL)
        let started = expectation(description: "automatic pronunciation download started")
        var recordedStarts = 0
        var utterances = [AVSpeechUtterance]()
        tts.pronunciationAudioURLResolver = { _, _ in URL(string: "https://example.com/audio.mp3") }
        tts.pronunciationAudioDownloader = .init { _ in
            started.fulfill()
            return try await download.value()
        }
        tts.recordedAudioPlaybackOverride = { _, _, _, _, _ in recordedStarts += 1 }
        tts.synthesizedSpeechVoiceResolverOverride = { nil }
        tts.synthesizedSpeechStartOverride = { utterances.append($0) }

        let request = Task { @MainActor in
            await tts.speakJapaneseIfUnmuted(expression: expression, readingKana: "よみ")
        }
        await download.track(request)
        await fulfillment(of: [started], timeout: 1)
        request.cancel()
        await download.resolve(.success(temporaryURL))
        await request.value
        XCTAssertFalse(FileManager.default.fileExists(atPath: cachedURL.path))
        XCTAssertEqual(recordedStarts, 0)
        XCTAssertTrue(utterances.isEmpty)
        XCTAssertFalse(tts.isPlaying)
        XCTAssertEqual(ManabiSpokenAudioSession.activeLeaseCountForTesting, 0)

        tts.speakJapanese(expression: "よみ")
        let replacement = try XCTUnwrap(tts.speechRequestTaskForTesting)
        await download.track(replacement)
        await replacement.value
        XCTAssertEqual(utterances.count, 1)
        XCTAssertTrue(tts.isPlaying)
        XCTAssertEqual(ManabiSpokenAudioSession.activeLeaseCountForTesting, 1)
        tts.handleSynthesizedUtteranceEvent(try XCTUnwrap(utterances.last))
        XCTAssertFalse(tts.isPlaying)
        XCTAssertEqual(ManabiSpokenAudioSession.activeLeaseCountForTesting, 0)
    }
    #endif

    private actor PronunciationDownloadGate {
        private var result: Result<URL, Error>?
        private var continuations = [CheckedContinuation<URL, Error>]()
        private var requestTasks = [Task<Void, Never>]()
        private var cleanupURLs = [URL]()

        func value() async throws -> URL {
            if let result { return try result.get() }
            return try await withCheckedThrowingContinuation { continuation in
                continuations.append(continuation)
            }
        }

        func resolve(_ result: Result<URL, Error>) {
            guard self.result == nil else { return }
            self.result = result
            let pending = continuations
            continuations.removeAll()
            for continuation in pending { continuation.resume(with: result) }
        }

        func track(_ task: Task<Void, Never>?) {
            if let task { requestTasks.append(task) }
        }

        func trackFile(_ url: URL) {
            cleanupURLs.append(url)
        }

        func removeFiles() {
            for url in cleanupURLs { try? FileManager.default.removeItem(at: url) }
            cleanupURLs.removeAll()
        }

        func cancelAndJoin() async {
            let tasks = requestTasks
            requestTasks.removeAll()
            tasks.forEach { $0.cancel() }
            resolve(.failure(CancellationError()))
            for task in tasks { await task.value }
        }
    }

    private func makeTemporaryAudioFile() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("mp3")
        try Data([0]).write(to: url)
        return url
    }

    private func pronunciationCacheURL(expression: String, reading: String) throws -> URL {
        let directory = try FileManager.default.url(
            for: .cachesDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        return directory
            .appendingPathComponent("audio")
            .appendingPathComponent("tofugu")
            .appendingPathComponent(JapaneseTTS.pronunciationCacheFilename(expression: expression, readingKana: reading))
    }

    @MainActor
    private func configureAudioSessionForTesting() {
        ManabiSpokenAudioSession.activationOverrideForTesting = { _ in }
        ManabiSpokenAudioSession.deactivationOverrideForTesting = {}
    }
#endif

    func testKanaScriptConversionPreservesNoOpInputAndConvertsMatchingScript() {
        XCTAssertEqual("かな漢字".withKatakanaToHiragana, "かな漢字")
        XCTAssertEqual("カナ漢字".withKatakanaToHiragana, "かな漢字")
        XCTAssertEqual("カナ漢字".withHiraganaToKatakana, "カナ漢字")
        XCTAssertEqual("かな漢字".withHiraganaToKatakana, "カナ漢字")
    }

    func testKanaIterationMarkExpansion() {
        XCTAssertNil("普通の言葉".expandingJapaneseKanaIterationMarks())
        XCTAssertEqual("すゝめ".expandingJapaneseKanaIterationMarks(), "すすめ")
        XCTAssertEqual("いすゞ".expandingJapaneseKanaIterationMarks(), "いすず")
        XCTAssertEqual("クヽ".expandingJapaneseKanaIterationMarks(), "クク")
        XCTAssertEqual("スヾ".expandingJapaneseKanaIterationMarks(), "スズ")
        let decomposedZu = "す\u{3099}"
        XCTAssertEqual((decomposedZu + "ゝ").expandingJapaneseKanaIterationMarks(), decomposedZu + "す")
        XCTAssertEqual((decomposedZu + "ゞ").expandingJapaneseKanaIterationMarks(), decomposedZu + "ず")
    }

    func testIterationMarksSelectVoicingIndependentlyOfSourceSoundMarks() {
        // Unicode 17, section 18.4.1: the iteration mark selects unvoiced or voiced.
        // Section 18.4.2 gives the katakana marks the same function.
        let cases = [
            ("がゝ", "がか"), ("がゞ", "がが"),
            ("ぱゝ", "ぱは"), ("ぱゞ", "ぱば"),
            ("ガヽ", "ガカ"), ("ガヾ", "ガガ"),
            ("パヽ", "パハ"), ("パヾ", "パバ"),
            ("か\u{3099}ゝ", "か\u{3099}か"), ("か\u{3099}ゞ", "か\u{3099}が"),
            ("は\u{309A}ゝ", "は\u{309A}は"), ("は\u{309A}ゞ", "は\u{309A}ば"),
            ("カ\u{3099}ヽ", "カ\u{3099}カ"), ("カ\u{3099}ヾ", "カ\u{3099}ガ"),
            ("ハ\u{309A}ヽ", "ハ\u{309A}ハ"), ("ハ\u{309A}ヾ", "ハ\u{309A}バ")
        ]
        for (source, expected) in cases {
            // Byte comparison also proves that the original source syllable stays intact.
            XCTAssertEqual(source.expandingJapaneseKanaIterationMarks().map { Array($0.utf8) },
                           Array(expected.utf8), source)
            let substring = ("A" + source + "Z").dropFirst().dropLast()
            XCTAssertEqual(substring.expandingJapaneseKanaIterationMarks().map { Array($0.utf8) },
                           Array(expected.utf8), source)
        }
    }

    func testIterationExpansionPreservesUnsupportedAndLeadingMarkFallback() {
        for source in ["ゝかな", "ゞかな", "ヽカナ", "ヾカナ", "Aゝ", "猫ヾ", "か ゝ", "すゝ猫ヾ"] {
            XCTAssertNil(source.expandingJapaneseKanaIterationMarks(), source)
        }
        XCTAssertNil("がぱガパ".expandingJapaneseKanaIterationMarks())
        XCTAssertEqual("かゝゞ".expandingJapaneseKanaIterationMarks(), "かかが")
    }

    func testDecomposedIterationMarkIsOneVoicedTokenBeforeAnotherMark() {
        let cases = [
            ("かゝ\u{3099}", "かが"), ("パヽ\u{3099}", "パバ"),
            ("かゝ\u{3099}ゝ", "かがか"), ("カヽ\u{3099}ヽ", "カガカ"),
            ("ぱゝ\u{3099}ゝ", "ぱばは"), ("パヽ\u{3099}ヽ", "パバハ"),
            ("か\u{3099}ゝ\u{3099}ゝ", "か\u{3099}がか"),
            ("は\u{309A}ゝ\u{3099}ゝ", "は\u{309A}ばは"),
            ("かゞ\u{3099}ゝ", "かが\u{3099}か")
        ]
        for (source, expected) in cases {
            XCTAssertEqual(source.expandingJapaneseKanaIterationMarks().map { Array($0.utf8) },
                           Array(expected.utf8), source)
            let substring = ("A" + source + "Z").dropFirst().dropLast()
            XCTAssertEqual(substring.expandingJapaneseKanaIterationMarks().map { Array($0.utf8) },
                           Array(expected.utf8), source)
        }
        XCTAssertNil("ゝ\u{3099}ゝ".expandingJapaneseKanaIterationMarks())
        XCTAssertNil("Aゝ\u{3099}ゝ".expandingJapaneseKanaIterationMarks())
    }


    
    // MARK: - withKanaToRomaji Tests
    
    func testBasicHiragana() {
        let cases: [(String, String)] = [
            ("あいうえお", "aiueo"),
            ("かきくけこ", "kakikukeko"),
            ("さしすせそ", "sasisuseso"),
            ("たちつてと", "tachitsuteto"),
            ("なにぬねの", "naninuneno"),
            ("はひふへほ", "hahifuheho"),
            ("まみむめも", "mamimumemo"),
            ("やゆよ", "yayuyo"),
            ("らりるれろ", "rarirurero"),
            ("わをん", "wawon")
        ]
        for (kana, expected) in cases {
            XCTAssertEqual(kana.withKanaToRomaji, expected, kana)
        }
    }
    
    func testBasicKatakana() {
        let cases: [(String, String)] = [
            ("アイウエオ", "aiueo"),
            ("カキクケコ", "kakikukeko"),
            ("サシスセソ", "sasisuseso"),
            ("タチツテト", "tachitsuteto"),
            ("ナニヌネノ", "naninuneno"),
            ("ハヒフヘホ", "hahifuheho"),
            ("マミムメモ", "mamimumemo"),
            ("ヤユヨ", "yayuyo"),
            ("ラリルレロ", "rarirurero"),
            ("ワヲン", "wawon")
        ]
        for (kana, expected) in cases {
            XCTAssertEqual(kana.withKanaToRomaji, expected, kana)
        }
    }

    func testHalfwidthKatakanaRomanizesLikeFullwidthKatakana() {
        for (halfwidth, fullwidth, romaji, hepburn) in [
            ("ｺｰﾋｰ", "コーヒー", "koohii", "koohii"),
            ("ｶﾞｯｺｳ", "ガッコウ", "gakkou", "gakkou"),
            ("ﾊﾟﾝ", "パン", "pan", "pan"),
            ("ｼｬﾂ", "シャツ", "syatsu", "shatsu"),
            ("ﾃｨｰ", "ティー", "thii", "tii"),
            ("ｳﾞｧ", "ヴァ", "va", "va"),
            ("ﾎﾝﾔ", "ホンヤ", "hon'ya", "hon'ya")
        ] {
            XCTAssertEqual(halfwidth.withKanaToRomaji, romaji, halfwidth)
            XCTAssertEqual(halfwidth.withKanaToRomaji, fullwidth.withKanaToRomaji, halfwidth)
            XCTAssertEqual(halfwidth.withKanaToBeginnerHepburnRomaji, hepburn, halfwidth)
            XCTAssertEqual(halfwidth.withKanaToBeginnerHepburnRomaji, fullwidth.withKanaToBeginnerHepburnRomaji, halfwidth)
        }
    }

    func testRomanizationPreservesWidthOutsideKatakanaRuns() {
        let mixed = "Ａ①ｼｬ｡ﾊﾟ😊！"
        XCTAssertEqual(mixed.withKanaToRomaji, "Ａ①sya｡pa😊!")
        XCTAssertEqual(mixed.withKanaToBeginnerHepburnRomaji, "Ａ①sha｡pa😊!")
    }

    func testRomanizationRecognizesMixedWidthSoundMarks() {
        let mixed = "カﾞｶ\u{3099} ハﾟﾊ\u{309A}"
        XCTAssertEqual(mixed.withKanaToRomaji, "gaga papa")
        XCTAssertEqual(mixed.withKanaToBeginnerHepburnRomaji, "gaga papa")
    }
    
    func testYoonAndDigraphs() {
        let cases: [(String, String)] = [
            ("きゃきゅきょ", "kyak Yukyo".replacingOccurrences(of: " ", with: "").lowercased()), // guard against accidental spaces
            ("しゃしゅしょ", "syasyusyo"),
            ("ちゃちゅちょ", "chachucho"),
            ("じゃじゅじょ", "zyazyuzyo"),
            ("にゃにゅにょ", "nyanyunyo"),
            ("ひゃひゅひょ", "hyahyu hyo".replacingOccurrences(of: " ", with: "")),
            ("みゃみゅみょ", "myamyumyo"),
            ("りゃりゅりょ", "ryaryuryo"),
            ("しぇ", "she"),
            ("ちぇ", "che"),
            ("じぇ", "je"),
            ("てぃ", "thi"),
            ("でゅ", "dhu"),
            ("ふぁふぃふぇふぉ", "fafif efo".replacingOccurrences(of: " ", with: "")),
            ("つぁつぃつぇつぉ", "tsatsitse tso".replacingOccurrences(of: " ", with: "")),
            ("ゔぁゔぃゔゔぇゔぉ", "vavivuv evo".replacingOccurrences(of: " ", with: "")),
            ("うぃうぇうぉ", "whiwhewho"),
            ("くぁくぃくぅくぇくぉ", "kwakwikwukwekwo"),
            ("ぐぁぐぃぐぅぐぇぐぉ", "gwagwigwugwegwo")
        ]
        for (kana, expected) in cases {
            XCTAssertEqual(kana.withKanaToRomaji, expected, kana)
        }
    }
    
    func testBeginnerSokuonBeforeVowelsUsesTheSameFallbackAsASplitReading() {
        for (kana, expected) in [("えっうそ", "etuso"), ("アッオ", "ato"), ("っあ", "a")] {
            XCTAssertEqual(kana.withKanaToBeginnerHepburnRomaji, expected, kana)
        }
        XCTAssertEqual("えっうそ".withKanaToRomaji, "extuuso")
        XCTAssertEqual("まっちゃ".withKanaToBeginnerHepburnRomaji, "maccha")
    }

    func testLongVowelsStayWithinTheCurrentKanaRun() {
        let cases = [
            ("エー、ーオ", "ee,o"), ("イ ー", "i "), ("あ猫ーか", "a猫ka"),
            ("Aー", "A"), ("キューーー", "kyuuuu"), ("コーヒー", "koohii"),
        ]
        for (kana, expected) in cases {
            XCTAssertEqual(kana.withKanaToRomaji, expected, kana)
            XCTAssertEqual(kana.withKanaToBeginnerHepburnRomaji, expected, kana)
        }
    }

    func testRoundTripDistinguishesRepeatedNasalsAndSmallTsuBeforeN() {
        for kana in ["んん", "んんあ", "んんな", "んんん", "あっな", "っにゃ", "んっの"] {
            XCTAssertEqual(kana.withKanaToRomaji.withRomajiToHiragana, kana, kana)
        }
        XCTAssertEqual("みんな".withKanaToRomaji, "minna")
        XCTAssertEqual("こんにゃく".withKanaToRomaji, "konnyaku")
    }

    func testSokuonFlushesAtNonGeminableBoundaries() {
        let romajiCases: [(String, String)] = [
            ("あっ！か", "axtu!ka"),
            ("っん", "xtun"),
            ("あっん", "axtun"),
            ("あっ か", "axtu ka"),
            ("あっ猫か", "axtu猫ka"),
            ("あっーか", "axtuuka"),
            ("っ！か", "xtu!ka"),
            ("っっ", "xtuxtu"),
            ("っっか", "xtukka"),
        ]
        for (kana, expected) in romajiCases {
            XCTAssertEqual(kana.withKanaToRomaji, expected, kana)
        }
        XCTAssertEqual("っっ".withKanaToRomaji.withRomajiToHiragana, "っっ")
        XCTAssertEqual("っっか".withKanaToRomaji.withRomajiToHiragana, "っっか")

        let hepburnCases: [(String, String)] = [
            ("あっ！か", "at!ka"),
            ("っん", "n"),
            ("あっん", "atn"),
            ("あっ か", "at ka"),
            ("あっ猫か", "at猫ka"),
            ("あっーか", "ataka"),
            ("っ！か", "!ka"),
            ("！っ！", "!!"),
        ]
        for (kana, expected) in hepburnCases {
            XCTAssertEqual(kana.withKanaToBeginnerHepburnRomaji, expected, kana)
        }
    }

    func testSokuon() {
        XCTAssertEqual("きって".withKanaToRomaji, "kitte")
        XCTAssertEqual("キャップ".withKanaToRomaji, "kyappu")
        // Unknown next romaji-leading vowel -> falls back to "xtu"
        XCTAssertEqual("っ".withKanaToRomaji, "xtu")
    }
    
    func testChoonpu() {
        XCTAssertEqual("スーパー".withKanaToRomaji, "suupaa")
        XCTAssertEqual("らーめん".withKanaToRomaji, "raamen")
    }
    
    func testNBeforeVowelOrY() {
        XCTAssertEqual("ほん".withKanaToRomaji, "hon")
        XCTAssertEqual("こんや".withKanaToRomaji, "kon'ya")
        XCTAssertEqual("かんい".withKanaToRomaji, "kan'i")
        XCTAssertEqual("しんよう".withKanaToRomaji, "sin'you")
    }
    
    func testPunctuationAndSpaces() {
        XCTAssertEqual("こんにちは。".withKanaToRomaji, "konnichiha.")
        XCTAssertEqual("はい、そうです！".withKanaToRomaji, "hai,soudesu!")
        XCTAssertEqual("テスト　テスト？".withKanaToRomaji, "tesuto tesuto?")
    }
    
    func testMixedContentPassthrough() {
        XCTAssertEqual("東京タワー is 高い".withKanaToRomaji, "東京tawaa is 高i")
        XCTAssertEqual("A😊カナ".withKanaToRomaji, "A😊kana")
    }

    func testKanjiCount() {
        XCTAssertEqual("物凄い".kanjiCount, 2)
        XCTAssertEqual("食べる".kanjiCount, 1)
        XCTAssertEqual("スピードスケート".kanjiCount, 0)
        XCTAssertEqual("𠀋百円".kanjiCount, 3)
    }

    func testOrderedDistinctKanji() {
        XCTAssertEqual("百円百".orderedDistinctKanji, ["百", "円"])
        XCTAssertEqual("スピードスケート".orderedDistinctKanji, [])
        XCTAssertEqual("𠀋百円𠀋".orderedDistinctKanji, ["𠀋", "百", "円"])
    }

    func testASCIIRepresentationPreservesASCIIAndEncodesUnicodeScalars() {
        let input = "A雨𠀋e\u{301}"
        let encoded = "A\\\\U000096E8\\\\U0002000Be\\\\U00000301"

        XCTAssertEqual(input.asciiRepresentation, encoded)
        XCTAssertEqual(encoded.fromAsciiRepresentation(), input)
        XCTAssertEqual("plain-ASCII_123".asciiRepresentation, "plain-ASCII_123")
    }
    
    func testTrailingSokuonEdgeCase() {
        XCTAssertEqual("あっ".withKanaToRomaji, "axtu")
    }
    
    func testRomajiSyllabicNPreservesFollowingNMora() {
        for (romaji, kana) in [
            ("nna", "んな"), ("nni", "んに"), ("nnu", "んぬ"),
            ("nne", "んね"), ("nno", "んの"),
            ("nnya", "んにゃ"), ("nnyi", "んにぃ"), ("nnyu", "んにゅ"),
            ("nnye", "んにぇ"), ("nnyo", "んにょ"),
            ("kanni", "かんに"), ("konnichiha", "こんにちは"),
            ("annai", "あんない"), ("konnyaku", "こんにゃく"),
            ("onna", "おんな"), ("shinnyuu", "しんにゅう"),
            ("NNA", "んな"), ("nnYA", "んにゃ")
        ] {
            XCTAssertEqual(romaji.withRomajiToHiragana, kana, romaji)
        }
    }

    func testRomajiSyllabicNPreservesBoundariesAndSokuon() {
        for (romaji, kana) in [
            ("n", "ん"), ("nn", "ん"), ("n'", "ん"),
            ("n'a", "んあ"), ("n'ya", "んや"),
            ("kanpai", "かんぱい"), ("kan.", "かん。"), ("nn!", "ん！"),
            ("nny", "んy"),
            ("kappa", "かっぱ"), ("gakkou", "がっこう"),
            ("kitte", "きって"), ("massugu", "まっすぐ")
        ] {
            XCTAssertEqual(romaji.withRomajiToHiragana, kana, romaji)
        }
    }

    func testKanaRomajiRoundTripsBeforeNMorae() {
        for kana in ["かんに", "こんにちは", "あんない", "こんにゃく", "おんな", "しんにゅう"] {
            XCTAssertEqual(kana.withKanaToRomaji.withRomajiToHiragana, kana)
            XCTAssertEqual(kana.withKanaToBeginnerHepburnRomaji.withRomajiToHiragana, kana)
        }
    }

    func testRoundTripWithRomajiToHiragana() {
        // These should round-trip under the same scheme used by the forward mapper.
        let romajiSamples = [
            "sya", "cha", "si", "chi", "tsu", "kya", "hon", "kon'ya", "raamen", "suupaa"
        ]
        for r in romajiSamples {
            let roundTripped = r.withRomajiToHiragana.withKanaToRomaji
            XCTAssertEqual(roundTripped, r, "Round-trip failed for \(r)")
        }
    }

    func testBeginnerHepburnRomajiUsesLearnerSpellings() {
        XCTAssertEqual("しちつふじ".withKanaToBeginnerHepburnRomaji, "shichitsufuji")
        XCTAssertEqual("つ".withKanaToBeginnerHepburnRomaji, "tsu")
        XCTAssertEqual("つく".withKanaToBeginnerHepburnRomaji, "tsuku")
        XCTAssertEqual("ティー".withKanaToBeginnerHepburnRomaji, "tii")
        XCTAssertEqual("しゃしゅしょ".withKanaToBeginnerHepburnRomaji, "shashusho")
        XCTAssertEqual("じゃじゅじょ".withKanaToBeginnerHepburnRomaji, "jajujo")
    }

    func testBeginnerHepburnRomajiLongVowelsAndSokuon() {
        XCTAssertEqual("がっこう".withKanaToBeginnerHepburnRomaji, "gakkou")
        XCTAssertEqual("コーヒー".withKanaToBeginnerHepburnRomaji, "koohii")
        XCTAssertEqual("こっち".withKanaToBeginnerHepburnRomaji, "kocchi")
        XCTAssertEqual("まっちゃ".withKanaToBeginnerHepburnRomaji, "maccha")
        XCTAssertEqual("ひっしゃ".withKanaToBeginnerHepburnRomaji, "hissha")
        XCTAssertEqual("ひっ".withKanaToBeginnerHepburnRomaji, "hit")
    }

    func testBeginnerHepburnRomajiNBeforeVowelOrY() {
        XCTAssertEqual("ほん".withKanaToBeginnerHepburnRomaji, "hon")
        XCTAssertEqual("んあ".withKanaToBeginnerHepburnRomaji, "n'a")
        XCTAssertEqual("んや".withKanaToBeginnerHepburnRomaji, "n'ya")
        XCTAssertEqual("しんよう".withKanaToBeginnerHepburnRomaji, "shin'you")
    }

    @MainActor
    func testRecordedAudioCachesSafelyWhenExpressionOrReadingContainsSlash() async throws {
        ManabiSpokenAudioSession.resetForTesting()
        defer { ManabiSpokenAudioSession.resetForTesting() }
        configureAudioSessionForTesting()

        let expression = "slash/\(UUID().uuidString)"
        let reading = "えー/びー"
        let downloaded = try makeTemporaryAudioFile()
        let expectedCacheURL = try pronunciationCacheURL(expression: expression, reading: reading)
        defer {
            try? FileManager.default.removeItem(at: downloaded)
            try? FileManager.default.removeItem(at: expectedCacheURL)
        }

        let tts = JapaneseTTS()
        tts.synthesizedSpeechVoiceResolverOverride = { nil }
        var synthesizedStarts = 0
        var playedURL: URL?
        let playbackStarted = expectation(description: "recorded audio played")
        tts.pronunciationAudioURLResolver = { _, _ in URL(string: "https://example.com/slash.mp3") }
        tts.pronunciationAudioDownloader = .init { _ in downloaded }
        tts.synthesizedSpeechStartOverride = { _ in synthesizedStarts += 1 }
        tts.recordedAudioPlaybackOverride = { url, _, _, onFinish, _ in
            playedURL = url
            playbackStarted.fulfill()
            onFinish()
        }

        tts.speakJapanese(expression: expression, readingKana: reading)
        await fulfillment(of: [playbackStarted], timeout: 1)

        XCTAssertEqual(synthesizedStarts, 0)
        XCTAssertEqual(playedURL, expectedCacheURL)
        XCTAssertEqual(expectedCacheURL.deletingLastPathComponent().lastPathComponent, "tofugu")
        XCTAssertTrue(FileManager.default.fileExists(atPath: expectedCacheURL.path))
    }

    @MainActor
    func testOverlappingSpeakJapaneseCancelsDownloadStartedBySpeakJapaneseIfUnmuted() async throws {
#if targetEnvironment(simulator)
        throw XCTSkip("JapaneseTTS.ttsEnabled() is disabled in simulator builds")
#else
        ManabiSpokenAudioSession.resetForTesting()
        defer { ManabiSpokenAudioSession.resetForTesting() }
        configureAudioSessionForTesting()

        let previousEnabled = UserDefaults.standard.object(forKey: "ttsEnabled")
        let previousPaused = UserDefaults.standard.object(forKey: "ttsTemporarilyPaused")
        defer {
            if let previousEnabled {
                UserDefaults.standard.set(previousEnabled, forKey: "ttsEnabled")
            } else {
                UserDefaults.standard.removeObject(forKey: "ttsEnabled")
            }
            if let previousPaused {
                UserDefaults.standard.set(previousPaused, forKey: "ttsTemporarilyPaused")
            } else {
                UserDefaults.standard.removeObject(forKey: "ttsTemporarilyPaused")
            }
        }
        UserDefaults.standard.set(true, forKey: "ttsEnabled")
        UserDefaults.standard.set(false, forKey: "ttsTemporarilyPaused")

        let tts = JapaneseTTS()
        tts.synthesizedSpeechVoiceResolverOverride = { nil }
        let downloadStarted = expectation(description: "unmuted download started")
        let downloadCancelled = expectation(description: "unmuted download cancelled")
        let replacementStarted = expectation(description: "replacement synthesis started")
        var replacementUtterance: AVSpeechUtterance?
        tts.pronunciationAudioURLResolver = { expression, _ in
            URL(string: "https://example.com/\(expression).mp3")
        }
        tts.pronunciationAudioDownloader = .init { _ in
            downloadStarted.fulfill()
            do {
                try await Task.sleep(nanoseconds: 10_000_000_000)
                throw CancellationError()
            } catch {
                downloadCancelled.fulfill()
                throw error
            }
        }
        tts.synthesizedSpeechStartOverride = { utterance in
            replacementUtterance = utterance
            replacementStarted.fulfill()
        }

        let unmutedTask = Task { @MainActor in
            await tts.speakJapaneseIfUnmuted(expression: "cancel-me-\(UUID().uuidString)", readingKana: "よみ")
        }
        await fulfillment(of: [downloadStarted], timeout: 1)

        tts.speakJapanese(expression: "replacement", readingKana: nil)
        await fulfillment(of: [downloadCancelled, replacementStarted], timeout: 1)
        await unmutedTask.value

        XCTAssertTrue(tts.isPlaying)
        tts.handleSynthesizedUtteranceEvent(try XCTUnwrap(replacementUtterance))
        XCTAssertFalse(tts.isPlaying)
#endif
    }

    func testPronunciationCacheFilenameSanitizesSeparatorsAndCapsByteLength() {
        let normal = JapaneseTTS.pronunciationCacheFilename(expression: "猫", readingKana: "ねこ")
        XCTAssertEqual(normal, "猫【ねこ】.mp3")

        let unsafe = JapaneseTTS.pronunciationCacheFilename(expression: "../a\\b:c\0", readingKana: "x/y:z")
        XCTAssertFalse(unsafe.contains("/"))
        XCTAssertFalse(unsafe.contains("\\"))
        XCTAssertFalse(unsafe.contains(":"))
        XCTAssertFalse(unsafe.contains("\0"))
        XCTAssertTrue(unsafe.hasSuffix(".mp3"))

        let longExpression = String(repeating: "漢", count: 100)
        let longA = JapaneseTTS.pronunciationCacheFilename(expression: longExpression, readingKana: "かん")
        let longB = JapaneseTTS.pronunciationCacheFilename(expression: longExpression + "字", readingKana: "かん")
        XCTAssertLessThanOrEqual(longA.utf8.count, 255)
        XCTAssertLessThanOrEqual(longB.utf8.count, 255)
        XCTAssertNotEqual(longA, longB)
        XCTAssertTrue(longA.hasSuffix(".mp3"))
    }

    func testFromAsciiRepresentationRejectsTruncatedAndSignedEscapes() {
        XCTAssertEqual("\\\\U41".fromAsciiRepresentation(), "\\\\U41")
        XCTAssertEqual("\\\\U0000".fromAsciiRepresentation(), "\\\\U0000")
        XCTAssertEqual("\\\\U+0000041".fromAsciiRepresentation(), "\\\\U+0000041")
        XCTAssertEqual("A\\\\U000096E8\\\\U41".fromAsciiRepresentation(), "A雨\\\\U41")
        XCTAssertEqual("\\\\U00000041".fromAsciiRepresentation(), "A")
    }

    func testRomajiToHiraganaDoubleNBeforeVowelsYAndEdgeCases() {
        let cases: [(String, String)] = [
            ("minna", "みんな"),
            ("onna", "おんな"),
            ("konnichiwa", "こんにちわ"),
            ("zannen", "ざんねん"),
            ("annai", "あんない"),
            ("konnyaku", "こんにゃく"),
            ("nna", "んな"),
            ("nnna", "んな"),
            ("konnnichiwa", "こんにちわ"),
            ("nn", "ん"),
            ("honn", "ほん"),
            ("honnto", "ほんと"),
            ("nnn", "んん"),
            ("kon'ya", "こんや"),
            ("kan'i", "かんい"),
            ("MINNA", "みんな"),
        ]
        for (romaji, expected) in cases {
            XCTAssertEqual(romaji.withRomajiToHiragana, expected, romaji)
        }
    }

    func testRomajiToHiraganaPreservesLeadingConsonantForNonYoonTriples() {
        XCTAssertEqual("gym".withRomajiToHiragana, "gym")
        XCTAssertEqual("type".withRomajiToHiragana, "tyぺ")
        XCTAssertEqual("kya".withRomajiToHiragana, "きゃ")
        XCTAssertEqual("kyu".withRomajiToHiragana, "きゅ")
        XCTAssertEqual("kyo".withRomajiToHiragana, "きょ")
    }

    func testRendakuVariationsHandlesNormalAndBridgedStrings() {
        XCTAssertEqual(rendakuVariations(wordKana: "はな", accumulatedOutputText: "生け"), ["ばな", "ぱな"])
        let bridged = NSString(string: "かわ") as String
        XCTAssertEqual(rendakuVariations(wordKana: bridged, accumulatedOutputText: "小"), ["がわ"])
    }
}
