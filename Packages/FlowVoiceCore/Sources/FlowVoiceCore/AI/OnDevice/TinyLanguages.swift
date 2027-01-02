import Foundation

/// A language that TinyASR reads.
public struct TinyLanguage: Sendable, Hashable, Identifiable {
    /// TinyASR's own name for it, such as "hi" or "uz-Cyrl".
    public let code: String
    /// The same language in LanguageCatalog. Empty when it isn't listed there.
    public let localeCode: String
    public let name: String
    public let nativeName: String
    public var id: String { code }
    /// The language without its way of writing.
    public var base: String { TinyLanguages.base(code) }
}

/// One download, which can hold several languages.
public struct TinyPack: Sendable, Hashable, Identifiable {
    public let file: OfflineModel.File
    public let languages: [TinyLanguage]
    public var id: String { file.path }
    public var names: String { languages.map(\.name).joined(separator: ", ") }
}

/// The languages TinyASR can be given, each in the file its makers name for it (models.json, library version 10).
public enum TinyLanguages {
    static let revision = "688bb321efd4609a4ff1378647faba0a6ce4e48e"

    static func file(_ path: String, _ bytes: Int64, _ download: Int64, _ sha: String) -> OfflineModel.File {
        OfflineModel.File(url: URL(string: "https://huggingface.co/TelegramMessenger/TinyASR/resolve/\(revision)/models/\(path).gz")!,
                          path: path, bytes: bytes, downloadBytes: download, sha256: sha)
    }

    private static func pack(_ name: String, _ bytes: Int64, _ download: Int64, _ sha: String, _ languages: [(String, String, String, String)]) -> TinyPack {
        TinyPack(file: file(name + ".tzf", bytes, download, sha),
                 languages: languages.map { TinyLanguage(code: $0.0, localeCode: $0.1, name: $0.2, nativeName: $0.3) })
    }

