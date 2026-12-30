import SwiftUI
#if os(iOS)
import AudioToolbox
import UIKit
#endif
import Speech
import AVFoundation
import Combine
import CryptoKit

struct JapanesePronunciationAudioDownloader {
    var download: (URL) async throws -> URL

    static let live = Self { url in
        let (temporaryURL, response) = try await URLSession.shared.download(from: url)
        do {
            try validate(response: response)
            return temporaryURL
        } catch {
            try? FileManager.default.removeItem(at: temporaryURL)
            throw error
        }
    }

    static func validate(response: URLResponse) throws {
        guard let response = response as? HTTPURLResponse,
              (200...299).contains(response.statusCode) else {
            throw URLError(.badServerResponse)
        }
    }
}


#if os(iOS)
@MainActor
private final class SafeSilentSwitchDetector {
    static let shared = SafeSilentSwitchDetector()

    private(set) var isMute = false
    private var isAvailable = false
    private var isPlaying = false
    private var isScheduled = false
    private var isPaused = false
    private var interval: TimeInterval = 0
    private var soundID: SystemSoundID = 0
    private let checkInterval: TimeInterval = 1.0

    private init() {
        guard let soundURL = Self.muteSoundURL() else {
            isAvailable = false
            return
        }

        var createdSoundID: SystemSoundID = 0
        guard AudioServicesCreateSystemSoundID(soundURL as CFURL, &createdSoundID) == kAudioServicesNoError else {
            isAvailable = false
            return
        }

        soundID = createdSoundID
        isAvailable = true

        var yes: UInt32 = 1
        AudioServicesSetProperty(
            kAudioServicesPropertyIsUISound,
            UInt32(MemoryLayout.size(ofValue: soundID)),
            &soundID,
            UInt32(MemoryLayout.size(ofValue: yes)),
            &yes
        )

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(didEnterBackground),
            name: UIApplication.didEnterBackgroundNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(willEnterForeground),
            name: UIApplication.willEnterForegroundNotification,
            object: nil
        )

        schedulePlaySound()
    }

    deinit {
        if soundID != 0 {
            AudioServicesDisposeSystemSoundID(soundID)
        }
        NotificationCenter.default.removeObserver(self)
    }

    private static func muteSoundURL() -> URL? {
        var candidates = [URL?]()

        candidates.append(Bundle.main.url(forResource: "mute", withExtension: "aiff"))

        let bundleNames = ["Mute", "Mute_Mute"]
        let searchRoots: [URL?] = [
            Bundle.main.resourceURL,
            Bundle.main.privateFrameworksURL,
            Bundle.main.bundleURL.appendingPathComponent("Frameworks"),
            Bundle.main.bundleURL,
        ]

        for root in searchRoots {
            candidates.append(root?.appendingPathComponent("Mute.framework/mute.aiff"))
            for bundleName in bundleNames {
                candidates.append(root?.appendingPathComponent("\(bundleName).bundle/mute.aiff"))
                candidates.append(root?.appendingPathComponent("Mute.framework/\(bundleName).bundle/mute.aiff"))
            }
        }

        return candidates.compactMap { $0 }.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    @objc private func didEnterBackground() {
        isPaused = true
    }

    @objc private func willEnterForeground() {
        isPaused = false
        if !isPlaying {
            schedulePlaySound()
        }
    }

    private func schedulePlaySound() {
        guard isAvailable, !isScheduled else { return }
        isScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + checkInterval) { [weak self] in
            guard let self else { return }
            self.isScheduled = false
            guard !self.isPaused else { return }
            self.playSound()
        }
    }

    private func playSound() {
        guard isAvailable, !isPaused, !isPlaying else { return }
        interval = Date.timeIntervalSinceReferenceDate
        isPlaying = true
        AudioServicesPlaySystemSoundWithCompletion(soundID) { [weak self] in
            Task { @MainActor in
                self?.soundFinishedPlaying()
            }
        }
    }

    private func soundFinishedPlaying() {
        isPlaying = false
        let elapsed = Date.timeIntervalSinceReferenceDate - interval
        isMute = elapsed < 0.1
        schedulePlaySound()
    }
}
#endif

public class JapaneseTTS: NSObject, ObservableObject {
    public static let shared = JapaneseTTS()

    private struct SpeechRequest {
        let id = UUID()
        let isAutomatic: Bool
        let onFinish: (@MainActor (UUID) -> Void)?

