import Foundation

public extension String {
    /// True when the first letter belongs to a right-to-left script (Arabic, Hebrew and their
    /// relatives). Digits, punctuation and symbols have no direction and are skipped.
    var isRightToLeft: Bool {
        for scalar in unicodeScalars where scalar.properties.isAlphabetic {
            switch scalar.value {
            case 0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFF: return true
            default: return false
            }
        }
        return false
    }

    /// Character offsets of the word that contains `offset`; empty when a space is there.
    func wordRange(around offset: Int) -> Range<Int> {
        let characters = Array(self)
        guard characters.indices.contains(offset), !characters[offset].isWhitespace else { return offset..<offset }
        let start = characters[..<offset].lastIndex(where: \.isWhitespace).map { $0 + 1 } ?? 0
        let end = characters[offset...].firstIndex(where: \.isWhitespace) ?? characters.count
        return start..<end
    }
}

extension String {
    var containsArabic: Bool {
        unicodeScalars.contains { (0x0600...0x06FF).contains($0.value) && $0.properties.isAlphabetic }
    }
}
