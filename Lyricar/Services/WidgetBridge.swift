// Changed from Lyricar: one reload per song, repeated when no widget has read the song.
import Foundation
import LyricsKit
import WidgetKit

/// Hands the full lyric timeline to the widget extension. The widget schedules its own
/// entries per line, so it only needs a reload when the timeline itself changes:
/// new track, lyrics arrived, play/pause, or a seek. Never per line.
@MainActor
final class WidgetBridge {
    private let engine: LyricsEngine
    private var lastReload: Date?
    private var pendingDue: Date?
    private var pendingReload: Task<Void, Never>?
    private var retry: Task<Void, Never>?

    /// One line per reload request, for the on-device diagnostics log.
    var onEvent: ((String) -> Void)?

    init(engine: LyricsEngine) {
        self.engine = engine
        engine.observe { [weak self] change in
            switch change {
            case .track: self?.publish(.track)
            case .lyrics: self?.publish(.lyrics)
            case .playState: self?.publish(.playState)
            case .line, .status: break
            }
        }
    }

    /// The snapshot is always saved, so a widget that reloads on its own is up to date.
    /// Reload requests are rationed by `WidgetReloadPolicy`.
    func publish(_ reason: WidgetReloadPolicy.Reason) {
        guard let snapshot = engine.snapshot() else { return }
        snapshot.save()
        if reason == .track { retry?.cancel() }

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

    private func reload() {
        pendingReload = nil
        pendingDue = nil
        guard let requested = requestReload() else { return }
        retry?.cancel()
        retry = Task { [weak self] in
            for delay in WidgetReloadPolicy.retryDelays {
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled, !LyricsSnapshot.wasRead(since: requested) else { return }
                self?.onEvent?("WIDGET not read after \(Int(delay)) s, asking again")
                self?.requestReload()
            }
        }
    }

    /// Returns the date of the snapshot the widgets were asked to read.
    @discardableResult
    private func requestReload() -> Date? {
        guard let snapshot = engine.snapshot() else { return nil }
        snapshot.save()
        lastReload = snapshot.updatedAt
        WidgetCenter.shared.reloadAllTimelines()
        onEvent?("WIDGET reload requested lyrics=\(snapshot.document != nil)")
        return snapshot.updatedAt
    }
}