        @MainActor
        func notifyFinished() {
            guard let onFinish else { return }
            let id = id
            // Deliver after the caller receives the ID and playback cleanup ends.
            Task { @MainActor in onFinish(id) }
        }
    }
    
    @MainActor
    @Published public var isEnabled = false
    @MainActor
    @Published public var isPlaying = false
    
    @MainActor
    private var speechRequestTask: Task<Void, Never>?
    @MainActor
    private var activeSpeechRequest: SpeechRequest?
    @MainActor
    private lazy var automaticSpeechPauses = NSHashTable<AnyObject>(options: [.weakMemory, .objectPointerPersonality])
    @MainActor
    private var activeSpeechRequestID: UUID? { activeSpeechRequest?.id }
    @MainActor
    private var pendingPlayingState = false
    @MainActor
    private var isPublishingPlayingState = false
    @MainActor
    private var synthesizedJapaneseVoice: AVSpeechSynthesisVoice?
    @MainActor
    private var hasResolvedSynthesizedJapaneseVoice = false

    var pronunciationAudioDownloader = JapanesePronunciationAudioDownloader.live

#if DEBUG
    // Tests inject deterministic playback events so request ownership can be
    // exercised without media hardware.
    @MainActor var pronunciationAudioURLResolver = TofuguAudioIndex.audioURL
    @MainActor var recordedAudioPlaybackOverride: ((URL, String, @escaping () -> Void, @escaping () -> Void, @escaping () -> Void) -> Void)?
    @MainActor var recordedAudioStartOverride: (() -> Void)?
    @MainActor var synthesizedSpeechStartOverride: ((AVSpeechUtterance) -> Void)?
    @MainActor var synthesizedSpeechVoiceResolverOverride: (() -> AVSpeechSynthesisVoice?)?
    @MainActor var speechRequestCompletionOverride: (() -> Void)?
    @MainActor var speechRequestTaskForTesting: Task<Void, Never>? { speechRequestTask }
    @MainActor func cancelSpeechRequestForTesting() {
        if let requestID = activeSpeechRequestID {
            cancelPronunciation(requestID)
        }
    }
#endif
    
    enum JapaneseTTSError: Error {
        case audioFileDoesNotExist
    }
    
    @MainActor private lazy var player = AVPlayer()
    @MainActor private var playerItem: AVPlayerItem?
    @MainActor private var playerItemStatusCancellable: AnyCancellable?
    @MainActor private var playerItemCompletionCancellables = Set<AnyCancellable>()
    @MainActor private var shouldPlayOnceReady = false
    @MainActor private var activePronunciationPlaybackID: UUID?
    @MainActor private var activeUtterance: AVSpeechUtterance?
    @MainActor private var pronunciationSessionLease: ManabiSpokenAudioSessionLease?
    @MainActor private lazy var speechSynth: AVSpeechSynthesizer = {
        let synthesizer = AVSpeechSynthesizer()
        synthesizer.delegate = self
        return synthesizer
    }()

    // For Instagram-like behavior.
    private static var wasDeviceMuteOverriddenByUnmutingTts = false

    @MainActor
    private class func getTtsEnabled() -> Bool {
        if UserDefaults.standard.object(forKey: "ttsEnabled") == nil {
            UserDefaults.standard.set(true, forKey: "ttsEnabled")
            return true
        }
        return UserDefaults.standard.bool(forKey: "ttsEnabled")
    }
    
    @MainActor
    private class func ttsEnabled() -> Bool {
        let ttsTemporarilyPaused = UserDefaults.standard.object(forKey: "ttsTemporarilyPaused") as? Bool
        if ttsTemporarilyPaused == nil {
            UserDefaults.standard.set(false, forKey: "ttsTemporarilyPaused")
        }
#if targetEnvironment(simulator)
        return false
#elseif os(iOS)
        return (!SafeSilentSwitchDetector.shared.isMute || wasDeviceMuteOverriddenByUnmutingTts) && getTtsEnabled() && !(ttsTemporarilyPaused ?? false)
#else
        return getTtsEnabled() && !UserDefaults.standard.bool(forKey: "ttsTemporarilyPaused")
#endif
    }
    
