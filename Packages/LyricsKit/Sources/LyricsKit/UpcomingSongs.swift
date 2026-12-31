import Foundation

/// A song Spotify plays after the current one, with its lyrics looked up in advance.
///
/// iOS often refuses to reload a widget while the phone is locked, which left the old song
/// on CarPlay. A widget that already holds the next songs changes song without a reload.
public struct UpcomingSong: Codable, Hashable, Sendable {
    public var trackID: String
    public var trackName: String
    public var artist: String
    public var durationMs: Int
    /// The user's timing correction for this song (see `LyricsEngine.offsetMs`).
    public var offsetMs: Int
    public var document: LyricsDocument?

    public init(trackID: String, trackName: String, artist: String, durationMs: Int, offsetMs: Int = 0, document: LyricsDocument?) {
        self.trackID = trackID
        self.trackName = trackName
        self.artist = artist
        self.durationMs = durationMs
        self.offsetMs = offsetMs
        self.document = document
    }
}

extension [UpcomingSong] {
    /// The first of these songs that fit one widget timeline together with the current song.
    /// A song cut off halfway would leave the widget on that line if iOS refuses a reload.
    public func fitting(after current: LyricsDocument?, limit: Int = LyricsSnapshot.timelineLimit) -> [UpcomingSong] {
        // Every song opens with an entry before its first line; one more ends the timeline.
        func entries(_ document: LyricsDocument?) -> Int { 1 + (document?.syncType == .lineSynced ? document?.lines.count ?? 0 : 0) }
        var total = entries(current) + 1
        return Array(prefix { song in
            total += entries(song.document)
            return total <= limit
        })
    }
}

// MARK: - Schedule

public struct ScheduledLine: Sendable {
    public var date: Date
    public var lineIndex: Int?
    /// The song on at `date`, with its own start and end.
    public var song: LyricsSnapshot
}

public struct WidgetSchedule: Sendable {
    public var lines: [ScheduledLine]
    /// When the widget should ask for a fresh schedule. Nil while nothing is playing.
    public var refreshDate: Date?
}

extension LyricsSnapshot {
    /// The moment the audio ends, which a timing correction does not move.
    private var audioEndDate: Date { trackEndDate.addingTimeInterval(Double(offsetMs ?? 0) / 1000) }

    /// This song and the ones after it, each placed where the previous one ends.
    func songsInOrder() -> [LyricsSnapshot] {
        var current = self
        current.upcoming = nil
        guard isPlaying else { return [current] }
        return (upcoming ?? []).reduce([current]) { songs, next in
            let start = songs[songs.count - 1].audioEndDate.addingTimeInterval(-Double(next.offsetMs) / 1000)
            return songs + [LyricsSnapshot(
                trackName: next.trackName, artist: next.artist, provider: next.document?.provider ?? provider,
                document: next.document, isPlaying: true, durationMs: next.durationMs, trackStartDate: start,
                pausedPositionMs: 0, updatedAt: updatedAt, trackID: next.trackID, offsetMs: next.offsetMs
            )]
        }
    }

    /// iOS draws a widget's lines late, by about this much on the user's iPhone. Widgets
    /// schedule them that much sooner; the app and the Live Activity do not need it.
    public static let widgetLead: TimeInterval = 0.75

    /// Every line from `now` on, across the current and the upcoming songs, up to `limit`,
    /// each shown `lead` seconds before it is sung.
    /// The refresh is due when the last known song starts. iOS counts every refresh against a
    /// daily limit, so one per song would use it up; this leaves a whole song to get it.
    public func schedule(from now: Date, lead: TimeInterval = 0, limit: Int = timelineLimit) -> WidgetSchedule {
        let songs = songsInOrder()
        guard let first = songs.firstIndex(where: { $0.isPlaying && $0.audioEndDate > now }) else {
            let last = songs[songs.count - 1]
            let lines = last.timeline(from: now, limit: limit).map { ScheduledLine(date: $0.date, lineIndex: $0.lineIndex, song: last) }
            return WidgetSchedule(lines: lines, refreshDate: nil)
        }

        var lines: [ScheduledLine] = []
        var lastSong = first
        for (index, song) in songs.enumerated().dropFirst(first) where lines.count < limit {
            lastSong = index
            let start = index == first ? now.addingTimeInterval(lead) : songs[index - 1].audioEndDate
            lines += song.timeline(from: start, limit: limit - lines.count)
                .filter { $0.date < song.audioEndDate }
                .map { ScheduledLine(date: $0.date.addingTimeInterval(-lead), lineIndex: $0.lineIndex, song: song) }
        }

        let runsOut = songs[max(first, lastSong - 1)].audioEndDate.addingTimeInterval(2)
        if lines.count >= limit, let last = lines.last {
            return WidgetSchedule(lines: lines, refreshDate: lastSong == first ? min(last.date, runsOut) : runsOut)
        }
        let finalSong = songs[songs.count - 1]
        lines.append(ScheduledLine(date: finalSong.audioEndDate, lineIndex: nil, song: finalSong))
        return WidgetSchedule(lines: lines, refreshDate: runsOut)
    }