    public static let packs: [TinyPack] = [
        pack("en-ru-uk", 38_257_705, 33_400_935, "5215d4e6c90b9c119f1267862d83833ba5b6ea9c28c5df4ebefe4265e26f2f53",
             [("en", "en-US", "English", "English"), ("ru", "ru-RU", "Russian", "Русский"), ("uk", "uk-UA", "Ukrainian", "Українська")]),
        pack("hi-mr-ur", 42_916_681, 31_845_582, "e3e961db0dfb0fc7508b70015280a1e7aae97d5a458840ca08b7d475e59a94ed",
             [("hi", "hi-IN", "Hindi", "हिन्दी"), ("mr", "mr-IN", "Marathi", "मराठी"), ("ur", "ur-PK", "Urdu", "اردو")]),
        pack("gu-bn-pa-si-or-as", 42_788_832, 38_290_793, "5199fb8981ed019731d7baa1b078043607814b9c10ee76f0ef741a4583d9c83d",
             [("gu", "gu-IN", "Gujarati", "ગુજરાતી"), ("pa", "pa-IN", "Punjabi", "ਪੰਜਾਬੀ"), ("si", "si-LK", "Sinhala", "සිංහල"), ("or", "or-IN", "Odia", "ଓଡ଼ିଆ"), ("as", "as-IN", "Assamese", "অসমীয়া")]),
        pack("bn", 40_115_488, 35_834_382, "acf676cdf33b97072f83224a5af7af105f1a4d86d7e448b6a4afc5d387cba791",
             [("bn", "bn-IN", "Bengali", "বাংলা")]),
        pack("ta-te-kn-ml", 43_324_246, 38_749_394, "650a602c38c3472f0edc7aed79419fa059dc1b8887dc2e49e2333503add04853",
             [("ta", "ta-IN", "Tamil", "தமிழ்"), ("te", "te-IN", "Telugu", "తెలుగు"), ("kn", "kn-IN", "Kannada", "ಕನ್ನಡ"), ("ml", "ml-IN", "Malayalam", "മലയാളം")]),
        pack("en-es-it-pt", 36_923_569, 32_201_841, "7f2dcfcf16abd076769291aff538afa48ae08697c1ec69b90c7b9896f28b2e20",
             [("es", "es-ES", "Spanish", "Español"), ("it", "it-IT", "Italian", "Italiano"), ("pt", "pt-PT", "Portuguese", "Português")]),
        pack("fr-de", 37_013_290, 32_274_593, "bad824503ae2250abab9004e36e863746e540209e01200a2294314e185a6b226",
             [("fr", "fr-FR", "French", "Français"), ("de", "de-DE", "German", "Deutsch")]),
        pack("nl-sv-no-da-is-af", 42_774_575, 38_278_216, "f3953e13b986071c11fc333ae6d9ca973fc0a67e9364fb5203e4ac7082e8d234",
             [("nl", "nl-NL", "Dutch", "Nederlands"), ("sv", "sv-SE", "Swedish", "Svenska"), ("no-Bokmål", "nb-NO", "Norwegian Bokmål", "Norsk"), ("no-Nynorsk", "nn-NO", "Norwegian Nynorsk", "Nynorsk"), ("da", "da-DK", "Danish", "Dansk"), ("is", "is-IS", "Icelandic", "Íslenska"), ("af", "af-ZA", "Afrikaans", "Afrikaans")]),
        pack("pl-cs-sk", 39_697_123, 31_813_763, "66ecf9a7b787e9dc77e8b1eb56357e38f309101ea8c531825b34961f8da891fd",
             [("pl", "pl-PL", "Polish", "Polski"), ("cs", "cs-CZ", "Czech", "Čeština"), ("sk", "sk-SK", "Slovak", "Slovenčina")]),
        pack("bg-sr-hr-bs-sl-mk", 41_178_617, 36_792_910, "5a0818f88129b4ca15a6e5684901329a056661d9b8b8025d69ac8bb242d9d189",
             [("bg", "bg-BG", "Bulgarian", "Български"), ("sr", "sr-RS", "Serbian (Cyrillic)", "Српски"), ("sr_latn", "sr-RS", "Serbian (Latin)", "Srpski"), ("hr", "hr-HR", "Croatian", "Hrvatski"), ("bs", "bs-BA", "Bosnian", "Bosanski"), ("sl", "sl-SI", "Slovenian", "Slovenščina"), ("mk", "mk-MK", "Macedonian", "Македонски")]),
        pack("ro-sq", 41_175_750, 36_809_390, "3ded1e7a2330cf38ebabbf1521d90f91ab6f3c32fbf01be009910fc190546d91",
             [("ro", "ro-RO", "Romanian", "Română"), ("sq", "sq-AL", "Albanian", "Shqip")]),
        pack("hu-fi-et", 42_240_304, 37_774_766, "1a9748a89206e1dd0d34111d36e9c26e6ce81118da9258287601adcaaebca353",
             [("hu", "hu-HU", "Hungarian", "Magyar"), ("fi", "fi-FI", "Finnish", "Suomi"), ("et", "et-EE", "Estonian", "Eesti")]),
        pack("el", 40_113_843, 35_845_004, "d3f8672c1908d2bcc34c92ee33b32ea89deea0c0e94559b923d5b4a7f3cc2361",
             [("el", "el-GR", "Greek", "Ελληνικά")]),
        pack("be", 41_182_431, 36_771_925, "550c75a2e67f7d9a8f9a294a30d174ea3d4e6823035ce7905581f034c406f744",
             [("be", "be-BY", "Belarusian", "Беларуская")]),
        pack("lt-lv", 41_175_992, 36_807_639, "908d833e27a77289c20ff114b9567e45836d33eb7b79af037df649906b7d6991",
             [("lt", "lt-LT", "Lithuanian", "Lietuvių"), ("lv", "lv-LV", "Latvian", "Latviešu")]),
        pack("tr-az", 37_020_527, 31_313_496, "8c24de3262e4615cb0734a32be7ebf9e48eaddf60d9a9bfd4f95d16bb0691a78",
             [("tr", "tr-TR", "Turkish", "Türkçe"), ("az", "az-AZ", "Azerbaijani", "Azərbaycan")]),
        pack("ar", 47_732_701, 31_288_180, "ab77dcb6a17fd2b4b0d0ecf1534f6b1147ab28dbabcd6e5a4c4340bdd5eeb4e3",
             [("ar", "ar-SA", "Arabic", "العربية")]),
        pack("fa", 40_114_515, 35_815_690, "88dce8f9af55e337f325834222808017fe5764a35e5a8ac52375b4779808e71f",
             [("fa", "fa-IR", "Persian", "فارسی")]),
        pack("he", 42_249_722, 37_799_563, "dcda824d137c690816796803af6dfccaab82beb3a1d9387e446803b12aa2d365",
             [("he", "he-IL", "Hebrew", "עברית")]),
        pack("ku", 41_178_347, 36_787_158, "142e1985f19571e75761fecd7d40d27d67f6c21090e4245cdebbb28205b08ae8",
             [("ku-Kurmanji", "", "Kurdish (Kurmanji)", "Kurmancî"), ("ku-Sorani", "", "Kurdish (Sorani)", "سۆرانی")]),
        pack("am", 41_182_851, 36_730_123, "51a75b6df8bdc1b1d220015c5a9849499dfe63b8e1c59b7e9d4fa5777f6bb827",
             [("am", "am-ET", "Amharic", "አማርኛ")]),
        pack("zh", 49_852_403, 37_248_428, "533cd1ccf30fc6f4e0308dfa81f80f0323bacc51a927c1850a24e7a8e176bb59",
             [("zh-Hans", "zh-CN", "Chinese (Simplified)", "简体中文"), ("zh-Hant", "zh-TW", "Chinese (Traditional)", "繁體中文")]),
        pack("yue", 44_359_429, 39_728_127, "8e7cce5aed5c546930259bb7f0eb5073b72194c2a403775b5b30e00c32fec29e",
             [("yue", "yue-HK", "Cantonese", "粵語")]),
        pack("ja", 43_302_166, 38_764_152, "a45ae9ceefd835f445129186d305162ee40a2c7603b2c8bd762e4a51cbb303d7",
             [("ja", "ja-JP", "Japanese", "日本語")]),
        pack("ko", 42_241_406, 37_771_646, "90628502ceb88b0d06f7d47a0d01f2a2c5be7ff5df940050c8a58837396a24f0",
             [("ko", "ko-KR", "Korean", "한국어")]),
        pack("id-ms", 37_020_915, 31_307_736, "5f4dc3a9a59b4ffbac3dfcef3cbd487c1859cb3967f38c1400e7a85230ae7eac",
             [("id", "id-ID", "Indonesian", "Bahasa Indonesia"), ("ms", "ms-MY", "Malay", "Bahasa Melayu")]),
        pack("vi", 41_179_177, 36_794_068, "57435cb0ccc03aabd571b15fe550dcb5474f7abc75d4e7f541aaa7d5cf6d25fe",
             [("vi", "vi-VN", "Vietnamese", "Tiếng Việt")]),
        pack("th-lo", 41_183_271, 36_804_870, "0293cfe94a3a344c308365e348570427d6436f7bcc737da961d69eedc4c2b7d8",
             [("th", "th-TH", "Thai", "ไทย"), ("lo", "lo-LA", "Lao", "ລາວ")]),
        pack("my", 40_117_529, 35_838_550, "d0deec7b8c745e5f66424c3b98e745d300b0c5f881372a040216dfcbdffda7ce",
             [("my", "my-MM", "Burmese", "မြန်မာ")]),
        pack("en-km", 34_618_350, 30_127_841, "3c967ecf85208ef859f8610084df306b844f01a82f072aeda1413f960774d590",
             [("km", "km-KH", "Khmer", "ខ្មែរ")]),
        pack("uz", 39_151_265, 34_192_838, "28593eb4d94907077162a508c3953913e25ee1ae7e1c49888812e86e4a955546",
             [("uz-Latn", "uz-UZ", "Uzbek (Latin)", "Oʻzbekcha"), ("uz-Cyrl", "uz-UZ", "Uzbek (Cyrillic)", "Ўзбекча")]),
        pack("kk-ky", 42_249_763, 37_766_858, "9af0bc3bb49824d7c5e02a9f81118b19d5d8984af75479a8ab18e8e0ccc7bd12",
             [("kk", "kk-KZ", "Kazakh", "Қазақ"), ("ky", "ky-KG", "Kyrgyz", "Кыргызча")]),
        pack("tg", 41_182_427, 36_742_394, "362f72d70df36b7c7dfeb78b440165d2c3035468dcb39eed0997aa371ebe2f69",
             [("tg", "tg-TJ", "Tajik", "Тоҷикӣ")]),
        pack("tk", 41_178_490, 36_778_359, "17c8a03f92f6a80f3d20536fea81b685b8fe801f7b2226c767cf0f27fb27c967",
             [("tk", "tk-TM", "Turkmen", "Türkmen")]),
        pack("mn", 41_184_009, 36_715_471, "4ad0c074a4996f2e7de27a96504b5967fb53dc218b1c701c7c7b34d87f50f295",
             [("mn", "mn-MN", "Mongolian", "Монгол")]),
        pack("tt-ba", 42_248_672, 37_754_681, "3417ec872ce7cd9fff0935534a01d788d05b66d5c3e1b6c84f2b46d020442052",
             [("tt", "tt-RU", "Tatar", "Татар"), ("ba", "ba-RU", "Bashkir", "Башҡорт")]),
        pack("ka-hy", 41_183_471, 36_813_389, "28977ea8f4dae34968e1bc8f717dc8c34773fdbad97e5991c4fa369e22e5d73b",
             [("ka", "ka-GE", "Georgian", "ქართული"), ("hy", "hy-AM", "Armenian", "Հայերեն")]),
    ]