    public override init() {
        super.init()
        if #available(iOS 17.0, macOS 14.0, watchOS 10.0, *) {
            NotificationCenter.default
                .addObserver(
                    self,
                    selector: #selector(handleAvailableVoicesDidChange),
                    name: AVSpeechSynthesizer.availableVoicesDidChangeNotification,
                    object: nil
                )
        }
        Task { @MainActor [weak self] in
            self?.refreshIsEnabled()
        }
    }

    @objc nonisolated
    private func handleAvailableVoicesDidChange() {
        Task { @MainActor [weak self] in
            self?.synthesizedJapaneseVoice = nil
            self?.hasResolvedSynthesizedJapaneseVoice = false
        }
    }

    @discardableResult
    @MainActor
    private func refreshIsEnabled() -> Bool {
        let enabled = Self.ttsEnabled() && !isAutomaticSpeechPaused
        isEnabled = enabled
        return enabled
    }
    
    /// Used for the user manually tapping to toggle, not for other programmatic manipulation.
    @MainActor
    public func toggleTts() async {
        let enabled = !Self.ttsEnabled()
        UserDefaults.standard.set(enabled, forKey: "ttsEnabled")

#if os(iOS)
        if enabled && SafeSilentSwitchDetector.shared.isMute {
            Self.wasDeviceMuteOverriddenByUnmutingTts = true
        }
#endif
        
        if enabled {
            Self.unpauseTts()
        }
        
        refreshIsEnabled()
    }
    
