import Foundation

/// Where the letters are, for reading a swipe. One unit is the distance between two keys of a row.
public struct SwipeKeys: Equatable, Sendable {
    /// a to z.
    let centres: [SIMD2<Float>]
    let across: CGFloat, down: CGFloat

    /// Nil unless the layout has every letter.
    public init?(_ layout: KeyboardLayout) {
        var found = [SIMD2<Float>?](repeating: nil, count: 26)
        var row: [CGRect] = []
        for key in layout.keys {
            guard case .character(let title) = key.kind, let byte = title.utf8.first, title.utf8.count == 1, (97...122).contains(byte) else { continue }
            found[Int(byte) - 97] = SIMD2(Float(key.frame.midX), Float(key.frame.midY))
            if key.frame.minY < 1 { row.append(key.frame) }
        }
        guard found.allSatisfy({ $0 != nil }), row.count > 1, let first = layout.keys.first else { return nil }
        let lefts = row.map(\.minX).sorted()
        across = lefts[1] - lefts[0]
        guard across > 0 else { return nil }
        // Rows count as a little further apart than keys, as they are on a phone.
        down = max(1, (layout.keys.map(\.frame.minY).filter { $0 > 1 }.min() ?? first.frame.height)) / 1.25
        let scale = SIMD2(Float(across), Float(down))
        centres = found.map { $0! / scale }
    }
    func place(_ point: CGPoint) -> SIMD2<Float> { SIMD2(Float(point.x / across), Float(point.y / down)) }
}

/// Finds the words whose letters lie along a swipe. The weights were fitted to swipes that people gave to the
/// FUTO Swipe data set (MIT licence). On swipes left out of the fitting, 83% of first answers were right.
public final class SwipeDecoder: Sendable {
    /// Reading the list takes a moment, so ask for it before the first swipe.
    public static let shared = SwipeDecoder()

    private static let samples = 32, fine = 64, kept = 60, reach: Float = 1.6
    private let text: [UInt8]
    /// Where each word starts and ends in `text`, and how common it is.
    private let words: [(start: Int32, end: Int32, common: Float)]
    /// The words for each first and last letter, so that a swipe looks only at words that could fit.
    private let groups: [[Int32]]

    convenience init() {
        let url = Bundle.module.url(forResource: "Swipe", withExtension: "tsv")
        self.init(url.flatMap { try? Data(contentsOf: $0) } ?? Data())
    }
    init(_ data: Data) {
        text = [UInt8](data)
        var words: [(start: Int32, end: Int32, common: Float)] = []
        words.reserveCapacity(60_000)
        var groups = [[Int32]](repeating: [], count: 26 * 26)
        var start = 0, tab = 0, value = 0
        for (i, byte) in text.enumerated() {
            if byte == 9 { tab = i; value = 0 }
            else if byte == 10 {
                // Lines that are not a word and a number are skipped.
                if tab > start, let (a, z) = Self.outer(text[start..<tab]) {
                    groups[a * 26 + z].append(Int32(words.count))
                    words.append((Int32(start), Int32(tab), Float(value) / 100))
                }
                start = i + 1; tab = 0
            }
            else if tab > start, (48...57).contains(byte), value < 1_000_000 { value = value * 10 + Int(byte) - 48 }
        }
        self.words = words
        self.groups = groups
    }

    /// The first and last letters, counted from a. Nil if there is anything but a to z and apostrophes.
    private static func outer(_ bytes: ArraySlice<UInt8>) -> (Int, Int)? {
        guard bytes.allSatisfy({ (97...122).contains($0) || $0 == 39 }),
              let a = bytes.first(where: { $0 != 39 }), let z = bytes.last(where: { $0 != 39 }) else { return nil }
        return (Int(a) - 97, Int(z) - 97)
    }

    private struct Candidate {
        var word: Int
        var letters: [SIMD2<Float>]
        var common: Float
        var length: Float
        var path: [SIMD2<Float>]
        var apart: Float
    }

