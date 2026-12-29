import Foundation
import Testing
@testable import LyricsKit

@Suite struct WidgetReloadPolicyTests {
    private let now = Date(timeIntervalSince1970: 1_000_000)

    private func due(_ reason: WidgetReloadPolicy.Reason, last: TimeInterval? = nil, pending: TimeInterval? = nil) -> TimeInterval {
        WidgetReloadPolicy.dueDate(
            for: reason, now: now,
            lastReload: last.map { now.addingTimeInterval(-$0) },
            pending: pending.map { now.addingTimeInterval($0) }
        ).timeIntervalSince(now)
    }

    @Test func newSongWaitsForItsLyrics() {
        #expect(due(.track) == 3)
    }

    @Test func lyricsWaitForTheNextSongs() {
        #expect(due(.lyrics, last: 1, pending: 2.75) == 2.5)
        #expect(due(.lyrics, last: 1, pending: 2.25) == 2.25)
    }

    @Test func knownNextSongsEndTheWait() {
        #expect(due(.upcoming, last: 1, pending: 2.4) == 0.5)
    }

    @Test func skippingSongsStartsTheWaitAgain() {
        #expect(due(.track, pending: 0.4) == 3)
    }

    @Test func playStateIsRationed() {
        #expect(due(.playState, last: 10) == 20)
        #expect(due(.playState, last: 31) == 0.5)
        #expect(due(.playState) == 0.5)
    }

    @Test func playStateDoesNotDelayANewSong() {
        #expect(due(.playState, last: 5, pending: 1.5) == 1.5)
    }

    @Test func playStateDoesNotHurryANewSong() {
        #expect(due(.playState, last: 60, pending: 3) == 3)
    }

    @Test func userActionsReloadAtOnce() {
        #expect(due(.userAction, last: 1, pending: 2) == 0)
    }

    @Test func readReceiptTellsWhetherAWidgetSawTheSnapshot() throws {
        let defaults = try #require(UserDefaults(suiteName: "lyricar.tests.\(UUID())"))
        var snapshot = LyricsSnapshot.placeholder
        snapshot.updatedAt = now
        #expect(!LyricsSnapshot.wasRead(since: now, in: defaults))
        snapshot.markRead(by: "lyricar.line", in: defaults)
        #expect(LyricsSnapshot.wasRead(since: now, in: defaults))
        #expect(!LyricsSnapshot.wasRead(since: now.addingTimeInterval(1), in: defaults))
        #expect(LyricsSnapshot.readers(since: now, in: defaults) == ["lyricar.line"])
        #expect(LyricsSnapshot.lastRead(in: defaults) == snapshot)
    }
}