//    public class func muteTts() {
//        UserDefaults.standard.set(false, forKey: "ttsEnabled")
//    }
//    
//    public class func unmuteTts() {
//        UserDefaults.standard.set(false, forKey: "ttsEnabled")
//    }
    
    public static func temporarilyPauseTts() {
        UserDefaults.standard.set(true, forKey: "ttsTemporarilyPaused")
    }
    
    public static func unpauseTts() {
        UserDefaults.standard.set(false, forKey: "ttsTemporarilyPaused")
    }

    @MainActor
    public var isAutomaticSpeechPaused: Bool {
        automaticSpeechPauses.anyObject != nil
    }

    /// A player owns its pause only for the lifetime of its playback. Explicit
    /// Listen requests remain available even when automatic lookup speech is held.
    @MainActor
    public func setAutomaticSpeechPaused(_ paused: Bool, by owner: AnyObject) {
        if paused {
            automaticSpeechPauses.add(owner)
            if let request = activeSpeechRequest, request.isAutomatic {
                cancelPronunciation(request.id)
            }
        } else {
            automaticSpeechPauses.remove(owner)
        }
        refreshIsEnabled()
    }
    
    @MainActor
    private func resetPronunciationPlayback() {
        playerItemStatusCancellable = nil
        playerItemCompletionCancellables.removeAll()
        shouldPlayOnceReady = false
        activePronunciationPlaybackID = nil
        playerItem = nil
        player.pause()
        player.replaceCurrentItem(with: nil)
        activeUtterance = nil
        speechSynth.stopSpeaking(at: .immediate)
        try? pronunciationSessionLease?.release()
        pronunciationSessionLease = nil
        publishPlayingState(false)
    }

    @MainActor
    private func beginSpeechRequest(isAutomatic: Bool = false, onFinish: (@MainActor (UUID) -> Void)? = nil) -> UUID {
        let previous = activeSpeechRequest
        speechRequestTask?.cancel()
        speechRequestTask = nil
        let request = SpeechRequest(isAutomatic: isAutomatic, onFinish: onFinish)
        activeSpeechRequest = request
        resetPronunciationPlayback()
        previous?.notifyFinished()
        return request.id
    }

    @MainActor
    private func finishSpeechRequest(_ requestID: UUID) {
        guard let request = activeSpeechRequest, request.id == requestID else { return }
        activeSpeechRequest = nil
        speechRequestTask = nil
        resetPronunciationPlayback()
        if activeSpeechRequest == nil { refreshIsEnabled() }
        request.notifyFinished()
    }

    @MainActor
    private func acquirePronunciationSession() throws {
        if pronunciationSessionLease == nil {
            pronunciationSessionLease = try ManabiSpokenAudioSession.acquire(.pronunciation)
        }
    }

    @MainActor
    public func speakJapaneseIfUnmuted(expression: String, readingKana: String? = nil) async {
        guard refreshIsEnabled(), !isAutomaticSpeechPaused, !Task.isCancelled else { return }
        let requestID = beginSpeechRequest(isAutomatic: true)
        guard activeSpeechRequestID == requestID else { return }
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.performSpeakJapanese(
                expression: expression,
                readingKana: readingKana,
                requestID: requestID
            )
        }
        speechRequestTask = task
        await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        if activeSpeechRequestID == requestID {
            speechRequestTask = nil
        }
    }
    
    @MainActor
    public func speakJapanese(expression: String, readingKana: String? = nil) {
        speakJapanese(expression: expression, readingKana: readingKana, synthesisReadingKana: nil)
    }

    /// Uses the written reading to find a recording and the spoken reading for synthesized speech.
    @MainActor
    public func speakJapanese(expression: String, readingKana: String?, synthesisReadingKana: String?) {
        let requestID = beginSpeechRequest()
        queuePronunciation(
            expression: expression,
            readingKana: readingKana,
            synthesisReadingKana: synthesisReadingKana,
            requestID: requestID
        )
    }

    /// Starts explicit pronunciation. The main-actor callback receives the
    /// returned ID when the request finishes, fails, is canceled or is replaced.
    /// Callback delivery always follows the return from this method.
    @MainActor
    public func startPronunciation(
        expression: String,
        readingKana: String? = nil,
        onFinish: @escaping @MainActor (UUID) -> Void
    ) -> UUID {
        let requestID = beginSpeechRequest(onFinish: onFinish)
        queuePronunciation(expression: expression, readingKana: readingKana, requestID: requestID)
        return requestID
    }

    /// Stops pronunciation only if the supplied request still owns playback.
    @MainActor
    public func cancelPronunciation(_ requestID: UUID) {
        guard activeSpeechRequestID == requestID else { return }
        speechRequestTask?.cancel()
        finishSpeechRequest(requestID)
    }

    @MainActor
    private func queuePronunciation(
        expression: String,
        readingKana: String?,
        synthesisReadingKana: String? = nil,
        requestID: UUID
    ) {
        // A synchronous playback observer may already have replaced the request.
        guard activeSpeechRequestID == requestID else { return }
        speechRequestTask = Task { @MainActor [weak self] in
            await self?.performSpeakJapanese(
                expression: expression,
                readingKana: readingKana,
                synthesisReadingKana: synthesisReadingKana,
                requestID: requestID
            )
        }
    }

    @MainActor
    private func publishPlayingState(_ value: Bool) {
        // Published delivers before storing its value. A synchronous subscriber
        // may stop this request or replace it during delivery.
        pendingPlayingState = value
        guard !isPublishingPlayingState else { return }
        isPublishingPlayingState = true
        defer { isPublishingPlayingState = false }
        repeat {
            isPlaying = pendingPlayingState
        } while isPlaying != pendingPlayingState
    }

    @MainActor
    private func performSpeakJapanese(
        expression: String,
        readingKana: String?,
        synthesisReadingKana: String? = nil,
        requestID: UUID
    ) async {
        defer {
#if DEBUG
            speechRequestCompletionOverride?()
#endif
        }
        guard activeSpeechRequestID == requestID else { return }
        if Task.isCancelled {
            finishSpeechRequest(requestID)
            return
        }
        let synthesisReading = synthesisReadingKana ?? readingKana ?? expression
        guard let readingKana = readingKana else {
            speakSynthesizedJapanese(text: hiraganaToKatakana(text: synthesisReading), requestID: requestID)
            return
        }
        do {
            try await playAudio(
                expression: expression,
                readingKana: readingKana,
                synthesisReadingKana: synthesisReading,
                requestID: requestID
            )
        } catch is CancellationError {
            finishSpeechRequest(requestID)
            return
        } catch {
            guard activeSpeechRequestID == requestID else { return }
            if Task.isCancelled {
                finishSpeechRequest(requestID)
                return
            }
            speakSynthesizedJapanese(text: hiraganaToKatakana(text: synthesisReading), requestID: requestID)
        }
    }
    
    @MainActor
    private func speakSynthesizedJapanese(text: String, requestID: UUID) {
        guard activeSpeechRequestID == requestID else { return }
        resetPronunciationPlayback()
        guard activeSpeechRequestID == requestID else { return }
        guard !text.isEmpty else {
            finishSpeechRequest(requestID)
            return
        }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = configuredSynthesizedJapaneseVoice()
        utterance.volume = 0.9
        do {
            try acquirePronunciationSession()
        } catch {
            finishSpeechRequest(requestID)
            return
        }
        activeUtterance = utterance
        publishPlayingState(true)
        guard activeUtterance === utterance else { return }
#if DEBUG
        if let synthesizedSpeechStartOverride {
            synthesizedSpeechStartOverride(utterance)
        } else {
            speechSynth.speak(utterance)
        }
#else
        speechSynth.speak(utterance)
#endif
    }

    @MainActor
    private func configuredSynthesizedJapaneseVoice() -> AVSpeechSynthesisVoice? {
        if !hasResolvedSynthesizedJapaneseVoice {
#if DEBUG
            if let synthesizedSpeechVoiceResolverOverride {
                synthesizedJapaneseVoice = synthesizedSpeechVoiceResolverOverride()
            } else {
                synthesizedJapaneseVoice = AVSpeechSynthesisVoice(language: "ja-JP")
            }
#else
            synthesizedJapaneseVoice = AVSpeechSynthesisVoice(language: "ja-JP")
#endif
            hasResolvedSynthesizedJapaneseVoice = true
        }
        return synthesizedJapaneseVoice
    }
    
    /// Helper: katakana is pronounced more accurately for words.
    private func hiraganaToKatakana(text: String) -> String {
        let kanaMutableString = NSMutableString(string: text) as CFMutableString
        CFStringTransform(kanaMutableString, nil, kCFStringTransformHiraganaKatakana, false)
        var kanaString = kanaMutableString as String
        for (from, to) in JapaneseTTS.katakanaTransforms {
            kanaString = kanaString.replacingOccurrences(of: from, with: to)
        }
        return kanaString
    }
    
    static private let katakanaTransforms: [(String, String)] = [
        ("アア", "アー"), ("カア", "カー"), ("ガア", "ガー"), ("サア", "サー"), ("ザア", "ザー"), ("タア", "ター"), ("ダア", "ダー"), ("ハア", "ハー"), ("パア", "パー"), ("バア", "バー"), ("マア", "マー"), ("ヤア", "ヤー"), ("ラア", "ラー"), ("ワア", "ワー"), ("イイ", "イー"), ("キイ", "キー"), ("ギイ", "ギー"), ("シイ", "シー"), ("ジイ", "ジー"), ("チイ", "チー"), ("ヂイ", "ヂー"), ("ニイ", "ニー"), ("ヒイ", "ヒー"), ("ピイ", "ピー"), ("ビイ", "ビー"), ("ミイ", "ミー"), ("リイ", "リー"), ("クウ", "クー"), ("グウ", "グー"), ("スウ", "スー"), ("ズウ", "ズー"), ("ツウ", "ツー"), ("ヅウ", "ヅー"), ("ヌウ", "ヌー"), ("フウ", "フー"), ("プウ", "プー"), ("ブウ", "ブー"), ("ムウ", "ムー"), ("ユウ", "ユー"), ("ルウ", "ルー"), ("エイ", "エー"), ("ケイ", "ケー"), ("ゲイ", "ゲー"), ("セイ", "セー"), ("ゼイ", "ゼー"), ("テイ", "テー"), ("デイ", "デー"), ("ネイ", "ネー"), ("ネエ", "ネー"), ("ヘイ", "ヘー"), ("ペイ", "ペー"), ("ベイ", "ベー"), ("メイ", "メー"), ("レイ", "レー"), ("オウ", "オー"), ("コウ", "コー"), ("ゴウ", "ゴー"), ("ソウ", "ソー"), ("ゾウ", "ゾー"), ("トウ", "トー"), ("トオ", "トー"), ("ドウ", "ドー"), ("ドオ", "ドー"), ("ノウ", "ノー"), ("ホウ", "ホー"), ("ポウ", "ポー"), ("ボウ", "ボー"), ("モウ", "モー"), ("ヨウ", "ヨー"), ("ロウ", "ロー"), ("キャア", "キャー"), ("ギャア", "ギャー"), ("チャア", "チャー"), ("ヂャア", "ヂャー"), ("ニャア", "ニャー"), ("ヒャア", "ヒャー"), ("ピャア", "ピャー"), ("ビャア", "ビャー"), ("ミャア", "ミャー"), ("リャア", "リャー"), ("キュウ", "キュー"), ("ギュウ", "ギュー"), ("シュウ", "シュー"), ("ジュウ", "ジュー"), ("チュウ", "チュー"), ("ヂュウ", "ヂュー"), ("ニュウ", "ニュー"), ("ヒュウ", "ヒュー"), ("ピュウ", "ピュー"), ("ビュウ", "ビュー"), ("ミュウ", "ミュー"), ("リュウ", "リュー"), ("キョウ", "キョー"), ("ギョウ", "ギョー"), ("ショウ", "ショー"), ("ジョウ", "ジョー"), ("チョウ", "チョー"), ("ヂョウ", "ヂョー"), ("ニョウ", "ニョー"), ("ヒョウ", "ヒョー"), ("ピョウ", "ピョー"), ("ビョウ", "ビョー"), ("ミョウ", "ミョー"), ("リョウ", "リョー"),
    ]
}

