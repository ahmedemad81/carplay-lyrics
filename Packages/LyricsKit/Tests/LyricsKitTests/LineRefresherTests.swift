import Foundation
import Testing
@testable import LyricsKit

/// Stands in for the app, iOS and the clock. Nothing here waits: tests move `now` themselves.
@MainActor
private final class FakeCar {
    let start = Date(timeIntervalSince1970: 1_000_000)
    var now = Date(timeIntervalSince1970: 1_000_000)
    var isLoading = false
    var isPlaying = true
    var answers = true
    private(set) var requests: [LyricsSnapshot] = []
    private var receipt: LineRefresher.Receipt?
    private(set) lazy var refresher: LineRefresher = LineRefresher(
        current: { [unowned self] in self.isLoading ? nil : self.song() },
        reload: { [unowned self] in self.reload() },
        receipt: { [unowned self] in self.receipt },
        now: { [unowned self] in self.now }
    )

    /// A line every 4 s for ten minutes.
    private func song() -> LyricsSnapshot {
        let lines = (0..<150).map { LyricLine(id: $0, startMs: $0 * 4000, text: "line \($0)") }
        return LyricsSnapshot(trackName: "A", artist: "", provider: "test",
                              document: LyricsDocument(syncType: .lineSynced, lines: lines, provider: "test"),
                              isPlaying: isPlaying, durationMs: 600_000, trackStartDate: start, pausedPositionMs: 0,
                              updatedAt: now, trackID: "A")
    }

    private func reload() -> Date? {
        var snapshot = song()
        snapshot.refreshesEachLine = refresher.isActive ? true : nil
        requests.append(snapshot)
        if answers { receipt = (snapshot, now.addingTimeInterval(0.5)) }
        return snapshot.updatedAt
    }

    func connect() { refresher.setState(isInCar: true, canAsk: true) }

    /// Runs the planned redraws one after another, as time would.
    func run(redraws: Int) {
        for _ in 0..<redraws {
            guard let due = refresher.nextRefresh else { return }
            now = due
            refresher.refresh()
        }
    }
}

@MainActor
@Suite struct LineRefresherTests {
    @Test func redrawsAtEveryLineWhileIOSAnswers() {
        let car = FakeCar()
        car.connect()
        car.run(redraws: 30)
        #expect(car.requests.count == 30)
        #expect(car.refresher.isActive)
        #expect(car.now.timeIntervalSince(car.start) > 110)
        #expect(car.requests.allSatisfy { $0.refreshesEachLine == true })
    }

    @Test func doesNothingOutsideTheCar() {
        let car = FakeCar()
        car.refresher.setState(isInCar: false, canAsk: true)
        car.refresher.plan(immediately: true)
        #expect(car.refresher.nextRefresh == nil)
        #expect(car.requests.isEmpty)
    }

    private func stoppedCar() -> FakeCar {
        let car = FakeCar()
        car.answers = false
        car.connect()
        car.run(redraws: 30)
        return car
    }

    @Test func stopsAndAsksForTheFullTimelineWhenIOSIsSilent() {
        let car = stoppedCar()
        #expect(!car.refresher.isActive)
        #expect(car.refresher.nextRefresh == nil)
        #expect(car.requests.count < 10)
        #expect(car.requests.last?.refreshesEachLine == nil)
    }

    @Test func aPhoneCallDoesNotUndoTheStop() {
        let car = stoppedCar()
        let asked = car.requests.count
        car.refresher.setState(isInCar: true, canAsk: false)
        car.refresher.setState(isInCar: true, canAsk: true)
        #expect(!car.refresher.isActive)
        #expect(car.requests.count == asked)
    }

    @Test func aTapOrANewConnectionTriesAgain() {
        let tapped = stoppedCar()
        tapped.refresher.retry()
        #expect(tapped.refresher.isActive)

        let reconnected = stoppedCar()
        reconnected.refresher.setState(isInCar: false, canAsk: true)
        reconnected.connect()
        #expect(reconnected.refresher.isActive)
    }

    @Test func goesOnAfterAPhoneCall() {
        let car = FakeCar()
        car.connect()
        car.run(redraws: 3)
        car.refresher.setState(isInCar: true, canAsk: false)
        #expect(car.refresher.nextRefresh == nil)
        car.connect()
        #expect(car.refresher.nextRefresh != nil)
    }

    @Test func leavingTheCarAsksForTheFullTimeline() {
        let car = FakeCar()
        car.connect()
        car.run(redraws: 3)
        car.refresher.setState(isInCar: false, canAsk: true)
        #expect(car.requests.count == 4)
        #expect(car.requests.last?.refreshesEachLine == nil)
        #expect(car.refresher.nextRefresh == nil)
    }

    @Test func waitsForLyricsAndGoesOnOnceTheyAreThere() {
        let car = FakeCar()
        car.connect()
        car.isLoading = true
        car.refresher.plan(immediately: true)
        #expect(car.refresher.nextRefresh == nil)
        car.isLoading = false
        car.refresher.plan(immediately: true)
        #expect(car.refresher.nextRefresh != nil)
    }

    @Test func aPauseIsDrawnOnceAndAResumeGoesOn() {
        let car = FakeCar()
        car.connect()
        car.run(redraws: 3)
        car.isPlaying = false
        car.refresher.plan(immediately: true)
        car.run(redraws: 5)
        #expect(car.requests.count == 4)
        car.isPlaying = true
        car.refresher.plan(immediately: true)
        car.run(redraws: 5)
        #expect(car.requests.count == 9)
    }
}
