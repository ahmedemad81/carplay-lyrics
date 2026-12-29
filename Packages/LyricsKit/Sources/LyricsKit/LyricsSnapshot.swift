// Changed from Lyricar: finds the App Group after sideloading renames it, and records
// which snapshot a widget last read. Carries the next songs (see UpcomingSongs.swift).
import Foundation

/// Everything a widget needs to render lyrics without the app running.
/// Written to the App Group by the app, read by the widget extension.
public struct LyricsSnapshot: Codable, Hashable, Sendable {
    public var trackName: String
    public var artist: String
    public var provider: String
    public var document: LyricsDocument?
    public var isPlaying: Bool
    public var durationMs: Int
    /// Wall-clock moment the track was at 0 ms. Only meaningful while playing.
    public var trackStartDate: Date
    /// Position to show while paused.
    public var pausedPositionMs: Int
    public var updatedAt: Date
    // Optional, so a snapshot saved by an older version still loads.
    public var trackID: String?
    /// The timing correction already included in `trackStartDate`.
    public var offsetMs: Int?
    public var upcoming: [UpcomingSong]?

    public init(trackName: String, artist: String, provider: String, document: LyricsDocument?, isPlaying: Bool,
                durationMs: Int, trackStartDate: Date, pausedPositionMs: Int, updatedAt: Date,
                trackID: String? = nil, offsetMs: Int? = nil, upcoming: [UpcomingSong]? = nil) {
        self.trackName = trackName
        self.artist = artist
        self.provider = provider
        self.document = document
        self.isPlaying = isPlaying
        self.durationMs = durationMs
        self.trackStartDate = trackStartDate
        self.pausedPositionMs = pausedPositionMs
        self.updatedAt = updatedAt
        self.trackID = trackID
        self.offsetMs = offsetMs
        self.upcoming = upcoming
    }

    /// App Group shared by the app and the widget extension. Read from the `LyricarAppGroup`
    /// Info.plist key, which the build derives from `LYRICAR_BUNDLE_PREFIX`. Without the key
    /// (tests, other hosts) it falls back to `group.` plus the app's bundle ID. Sideloading
    /// can rename the group, so the name the signature grants wins (see `AppGroupResolver`).
    public static let appGroup = AppGroupResolver.resolve(
        configured: configuredAppGroup,
        profile: AppGroupResolver.embeddedProfile(),
        isUsable: AppGroupResolver.hasContainer
    )

    /// False when signing left this process without the shared storage.
    public static let hasSharedStorage = AppGroupResolver.hasContainer(appGroup)

    private static let configuredAppGroup: String = {
        if let group = Bundle.main.object(forInfoDictionaryKey: "LyricarAppGroup") as? String, !group.isEmpty {
            return group
        }
        var id = Bundle.main.bundleIdentifier ?? "lyricar"
        for suffix in [".widgets", ".uitests"] where id.hasSuffix(suffix) {
            id.removeLast(suffix.count)
        }
        return "group." + id
    }()
    static let key = "lyrics.snapshot.v1"

    public var trackEndDate: Date { trackStartDate.addingTimeInterval(Double(durationMs) / 1000) }

    public func positionMs(at date: Date) -> Int {
        guard isPlaying else { return pausedPositionMs }
        return min(durationMs, max(0, Int(date.timeIntervalSince(trackStartDate) * 1000)))
    }

    /// Timeline entries for a widget: one at `now`, then one at each upcoming line start
    /// until the track ends or `limit` is reached. WidgetKit renders them on schedule,
    /// so the widget follows the song with zero app wake-ups. The limit is above the line
    /// count of nearly every LRC file; the widget asks for a fresh timeline after the last
    /// entry anyway, so a longer song continues instead of freezing.
    public static let timelineLimit = 200

    public func timeline(from now: Date, limit: Int = timelineLimit) -> [(date: Date, lineIndex: Int?)] {
        let first = (now, document?.lineIndex(at: positionMs(at: now)))
        guard isPlaying, let document, document.syncType == .lineSynced, now < trackEndDate else { return [first] }

        let position = positionMs(at: now)
        let upcoming = document.lines
            .filter { $0.startMs > position }
            .prefix(limit - 1)
            .map { (trackStartDate.addingTimeInterval(Double($0.startMs) / 1000), Optional($0.id)) }
        return [first] + upcoming
    }

    public func save(to defaults: UserDefaults? = UserDefaults(suiteName: appGroup)) {
        guard let defaults, let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.key)
    }

    public static func load(from defaults: UserDefaults? = UserDefaults(suiteName: appGroup)) -> LyricsSnapshot? {
        guard let data = defaults?.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(LyricsSnapshot.self, from: data)
    }

    static let readKey = "lyrics.snapshot.read"
    static let readersKey = "lyrics.snapshot.readers"

    /// Called by the widget extension: tells the app that this snapshot reached a widget.
    public func markRead(by kind: String, in defaults: UserDefaults? = UserDefaults(suiteName: appGroup)) {
        guard let defaults, let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.readKey)
        let readers = defaults.dictionary(forKey: Self.readersKey) as? [String: Double] ?? [:]
        defaults.set(readers.merging([kind: updatedAt.timeIntervalSinceReferenceDate]) { $1 }, forKey: Self.readersKey)
    }

    /// The snapshot a widget read last, which is what widgets are showing.
    public static func lastRead(in defaults: UserDefaults? = UserDefaults(suiteName: appGroup)) -> LyricsSnapshot? {
        defaults?.data(forKey: readKey).flatMap { try? JSONDecoder().decode(LyricsSnapshot.self, from: $0) }
    }

    /// The widget kinds that have read the snapshot written at `date`, or a later one.
    public static func readers(since date: Date, in defaults: UserDefaults? = UserDefaults(suiteName: appGroup)) -> [String] {
        let readers = defaults?.dictionary(forKey: readersKey) as? [String: Double] ?? [:]
        return readers.filter { $0.value >= date.timeIntervalSinceReferenceDate }.keys.sorted()
    }

    /// True when a widget has read the snapshot written at `date`, or a later one.
    public static func wasRead(since date: Date, in defaults: UserDefaults? = UserDefaults(suiteName: appGroup)) -> Bool {
        !readers(since: date, in: defaults).isEmpty
    }

    public static let placeholder = LyricsSnapshot(
        trackName: "Open Road",
        artist: "Lyricar",
        provider: "LRCLIB",
        document: LyricsDocument(syncType: .lineSynced, lines: [
            LyricLine(id: 0, startMs: 0, text: "Headlights on an empty road"),
            LyricLine(id: 1, startMs: 4000, text: "Every mile a line I know"),
            LyricLine(id: 2, startMs: 9000, text: "Radio low, the city sleeps"),
            LyricLine(id: 3, startMs: 13000, text: "Sing it back before it fades"),
        ], provider: "LRCLIB"),
        isPlaying: false,
        durationMs: 243_000,
        trackStartDate: .distantPast,
        pausedPositionMs: 5000,
        updatedAt: .distantPast
    )
}
