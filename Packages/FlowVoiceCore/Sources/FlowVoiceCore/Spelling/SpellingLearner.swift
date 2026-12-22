import Foundation

/// Learns spellings from the small fixes made to dictated text. Nothing here stores the text.
/// Kept the same as Learner.cs in the Windows app.
public enum SpellingLearner {
    public struct Fix: Hashable, Sendable {
        public let from: String, to: String
        public init(_ from: String, _ to: String) { self.from = from; self.to = to }
    }
    /// One spoken form and how it is written.
    public struct Rule: Equatable, Sendable {
        public let spoken: String, term: String
        public init(_ spoken: String, _ term: String) { self.spoken = spoken; self.term = term }
    }
    /// A change to the dictionary. `before` is the entry it replaces, for undo.
    public struct Lesson: Codable, Equatable, Sendable {
        public let phrase: String, to: String, forgotten: Bool, before: String?
        public var message: String { forgotten ? "Forgot \(phrase) → \(to)" : "Learned \(to)" }
        /// The change that takes this one back.
        public var undone: Lesson {
            if let before { return Lesson(phrase: phrase, to: before, forgotten: false, before: forgotten ? nil : to) }
            return Lesson(phrase: phrase, to: to, forgotten: true, before: nil)
        }
    }

    // MARK: Words
    private static func common(_ word: String) -> Bool { WordTable.value("e", word.lowercased()) == "1" }
    private static func hindi(_ word: String) -> Bool { EnglishLetters.hasHindiScript(word) || WordTable.has("r", word.lowercased()) }
    private static func known(_ word: String) -> Bool { WordTable.has("e", word.lowercased()) || hindi(word) }

