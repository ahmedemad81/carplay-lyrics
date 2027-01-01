import Foundation

/// Decides when Lyric Line is redrawn at every line (see `LineRefresher`). iOS often does not
/// tell an app in the background that CarPlay is connected, so a switch can turn it on too.
public enum LineTrial {
    /// The switch ends by itself, so a forgotten one does not use up the widget's refreshes.
    public static let duration: TimeInterval = 3 * 60 * 60
    /// The raw value of `AVAudioSession.Port.carAudio`.
    private static let carPlayOutput = "CarAudio"

    public static func isInCar(outputs: [String], switchedOnAt: Date?, now: Date) -> Bool {
        outputs.contains(carPlayOutput) || isSwitchedOn(since: switchedOnAt, now: now)
    }

    public static func isSwitchedOn(since start: Date?, now: Date) -> Bool {
        guard let start, start <= now else { return false }
        return now.timeIntervalSince(start) < duration
    }
}
