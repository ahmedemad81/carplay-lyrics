import LyricsKit
import SwiftUI

extension View {
    /// Lays a lyric line out from the side its script starts on: Arabic from the right, Latin
    /// from the left, whatever the language of the phone. Takes the full width.
    func lyricLine(_ text: String) -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .environment(\.layoutDirection, text.isRightToLeft ? .rightToLeft : .leftToRight)
    }
}
