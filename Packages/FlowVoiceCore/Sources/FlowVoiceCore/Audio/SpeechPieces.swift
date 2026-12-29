import Foundation

/// Splits 16 kHz mono speech for the downloaded model, which settles on one language as it listens
/// and can lose words after a switch. The Windows app splits the same way (Windows/Meetings/Conversation.cs).
/// No audio is left out.
public enum SpeechPieces {
    static let second = 16_000
    static let frame = 480

    public static func split(_ samples: [Int16]) -> [Range<Int>] {
        phrases(samples).flatMap { windows(samples, $0) }
    }

    /// Starts afresh at each real pause. Silence is judged against the nearby floor, so a quiet
    /// speaker next to a loud one is not mistaken for a pause.
    static func phrases(_ samples: [Int16]) -> [Range<Int>] {
        guard !samples.isEmpty else { return [] }
        let perSecond = 33
        // Short dictations are split only at long gaps: breaks inside one thought cost more than they gain.
        let pause = samples.count > 30 * second ? 0.6 : 1.5
        let count = samples.count / frame
        let levels = (0..<count).map { level(samples, $0 * frame, frame) }
        let floors: [Double] = (0...(count / perSecond)).map { s in
            let near = levels[max(0, (s - 5) * perSecond)..<max(max(0, (s - 5) * perSecond), min(count, (s + 6) * perSecond))].sorted()
            guard !near.isEmpty else { return 0 }
            // Without a pause nearby the floor is speech itself, so also stay well below the loud moments.
            return min(near[near.count / 20] * 3, near[near.count * 19 / 20] * 0.3)
        }
        var result: [Range<Int>] = []
        var from = 0, i = 0
        while i < count {
            var end = i
            while end < count, levels[end] < max(7, floors[end / perSecond]) { end += 1 }
            if end == i { i += 1; continue }
            let middle = (i + end) / 2 * frame
            if Double(end - i) * 0.03 >= pause, middle - from >= second, samples.count - middle >= second {
                result.append(from..<middle)
                from = middle
            }
            i = end + 1
        }
        result.append(from..<samples.count)
        return result
    }

    /// Cuts speech without pauses in its quietest tenth of a second, so words stay whole.
    static func windows(_ samples: [Int16], _ range: Range<Int>) -> [Range<Int>] {
        var result: [Range<Int>] = []
        var from = range.lowerBound
        let slice = second / 10
        while range.upperBound - from > 25 * second {
            var best = from + 25 * second - slice
            var low = Double.greatestFiniteMagnitude
            for at in stride(from: from + 19 * second, through: from + 25 * second - slice, by: slice / 2) {
                let value = level(samples, at, slice)
                if value < low { low = value; best = at + slice / 2 }
            }
            result.append(from..<best)
            from = best
        }
        if from < range.upperBound { result.append(from..<range.upperBound) }
        return result
    }

    private static func level(_ samples: [Int16], _ from: Int, _ length: Int) -> Double {
        let end = min(samples.count, from + length)
        guard end > from else { return 0 }
        var sum = 0.0
        for i in from..<end { let v = Double(samples[i]); sum += v * v }
        return (sum / Double(end - from)).squareRoot()
    }
}
