import Foundation
import Testing
@testable import LyricsKit

@Suite struct SongMatcherTests {
    @Test(arguments: [
        ("Amr Diab", "عمرو دياب"), ("Ragheb Alama", "راغب علامة"), ("Elissa", "إليسا"),
        ("Tamer Ashour", "تامر عاشور"), ("Mahmoud El Leithy", "محمود الليثي"), ("Sherine", "شيرين"),
        ("Nancy Ajram", "نانسي عجرم"), ("Umm Kulthum", "أم كلثوم"), ("Abdel Halim Hafez", "عبد الحليم حافظ"),
        ("Hamaki", "محمد حماقي"), ("Wegz", "ويجز"), ("Cairokee", "كايروكي"), ("TUL8TE", "توليت"),
        ("Tamally Maak", "تملي معاك"), ("Tamally Ma'ak", "تملى معاك"), ("Aghla Min Omry", "أغلى من عمري"),
    ])
    func matchesArabicAndLatinSpellings(latin: String, arabic: String) {
        #expect(SongMatcher.isSameName(latin, arabic))
        #expect(SongMatcher.isSameName(arabic, latin))
    }

    @Test(arguments: [
        ("Amr Diab", "تامر عاشور"), ("Amr Diab", "تامر حسني"), ("Elissa", "نانسي عجرم"),
        ("Elissa", "Adele"), ("Sherine", "Shakira"), ("Ya", "Yo"),
    ])
    func keepsDifferentNamesApart(first: String, second: String) {
        #expect(!SongMatcher.isSameName(first, second))
    }

    @Test func titlesMustMatchAsAWhole() {
        #expect(!SongMatcher.isSameTitle("Sahran", listed: "Sahar"))
        #expect(SongMatcher.isSameTitle("Aamel Eih", listed: "Aamel Eih - أعمل ايه"))
        #expect(SongMatcher.isSameTitle("أعمل ايه", listed: "Aamel Eih - أعمل ايه"))
        #expect(SongMatcher.isSameTitle("Haneish", listed: "haneish (ft elyanna)"))
    }

    @Test func findsAnArtistAmongSeveral() {
        #expect(SongMatcher.isSameArtist(["Elyanna", "TUL8TE"], credit: "TUL8TE & Elyanna"))
        #expect(SongMatcher.isSameArtist(["إليسا"], credit: "Someone Else feat. Elissa"))
        #expect(!SongMatcher.isSameArtist(["Elissa"], credit: "Someone Else, Adele"))
    }

    @Test func recognizesRomanizedArabic() {
        #expect(SongMatcher.looksLikeRomanizedArabic("[00:01.00] ana wenta ya habibi\n[00:04.00] mesh 3aref leh 7abeit el tare2"))
        #expect(!SongMatcher.looksLikeRomanizedArabic("[00:01.00] headlights paint the overpass and the city sleeps tonight"))
        #expect(!SongMatcher.looksLikeRomanizedArabic("أنا وإنت يا حبيبي في الطريق الطويل"))
    }
}

@Suite struct TextDirectionTests {
    @Test func followsTheFirstLetter() {
        #expect("أنا في الطريق".isRightToLeft)
        #expect("... (123) في الطريق".isRightToLeft)
        #expect("שיר".isRightToLeft)
        #expect(!"On the road في الطريق".isRightToLeft)
        #expect(!"\u{266A}".isRightToLeft)
        #expect(!"".isRightToLeft)
    }

    @Test func findsTheWordAroundACharacter() {
        #expect("one two".wordRange(around: 0) == 0..<3)
        #expect("one two".wordRange(around: 5) == 4..<7)
        #expect("one two".wordRange(around: 3).isEmpty)
        #expect("one".wordRange(around: 9).isEmpty)
    }
}