    private static func letter(_ s: Unicode.Scalar) -> Bool {
        switch s.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter: return true
        default: return false
        }
    }
    private static func number(_ s: Unicode.Scalar) -> Bool {
        switch s.properties.generalCategory {
        case .decimalNumber, .letterNumber, .otherNumber: return true
        default: return false
        }
    }
    private static func digit(_ s: Unicode.Scalar) -> Bool { s.properties.generalCategory == .decimalNumber }
    private static func mark(_ s: Unicode.Scalar) -> Bool {
        switch s.properties.generalCategory {
        case .nonspacingMark, .spacingMark, .enclosingMark: return true
        default: return false
        }
    }
    static func tokens(_ text: String) -> [String] {
        var clean = String.UnicodeScalarView()
        for s in text.unicodeScalars where ![0x200B, 0x2060, 0xFEFF, 0xFFFC].contains(s.value) {
            clean.append(s.value == 0xA0 ? " " : s.value == 0x2019 ? "'" : s)
        }
        return String(clean).split(whereSeparator: \.isWhitespace).map(String.init)
    }
    private static func bare(_ token: String) -> String {
        var s = Array(token.unicodeScalars)[...]
        while let first = s.first, !letter(first), !number(first) { s.removeFirst() }
        while let last = s.last, !letter(last), !number(last), !mark(last) { s.removeLast() }
        var out = String.UnicodeScalarView()
        out.append(contentsOf: s)
        return String(out)
    }
    private static func find(_ text: [String], in field: [String]) -> Int? {
        guard !text.isEmpty, field.count >= text.count else { return nil }
        return stride(from: field.count - text.count, through: 0, by: -1).first { Array(field[$0..<($0 + text.count)]) == text }
    }

    // MARK: Comparing the field
    /// Words swapped inside the dictated part of the field. Nil means the text was sent, cleared or rewritten.
    static func fixes(dictated: String, before: String, after: String) -> [Fix]? {
        let text = tokens(dictated), old = tokens(before)
        guard let start = find(text, in: old) else { return nil }
        let (kept, new) = window(old, tokens(after))
        // Only the part of the dictation that is visible both times can be compared.
        let first = max(start, kept.lowerBound), last = min(start + text.count, kept.upperBound)
        guard first < last else { return nil }
        return fixes(Array(old[kept]), new, start: first - kept.lowerBound, end: last - kept.lowerBound)
    }
    /// An app shows the keyboard only part of a long text, and that part moves with the cursor.
    /// Finds the words that both looks have in common, leaving out words cut off at an edge.
    private static func window(_ old: [String], _ new: [String]) -> (Range<Int>, [String]) {
        func edge(_ old: [String], _ new: [String], _ cut: (String, String) -> Bool) -> (Int, Int) {
            guard let a = old.first, let b = new.first, a != b else { return (0, 0) }
            // The first word of one look inside the other. The word after it must match too, where there is one.
            func place(_ list: [String], _ from: [String]) -> Int? {
                list.indices.first { $0 > 0 && list[$0] == from[0] && ($0 + 1 >= list.count || from.count < 2 || list[$0 + 1] == from[1]) }
            }
            if let at = place(old, new) { return (at, 0) }
            if let at = place(new, old) { return (0, at) }
            if new.count > 1, let at = old.indices.first(where: { cut(old[$0], b) && $0 + 1 < old.count && old[$0 + 1] == new[1] }) { return (at + 1, 1) }
            // The corrected word itself is at the edge.
            if new.count > 1, let at = place(old, Array(new.dropFirst())) { return (at - 1, 0) }
            return (0, 0)
        }
        let head = edge(old, new) { $0 != $1 && $0.hasSuffix($1) }
        let tail = edge(old.reversed(), new.reversed()) { $0 != $1 && $0.hasPrefix($1) }
        guard head.0 + tail.0 < old.count, head.1 + tail.1 < new.count else { return (0..<old.count, new) }
        return (head.0..<(old.count - tail.0), Array(new[head.1..<(new.count - tail.1)]))
    }
    private static func fixes(_ a: [String], _ b: [String], start: Int, end: Int) -> [Fix]? {
        var head = 0, tail = 0
        while head < a.count, head < b.count, a[head] == b[head] { head += 1 }
        while tail < a.count - head, tail < b.count - head, a[a.count - 1 - tail] == b[b.count - 1 - tail] { tail += 1 }
        let x = a[head..<(a.count - tail)].map(bare), y = b[head..<(b.count - tail)].map(bare)
        let n = x.count, m = y.count
        if n * m > 200_000 { return nil }
        var shared = Array(repeating: Array(repeating: 0, count: m + 1), count: n + 1)
        for i in stride(from: n - 1, through: 0, by: -1) {
            for j in stride(from: m - 1, through: 0, by: -1) {
                shared[i][j] = x[i] == y[j] ? shared[i + 1][j + 1] + 1 : max(shared[i + 1][j], shared[i][j + 1])
            }
        }
        var found: [Fix] = [], changed = 0, i = 0, j = 0
        while i < n || j < m {
            if i < n, j < m, x[i] == y[j] { i += 1; j += 1; continue }
            let left = i, right = j
            while (i < n || j < m) && !(i < n && j < m && x[i] == y[j]) {
                if j == m || (i < n && shared[i + 1][j] >= shared[i][j + 1]) { i += 1 } else { j += 1 }
            }
            let first = head + left, last = head + i
            changed += max(0, min(last, end) - max(first, start))
            let from = x[left..<i].filter { !$0.isEmpty }, to = y[right..<j].filter { !$0.isEmpty }
            guard first >= start, last <= end, (1...3).contains(from.count), (1...3).contains(to.count) else { continue }
            if from.count == to.count { found += zip(from, to).filter { $0 != $1 }.map { Fix($0, $1) } }
            else { found.append(Fix(from.joined(separator: " "), to.joined(separator: " "))) }
        }
        return changed > max(2, (end - start) / 2) ? nil : found
    }

    // MARK: Deciding
    private enum Kind { case none, term, rule }
    private static func sound(_ s: String) -> [Unicode.Scalar] {
        s.split(separator: " ").map { EnglishLetters.hasHindiScript(String($0)) ? EnglishLetters.word(String($0)) : String($0) }
            .joined().lowercased().unicodeScalars.filter { letter($0) || digit($0) }
    }
    private static func alike(_ a: [Unicode.Scalar], _ b: [Unicode.Scalar]) -> Bool {
        guard !a.isEmpty, !b.isEmpty else { return false }
        var row = Array(0...b.count)
        for i in 1...a.count {
            var diagonal = row[0]
            row[0] = i
            for j in 1...b.count {
                let next = min(min(row[j], row[j - 1]) + 1, diagonal + (a[i - 1] == b[j - 1] ? 0 : 1))
                diagonal = row[j]
                row[j] = next
            }
        }
        return Double(row[b.count]) <= 0.6 * Double(max(a.count, b.count))
    }
    private static func judge(_ fix: Fix) -> Kind {
        let from = fix.from, to = fix.to, both = from + to
        if both.contains(where: { "=\n\r␤@".contains($0) }) || both.contains("://") { return .none }
        guard (2...50).contains(from.utf16.count), (2...50).contains(to.utf16.count) else { return .none }
        // A changed number is a changed fact.
        guard from.unicodeScalars.filter(digit) == to.unicodeScalars.filter(digit) else { return .none }
        guard to.unicodeScalars.contains(where: letter), from.unicodeScalars.contains(where: letter) else { return .none }
        let heard = sound(from), wanted = sound(to)
        let said = from.split(separator: " ").map(String.init), words = to.split(separator: " ").map(String.init)
        if from.lowercased() == to.lowercased() {
            let capitals = to.dropFirst().contains(where: \.isUppercase)
            return !said.allSatisfy(known) || (capitals && !said.contains(where: common)) ? .rule : .none
        }
        if heard + ["s"] == wanted || wanted + ["s"] == heard || !alike(heard, wanted) { return .none }
        // The same word in English letters.
        if !EnglishLetters.hasHindiScript(to), EnglishLetters.hasHindiScript(from) { return .rule }
        // Everyday words swapped for each other are edits, not misheard terms. So are two Hindi forms, like karna and karni.
        if words.allSatisfy(common), said.allSatisfy(known) { return .none }
        if said.allSatisfy(hindi), words.allSatisfy(hindi) { return .none }
        if said.allSatisfy(known), words.allSatisfy(known), !to.contains(where: \.isUppercase) { return .none }
        // "flow voice" for FlowVoice is safe to replace. A single real word, like "juggle" for Jugal, may be meant next time.
        if said.count > 1 {
            return heard == wanted || !said.allSatisfy(common) || (words.count < said.count && !words.contains(where: known)) ? .rule : .term
        }
        return known(from) ? .term : .rule
    }

    private static func same(_ a: String, _ b: String) -> Bool { a.caseInsensitiveCompare(b) == .orderedSame }

    /// The dictionary as spoken and written pairs. A word without spoken forms stands for itself.
    public static func rules(_ entries: [DictionaryEntryDTO]) -> [Rule] {
        entries.flatMap { entry -> [Rule] in
            let term = entry.term.trimmingCharacters(in: .whitespacesAndNewlines)
            let forms = entry.spokenForms.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            return term.isEmpty ? [] : (forms.isEmpty ? [term] : forms).map { Rule($0, term) }
        }
    }
    /// What to change in the dictionary, or nil when there is nothing to learn. Entries added by hand are never changed.
    public static func lesson(_ fix: Fix, rules: [Rule], learned: (String) -> Bool) -> Lesson? {
        // Changing a learned word back means it was learned wrongly.
        if let wrong = rules.first(where: { $0.term == fix.from && same($0.spoken, fix.to) && $0.spoken != $0.term && learned($0.spoken) }) {
            return Lesson(phrase: wrong.spoken, to: wrong.term, forgotten: true, before: wrong.term)
        }
        let kind = judge(fix)
        if kind == .none { return nil }
        if kind == .term {
            if !rules.contains(where: { $0.term == fix.to }) {
                if rules.contains(where: { same($0.spoken, fix.to) }) { return nil }
                return Lesson(phrase: fix.to, to: fix.to, forgotten: false, before: nil)
            }
            // The same term corrected again: replace the word, unless it is an everyday one.
            if fix.from.split(separator: " ").allSatisfy({ common(String($0)) }) { return nil }
        }
        let old = rules.first { same($0.spoken, fix.from) }
        if let old, !learned(fix.from) || old == Rule(fix.from, fix.to) { return nil }
        return Lesson(phrase: fix.from, to: fix.to, forgotten: false, before: old?.term)
    }
    /// Applies a lesson to dictionary entries. The app and the keyboard's own copy use the same steps.
    public static func apply(_ lesson: Lesson, to entries: [DictionaryEntryDTO]) -> [DictionaryEntryDTO] {
        var result: [DictionaryEntryDTO] = []
        var placed = lesson.forgotten
        for var entry in entries {
            let forms = rules([entry]).map(\.spoken)
            let left = forms.filter { !same($0, lesson.phrase) }
            if left.count != forms.count {
                if left.isEmpty { continue }
                entry.spokenForms = left
            }
            result.append(entry)
        }
        if !placed, let at = result.firstIndex(where: { $0.term == lesson.to }) {
            // A word with no spoken forms stands for itself. Keep it that way next to the new form.
            result[at].spokenForms = rules([result[at]]).map(\.spoken) + [lesson.phrase]
            placed = true
        }
        if !placed { result.append(DictionaryEntryDTO(term: lesson.to, spokenForms: [lesson.phrase])) }
        return result
    }

    // MARK: Watching
    /// Decides when an edit is finished, from repeated looks at the text around the cursor.
    public final class Session {
        private let dictated: String
        private var before: String?, settled = "", current = "", since = 0.0
        private var told: Set<Fix> = []
        public private(set) var isOver = false

        public init(dictated: String) { self.dictated = dictated }

        public func look(_ field: String, at seconds: Double) -> [Fix] {
            if isOver { return [] }
            if before == nil {
                if find(tokens(dictated), in: tokens(field)) != nil { before = field; current = field; settled = field; since = seconds }
                else if seconds > 3 { isOver = true }
                return []
            }
            // The text was sent or cleared.
            if tokens(field).isEmpty { return end() }
            guard let found = fixes(dictated: dictated, before: before!, after: field) else { return [] }
            if field != current { current = field; since = seconds; return [] }
            if seconds - since >= 0.4 { settled = field }
            return seconds - since >= 4 ? tell(found) : []
        }
        /// A word counts at the end only if it had stopped changing, so half-typed words are not learned.
        public func end() -> [Fix] {
            if isOver { return [] }
            isOver = true
            guard let before, let steady = fixes(dictated: dictated, before: before, after: settled),
                  let latest = fixes(dictated: dictated, before: before, after: current) else { return [] }
            return tell(steady.filter(latest.contains))
        }
        private func tell(_ fixes: [Fix]) -> [Fix] { fixes.filter { told.insert($0).inserted } }
    }
    /// The end of a dictation that is still visible in the text before the cursor.
    public static func visible(_ dictated: String, before context: String) -> String {
        let text = tokens(dictated), seen = tokens(context)
        var count = 0
        while count < text.count, count < seen.count, text[text.count - 1 - count] == seen[seen.count - 1 - count] { count += 1 }
        return text.suffix(count).joined(separator: " ")
    }
}

