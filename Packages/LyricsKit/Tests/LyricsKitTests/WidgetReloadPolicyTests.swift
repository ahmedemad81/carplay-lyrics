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

    @Test func openingTheAppReloadsSoon() {
        #expect(due(.foreground, last: 1) == 0.5)
        #expect(due(.foreground, last: 1, pending: 0.25) == 0.25)
    }

    @Test func eachWidgetKindKeepsItsOwnReceipt() throws {
        let defaults = try #require(UserDefaults(suiteName: "lyricar.tests.\(UUID())"))
        var older = LyricsSnapshot.placeholder
        older.updatedAt = now
        var newer = older
        newer.updatedAt = now.addingTimeInterval(60)
        older.markRead(by: .line, in: defaults)
        newer.markRead(by: .verse, in: defaults)
        #expect(LyricsSnapshot.receipts(in: defaults) == [.line: older, .verse: newer])
    }

    // MARK: Which widgets to ask for

    private func song(_ id: String, updated: TimeInterval = 0) -> LyricsSnapshot {
        LyricsSnapshot(trackName: id, artist: "", provider: "", document: nil, isPlaying: true, durationMs: 100_000,
                       trackStartDate: now, pausedPositionMs: 0, updatedAt: now.addingTimeInterval(updated), trackID: id)
    }

    private func everyKind(_ snapshot: LyricsSnapshot) -> [WidgetKind: LyricsSnapshot] {
        Dictionary(uniqueKeysWithValues: WidgetKind.allCases.map { ($0, snapshot) })
    }

    @Test func widgetsThatKnowTheSongAreLeftAlone() {
        #expect(WidgetReloadPolicy.kindsToReload(for: song("A"), receipts: everyKind(song("A")), requests: [:], now: now).isEmpty)
    }

    @Test func theShortTimelineIsReplacedAfterTheCar() {
        var short = song("A")
        short.refreshesEachLine = true
        #expect(WidgetReloadPolicy.kindsToReload(for: song("A"), receipts: everyKind(short), requests: [:], now: now) == [.line])
        #expect(WidgetReloadPolicy.kindsToReload(for: short, receipts: everyKind(short), requests: [:], now: now).isEmpty)
        #expect(WidgetReloadPolicy.kindsToReload(for: short, receipts: everyKind(song("A")), requests: [:], now: now).isEmpty)
    }

    @Test func onlyWidgetsWithTheWrongSongAreAsked() {
        var receipts = everyKind(song("A"))
        receipts[.line] = song("B")
        receipts[.gauge] = nil
        #expect(WidgetReloadPolicy.kindsToReload(for: song("A"), receipts: receipts, requests: [:], now: now) == [.line, .gauge])
    }

    @Test func aRequestIsNotRepeatedWhileItMayStillBeAnswered() {
        let request = song("A")
        let soon = now.addingTimeInterval(WidgetReloadPolicy.requestPatience - 1)
        let later = now.addingTimeInterval(WidgetReloadPolicy.requestPatience)
        #expect(WidgetReloadPolicy.kindsToReload(for: song("A"), receipts: [:], requests: everyKind(request), now: soon).isEmpty)
        #expect(WidgetReloadPolicy.kindsToReload(for: song("A"), receipts: [:], requests: everyKind(request), now: later) == WidgetKind.allCases)
    }

    @Test func aRequestHoldsBackOnlyTheWidgetsItNamed() {
        let kinds = WidgetReloadPolicy.kindsToReload(for: song("A"), receipts: [:], requests: [.line: song("A")], now: now)
        #expect(kinds == WidgetKind.allCases.filter { $0 != .line })
    }

    @Test func anotherSongIsAskedForAtOnce() {
        #expect(WidgetReloadPolicy.kindsToReload(for: song("B"), receipts: [:], requests: everyKind(song("A")), now: now) == WidgetKind.allCases)
    }
}
