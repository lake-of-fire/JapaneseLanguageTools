import Foundation

/// A missing index must never delay speech. Reader supplies the verified file
/// through its download manager. Until it arrives, JapaneseTTS can synthesize.
@MainActor
public final class TofuguAudioIndex {
    private static var shared: TofuguAudioIndex?
    private let load: @Sendable () async -> Data?
    private var recordings: TofuguRecordings?
    private var loading: Task<Void, Never>?
    private var retryAfter: TimeInterval = 0

    public static func configure(load: @escaping @Sendable () async -> Data?) {
        let index = TofuguAudioIndex(load: load)
        shared = index
        index.prepare()
    }

    public static func audioURL(term: String, readingKana: String) -> URL? {
        shared?.lookup(term: term, readingKana: readingKana)
    }

    init(load: @escaping @Sendable () async -> Data?) {
        self.load = load
    }

    func lookup(term: String, readingKana: String) -> URL? {
        guard let recordings else {
            prepare()
            return nil
        }
        return recordings.audioURL(term: term, readingKana: readingKana)
    }

    @discardableResult
    func prepare(now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Task<Void, Never>? {
        if let loading { return loading }
        guard recordings == nil, now >= retryAfter else { return nil }

        let acquisition = Task.detached(priority: .utility) { [load] () -> TofuguRecordings? in
            guard let data = await load() else { return nil }
            return TofuguRecordings(tsv: data)
        }
        let task = Task {
            recordings = await acquisition.value
            if recordings == nil {
                retryAfter = ProcessInfo.processInfo.systemUptime + 60
            }
            loading = nil
        }
        loading = task
        return task
    }
}

struct TofuguRecordings: Sendable {
    private let entries: [String: String]

    init?(tsv data: Data) {
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        var entries: [String: String] = [:]
        entries.reserveCapacity(6_500)
        for line in text.split(whereSeparator: \.isNewline) {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard fields.count == 2, !fields[0].isEmpty, !fields[1].isEmpty,
                  entries.updateValue(String(fields[1]), forKey: String(fields[0])) == nil else {
                return nil
            }
        }
        guard !entries.isEmpty else { return nil }
        self.entries = entries
    }

    func audioURL(term: String, readingKana: String) -> URL? {
        guard let readings = entries[term],
              readings.split(separator: ",").contains(Substring(readingKana)) else { return nil }

        // The audio server uses NFC filenames, even for decomposed index entries.
        let filename = "\(term)【\(readingKana)】.mp3".precomposedStringWithCanonicalMapping
        return URL(string: "https://manabi.io/media/audio/tofugu/")?.appendingPathComponent(filename)
    }
}
