import Foundation
import Testing
@testable import LyricsKit

@Suite struct LineReloadGateTests {
    private let now = Date(timeIntervalSince1970: 1_000_000)

    /// A gate that asked `count` times, `spacing` seconds apart, starting at `now`.
    private func gate(asking count: Int, every spacing: TimeInterval) -> LineReloadGate {
        (0..<count).reduce(into: LineReloadGate()) { gate, index in
            gate.noteRequest(at: now.addingTimeInterval(Double(index) * spacing))
        }
    }

    // MARK: Pace

    @Test func theFirstRequestIsNotHeldBack() {
        #expect(LineReloadGate().earliestRequest(for: now) == now)
    }

    @Test func quickLinesShareOneRequestASecond() {
        let gate = self.gate(asking: 1, every: 0)
        #expect(gate.earliestRequest(for: now.addingTimeInterval(0.3)) == now.addingTimeInterval(1))
        #expect(gate.earliestRequest(for: now.addingTimeInterval(4)) == now.addingTimeInterval(4))
    }

    // MARK: Automatic stop

    @Test func stopsWhenNothingIsAnswered() {
        var gate = self.gate(asking: 6, every: 4)
        gate.check(now: now.addingTimeInterval(20))
        #expect(gate.hasStopped)
    }

    @Test func aFewMissedRequestsDoNotStopIt() {
        var gate = self.gate(asking: 5, every: 10)
        gate.check(now: now.addingTimeInterval(60))
        #expect(!gate.hasStopped)
    }

    @Test func quickLinesLeaveTimeToAnswer() {
        var gate = self.gate(asking: 8, every: 1)
        gate.check(now: now.addingTimeInterval(8))
        #expect(!gate.hasStopped)
    }

    @Test func anAnswerSettlesTheRequestsBeforeIt() {
        var gate = self.gate(asking: 6, every: 4)
        gate.noteAnswer(to: now.addingTimeInterval(16), readAt: now.addingTimeInterval(17))
        gate.check(now: now.addingTimeInterval(60))
        #expect(!gate.hasStopped)
    }

    @Test func anOldAnswerDoesNotCount() {
        var gate = self.gate(asking: 6, every: 4)
        gate.noteAnswer(to: now.addingTimeInterval(-30), readAt: now.addingTimeInterval(-29))
        gate.check(now: now.addingTimeInterval(20))
        #expect(gate.hasStopped)
        #expect(gate.answered == 0)
    }

    @Test func staysStoppedAfterALateAnswer() {
        var gate = self.gate(asking: 6, every: 4)
        gate.check(now: now.addingTimeInterval(20))
        gate.noteAnswer(to: now.addingTimeInterval(20), readAt: now.addingTimeInterval(40))
        gate.check(now: now.addingTimeInterval(41))
        #expect(gate.hasStopped)
    }

    // MARK: Numbers for the log

    @Test func countsEachAnswerOnceAndKeepsTheSlowest() {
        var gate = self.gate(asking: 3, every: 4)
        gate.noteAnswer(to: now, readAt: now.addingTimeInterval(2))
        gate.noteAnswer(to: now, readAt: now.addingTimeInterval(2))
        gate.noteAnswer(to: now.addingTimeInterval(8), readAt: now.addingTimeInterval(8.5))
        #expect(gate.asked == 3)
        #expect(gate.answered == 2)
        #expect(gate.slowestAnswer == 2)
    }

    // MARK: Next line

    private func song(playing: Bool = true, upcoming: [UpcomingSong]? = nil) -> LyricsSnapshot {
        let document = LyricsDocument(syncType: .lineSynced, lines: [
            LyricLine(id: 0, startMs: 5000, text: "one"), LyricLine(id: 1, startMs: 9000, text: "two"),
        ], provider: "test")
        return LyricsSnapshot(trackName: "A", artist: "", provider: "test", document: document, isPlaying: playing,
                              durationMs: 20_000, trackStartDate: now, pausedPositionMs: 0, updatedAt: now, trackID: "A", upcoming: upcoming)
    }

    private func nextChange(after seconds: TimeInterval, in song: LyricsSnapshot) -> TimeInterval? {
        song.nextChange(after: now.addingTimeInterval(seconds), lead: 1).map { ($0.timeIntervalSince(now) * 1000).rounded() / 1000 }
    }

    @Test func theNextLineIsDueSoonerByTheLead() {
        #expect(nextChange(after: 1, in: song()) == 4)
        #expect(nextChange(after: 4.05, in: song()) == 8)
    }

    @Test func theNextSongIsAChangeToo() {
        let next = UpcomingSong(trackID: "B", trackName: "B", artist: "", durationMs: 10_000, document: nil)
        #expect(nextChange(after: 10, in: song(upcoming: [next])) == 19)
    }

    @Test func aPausedSongHasNoNextLine() {
        #expect(nextChange(after: 1, in: song(playing: false)) == nil)
    }

    // MARK: Storage

    @Test func onlyLyricLineGetsTheShortTimeline() {
        var song = self.song()
        #expect(song.timelineLimit(for: .line) == LyricsSnapshot.timelineLimit)
        song.refreshesEachLine = true
        #expect(song.timelineLimit(for: .line) == LyricsSnapshot.eachLineTimelineLimit)
        #expect(song.timelineLimit(for: .verse) == LyricsSnapshot.timelineLimit)
    }

    @Test func theReceiptSaysWhenItWasRead() throws {
        let defaults = try #require(UserDefaults(suiteName: "lyricar.tests.\(UUID())"))
        #expect(LyricsSnapshot.receipt(of: .line, in: defaults)?.readAt == nil)
        song().markRead(by: .line, at: now.addingTimeInterval(3), in: defaults)
        let receipt = try #require(LyricsSnapshot.receipt(of: .line, in: defaults))
        #expect(receipt.snapshot == song())
        #expect(receipt.readAt == now.addingTimeInterval(3))
    }
}
