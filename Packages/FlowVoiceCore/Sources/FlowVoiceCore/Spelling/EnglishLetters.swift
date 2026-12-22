import Foundation

/// Writes Hindi script in English letters. Common words use spellings people type, English words
/// heard in Hindi script get their English spelling back, and anything else is spelled by sound.
/// Kept the same as Roman.cs in the Windows app.
public enum EnglishLetters {
    private typealias Scalar = Unicode.Scalar
    private static func table(_ letters: String, _ sounds: [String]) -> [Scalar: String] {
        Dictionary(uniqueKeysWithValues: zip(letters.unicodeScalars, sounds))
    }
    private static let consonants = table("कखगघङचछजझञटठडढणतथदधनपफबभमयरलवशषसहळ",
        ["k","kh","g","gh","n","ch","chh","j","jh","n","t","th","d","dh","n","t","th","d","dh","n","p","f","b","bh","m","y","r","l","v","sh","sh","s","h","l"])
    private static let marks = table("ािीुूृेैोौॉॅ", ["a","i","i","u","u","ri","e","ai","o","au","o","e"])
    private static let vowels = table("अआइईउऊएऐओऔऋऑऍ", ["a","aa","i","i","u","u","e","ai","o","au","ri","o","a"])
    // Rough sound of a word, used only to look up English words.
    private static let keys = table("कखगघङचछजझञटठडढणतथदधनपफबभमयरलवशषसहळ" + "ािीुूेैोौॉॅ" + "आइईउऊएऐओऔऑऍंँ" + "ृ",
        "kKgGncCjJnTTDDnttddnpfbBmyrlvSSshlaiiuueeoooeaiiuueeoooenn".map(String.init) + ["ri"])
    private static let afterI: Set<String> = ["think","am","have","don't","like","want","will","know","love","was","can","would","could","did","feel","mean","guess","just","really","hope","need","agree","should","had","said"]
    private static let joiners: Set<UInt32> = [0x200C, 0x200D]

    private static func inWord(_ s: Scalar) -> Bool {
        switch s.value {
        case 0x0900...0x0963, 0x0970...0x097F, 0x200C, 0x200D: return true
        default: return false
        }
    }
    public static func hasHindiScript(_ text: String) -> Bool {
        text.unicodeScalars.contains { (0x0900...0x097F).contains($0.value) }
    }

    public static func convert(_ input: String) -> String {
        guard hasHindiScript(input) else { return input }
        // Alternating pieces of Hindi words and everything between them.
        var pieces: [(word: Bool, text: String)] = []
        for s in input.unicodeScalars {
            if let last = pieces.last, last.word == inWord(s) { pieces[pieces.count - 1].text.unicodeScalars.append(s) }
            else { pieces.append((inWord(s), String(s))) }
        }
        var result = ""
        var i = 0
        while i < pieces.count {
            defer { i += 1 }
            guard pieces[i].word else { result += pieces[i].text; continue }
            var latin = word(pieces[i].text)
            // The same spelling is Hindi for "came" and English "I".
            if pieces[i].text == "आई", i + 2 < pieces.count, pieces[i + 1].text.allSatisfy(\.isWhitespace) {
                let next = pieces[i + 2].text == "एम" ? "am" : word(pieces[i + 2].text)
                if afterI.contains(next) {
                    latin = "I"
                    if next == "am" { latin = "I am"; i += 2 }
                }
            }
            result += latin
        }
        return tidy(result)
    }

    /// Hindi digits and full stops, single spaces after a sentence, and capital letters at the start of one.
    private static func tidy(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        var spaces = 0
        // True where a sentence can start: at the beginning, on a new line, or after an end mark and a space.
        var start = true, ended = false
        func flush() {
            if spaces > 0 { out.append(contentsOf: repeatElement(" ", count: spaces >= 2 && ended ? 1 : spaces)) }
            spaces = 0
        }
        for original in text.unicodeScalars {
            var s = original
            if (0x0966...0x096F).contains(s.value) { s = Scalar(UInt8(48 + s.value - 0x0966)) }
            else if s.value == 0x0964 || s.value == 0x0965 { s = "." }
            if s == " " { spaces += 1; if ended { start = true }; continue }
            flush()
            if s == "\n" { start = true; ended = false; out.append(s); continue }
            if s.properties.isWhitespace { if ended { start = true }; out.append(s); continue }
            if start, ("a"..."z").contains(s) { s = Scalar(UInt8(s.value - 32)) }
            start = false
            ended = s == "." || s == "?" || s == "!"
            out.append(s)
        }
        flush()
        return String(out)
    }

    static func word(_ value: String) -> String {
        var clean = String.UnicodeScalarView()
        clean.append(contentsOf: value.unicodeScalars.filter { !joiners.contains($0.value) })
        let w = String(clean).precomposedStringWithCanonicalMapping
        if let known = WordTable.value("h", w) { return known }
        var plain = String.UnicodeScalarView()
        for s in w.unicodeScalars where s.value != 0x093C { plain.append(s.value == 0x0901 ? "\u{0902}" : s) }
        let loose = String(plain)
        if let known = WordTable.value("l", loose) ?? WordTable.value("h", loose) { return known }
        return WordTable.value("s", key(w)) ?? spell(w)
    }
    private static func key(_ w: String) -> String {
        w.decomposedStringWithCanonicalMapping.unicodeScalars.compactMap { keys[$0] }.joined()
            .replacingOccurrences(of: "mp", with: "np").replacingOccurrences(of: "mb", with: "nb")
    }

    // Hindi leaves out many short "a" sounds in speech: करना is karna, not karana.
    private static func spell(_ w: String) -> String {
        let s = Array(w.decomposedStringWithCanonicalMapping.unicodeScalars)
        var units: [(sound: String, vowel: String?, tail: String)] = []
        var i = 0
        while i < s.count {
            defer { i += 1 }
            let c = s[i]
            if var sound = consonants[c] {
                var vowel: String?
                if i + 1 < s.count, s[i + 1].value == 0x093C { i += 1; sound = c == "ज" ? "z" : c == "क" ? "q" : sound }
                if i + 1 < s.count, s[i + 1].value == 0x094D { vowel = ""; i += 1 }
                else if i + 1 < s.count, let mark = marks[s[i + 1]] { vowel = mark; i += 1 }
                units.append((sound, vowel, ""))
            } else if let vowel = vowels[c] { units.append(("", vowel, "")) }
            else if c.value == 0x0902 || c.value == 0x0901, !units.isEmpty { units[units.count - 1].tail = "n" }
            else if c.value == 0x0903, !units.isEmpty { units[units.count - 1].tail = "h" }
        }
        let n = units.count
        for j in stride(from: n - 1, through: 0, by: -1) where units[j].vowel == nil {
            let silent: Bool
            if units[j].tail != "" { silent = false }
            else if j == n - 1 { silent = n > 1 }
            else {
                silent = j > 0 && units[j - 1].vowel != "" && units[j - 1].tail == ""
                    && !(units[j + 1].vowel ?? "").isEmpty && units[j + 1].sound != ""
            }
            units[j].vowel = silent ? "" : "a"
        }
        var text = ""
        for j in 0..<n {
            var tail = units[j].tail
            if tail == "n", j + 1 < n, let next = units[j + 1].sound.first, "pbm".contains(next) { tail = "m" }
            text += units[j].sound + (units[j].vowel ?? "") + tail
        }
        return text
    }
}
