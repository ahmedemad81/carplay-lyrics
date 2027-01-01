import Foundation
import Testing
@testable import LyricsKit

@Suite struct LineTrialTests {
    private let now = Date(timeIntervalSince1970: 1_000_000)

    @Test func carPlaySoundTurnsItOn() {
        #expect(LineTrial.isInCar(outputs: ["CarAudio"], switchedOnAt: nil, now: now))
    }

    @Test func otherSoundOutputsDoNot() {
        for outputs in [[], ["Speaker"], ["BluetoothA2DPOutput"], ["Headphones"]] {
            #expect(!LineTrial.isInCar(outputs: outputs, switchedOnAt: nil, now: now))
        }
    }

    @Test func theSwitchWorksWhenCarPlayIsNotDetected() {
        #expect(LineTrial.isInCar(outputs: [], switchedOnAt: now, now: now))
        #expect(LineTrial.isInCar(outputs: ["Speaker"], switchedOnAt: now.addingTimeInterval(-60), now: now))
    }

    @Test func theSwitchEndsByItself() {
        let justBefore = now.addingTimeInterval(-LineTrial.duration + 1)
        let atTheEnd = now.addingTimeInterval(-LineTrial.duration)
        #expect(LineTrial.isSwitchedOn(since: justBefore, now: now))
        #expect(!LineTrial.isSwitchedOn(since: atTheEnd, now: now))
        #expect(!LineTrial.isInCar(outputs: ["Speaker"], switchedOnAt: atTheEnd, now: now))
    }

    /// The clock was set back: the switch must not stay on for longer than it should.
    @Test func aStartInTheFutureCountsAsOff() {
        #expect(!LineTrial.isSwitchedOn(since: now.addingTimeInterval(60), now: now))
    }
}
