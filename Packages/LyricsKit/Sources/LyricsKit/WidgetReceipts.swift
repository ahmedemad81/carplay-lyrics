import Foundation

/// The widgets Lyricar offers. The raw value is the kind WidgetKit knows them by.
public enum WidgetKind: String, CaseIterable, Sendable {
    case line = "lyricar.line"
    case verse = "lyricar.verse"
    case karaoke = "lyricar.karaoke"
    case upNext = "lyricar.upnext"
    case remote = "lyricar.remote"
    case gauge = "lyricar.gauge"
}

/// Which snapshot each kind of widget read last, so the app only asks iOS to reload widgets
/// that show the wrong song. Two widgets of one kind share a receipt: nothing tells the
/// widget on the phone from the one on CarPlay.
extension LyricsSnapshot {
    private static func receiptKey(_ kind: WidgetKind) -> String { "lyrics.snapshot.read." + kind.rawValue }

    /// Called by the widget extension. Each kind has its own key, because widgets load at the
    /// same time and would overwrite each other in a shared one.
    public func markRead(by kind: WidgetKind, in defaults: UserDefaults? = UserDefaults(suiteName: appGroup)) {
        guard let defaults, let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.receiptKey(kind))
    }

    public static func receipts(in defaults: UserDefaults? = UserDefaults(suiteName: appGroup)) -> [WidgetKind: LyricsSnapshot] {
        WidgetKind.allCases.reduce(into: [:]) { receipts, kind in
            receipts[kind] = defaults?.data(forKey: receiptKey(kind)).flatMap { try? JSONDecoder().decode(LyricsSnapshot.self, from: $0) }
        }
    }
}
