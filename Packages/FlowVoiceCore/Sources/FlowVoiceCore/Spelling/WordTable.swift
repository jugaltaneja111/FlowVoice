import Foundation

/// Looks words up inside the sorted word file without loading it, because a keyboard has little memory.
enum WordTable {
    private static let file: Data = {
        guard let url = Bundle.module.url(forResource: "Words", withExtension: "tsv"),
              let data = try? Data(contentsOf: url, options: .alwaysMapped) else { return Data() }
        return data
    }()

    /// The value stored for a word, or nil when the table does not have it.
    static func value(_ table: Character, _ word: String) -> String? {
        guard !word.isEmpty else { return nil }
        let key = Array((String(table) + word + "\t").utf8)
        return file.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) -> String? in
            var low = 0, high = bytes.count
            while low < high {
                // Move back to the start of the line in the middle.
                var start = (low + high) / 2
                while start > low, bytes[start - 1] != 10 { start -= 1 }
                var order = 0, i = 0
                while i < key.count, order == 0 {
                    let byte = start + i < bytes.count ? bytes[start + i] : 0
                    order = Int(byte) - Int(key[i])
                    if order == 0 { i += 1 }
                }
                var end = start
                while end < bytes.count, bytes[end] != 10 { end += 1 }
                if order == 0 { return String(decoding: bytes[(start + key.count)..<end], as: UTF8.self) }
                if order < 0 { low = end + 1 } else { high = start }
            }
            return nil
        }
    }
    static func has(_ table: Character, _ word: String) -> Bool { value(table, word) != nil }
}