extension JapaneseTTS {
    // MARK: Audio player
    
    nonisolated static func pronunciationCacheFilename(expression: String, readingKana: String) -> String {
        func sanitizeComponent(_ value: String) -> String {
            value
                .replacingOccurrences(of: "/", with: "%2F")
                .replacingOccurrences(of: "\\", with: "%5C")
                .replacingOccurrences(of: ":", with: "%3A")
                .replacingOccurrences(of: "\0", with: "")
        }
        let sanitizedExpression = sanitizeComponent(expression)
        let sanitizedReading = sanitizeComponent(readingKana)
        let candidate = "\(sanitizedExpression)【\(sanitizedReading)】.mp3"
        if candidate.utf8.count <= 200 {
            return candidate
        }
        let digest = SHA256.hash(data: Data("\(expression)\0\(readingKana)".utf8))
            .map { String(format: "%02x", $0) }
            .joined()
        return "tts-\(digest).mp3"
    }

    @MainActor
    private func playAudio(
        expression: String,
        readingKana: String,
        synthesisReadingKana: String,
        requestID: UUID
    ) async throws {
        // From Apple docs: It's strongly recommended to set AVPlayer's property automaticallyWaitsToMinimizeStalling to false. Not doing so can lead to poor startup times for playback and poor recovery from stalls.
        player.automaticallyWaitsToMinimizeStalling = false
        
        let filename = Self.pronunciationCacheFilename(expression: expression, readingKana: readingKana)
        let cacheDirectory = try FileManager.default.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let audioDirectory = cacheDirectory.appendingPathComponent("audio").appendingPathComponent("tofugu")
        let localAudioPath = audioDirectory.appendingPathComponent(filename)
        
        if (try? localAudioPath.checkResourceIsReachable()) ?? false {
            guard activeSpeechRequestID == requestID else { throw CancellationError() }
            loadAndPlayAudio(url: localAudioPath, readingKana: readingKana, synthesisReadingKana: synthesisReadingKana, requestID: requestID)
        } else {
            // Previously cached recordings also work before the index is installed.
#if DEBUG
            let remoteAudioURL = pronunciationAudioURLResolver(expression, readingKana)
#else
            let remoteAudioURL = TofuguAudioIndex.audioURL(term: expression, readingKana: readingKana)
#endif
            guard let remoteAudioURL else {
                throw JapaneseTTSError.audioFileDoesNotExist
            }
            let temporaryURL = try await pronunciationAudioDownloader.download(remoteAudioURL)
            defer { try? FileManager.default.removeItem(at: temporaryURL) }
            try Task.checkCancellation()
            guard activeSpeechRequestID == requestID else { throw CancellationError() }
            if !FileManager.default.fileExists(atPath: localAudioPath.path) {
                try FileManager.default.createDirectory(at: audioDirectory, withIntermediateDirectories: true)
                do {
                    try FileManager.default.moveItem(at: temporaryURL, to: localAudioPath)
                } catch {
                    guard FileManager.default.fileExists(atPath: localAudioPath.path) else {
                        throw error
                    }
                }
            }
            try Task.checkCancellation()
            guard activeSpeechRequestID == requestID else { throw CancellationError() }
            loadAndPlayAudio(url: localAudioPath, readingKana: readingKana, synthesisReadingKana: synthesisReadingKana, requestID: requestID)
        }
    }
    
