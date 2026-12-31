import Foundation
import Testing
@testable import LyricsKit

private func document(_ starts: [Int], _ name: String) -> LyricsDocument {
    LyricsDocument(syncType: .lineSynced, lines: starts.enumerated().map { LyricLine(id: $0.offset, startMs: $0.element, text: "\(name)\($0.offset)") }, provider: "LRCLIB")
}

@Suite struct WidgetScheduleTests {
    private let start = Date(timeIntervalSince1970: 1_000_000)

    /// Song A (100 s) followed by B (50 s) and C (50 s, no lyrics).
    private func snapshot(isPlaying: Bool = true, offsetA: Int = 0, offsetB: Int = 0) -> LyricsSnapshot {
        LyricsSnapshot(
            trackName: "A", artist: "x", provider: "LRCLIB", document: document([0, 40_000], "a"), isPlaying: isPlaying,
            durationMs: 100_000, trackStartDate: start.addingTimeInterval(-Double(offsetA) / 1000), pausedPositionMs: 45_000,
            updatedAt: start, trackID: "A", offsetMs: offsetA,
            upcoming: [
                UpcomingSong(trackID: "B", trackName: "B", artist: "y", durationMs: 50_000, offsetMs: offsetB, document: document([10_000, 20_000], "b")),
                UpcomingSong(trackID: "C", trackName: "C", artist: "z", durationMs: 50_000, document: nil),
            ]
        )
    }

    private func seconds(_ date: Date?) -> Double? { date.map { $0.timeIntervalSince(start) } }

    @Test func goesOnIntoTheNextSongs() {
        let schedule = snapshot().schedule(from: start.addingTimeInterval(5))
        #expect(schedule.lines.map { seconds($0.date) } == [5, 40, 100, 110, 120, 150, 200])
        #expect(schedule.lines.map(\.song.trackName) == ["A", "A", "B", "B", "B", "C", "C"])
        #expect(schedule.lines.map(\.lineIndex) == [0, 1, nil, 0, 1, nil, nil])
        #expect(seconds(schedule.refreshDate) == 152)
    }

    @Test func aStaleSnapshotShowsTheSongThatIsOnNow() {
        let schedule = snapshot().schedule(from: start.addingTimeInterval(115))
        #expect(schedule.lines.first?.song.trackName == "B")
        #expect(schedule.lines.first?.lineIndex == 0)
        #expect(seconds(schedule.refreshDate) == 152)
    }

    @Test func pausedMusicStaysOnItsLine() {
        let schedule = snapshot(isPlaying: false).schedule(from: start.addingTimeInterval(500))
        #expect(schedule.lines.map(\.lineIndex) == [1])
        #expect(schedule.lines.first?.song.trackName == "A")
        #expect(schedule.refreshDate == nil)
    }

    @Test func timingCorrectionsMoveLinesButNotSongChanges() {
        let schedule = snapshot(offsetA: 2000, offsetB: 1000).schedule(from: start.addingTimeInterval(5))
        #expect(schedule.lines.map { seconds($0.date) } == [5, 38, 100, 109, 119, 150, 200])
    }

    @Test func aLeadShowsLinesSoonerButKeepsTheEnd() {
        let schedule = snapshot().schedule(from: start.addingTimeInterval(5), lead: 0.75)
        #expect(schedule.lines.map { seconds($0.date) } == [5, 39.25, 99.25, 109.25, 119.25, 149.25, 200])
        #expect(schedule.lines.map(\.lineIndex) == [0, 1, nil, 0, 1, nil, nil])
        #expect(seconds(schedule.refreshDate) == 152)
    }

    @Test func aLeadShowsALineThatIsAboutToStart() {
        let schedule = snapshot().schedule(from: start.addingTimeInterval(39.5), lead: 0.75)
        #expect(schedule.lines.first?.lineIndex == 1)
        #expect(seconds(schedule.lines.first?.date) == 39.5)
    }

    @Test func aLeadPastTheEndOfASongGoesOnWithTheNextOne() {
        let schedule = snapshot().schedule(from: start.addingTimeInterval(99.5), lead: 0.75)
        #expect(schedule.lines.first?.song.trackName == "B")
        #expect(seconds(schedule.refreshDate) == 152)
    }

