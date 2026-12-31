// Changed from Lyricar: asks iOS for a reload only when a widget lacks the song that is on,
// because iOS stops answering an app that asks often. In the car, Lyric Line is the exception.
import Foundation
import LyricsKit
import WidgetKit

/// Hands the full lyric timeline to the widget extension. The widget schedules its own
/// entries per line and goes on into the next songs, so it only needs a reload when
/// playback leaves that plan: a skip, a seek, a pause or a changed queue.
@MainActor
final class WidgetBridge {
    private let engine: LyricsEngine
    private var lastReload: Date?
    private var lastRequests: [WidgetKind: LyricsSnapshot] = [:]
    /// The last song seen, to stop the widgets when playback ends. Starts with the saved one:
    /// iOS may have ended the app while the widgets went on.
    private var lastPlayed = LyricsSnapshot.load()
    private var pendingDue: Date?
    private var pendingReload: Task<Void, Never>?
    private var reloadsEveryKind = false
    private var receiptCheck: Task<Void, Never>?
    private lazy var lines: LineRefresher = LineRefresher(
        current: { [weak self] in
            guard let engine = self?.engine, engine.status != .loadingLyrics else { return nil }
            return engine.snapshot()
        },
        reload: { [weak self] in self?.reloadLine() }
    )

    /// Long enough for a widget to load after a reload that iOS granted.
    private static let receiptDelay: TimeInterval = 15

    /// One line per reload request and its outcome, for the on-device diagnostics log.
    var onEvent: ((String) -> Void)? {
        didSet { lines.onEvent = onEvent }
    }

    /// Lyric Line is redrawn at every line while CarPlay is connected and the silent audio
    /// plays, which should keep iOS from counting the requests.
    func setLineRefresh(isInCar: Bool, isAudioPlaying: Bool) {
        lines.setState(isInCar: isInCar, canAsk: isAudioPlaying)
    }

    init(engine: LyricsEngine) {
        self.engine = engine
        engine.observe { [weak self] change in
            switch change {
            case .track:
                self?.publish(.track)
                self?.lines.report()
                self?.lines.plan()
            case .lyrics:
                self?.publish(.lyrics)
                self?.lines.plan(immediately: true)
            case .playState:
                self?.publish(.playState)
                self?.lines.plan(immediately: true)
            case .upcoming: self?.publish(.upcoming)
            case .status:
                self?.publishIfStopped()
                // Fresh lyrics are announced before the status says they are ready.
                if self?.engine.status != .loadingLyrics { self?.lines.plan(immediately: true) }
            case .line: break
            }
        }
    }

    /// Playback ended or the user signed out, which the engine reports as a status.
    private func publishIfStopped() {
        if engine.track == nil, hasStopped { publish(.track) }
    }

    private var hasStopped: Bool { engine.status == .nothingPlaying || engine.status == .signedOut }

    /// The snapshot is always saved, so a widget that reloads on its own is up to date.
    /// Reload requests are rationed by `WidgetReloadPolicy`.
    func publish(_ reason: WidgetReloadPolicy.Reason) {
        // Noted first: at launch there is no song yet, and the first reload then serves them all.
        if reason.reloadsEveryKind {
            reloadsEveryKind = true
            lines.retry()
        }
        guard let snapshot = currentSnapshot() else { return }
        snapshot.save()
        // The reload waiting for this song's lyrics will carry the next songs as well.
        if reason == .upcoming, pendingDue != nil, engine.status == .loadingLyrics { return }

        let now = Date()
        let due = WidgetReloadPolicy.dueDate(for: reason, now: now, lastReload: lastReload, pending: pendingDue)
        guard due != pendingDue else { return }
        pendingReload?.cancel()
        pendingDue = due
        guard due > now else { return reload() }
        pendingReload = Task { [weak self] in
            try? await Task.sleep(for: .seconds(due.timeIntervalSince(now)))
            guard !Task.isCancelled else { return }
            self?.reload()
        }
    }

    /// The song that is on or, once nothing plays, the last one stopped where it was:
    /// without that the widgets would go on through the songs they planned. Nil while the
    /// app does not know yet, such as at launch or offline.
    private func currentSnapshot() -> LyricsSnapshot? {
        if var snapshot = engine.snapshot() {
            snapshot.refreshesEachLine = lines.isActive ? true : nil
            lastPlayed = snapshot
            return snapshot
        }
        guard hasStopped, let last = lastPlayed else { return nil }
        let stopped = last.isPlaying ? last.stopped(at: Date()) : last
        lastPlayed = stopped
        return stopped
    }

    private func reload() {
        pendingReload = nil
        pendingDue = nil
        let everyKind = reloadsEveryKind
        reloadsEveryKind = false
        guard let snapshot = currentSnapshot() else { return }
        snapshot.save()
        let kinds = everyKind ? WidgetKind.allCases : WidgetReloadPolicy.kindsToReload(
            for: snapshot, receipts: LyricsSnapshot.receipts(), requests: lastRequests, now: Date()
        )
        guard !kinds.isEmpty else {
            onEvent?("WIDGET no reload needed")
            return
        }
        lastReload = Date()
        for kind in kinds {
            lastRequests[kind] = snapshot
            WidgetCenter.shared.reloadTimelines(ofKind: kind.rawValue)
        }
        onEvent?("WIDGET reload requested kinds=\(Self.names(kinds)) lyrics=\(snapshot.document != nil) next=\(snapshot.upcoming?.count ?? 0)")
        logReceipts(for: snapshot.updatedAt, kinds: kinds)
        if kinds.contains(.line) { lines.noteReload(at: snapshot.updatedAt) }
    }

    private func reloadLine() -> Date? {
        guard let snapshot = currentSnapshot() else { return nil }
        snapshot.save()
        lastRequests[.line] = snapshot
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetKind.line.rawValue)
        return snapshot.updatedAt
    }

    /// Only for the log: nothing asks again on a timer; the next change in playback may.
    private func logReceipts(for requested: Date, kinds: [WidgetKind]) {
        receiptCheck?.cancel()
        receiptCheck = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.receiptDelay))
            guard !Task.isCancelled else { return }
            let receipts = LyricsSnapshot.receipts()
            let read = kinds.filter { (receipts[$0]?.updatedAt ?? .distantPast) >= requested }
            self?.onEvent?("WIDGET read by=\(Self.names(read)) of=\(Self.names(kinds))")
        }
    }

    private static func names(_ kinds: [WidgetKind]) -> String {
        kinds.isEmpty ? "none" : kinds.map { $0.rawValue.replacingOccurrences(of: "lyricar.", with: "") }.joined(separator: ",")
    }
}