/// Lessons from the keyboard, waiting for the app to add them to the dictionary. One file each, like KeyboardHistoryInbox.
public struct LearnedInbox {
    public static let learnedKey = "flowvoice.learned.phrases"
    private let directory: URL
    public init(root: URL) { directory = root.appendingPathComponent("LearnedWords", isDirectory: true) }

    public func add(_ lesson: SpellingLearner.Lesson, now: Date = Date()) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // The name keeps the order.
        let name = String(format: "%015.0f-", now.timeIntervalSince1970 * 1000) + UUID().uuidString + ".json"
        try JSONEncoder().encode(lesson).write(to: directory.appendingPathComponent(name), options: .atomic)
    }
    public func pending() -> [(name: String, lesson: SpellingLearner.Lesson)] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return names.filter { $0.hasSuffix(".json") }.sorted().compactMap { name in
            guard let data = try? Data(contentsOf: directory.appendingPathComponent(name)),
                  let lesson = try? JSONDecoder().decode(SpellingLearner.Lesson.self, from: data) else { return nil }
            return (name, lesson)
        }
    }
    public func remove(_ name: String) throws { try FileManager.default.removeItem(at: directory.appendingPathComponent(name)) }

    /// Phrases learned on this device. Entries added by hand are not in it, so learning never changes them.
    public static func learned(_ defaults: UserDefaults = AppGroupConstants.sharedDefaults) -> Set<String> {
        Set(defaults.stringArray(forKey: learnedKey) ?? [])
    }
    public static func note(_ lesson: SpellingLearner.Lesson, _ defaults: UserDefaults = AppGroupConstants.sharedDefaults) {
        var all = learned(defaults)
        if lesson.forgotten { all.remove(lesson.phrase.lowercased()) } else { all.insert(lesson.phrase.lowercased()) }
        defaults.set(all.sorted(), forKey: learnedKey)
    }
}