    /// How far a scheduled start may be off before the widget needs a correction.
    static let scheduleTolerance: TimeInterval = 1

    /// True when a widget that read this snapshot already shows `actual` at the right time.
    public func predicts(_ actual: LyricsSnapshot) -> Bool {
        plannedIndex(of: actual) != nil
    }

    /// The place of `actual` among the planned songs, if it is planned for the right time.
    private func plannedIndex(of actual: LyricsSnapshot) -> Int? {
        guard actual.isPlaying, let id = actual.trackID else { return nil }
        return songsInOrder().firstIndex {
            $0.isPlaying && $0.trackID == id && $0.document == actual.document
                // Compared on its own: a timing nudge is smaller than the tolerance.
                && ($0.offsetMs ?? 0) == (actual.offsetMs ?? 0)
                && abs($0.trackStartDate.timeIntervalSince(actual.trackStartDate)) <= Self.scheduleTolerance
        }
    }

    /// True when a widget that read this snapshot needs nothing now: it shows `actual`, and
    /// the song after it, where one is known, is the right one too.
    public func covers(_ actual: LyricsSnapshot) -> Bool {
        guard actual.isPlaying else {
            return !isPlaying && trackID == actual.trackID && document == actual.document
                && (offsetMs ?? 0) == (actual.offsetMs ?? 0)
                && abs(pausedPositionMs - actual.pausedPositionMs) <= Int(Self.scheduleTolerance * 1000)
        }
        guard let index = plannedIndex(of: actual) else { return false }
        guard let next = actual.upcoming?.first else { return true }
        // `songsInOrder` is this song followed by `upcoming`, so `index` is the one after it.
        guard let planned = upcoming?.dropFirst(index).first else { return false }
        return planned.trackID == next.trackID && planned.document == next.document
    }
}

// MARK: - Spotify queue

/// A source that knows what plays next.
public protocol QueueProviding: Sendable {
    /// The songs after `track`, or nil while the source still reports another current song.
    func upcomingTracks(after track: SpotifyTrack) async throws -> [SpotifyTrack]?
}

extension SpotifyClient: QueueProviding {
    public func upcomingTracks(after track: SpotifyTrack) async throws -> [SpotifyTrack]? {
        var request = URLRequest(url: URL(string: "https://api.spotify.com/v1/me/player/queue")!)
        request.setValue("Bearer \(try await tokens.accessToken())", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 8
        let (data, response) = try await session.data(for: request)
        guard try await checkStatus(of: response) == 200 else { return nil }
        return try Self.decodeQueue(data, after: track)
    }

    static func decodeQueue(_ data: Data, after track: SpotifyTrack) throws -> [SpotifyTrack]? {
        let payload = try JSONDecoder().decode(QueuePayload.self, from: data)
        // Right after a song change the queue can still belong to the previous song. The name
        // is accepted too: Spotify may report one song under two IDs.
        guard let current = payload.currently_playing?.track,
              current.id == track.id || (current.name == track.name && current.artists == track.artists) else { return nil }
        // A podcast episode has no lyrics and an unknown resume point: stop in front of it.
        return payload.queue.prefix { $0.track != nil }.compactMap(\.track)
    }
}

/// Field names follow the Web API response.
struct QueuePayload: Decodable {
    /// A track, or nil for anything else, such as an episode.
    struct Entry: Decodable {
        let track: SpotifyTrack?
        init(from decoder: Decoder) throws {
            track = (try? CurrentlyPlayingPayload.Item(from: decoder))?.track
        }
    }
    let currently_playing: Entry?
    let queue: [Entry]
}