    /// By name.
    public static let all = packs.flatMap(\.languages).sorted { $0.name < $1.name }
    private static let byCode = Dictionary(uniqueKeysWithValues: all.map { ($0.code, $0) })
    private static let packByCode = Dictionary(uniqueKeysWithValues: packs.flatMap { pack in pack.languages.map { ($0.code, pack) } })

    public static func language(_ code: String) -> TinyLanguage? { byCode[code] }
    public static func pack(of code: String) -> TinyPack? { packByCode[code] }

    /// Each download once, in the order of the languages.
    public static func packs(for codes: [String]) -> [TinyPack] {
        codes.compactMap(pack(of:)).reduce(into: []) { list, pack in if !list.contains(pack) { list.append(pack) } }
    }

    static func base(_ code: String) -> String { String(code.lowercased().prefix { $0.isLetter }) }

    /// TinyASR's name for the language of a code such as "nb-NO".
    static func base(ofLocale code: String) -> String {
        if code.lowercased().hasPrefix("zh-hk") { return "yue" }
        let base = base(code)
        return ["nb", "nn"].contains(base) ? "no" : base
    }

    public static func covers(_ codes: [String], locale: String) -> Bool { codes.contains { base($0) == base(ofLocale: locale) } }

    /// The language of a code such as "hi-IN", in the way of writing that the code names when there are several.
    public static func match(locale: String) -> TinyLanguage? {
        let wanted = base(ofLocale: locale)
        let found = packs.flatMap(\.languages).filter { $0.base == wanted }
        return found.first { $0.localeCode.caseInsensitiveCompare(locale) == .orderedSame } ?? found.first
    }

