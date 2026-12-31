import Foundation

/// Paces the requests that redraw Lyric Line at every line, and ends them when iOS stops
/// answering. CarPlay does not step through timeline entries seconds apart, so there the app
/// asks for each line. iOS should not count those requests while the app plays audio, but
/// other apps saw it count them anyway and then stop loading the widget for the day.
public struct LineReloadGate: Sendable {
    /// Lines closer together than this share a request.
    static let minimumInterval: TimeInterval = 1
    /// This many unanswered requests end it, once the first of them had `answerTime`.
    static let maxUnanswered = 6
    static let answerTime: TimeInterval = 20
    /// Dates pass through JSON on the way to the widget and back.
    private static let dateTolerance: TimeInterval = 0.01

    public private(set) var lastRequest: Date?
    /// Stays set: the owner starts over with a new gate.
    public private(set) var hasStopped = false
    public private(set) var asked = 0
    public private(set) var answered = 0
    public private(set) var slowestAnswer: TimeInterval = 0
    private var unanswered: [Date] = []

    public init() {}

    public func earliestRequest(for change: Date) -> Date {
        guard let lastRequest else { return change }
        return max(change, lastRequest.addingTimeInterval(Self.minimumInterval))
    }

    /// `date` is the `updatedAt` of the snapshot the widget should read.
    public mutating func noteRequest(at date: Date) {
        lastRequest = date
        asked += 1
        unanswered.append(date)
    }

    /// The widget read the snapshot updated at `date`, which also settles every request before it.
    public mutating func noteAnswer(to date: Date, readAt: Date) {
        let limit = date.addingTimeInterval(Self.dateTolerance)
        guard let first = unanswered.first, first <= limit else { return }
        answered += 1
        slowestAnswer = max(slowestAnswer, readAt.timeIntervalSince(date))
        unanswered.removeAll { $0 <= limit }
    }

    public mutating func check(now: Date) {
        guard unanswered.count >= Self.maxUnanswered, let first = unanswered.first else { return }
        if now.timeIntervalSince(first) >= Self.answerTime { hasStopped = true }
    }
}

extension LyricsSnapshot {
    /// Lines a widget gets while the app asks for a redraw at every line: enough to go on for a
    /// minute or so if iOS stops answering, and few enough to draw quickly.
    static let eachLineTimelineLimit = 20

    /// How many lines the widget of this kind should schedule.
    public func timelineLimit(for kind: WidgetKind) -> Int {
        kind == .line && refreshesEachLine == true ? Self.eachLineTimelineLimit : Self.timelineLimit
    }

    /// True when a widget of this kind that read this snapshot needs no reload. The short
    /// timeline is not enough once the app no longer asks at every line.
    func isEnough(for actual: LyricsSnapshot, kind: WidgetKind) -> Bool {
        timelineLimit(for: kind) >= actual.timelineLimit(for: kind) && covers(actual)
    }

    /// When a widget that shows lines `lead` seconds early next has something else to show.
    public func nextChange(after date: Date, lead: TimeInterval) -> Date? {
        schedule(from: date, lead: lead, limit: 2).lines.dropFirst().first?.date
    }
}
