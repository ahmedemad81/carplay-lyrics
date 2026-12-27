// Changed from Lyricar: finds songs under Arabic and Latin spellings, and prefers timed
// lyrics and Arabic script.
import Foundation

/// Public, keyless lyrics database (https://lrclib.net). Returns LRC text.
public struct LRCLibClient: Sendable {
    let session: URLSession
    let base = URL(string: "https://lrclib.net/api")!
    static let userAgent = "Lyricar/0.1 (https://github.com/noluyorAbi/lyricar)"

    public init(session: URLSession = .shared) {
        self.session = session
    }

    /// Tries, in order: exact match with album, exact match without album (LRCLIB answers
    /// 503 for some album lookups it has not cached), a search by title and artist, then
    /// searches by title alone that accept the artist in another spelling.
    /// Stops at the first timed lyrics. Untimed ones, and Arabic lyrics written in Latin
    /// letters, are kept while the later attempts look for better.
    /// Returns nil when the searches answered and none had lyrics. Throws when nothing was
    /// found and a search failed, so the caller can retry instead of caching a miss.
    public func lyrics(for track: SpotifyTrack) async throws -> LyricsDocument? {
        let artist = track.artists.first ?? ""
        let title = Self.cleanTitle(track.name)
        var attempts: [() async throws -> [LRCLibRecord]] = [
            { try await get(track: track.name, artist: artist, album: track.album, durationMs: track.durationMs) },
            { try await get(track: track.name, artist: artist, album: nil, durationMs: track.durationMs) },
        ]
        let firstSearch = attempts.count
        // Remasters and featured-artist titles often miss the exact lookup.
        attempts.append { try await search(track: title, artist: artist) }
        for spelling in Self.titleSpellings(title) {
            attempts.append {
                try await search(title: spelling).filter { Self.isSameSong($0, title: title, artists: track.artists) }
            }
        }

        let isArabic = ([track.name, track.album] + track.artists).contains(where: \.containsArabic)
        var found: [LRCLibRecord] = []
        var searchError: Error?
        for (index, attempt) in attempts.enumerated() {
            do {
                found += try await attempt()
                if let best = Self.bestMatch(found, durationMs: track.durationMs, isArabic: isArabic),
                   Self.rank(best, wantsArabic: Self.wantsArabic(found, isArabic: isArabic)) == 0 {
                    return Self.document(from: best)
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                if index >= firstSearch { searchError = error }
            }
        }
        if let best = Self.bestMatch(found, durationMs: track.durationMs, isArabic: isArabic) {
            return Self.document(from: best)
        }
        if let searchError { throw searchError }
        return nil
    }

    func get(track: String, artist: String, album: String?, durationMs: Int) async throws -> [LRCLibRecord] {
        var components = URLComponents(url: base.appendingPathComponent("get"), resolvingAgainstBaseURL: false)!
        components.queryItems = [
            URLQueryItem(name: "track_name", value: track),
            URLQueryItem(name: "artist_name", value: artist),
            URLQueryItem(name: "duration", value: String(durationMs / 1000)),
        ]
        if let album, !album.isEmpty {
            components.queryItems?.append(URLQueryItem(name: "album_name", value: album))
        }
        guard let data = try await fetch(components.url!) else { return [] }
        return [try JSONDecoder().decode(LRCLibRecord.self, from: data)]
    }

    func search(track: String, artist: String) async throws -> [LRCLibRecord] {
        try await search([
            URLQueryItem(name: "track_name", value: track),
            URLQueryItem(name: "artist_name", value: artist),
        ])
    }

    func search(title: String) async throws -> [LRCLibRecord] {
        try await search([URLQueryItem(name: "q", value: title)])
    }

    private func search(_ query: [URLQueryItem]) async throws -> [LRCLibRecord] {
        var components = URLComponents(url: base.appendingPathComponent("search"), resolvingAgainstBaseURL: false)!
        components.queryItems = query
        guard let data = try await fetch(components.url!) else { return [] }
        return try JSONDecoder().decode([LRCLibRecord].self, from: data)
    }

    private func fetch(_ url: URL) async throws -> Data? {
        var request = URLRequest(url: url)
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 10
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 404 { return nil }
        guard status == 200 else { throw SpotifyError.http(status) }
        return data
    }

    static let durationToleranceSeconds = 3.0

    /// The best record whose duration is within 3 s of the Spotify track: timed lyrics first,
    /// then Arabic script for an Arabic song, then the closest duration.
    static func bestMatch(_ records: [LRCLibRecord], durationMs: Int, isArabic: Bool = false) -> LRCLibRecord? {
        let seconds = Double(durationMs) / 1000
        let distance = { (record: LRCLibRecord) in record.duration.map { abs($0 - seconds) } ?? durationToleranceSeconds }
        let close = records.filter { $0.hasLyrics && distance($0) <= durationToleranceSeconds }
        let arabicFirst = Self.wantsArabic(close, isArabic: isArabic)
        return close.min { (rank($0, wantsArabic: arabicFirst), distance($0)) < (rank($1, wantsArabic: arabicFirst), distance($1)) }
    }

    /// Titles in Latin letters do not say that a song is Arabic; romanized lyrics do.
    static func wantsArabic(_ records: [LRCLibRecord], isArabic: Bool) -> Bool {
        isArabic || records.contains { SongMatcher.looksLikeRomanizedArabic($0.lyrics) }
    }

    /// 0 is what the app wants to show; higher is worse.
    static func rank(_ record: LRCLibRecord, wantsArabic: Bool) -> Int {
        // An instrumental version can be as long as the sung one, so any timed lyrics win.
        if record.instrumental == true { return 2 }
        let isTimed = record.syncedLyrics?.isEmpty == false
        let isWrongScript = wantsArabic && !record.lyrics.containsArabic
        return (isTimed ? 0 : 3) + (isWrongScript ? 1 : 0)
    }

    static func isSameSong(_ record: LRCLibRecord, title: String, artists: [String]) -> Bool {
        guard let name = record.trackName, let credit = record.artistName else { return false }
        return SongMatcher.isSameTitle(title, listed: name) && SongMatcher.isSameArtist(artists, credit: credit)
    }

    /// LRCLIB tells the forms of alef apart, and people type the plain one.
    static func titleSpellings(_ title: String) -> [String] {
        let plain = ["\u{0622}", "\u{0623}", "\u{0625}"].reduce(title) { $0.replacingOccurrences(of: $1, with: "\u{0627}") }
        return plain == title ? [title] : [title, plain]
    }

    static func document(from record: LRCLibRecord) -> LyricsDocument? {
        if record.instrumental == true {
            return LyricsDocument(syncType: .unsynced, lines: [LyricLine(id: 0, startMs: 0, text: "")], provider: "LRCLIB")
        }
        if let synced = record.syncedLyrics, !synced.isEmpty {
            return LRCParser.parse(synced, provider: "LRCLIB")
        }
        if let plain = record.plainLyrics, !plain.isEmpty {
            return LRCParser.plain(plain, provider: "LRCLIB")
        }
        return nil
    }

    /// "Song - 2011 Remaster" and "Song (feat. X)" become "Song".
    static func cleanTitle(_ title: String) -> String {
        var result = title
        if let range = result.range(of: " - ") { result = String(result[..<range.lowerBound]) }
        if let range = result.range(of: " (feat", options: .caseInsensitive) { result = String(result[..<range.lowerBound]) }
        if let range = result.range(of: " (ft", options: .caseInsensitive) { result = String(result[..<range.lowerBound]) }
        if let range = result.range(of: " (with", options: .caseInsensitive) { result = String(result[..<range.lowerBound]) }
        return result.trimmingCharacters(in: .whitespaces)
    }
}

struct LRCLibRecord: Decodable {
    let duration: Double?
    let instrumental: Bool?
    let plainLyrics: String?
    let syncedLyrics: String?
    var trackName: String? = nil
    var artistName: String? = nil

    /// The text that would be shown, timed or not.
    var lyrics: String { syncedLyrics?.isEmpty == false ? syncedLyrics ?? "" : plainLyrics ?? "" }
    var hasLyrics: Bool { instrumental == true || !lyrics.isEmpty }
}