    /// What the iPhone's own settings suggest, before anything was chosen.
    public static func suggested(languageCode: String, preferred: [String] = Locale.preferredLanguages, region: String? = Locale.current.region?.identifier) -> [String] {
        var result: [String] = []
        for locale in [languageCode] + preferred + (region == "IN" ? ["hi-IN"] : []) {
            if let language = match(locale: locale), !covers(result, locale: locale) { result.append(language.code) }
        }
        return result.isEmpty ? ["en"] : Array(result.prefix(3))
    }

    /// Ticks or unticks a language. The detector can't hear how a language is written, so only one of its ways of
    /// writing can be on. One language always stays.
    public static func toggling(_ code: String, in codes: [String]) -> [String] {
        if codes.contains(code) { return codes.count > 1 ? codes.filter { $0 != code } : codes }
        let base = base(code)
        // Kurdish is the exception: its two sound different.
        return (base == "ku" ? codes : codes.filter { self.base($0) != base }) + [code]
    }

    /// Languages written without spaces.
    public static func usesSpaces(_ code: String) -> Bool { !["zh", "yue", "ja", "th", "lo", "my", "km"].contains(base(code)) }

    /// Their models also write the English words in a sentence, as people in India mix them. The other way round fails.
    static func mixesEnglish(_ code: String) -> Bool {
        ["hi", "mr", "ur", "gu", "bn", "pa", "si", "or", "as", "ta", "te", "kn", "ml"].contains(base(code))
    }
}

/// Decides which of the chosen languages a phrase is read in, from what the detector heard. The detector names a
/// language even when it is unsure, above all for a second or two of speech.
public struct TinyLanguageChoice: Sendable {
    public let languages: [String]
    /// The last one the detector was sure of.
    public private(set) var sure: String?
    private let start: String
    private var mixers: [String] { languages.filter(TinyLanguages.mixesEnglish) }

    /// `languages` has the person's main one first. `recent` is what an earlier recording ended in.
    public init(_ languages: [String], recent: String? = nil) {
        self.languages = languages
        let main = languages.first ?? "en", mixer = languages.first(where: TinyLanguages.mixesEnglish)
        start = main == "en" ? mixer ?? main : main
        // A mixed sentence can sound English, and only the other model can write it.
        if let recent, languages.contains(recent), recent != "en" || mixer == nil { sure = recent }
    }

    public mutating func next(heard: String, certainty: Float) -> String {
        guard let heard = languages.first(where: { $0.caseInsensitiveCompare(heard) == .orderedSame }) else { return sure ?? start }
        let mixed = heard == "en" && !mixers.isEmpty
        if certainty >= (mixed ? 0.7 : 0.5) {
            sure = heard
            return heard
        }
        // On short phrases of real speech the best guess was right more often than any fixed language.
        return sure ?? (mixed ? start : heard)
    }

    /// Another language to try when a phrase with speech in it came out empty.
    public func other(than language: String) -> String? {
        if language != "en", languages.contains("en") { return "en" }
        return ([start] + languages).first { $0 != language }
    }
}