    /// The likeliest words, best first. `mine` are the person's own words, as they are written.
    public func words(for points: [CGPoint], on keys: SwipeKeys, mine: [String] = [], limit: Int = 4) -> [String] {
        let raw = points.map(keys.place)
        guard raw.count > 1, let first = raw.first, let last = raw.last else { return [] }
        let (path, length) = Self.resample(raw, Self.samples)
        guard length > 0.3 else { return [] }
        let starts = keys.centres.map { Self.distance($0, first) < Self.reach }
        let ends = keys.centres.map { Self.distance($0, last) < Self.reach }

        var found: [Candidate] = []
        func consider(_ word: Int, _ bytes: ArraySlice<UInt8>, _ common: Float) {
            var letters: [SIMD2<Float>] = [], previous: UInt8 = 0, total: Float = 0
            for byte in bytes where byte != 39 && byte != previous {
                let centre = keys.centres[Int(byte) - 97]
                if let from = letters.last { total += Self.distance(from, centre) }
                letters.append(centre)
                previous = byte
            }
            guard letters.count > 1, abs(total - length) < 1.2 + 0.45 * max(total, length) else { return }
            let ideal = Self.resample(letters, Self.samples).0
            var apart: Float = 0
            for i in 0..<Self.samples { apart += Self.squared(ideal[i], path[i]) }
            found.append(Candidate(word: word, letters: letters, common: common, length: total, path: ideal, apart: apart / Float(Self.samples)))
        }
        for a in 0..<26 where starts[a] {
            for z in 0..<26 where ends[z] {
                for i in groups[a * 26 + z] {
                    let word = words[Int(i)]
                    consider(Int(i), text[Int(word.start)..<Int(word.end)], word.common)
                }
            }
        }
        for (i, word) in mine.enumerated() {
            let bytes = Array(word.lowercased().utf8)
            guard bytes.count > 1, bytes.count < 30, let (a, z) = Self.outer(bytes[...]), starts[a], ends[z] else { continue }
            consider(-1 - i, bytes[...], 5)
        }
        if found.count > Self.kept {
            found.sort { $0.apart - 0.21 * $0.common < $1.apart - 0.21 * $1.common }
            found.removeLast(found.count - Self.kept)
        }

        let smooth = Self.resample(raw, Self.fine).0
        let middle = path.reduce(SIMD2<Float>(), +) / Float(Self.samples)
        let scored = found.map { item -> (Int, Float) in
            let centre = item.path.reduce(SIMD2<Float>(), +) / Float(Self.samples)
            var shape: Float = 0
            for i in 0..<Self.samples { shape += Self.squared(item.path[i] - centre, path[i] - middle) }
            // How far the swipe began and ended from the word's first and last letters.
            let start = Self.distance(item.path[0], path[0]), end = Self.distance(item.path[Self.samples - 1], path[Self.samples - 1])
            let passing = Self.passing(smooth, item.letters)
            let farStart = max(0, start - 0.6), farEnd = max(0, end - 0.6)
            var score: Float = 1.532 * item.apart - 1.745 * shape / Float(Self.samples) - 5.404 * item.apart.squareRoot()
            score += -1.268 * start * start - 1.064 * start - 0.520 * farStart * farStart
            score += -0.010 * end * end - 1.503 * end + 0.119 * farEnd * farEnd
            score += -1.334 * passing - 7.441 * passing.squareRoot()
            score += -5.844 * abs(log((item.length + 0.7) / (length + 0.7)))
            score += 2.090 * item.common + 0.431 * Float(item.letters.count)
            return (item.word, score)
        }.sorted { $0.1 > $1.1 }

        var answers: [String] = [], seen: Set<String> = []
        for (word, _) in scored where answers.count < limit {
            let answer = word < 0 ? mine[-1 - word] : String(decoding: text[Int(words[word].start)..<Int(words[word].end)], as: UTF8.self)
            guard seen.insert(answer.lowercased()).inserted else { continue }
            answers.append(answer.hasPrefix("i'") ? "I" + answer.dropFirst() : answer)
        }
        return answers
    }

    // MARK: Geometry
    private static func squared(_ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Float { let d = a - b; return d.x * d.x + d.y * d.y }
    private static func distance(_ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Float { squared(a, b).squareRoot() }

    /// Points evenly spaced along a line, and the line's length.
    static func resample(_ line: [SIMD2<Float>], _ count: Int) -> ([SIMD2<Float>], Float) {
        var total: Float = 0
        for i in 1..<line.count { total += distance(line[i - 1], line[i]) }
        guard total > 0 else { return ([SIMD2<Float>](repeating: line[0], count: count), 0) }
        var out: [SIMD2<Float>] = []
        out.reserveCapacity(count)
        var i = 1, passed: Float = 0, piece = distance(line[0], line[1])
        for n in 0..<count {
            let want = total * Float(n) / Float(count - 1)
            while i < line.count - 1, passed + piece < want { passed += piece; i += 1; piece = distance(line[i - 1], line[i]) }
            out.append(line[i - 1] + (line[i] - line[i - 1]) * (piece > 0 ? min(1, (want - passed) / piece) : 0))
        }
        return (out, total)
    }

    /// The mean squared distance from the letters to the line, meeting them in order.
    private static func passing(_ line: [SIMD2<Float>], _ letters: [SIMD2<Float>]) -> Float {
        var costs = [Float](repeating: 0, count: line.count)
        for letter in letters {
            var best = Float.infinity
            for i in line.indices { best = min(best, costs[i] + squared(line[i], letter)); costs[i] = best }
        }
        return costs[line.count - 1] / Float(letters.count)
    }
}
