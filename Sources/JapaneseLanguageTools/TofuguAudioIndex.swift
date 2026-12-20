import Foundation
import GRDB

public enum TofuguAudioIndex {
    private static let dbQueue: DatabaseQueue? = {
        guard let url = Bundle.module.url(forResource: "tofugu-audio-index", withExtension: "sqlite") else {
            return nil
        }

        var configuration = Configuration()
        configuration.readonly = true
        configuration.maximumReaderCount = 1
        configuration.prepareDatabase { db in
            try db.execute(sql: "PRAGMA query_only=ON;")
            try db.execute(sql: "PRAGMA mmap_size=67108864;")
            try db.execute(sql: "PRAGMA cache_size=-10000;")
        }

        return try? DatabaseQueue(path: url.path, configuration: configuration)
    }()

    public static func audioURL(term: String, readingKana: String) -> URL? {
        guard let dbQueue else {
            return nil
        }

        // Match the builder's NFD keys. SQLite compares bytes, unlike Swift String.
        let key = term.decomposedStringWithCanonicalMapping
        let valuesCSV = try? dbQueue.read { db in
            try String.fetchOne(
                db,
                sql: "SELECT values_csv FROM tofugu_audio_index WHERE term = ?",
                arguments: [key]
            )
        }
        guard let valuesCSV,
              valuesCSV.split(separator: ",").contains(Substring(readingKana)) else {
            return nil
        }

        // The audio server uses NFC filenames, even for decomposed index entries.
        let filename = "\(term)【\(readingKana)】.mp3".precomposedStringWithCanonicalMapping
        guard let escaped = "https://manabi.io/media/audio/tofugu/\(filename)"
            .addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed),
              let url = URL(string: escaped) else {
            return nil
        }

        return url
    }
}
