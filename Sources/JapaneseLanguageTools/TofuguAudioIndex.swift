import Foundation

/// In-memory lookup table for Tofugu pronunciation audio tracks loaded from the bundled TSV index.
public enum TofuguAudioIndex {
    private static let audioBaseURLPrefix = "https://manabi.io/media/audio/tofugu/"
    private static let estimatedEntryCount = 6_500

    private static let entries: [String: String] = {
        guard let url = Bundle.module.url(forResource: "tofugu-audio-index", withExtension: "tsv"),
              let content = try? String(contentsOf: url, encoding: .utf8) else {
            return [:]
        }
        var map: [String: String] = [:]
        map.reserveCapacity(estimatedEntryCount)
        content.enumerateLines { line, _ in
            guard let tabIndex = line.firstIndex(of: "\t") else { return }
            let term = String(line[..<tabIndex])
            let valuesCSV = String(line[line.index(after: tabIndex)...])
            map[term] = valuesCSV
        }
        return map
    }()

    public static func audioURL(term: String, readingKana: String) -> URL? {
        guard let valuesCSV = entries[term],
              valuesCSV.split(separator: ",").contains(Substring(readingKana)) else {
            return nil
        }

        // The audio server uses NFC filenames, even for decomposed index entries.
        let filename = "\(term)【\(readingKana)】.mp3".precomposedStringWithCanonicalMapping
        guard let escaped = "\(audioBaseURLPrefix)\(filename)"
            .addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed) else {
            return nil
        }

        return URL(string: escaped)
    }
}
