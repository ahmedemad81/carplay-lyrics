import Foundation

/// Redraws Lyric Line at every line while CarPlay is connected, because CarPlay does not step
/// through the widget's own timeline. Ends by itself when iOS stops answering (see
/// `LineReloadGate`), and then asks once for the full timeline.
@MainActor
public final class LineRefresher {
    public typealias Receipt = (snapshot: LyricsSnapshot, readAt: Date)

    /// The song to plan for. Nil while its lyrics are still loading.
    private let current: () -> LyricsSnapshot?
    /// Saves the snapshot, asks iOS to redraw Lyric Line and returns the snapshot's `updatedAt`.
    private let reload: () -> Date?
    private let receipt: () -> Receipt?
    private let now: () -> Date
    private var gate = LineReloadGate()
    private var isInCar = false
    private var canAsk = false
    private var next: Task<Void, Never>?
    /// When the next redraw is due. Nil while none is planned.
    private(set) var nextRefresh: Date?

    /// One line per start, stop and song, for the on-device diagnostics log.
    public var onEvent: ((String) -> Void)?

    /// Lets every redraw land just after the line it is for is due.
    private static let margin: TimeInterval = 0.05

    public init(current: @escaping () -> LyricsSnapshot?, reload: @escaping () -> Date?,
                receipt: @escaping () -> Receipt? = { LyricsSnapshot.receipt(of: .line) },
                now: @escaping () -> Date = { Date() }) {
        self.current = current
        self.reload = reload
        self.receipt = receipt
        self.now = now
    }

    public var isActive: Bool { isInCar && canAsk && !gate.hasStopped }

    /// `canAsk` is false while the silent audio is off, such as during a phone call. Only a new
    /// CarPlay connection starts over; a call must not undo an automatic stop.
    public func setState(isInCar: Bool, canAsk: Bool) {
        guard isInCar != self.isInCar || canAsk != self.canAsk else { return }
        let wasActive = isActive
        if !isInCar || !canAsk { report("LINES off") }
        if isInCar, !self.isInCar { gate = LineReloadGate() }
        self.isInCar = isInCar
        self.canAsk = canAsk
        guard isActive != wasActive else { return }
        if isActive {
            onEvent?("LINES on")
            plan(immediately: true)
        } else {
            handBack()
        }
    }

    /// Tries again after an automatic stop. For moments when iOS reloads widgets for free:
    /// a tap on the widget, or the app in front. Call it before the reload of that moment.
    public func retry() {
        guard gate.hasStopped else { return }
        gate = LineReloadGate()
        if isActive { onEvent?("LINES on again") }
    }

    /// Another request for Lyric Line went out, which shows the current line as well.
    public func noteReload(at date: Date) {
        guard isActive else { return }
        gate.noteRequest(at: date)
        plan()
    }

    /// Waits for the next line, or redraws at once when playback changed.
    public func plan(immediately: Bool = false) {
        cancelNext()
        guard isActive, let snapshot = current() else { return }
        let now = self.now()
        let change = immediately ? now : snapshot.nextChange(after: gate.lastRequest ?? now, lead: LyricsSnapshot.widgetLead)
        guard let change else { return }
        let due = max(now, gate.earliestRequest(for: change)).addingTimeInterval(Self.margin)
        nextRefresh = due
        next = Task { [weak self] in
            try? await Task.sleep(for: .seconds(due.timeIntervalSince(now)))
            guard !Task.isCancelled else { return }
            self?.refresh()
        }
    }

    /// The numbers so far. One widget load can answer several requests, so `loads` may be lower
    /// than `asked` with nothing refused.
    public func report(_ label: String = "LINES") {
        guard isActive, gate.asked > 0 else { return }
        noteAnswer()
        onEvent?("\(label) asked=\(gate.asked) loads=\(gate.answered) slowest=\(String(format: "%.1f", gate.slowestAnswer))")
    }

    func refresh() {
        cancelNext()
        guard isActive else { return }
        noteAnswer()
        gate.check(now: self.now())
        guard !gate.hasStopped else {
            onEvent?("LINES stopped, iOS does not answer: asked=\(gate.asked) loads=\(gate.answered)")
            return handBack()
        }
        guard let date = reload() else { return }
        gate.noteRequest(at: date)
        plan()
    }

    private func noteAnswer() {
        guard let receipt = self.receipt() else { return }
        gate.noteAnswer(to: receipt.snapshot.updatedAt, readAt: receipt.readAt)
    }

    /// Asks for the full timeline. If iOS refuses, `WidgetReloadPolicy` asks again later.
    private func handBack() {
        cancelNext()
        _ = reload()
    }

    private func cancelNext() {
        next?.cancel()
        next = nil
        nextRefresh = nil
    }
}
