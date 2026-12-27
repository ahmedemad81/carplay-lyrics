import Foundation

/// Compares song and artist names across spellings. Arabic music is listed in Arabic script,
/// in Latin letters with varying vowels, or in both, so names are reduced to their
/// consonants: "Amr Diab" and the same name in Arabic both become "mrdb". That is loose on
/// purpose; callers also compare the length of the song.
enum SongMatcher {
    /// True when one of `artists` is credited in `credit`, which may name several people.
    static func isSameArtist(_ artists: [String], credit: String) -> Bool {
        let people = [credit] + credited(in: credit)
        return artists.contains { artist in people.contains { isSameName(artist, $0) } }
    }

    /// True when a listed title, or one part of it, is `title`. Listings often carry both
    /// spellings or a note: "Latin - Arabic", "Title (Live)".
    static func isSameTitle(_ title: String, listed: String) -> Bool {
        var text = listed
        for separator in [" - ", "(", ")", "[", "]", "|"] { text = text.replacingOccurrences(of: separator, with: "\n") }
        let parts = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        // Whole titles only: "Sahar" is a different song from "Sahran".
        return ([listed] + parts).contains { isSameName(title, $0, allowsPartial: false) }
    }

    static func isSameName(_ first: String, _ second: String, allowsPartial: Bool = true) -> Bool {
        if first.compare(second, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame { return true }
        let a = skeleton(first)
        let b = skeleton(second)
        let shorter = min(a.count, b.count)
        // One or two consonants are shared by far too many names to accept a partial match.
        guard shorter >= 2 else { return false }
        return a == b || (allowsPartial && shorter >= 3 && (a.contains(b) || b.contains(a)))
    }

    private static func credited(in credit: String) -> [String] {
        var text = credit
        for separator in [",", "&", "/", " x ", " feat. ", " feat ", " ft. ", " ft ", " and "] {
            text = text.replacingOccurrences(of: separator, with: "\n", options: .caseInsensitive)
        }
        return text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    // MARK: Consonant skeleton

    static func skeleton(_ name: String) -> String {
        words(in: name).map { word in
            collapsingRepeats(word.containsArabic ? arabicConsonants(word) : latinConsonants(word))
        }.joined()
    }

    private static let hamza = "\u{0621}"
    /// Alef with madda or hamza is a letter of the word, never the article "al".
    private static let alefWithHamza = ["\u{0622}", "\u{0623}", "\u{0625}"]
    /// Apostrophes and the Arabic stretch mark sit inside words without changing them.
    private static let ignored: Set<Unicode.Scalar> = ["'", "\u{2019}", "\u{2018}", "`", "\u{0640}"]

    private static func words(in name: String) -> [String] {
        var text = name.lowercased().precomposedStringWithCanonicalMapping
        for alef in alefWithHamza { text = text.replacingOccurrences(of: alef, with: hamza) }
        var scalars = String.UnicodeScalarView()
        for scalar in text.decomposedStringWithCanonicalMapping.unicodeScalars
        where scalar.properties.generalCategory != .nonspacingMark && !ignored.contains(scalar) {
            scalars.append(scalar)
        }
        return String(scalars).split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    private static func arabicConsonants(_ word: String) -> String {
        var letters = Substring(word)
        if letters.count > 3, letters.hasPrefix("\u{0627}\u{0644}") { letters = letters.dropFirst(2) } // the article "al"
        if let last = letters.last, last == "\u{0647}" || last == "\u{0629}" { letters = letters.dropLast() } // final h
        return letters.compactMap { arabicLetters[$0] }.joined()
    }

    private static func latinConsonants(_ word: String) -> String {
        if ["el", "al", "il", "the"].contains(word) { return "" }
        var letters = Array(word)
        // "Abdel" and "Abdul" are "abd" plus the article.
        if ["abdel", "abdul", "abdal"].contains(word) { letters = Array("abd") }
        if letters.last == "h", latinPairs[String(letters.suffix(2))] == nil { letters.removeLast() }

        var result = ""
        var index = 0
        while index < letters.count {
            if index + 1 < letters.count, let pair = latinPairs[String(letters[index...index + 1])] {
                result += pair
                index += 2
                continue
            }
            let next: Character? = index + 1 < letters.count ? letters[index + 1] : nil
            if letters[index] == "c" {
                result += next.map { "eiy".contains($0) } == true ? "s" : "k"
            } else {
                result += latinLetters[letters[index]] ?? ""
            }
            index += 1
        }
        return result
    }

    private static func collapsingRepeats(_ text: String) -> String {
        text.reduce(into: "") { result, character in
            if result.last != character { result.append(character) }
        }
    }

    // Capitals stand for sounds Latin writes with two letters. Vowels, w, y and ayn are left out.
    private static let arabicLetters: [Character: String] = [
        "\u{0628}": "b", "\u{067E}": "b", "\u{062A}": "t", "\u{062B}": "s", "\u{062C}": "J", "\u{0686}": "S",
        "\u{062D}": "h", "\u{062E}": "X", "\u{062F}": "d", "\u{0630}": "z", "\u{0631}": "r", "\u{0632}": "z",
        "\u{0633}": "s", "\u{0634}": "S", "\u{0635}": "s", "\u{0636}": "d", "\u{0637}": "t", "\u{0638}": "z",
        "\u{063A}": "G", "\u{0641}": "f", "\u{06A4}": "f", "\u{0642}": "k", "\u{0643}": "k", "\u{06AF}": "J",
        "\u{0644}": "l", "\u{0645}": "m", "\u{0646}": "n", "\u{0647}": "h",
    ]
    private static let latinPairs: [String: String] = [
        "sh": "S", "ch": "S", "kh": "X", "gh": "G", "th": "s", "dh": "z", "ph": "f", "ck": "k",
    ]
    /// 7 and 5 are the chat spellings of two Arabic letters.
    private static let latinLetters: [Character: String] = [
        "b": "b", "p": "b", "t": "t", "j": "J", "g": "J", "h": "h", "d": "d", "r": "r", "z": "z", "s": "s",
        "f": "f", "v": "f", "q": "k", "k": "k", "l": "l", "m": "m", "n": "n", "x": "ks", "7": "h", "5": "X",
    ]

    // MARK: Romanized Arabic

    /// True for Arabic lyrics written in Latin letters ("ana habibi", "7abibi"). Real samples
    /// score about 0.36; English, Spanish, Turkish, French and Hindi lyrics stay near 0.1 or below.
    static func looksLikeRomanizedArabic(_ lyrics: String) -> Bool {
        guard !lyrics.containsArabic else { return false }
        let words = lyrics.lowercased()
            .replacingOccurrences(of: #"\[[^\]]*\]"#, with: " ", options: .regularExpression)
            .split { !($0.isLetter || $0.isNumber || $0 == "'") }
        guard words.count >= 8 else { return false }
        let hits = words.filter { word in
            commonWords.contains(String(word)) || word.range(of: "[a-z][2357]|[2357][a-z]{2}", options: .regularExpression) != nil
        }
        return Double(hits.count) / Double(words.count) >= 0.2
    }

    private static let commonWords: Set<String> = [
        "ana", "enta", "enti", "inta", "inti", "habibi", "habiby", "habeeby", "habibti", "wala", "wla", "mesh", "mish",
        "msh", "leh", "leih", "lih", "eh", "eih", "albi", "alby", "qalbi", "galbi", "ala", "fel", "fil", "wana", "wenta",
        "kol", "kul", "kull", "elly", "elli", "illi", "ally", "maak", "bahebak", "bahebik", "hob", "hobak", "ya", "yalla",
        "lw", "law", "leek", "liki", "feek", "fik", "omri", "omry", "hayati", "hayaty", "rohi", "rohy", "einy", "aho",
        "keda", "zay", "ay", "abl", "nafsi", "men", "min", "mn", "el",
    ]
}