    @MainActor
    private func loadAndPlayAudio(url: URL, readingKana: String, synthesisReadingKana: String, requestID: UUID) {
        guard activeSpeechRequestID == requestID else { return }
        let playbackID = UUID()
        activePronunciationPlaybackID = playbackID
        shouldPlayOnceReady = true
#if DEBUG
        if let recordedAudioPlaybackOverride {
            publishPlayingState(true)
            guard activePronunciationPlaybackID == playbackID else { return }
            recordedAudioPlaybackOverride(
                url,
                readingKana,
                { [weak self] in
                    guard let self else { return }
                    self.handlePronunciationAudioEvent(
                        .readyToPlay,
                        url: url,
                        synthesisReadingKana: synthesisReadingKana,
                        requestID: requestID,
                        playbackID: playbackID
                    )
                },
                { [weak self] in
                    guard let self else { return }
                    self.handlePronunciationAudioEvent(
                        .didFinish,
                        url: url,
                        synthesisReadingKana: synthesisReadingKana,
                        requestID: requestID,
                        playbackID: playbackID
                    )
                },
                { [weak self] in
                    guard let self else { return }
                    self.handlePronunciationAudioEvent(
                        .didFail,
                        url: url,
                        synthesisReadingKana: synthesisReadingKana,
                        requestID: requestID,
                        playbackID: playbackID
                    )
                }
            )
            return
        }
#endif
        let item = AVPlayerItem(url: url)
        playerItem = item
        publishPlayingState(true)
        guard playerItem === item else { return }
        playerItemStatusCancellable = item.publisher(for: \.status)
            .receive(on: RunLoop.main)
            .sink { [weak self] status in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    switch status {
                    case .readyToPlay:
                        self.handlePronunciationAudioEvent(.readyToPlay, url: url, synthesisReadingKana: synthesisReadingKana, requestID: requestID, playbackID: playbackID, item: item)
                    case .failed:
                        self.handlePronunciationAudioEvent(.didFail, url: url, synthesisReadingKana: synthesisReadingKana, requestID: requestID, playbackID: playbackID, item: item)
                    default: break
                    }
                }
            }
        NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime, object: item)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.handlePronunciationAudioEvent(.didFinish, url: url, synthesisReadingKana: synthesisReadingKana, requestID: requestID, playbackID: playbackID, item: item)
                }
            }
            .store(in: &playerItemCompletionCancellables)
        NotificationCenter.default.publisher(for: .AVPlayerItemFailedToPlayToEndTime, object: item)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.handlePronunciationAudioEvent(.didFail, url: url, synthesisReadingKana: synthesisReadingKana, requestID: requestID, playbackID: playbackID, item: item)
                }
            }
            .store(in: &playerItemCompletionCancellables)
        player.replaceCurrentItem(with: item)
    }

    private enum PronunciationAudioEvent {
        case readyToPlay
        case didFinish
        case didFail
    }

    @MainActor
    private func handlePronunciationAudioEvent(
        _ event: PronunciationAudioEvent,
        url: URL,
        synthesisReadingKana: String,
        requestID: UUID,
        playbackID: UUID,
        item: AVPlayerItem? = nil
    ) {
        guard activeSpeechRequestID == requestID,
              activePronunciationPlaybackID == playbackID,
              item == nil || playerItem === item else { return }

        switch event {
        case .readyToPlay:
            guard shouldPlayOnceReady else { return }
            shouldPlayOnceReady = false
            do {
                try acquirePronunciationSession()
            } catch {
                finishSpeechRequest(requestID)
                return
            }
#if DEBUG
            if let recordedAudioStartOverride {
                recordedAudioStartOverride()
                return
            }
#endif
            if let item {
                item.audioTimePitchAlgorithm = .timeDomain
                player.play()
            }
        case .didFinish:
            finishSpeechRequest(requestID)
        case .didFail:
            failedPronunciationAudio(url: url, synthesisReadingKana: synthesisReadingKana, requestID: requestID)
        }
    }

    @MainActor
    private func failedPronunciationAudio(url: URL, synthesisReadingKana: String, requestID: UUID) {
        guard activeSpeechRequestID == requestID else { return }
        // These are our derived audio-cache bytes, never user-owned content.
        // A failed cached item must not poison every future pronunciation.
        try? FileManager.default.removeItem(at: url)
        speakSynthesizedJapanese(text: hiraganaToKatakana(text: synthesisReadingKana), requestID: requestID)
    }
}

extension JapaneseTTS: AVSpeechSynthesizerDelegate {
    public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        finishSynthesizedUtterance(utterance)
    }

    public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        finishSynthesizedUtterance(utterance)
    }

    private func finishSynthesizedUtterance(_ utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            self?.handleSynthesizedUtteranceEvent(utterance)
        }
    }

    @MainActor
    func handleSynthesizedUtteranceEvent(_ utterance: AVSpeechUtterance) {
        guard activeUtterance === utterance,
              let requestID = activeSpeechRequestID else { return }
        finishSpeechRequest(requestID)
    }
}