    @Test func aLeadDoesNotMovePausedLyrics() {
        let schedule = snapshot(isPlaying: false).schedule(from: start, lead: 0.75)
        #expect(schedule.lines.map(\.lineIndex) == [1])
        #expect(seconds(schedule.lines.first?.date) == 0)
    }

    @Test func aFullTimelineAsksAgainAtItsLastLine() {
        let schedule = snapshot().schedule(from: start.addingTimeInterval(5), limit: 2)
        #expect(schedule.lines.count == 2)
        #expect(seconds(schedule.refreshDate) == 40)
    }

    @Test func theLastKnownSongAsksAgainAtItsEnd() {
        var single = snapshot()
        single.upcoming = []
        #expect(seconds(single.schedule(from: start.addingTimeInterval(5)).refreshDate) == 102)
    }

    @Test func aTimelineCutShortAsksAgainWhenItsLastSongStarts() {
        let schedule = snapshot().schedule(from: start.addingTimeInterval(5), limit: 4)
        #expect(schedule.lines.last?.song.trackName == "B")
        #expect(seconds(schedule.refreshDate) == 102)
    }

    @Test func keepsOnlyTheNextSongsThatFitOneTimeline() {
        let songs = (1...4).map {
            UpcomingSong(trackID: "\($0)", trackName: "", artist: "", durationMs: 50_000, document: document([0, 10, 20], ""))
        }
        // 2 lines and 3 per song, plus an opening entry each and one at the very end.
        #expect(songs.fitting(after: document([0, 10], "a"), limit: 12).map(\.trackID) == ["1", "2"])
        #expect(songs.fitting(after: nil, limit: 100).count == 4)
        #expect(songs.fitting(after: document([0, 10], "a"), limit: 2).isEmpty)
    }

    /// `snapshot()` as the app sees it once B is on.
    private func songB(startsAt offset: TimeInterval = 100, next: String? = "C") -> LyricsSnapshot {
        LyricsSnapshot(
            trackName: "B", artist: "y", provider: "LRCLIB", document: document([10_000, 20_000], "b"), isPlaying: true,
            durationMs: 50_000, trackStartDate: start.addingTimeInterval(offset), pausedPositionMs: 0,
            updatedAt: start.addingTimeInterval(offset), trackID: "B", offsetMs: 0,
            upcoming: next.map { [UpcomingSong(trackID: $0, trackName: $0, artist: "z", durationMs: 50_000, document: nil)] } ?? []
        )
    }

    @Test func coversASongChangeItPlanned() {
        #expect(snapshot().covers(songB()))
        #expect(snapshot().covers(songB(next: nil)))
        #expect(!snapshot().covers(songB(startsAt: 60)))
    }

    @Test func doesNotCoverAChangedQueue() {
        #expect(!snapshot().covers(songB(next: "D")))
    }

    @Test func runsOutOnItsLastSong() {
        var short = snapshot()
        short.upcoming?.removeLast()
        #expect(!short.covers(songB()))
        #expect(short.covers(songB(next: nil)))
    }

    @Test func coversAPauseOnlyAtTheSamePlace() {
        let paused = snapshot(isPlaying: false)
        #expect(paused.covers(paused))
        #expect(!snapshot().covers(paused))
        #expect(!paused.covers(snapshot()))
        var moved = paused
        moved.pausedPositionMs += 5000
        #expect(!paused.covers(moved))
    }

    @Test func doesNotCoverATimingNudge() {
        // One nudge of 250 ms, far below the tolerance for a scheduled start.
        #expect(!snapshot().covers(snapshot(offsetA: 250)))
        #expect(!snapshot(isPlaying: false).covers(snapshot(isPlaying: false, offsetA: 250)))
    }

    @Test func stoppingFreezesTheSongWhereItWas() {
        let stopped = snapshot().stopped(at: start.addingTimeInterval(30))
        #expect(!stopped.isPlaying)
        #expect(stopped.pausedPositionMs == 30_000)
        #expect(stopped.updatedAt == start.addingTimeInterval(30))
        #expect(stopped.upcoming == nil)
    }

