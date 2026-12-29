import Foundation

/// When to ask WidgetKit for a reload. iOS grants a limited number of background reloads
/// a day, so a song change should cost one, not one for the title and one for the lyrics.
public enum WidgetReloadPolicy {
    public enum Reason: Sendable {
        /// A new song whose lyrics are still loading.
        case track
        /// The lyrics lookup answered, with or without lyrics.
        case lyrics
        /// The songs after this one are known, so one reload can cover them too.
        case upcoming
        /// Pause, resume, seek or a drift correction.
        case playState
        /// A widget button or a style change: the user is waiting.
        case userAction
    }

    /// How long a new song waits for its lyrics before the widget shows the title alone.
    static let lyricsGrace: TimeInterval = 3
    /// How long finished lyrics wait for the next songs, to share one reload.
    static let queueGrace: TimeInterval = 2.5
    /// Lets the changes that arrive together (lyrics, play state) share one reload.
    static let settleTime: TimeInterval = 0.5
    static let playStateInterval: TimeInterval = 30

    /// Waits before asking again when no widget has read the new song. iOS drops reloads
    /// silently, so the only sign is the missing read.
    public static let retryDelays: [TimeInterval] = [8, 20, 45]

    /// Seconds to wait before the reload.
    public static func delay(for reason: Reason, sinceLastReload elapsed: TimeInterval?) -> TimeInterval {
        switch reason {
        case .userAction: return 0
        case .lyrics: return queueGrace
        case .upcoming: return settleTime
        case .track: return lyricsGrace
        case .playState: return max(settleTime, playStateInterval - (elapsed ?? playStateInterval))
        }
    }

    /// When the pending reload should run, given one that may be waiting already. A new song
    /// starts over, so skipping through songs reloads once, for the song that stays.
    public static func dueDate(for reason: Reason, now: Date, lastReload: Date?, pending: Date?) -> Date {
        let due = now.addingTimeInterval(delay(for: reason, sinceLastReload: lastReload.map(now.timeIntervalSince)))
        guard let pending, reason != .track else { return due }
        // A song that starts from pause sends both; its reload still waits for the lyrics.
        return reason == .playState ? pending : min(due, pending)
    }
}
