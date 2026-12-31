import Foundation

/// When to ask WidgetKit for a reload, and for which widgets. iOS grants a limited number of
/// background reloads a day, so a song the widgets already know should cost none.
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
        /// The app came to the front, where reloads are free.
        case foreground

        /// Reloads that iOS does not count go to every widget, also those that look right:
        /// a receipt from the phone says nothing about the same widget on CarPlay.
        public var reloadsEveryKind: Bool { self == .userAction || self == .foreground }
    }

    /// How long a new song waits for its lyrics before the widget shows the title alone.
    static let lyricsGrace: TimeInterval = 3
    /// How long finished lyrics wait for the next songs, to share one reload.
    static let queueGrace: TimeInterval = 2.5
    /// Lets the changes that arrive together (lyrics, play state) share one reload.
    static let settleTime: TimeInterval = 0.5
    static let playStateInterval: TimeInterval = 30

    /// How long an unanswered request keeps the same request from being made again.
    static let requestPatience: TimeInterval = 120

    /// The widgets that lack `actual`, judged by what each kind read last. Leaves out a kind
    /// whose last request covers it and may still be answered.
    public static func kindsToReload(for actual: LyricsSnapshot, receipts: [WidgetKind: LyricsSnapshot],
                                     requests: [WidgetKind: LyricsSnapshot], now: Date) -> [WidgetKind] {
        WidgetKind.allCases.filter { kind in
            if let receipt = receipts[kind], receipt.isEnough(for: actual, kind: kind) { return false }
            guard let request = requests[kind] else { return true }
            return now.timeIntervalSince(request.updatedAt) >= requestPatience || !request.isEnough(for: actual, kind: kind)
        }
    }

    /// Seconds to wait before the reload.
    public static func delay(for reason: Reason, sinceLastReload elapsed: TimeInterval?) -> TimeInterval {
        switch reason {
        case .userAction: return 0
        case .lyrics: return queueGrace
        case .upcoming, .foreground: return settleTime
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