    @Test func predictsTheNextSongOnlyAtTheRightTime() {
        var actual = LyricsSnapshot(
            trackName: "B", artist: "y", provider: "LRCLIB", document: document([10_000, 20_000], "b"), isPlaying: true,
            durationMs: 50_000, trackStartDate: start.addingTimeInterval(100.6), pausedPositionMs: 0, updatedAt: start, trackID: "B"
        )
        #expect(snapshot().predicts(actual))
        actual.trackStartDate = start.addingTimeInterval(60) // Skipped to it early.
        #expect(!snapshot().predicts(actual))
        actual.trackStartDate = start.addingTimeInterval(100)
        actual.document = nil
        #expect(!snapshot().predicts(actual))
    }

    @Test func aSnapshotFromAnOlderVersionStillLoads() throws {
        var old = snapshot()
        old.trackID = nil
        old.offsetMs = nil
        old.upcoming = nil
        let data = try JSONEncoder().encode(old)
        #expect(!String(decoding: data, as: UTF8.self).contains("upcoming"))
        #expect(try JSONDecoder().decode(LyricsSnapshot.self, from: data) == old)
    }
}

@Suite struct QueueDecodingTests {
    private let current = SpotifyTrack(id: "1", name: "One", artists: ["A"], album: "", artworkURL: nil, durationMs: 1000)

    private func item(_ id: String, _ name: String) -> String {
        #"{"id":"\#(id)","name":"\#(name)","duration_ms":1000,"artists":[{"name":"A"}],"album":{"name":"","images":[]}}"#
    }

    @Test func stopsAtAnEpisode() throws {
        let json = #"{"currently_playing":\#(item("1", "One")),"queue":[\#(item("2", "Two")),{"id":"e","name":"Talk","duration_ms":9},\#(item("3", "Three"))]}"#
        #expect(try SpotifyClient.decodeQueue(Data(json.utf8), after: current)?.map(\.id) == ["2"])
    }

    @Test func rejectsTheQueueOfAnotherSong() throws {
        let json = #"{"currently_playing":\#(item("9", "Nine")),"queue":[\#(item("2", "Two"))]}"#
        #expect(try SpotifyClient.decodeQueue(Data(json.utf8), after: current) == nil)
        #expect(try SpotifyClient.decodeQueue(Data(#"{"currently_playing":null,"queue":[]}"#.utf8), after: current) == nil)
    }
}

/// LRCLIB answers for these tests alone: the shared stub belongs to another, parallel suite.
final class QueueLyricsProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(#"{"duration":200,"syncedLyrics":"[00:10.00] An invented line"}"#.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

final class QueueSource: NowPlayingSource, QueueProviding, @unchecked Sendable {
    static func track(_ id: String) -> SpotifyTrack {
        SpotifyTrack(id: id, name: "Song \(id)", artists: ["A"], album: "", artworkURL: nil, durationMs: 200_000)
    }
    var current = "1"

    func currentlyPlaying() async throws -> NowPlaying? {
        let sample = PlaybackSample(trackID: current, progressMs: 1000, durationMs: 200_000, isPlaying: true, sampledAt: Date())
        return NowPlaying(track: Self.track(current), sample: sample, rttMs: 20)
    }

    func upcomingTracks(after track: SpotifyTrack) async throws -> [SpotifyTrack]? {
        ["2", "3", "4", "5", "6", "7", "8"].filter { $0 > track.id }.map(Self.track)
    }
}

@MainActor @Suite struct UpcomingSongsEngineTests {
    @Test(.timeLimit(.minutes(1))) func looksUpTheNextFiveSongs() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [QueueLyricsProtocol.self]
        let engine = LyricsEngine(lyricsSource: LRCLibClient(session: URLSession(configuration: configuration)),
                                  offsets: UserDefaults(suiteName: "lyricar.tests.\(UUID())")!)
        let source = QueueSource()
        engine.connect(source)
        engine.stop() // Drive polls by hand.
        await engine.pollOnce()
        while engine.upcoming.isEmpty { try await Task.sleep(for: .milliseconds(50)) }
        #expect(engine.upcoming.map(\.trackID) == ["2", "3", "4", "5", "6"])
        #expect(engine.upcoming.allSatisfy { $0.document?.lines.first?.text == "An invented line" })

        // The next song starts with its lyrics already there, and the rest stays planned.
        source.current = "2"
        await engine.pollOnce()
        #expect(engine.status == .ready)
        #expect(engine.snapshot()?.upcoming?.map(\.trackID) == ["3", "4", "5", "6"])
        engine.stop()
    }
}
