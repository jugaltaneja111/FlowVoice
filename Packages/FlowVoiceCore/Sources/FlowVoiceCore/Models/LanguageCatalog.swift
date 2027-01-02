import Foundation

public struct SpokenLanguage: Codable, Hashable, Identifiable, Sendable {
    public var id: String { code }
    public var code: String
    public var whisperCode: String
    public var name: String
    public var nativeName: String

    public init(code: String, whisperCode: String, name: String, nativeName: String) {
        self.code = code
        self.whisperCode = whisperCode
        self.name = name
        self.nativeName = nativeName
    }
}

public enum LanguageCatalog {
    public static let defaultLanguageCode = "en-US"

    /// Picks the device language when FlowVoice supports it, otherwise English (US).
    /// Never falls back to the first alphabetical catalog entry such as `ca-ES`.
    public static func resolvedDefaultLanguageCode(
        preferredLanguages: [String] = Locale.preferredLanguages,
        current: Locale = .current
    ) -> String {
        var candidates = preferredLanguages
        candidates.append(current.identifier)
        if let languageCode = current.language.languageCode?.identifier {
            candidates.append(languageCode)
            if let region = current.region?.identifier {
                candidates.append("\(languageCode)-\(region)")
            }
        }
        for candidate in candidates {
            if let match = supportedMatch(for: candidate) {
                return match
            }
        }
        return defaultLanguageCode
    }

    public static func supportedMatch(for rawCode: String) -> String? {
        let normalized = rawCode
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "_", with: "-")
        guard !normalized.isEmpty else { return nil }
        if let exact = all.first(where: { $0.code.caseInsensitiveCompare(normalized) == .orderedSame }) {
            return exact.code
        }
        let prefix = normalized.split(separator: "-").first.map(String.init) ?? normalized
        if prefix.caseInsensitiveCompare("en") == .orderedSame {
            return defaultLanguageCode
        }
        if let regional = all.first(where: { $0.code.lowercased().hasPrefix(prefix.lowercased() + "-") }) {
            return regional.code
        }
        if let whisper = all.first(where: { $0.whisperCode.caseInsensitiveCompare(prefix) == .orderedSame }) {
            return whisper.code
        }
        return nil
    }

    public static func sanitizedLanguageCode(_ code: String?) -> String {
        guard let code, let match = supportedMatch(for: code) else {
            return resolvedDefaultLanguageCode()
        }
        return match
    }

    public static let all: [SpokenLanguage] = [
        .init(code: "en-US", whisperCode: "en", name: "English (US)", nativeName: "English"),
        .init(code: "en-GB", whisperCode: "en", name: "English (UK)", nativeName: "English"),
        .init(code: "en-AU", whisperCode: "en", name: "English (Australia)", nativeName: "English"),
        .init(code: "en-IN", whisperCode: "en", name: "English (India)", nativeName: "English"),
        .init(code: "es-ES", whisperCode: "es", name: "Spanish (Spain)", nativeName: "Español"),
        .init(code: "es-MX", whisperCode: "es", name: "Spanish (Mexico)", nativeName: "Español"),
        .init(code: "es-US", whisperCode: "es", name: "Spanish (US)", nativeName: "Español"),
        .init(code: "fr-FR", whisperCode: "fr", name: "French (France)", nativeName: "Français"),
        .init(code: "fr-CA", whisperCode: "fr", name: "French (Canada)", nativeName: "Français"),
        .init(code: "de-DE", whisperCode: "de", name: "German", nativeName: "Deutsch"),
        .init(code: "it-IT", whisperCode: "it", name: "Italian", nativeName: "Italiano"),
        .init(code: "pt-BR", whisperCode: "pt", name: "Portuguese (Brazil)", nativeName: "Português"),
        .init(code: "pt-PT", whisperCode: "pt", name: "Portuguese (Portugal)", nativeName: "Português"),
        .init(code: "nl-NL", whisperCode: "nl", name: "Dutch", nativeName: "Nederlands"),
        .init(code: "nl-BE", whisperCode: "nl", name: "Flemish", nativeName: "Vlaams"),
        .init(code: "sv-SE", whisperCode: "sv", name: "Swedish", nativeName: "Svenska"),
        .init(code: "nb-NO", whisperCode: "no", name: "Norwegian Bokmål", nativeName: "Norsk"),
        .init(code: "da-DK", whisperCode: "da", name: "Danish", nativeName: "Dansk"),
        .init(code: "fi-FI", whisperCode: "fi", name: "Finnish", nativeName: "Suomi"),
        .init(code: "is-IS", whisperCode: "is", name: "Icelandic", nativeName: "Íslenska"),
        .init(code: "pl-PL", whisperCode: "pl", name: "Polish", nativeName: "Polski"),
        .init(code: "cs-CZ", whisperCode: "cs", name: "Czech", nativeName: "Čeština"),
        .init(code: "sk-SK", whisperCode: "sk", name: "Slovak", nativeName: "Slovenčina"),
        .init(code: "hu-HU", whisperCode: "hu", name: "Hungarian", nativeName: "Magyar"),
        .init(code: "ro-RO", whisperCode: "ro", name: "Romanian", nativeName: "Română"),
        .init(code: "bg-BG", whisperCode: "bg", name: "Bulgarian", nativeName: "Български"),
        .init(code: "hr-HR", whisperCode: "hr", name: "Croatian", nativeName: "Hrvatski"),
        .init(code: "sr-RS", whisperCode: "sr", name: "Serbian", nativeName: "Српски"),
        .init(code: "sl-SI", whisperCode: "sl", name: "Slovenian", nativeName: "Slovenščina"),
        .init(code: "uk-UA", whisperCode: "uk", name: "Ukrainian", nativeName: "Українська"),
        .init(code: "ru-RU", whisperCode: "ru", name: "Russian", nativeName: "Русский"),
        .init(code: "el-GR", whisperCode: "el", name: "Greek", nativeName: "Ελληνικά"),
        .init(code: "tr-TR", whisperCode: "tr", name: "Turkish", nativeName: "Türkçe"),
        .init(code: "he-IL", whisperCode: "he", name: "Hebrew", nativeName: "עברית"),
        .init(code: "ar-SA", whisperCode: "ar", name: "Arabic (Saudi)", nativeName: "العربية"),
        .init(code: "ar-AE", whisperCode: "ar", name: "Arabic (UAE)", nativeName: "العربية"),
        .init(code: "ar-EG", whisperCode: "ar", name: "Arabic (Egypt)", nativeName: "العربية"),
        .init(code: "fa-IR", whisperCode: "fa", name: "Persian", nativeName: "فارسی"),
        .init(code: "hi-IN", whisperCode: "hi", name: "Hindi", nativeName: "हिन्दी"),
        .init(code: "bn-IN", whisperCode: "bn", name: "Bengali", nativeName: "বাংলা"),
        .init(code: "ta-IN", whisperCode: "ta", name: "Tamil", nativeName: "தமிழ்"),
        .init(code: "te-IN", whisperCode: "te", name: "Telugu", nativeName: "తెలుగు"),
        .init(code: "mr-IN", whisperCode: "mr", name: "Marathi", nativeName: "मराठी"),
        .init(code: "gu-IN", whisperCode: "gu", name: "Gujarati", nativeName: "ગુજરાતી"),
        .init(code: "kn-IN", whisperCode: "kn", name: "Kannada", nativeName: "ಕನ್ನಡ"),
        .init(code: "ml-IN", whisperCode: "ml", name: "Malayalam", nativeName: "മലയാളം"),
        .init(code: "pa-IN", whisperCode: "pa", name: "Punjabi", nativeName: "ਪੰਜਾਬੀ"),
        .init(code: "ur-PK", whisperCode: "ur", name: "Urdu", nativeName: "اردو"),
        .init(code: "zh-CN", whisperCode: "zh", name: "Chinese (Simplified)", nativeName: "简体中文"),
        .init(code: "zh-TW", whisperCode: "zh", name: "Chinese (Traditional)", nativeName: "繁體中文"),
        .init(code: "zh-HK", whisperCode: "zh", name: "Chinese (Hong Kong)", nativeName: "廣東話"),
        .init(code: "ja-JP", whisperCode: "ja", name: "Japanese", nativeName: "日本語"),
        .init(code: "ko-KR", whisperCode: "ko", name: "Korean", nativeName: "한국어"),
        .init(code: "th-TH", whisperCode: "th", name: "Thai", nativeName: "ไทย"),
        .init(code: "vi-VN", whisperCode: "vi", name: "Vietnamese", nativeName: "Tiếng Việt"),
        .init(code: "id-ID", whisperCode: "id", name: "Indonesian", nativeName: "Bahasa Indonesia"),
        .init(code: "ms-MY", whisperCode: "ms", name: "Malay", nativeName: "Bahasa Melayu"),
        .init(code: "fil-PH", whisperCode: "tl", name: "Filipino", nativeName: "Filipino"),
        .init(code: "ca-ES", whisperCode: "ca", name: "Catalan", nativeName: "Català"),
        .init(code: "eu-ES", whisperCode: "eu", name: "Basque", nativeName: "Euskara"),
        .init(code: "gl-ES", whisperCode: "gl", name: "Galician", nativeName: "Galego"),
        .init(code: "af-ZA", whisperCode: "af", name: "Afrikaans", nativeName: "Afrikaans"),
        .init(code: "sw-KE", whisperCode: "sw", name: "Swahili", nativeName: "Kiswahili"),
        .init(code: "am-ET", whisperCode: "am", name: "Amharic", nativeName: "አማርኛ"),
        .init(code: "zu-ZA", whisperCode: "zu", name: "Zulu", nativeName: "isiZulu"),
        .init(code: "xh-ZA", whisperCode: "xh", name: "Xhosa", nativeName: "isiXhosa"),
        .init(code: "yo-NG", whisperCode: "yo", name: "Yoruba", nativeName: "Yorùbá"),
        .init(code: "ha-NG", whisperCode: "ha", name: "Hausa", nativeName: "Harshen Hausa"),
        .init(code: "ig-NG", whisperCode: "ig", name: "Igbo", nativeName: "Igbo"),
        .init(code: "so-SO", whisperCode: "so", name: "Somali", nativeName: "Soomaali"),
        .init(code: "ne-NP", whisperCode: "ne", name: "Nepali", nativeName: "नेपाली"),
        .init(code: "si-LK", whisperCode: "si", name: "Sinhala", nativeName: "සිංහල"),
        .init(code: "km-KH", whisperCode: "km", name: "Khmer", nativeName: "ខ្មែរ"),
        .init(code: "lo-LA", whisperCode: "lo", name: "Lao", nativeName: "ລາວ"),
        .init(code: "my-MM", whisperCode: "my", name: "Burmese", nativeName: "မြန်မာ"),
        .init(code: "ka-GE", whisperCode: "ka", name: "Georgian", nativeName: "ქართული"),
        .init(code: "hy-AM", whisperCode: "hy", name: "Armenian", nativeName: "Հայերեն"),
        .init(code: "az-AZ", whisperCode: "az", name: "Azerbaijani", nativeName: "Azərbaycan"),
        .init(code: "kk-KZ", whisperCode: "kk", name: "Kazakh", nativeName: "Қазақ"),
        .init(code: "uz-UZ", whisperCode: "uz", name: "Uzbek", nativeName: "Oʻzbek"),
        .init(code: "mn-MN", whisperCode: "mn", name: "Mongolian", nativeName: "Монгол"),
        .init(code: "lt-LT", whisperCode: "lt", name: "Lithuanian", nativeName: "Lietuvių"),
        .init(code: "lv-LV", whisperCode: "lv", name: "Latvian", nativeName: "Latviešu"),
        .init(code: "et-EE", whisperCode: "et", name: "Estonian", nativeName: "Eesti"),
        .init(code: "sq-AL", whisperCode: "sq", name: "Albanian", nativeName: "Shqip"),
        .init(code: "mk-MK", whisperCode: "mk", name: "Macedonian", nativeName: "Македонски"),
        .init(code: "bs-BA", whisperCode: "bs", name: "Bosnian", nativeName: "Bosanski"),
        .init(code: "mt-MT", whisperCode: "mt", name: "Maltese", nativeName: "Malti"),
        .init(code: "cy-GB", whisperCode: "cy", name: "Welsh", nativeName: "Cymraeg"),
        .init(code: "ga-IE", whisperCode: "ga", name: "Irish", nativeName: "Gaeilge"),
        .init(code: "lb-LU", whisperCode: "lb", name: "Luxembourgish", nativeName: "Lëtzebuergesch"),
        .init(code: "be-BY", whisperCode: "be", name: "Belarusian", nativeName: "Беларуская"),
        .init(code: "tg-TJ", whisperCode: "tg", name: "Tajik", nativeName: "Тоҷикӣ"),
        .init(code: "ps-AF", whisperCode: "ps", name: "Pashto", nativeName: "پښتو"),
        .init(code: "sd-PK", whisperCode: "sd", name: "Sindhi", nativeName: "سنڌي"),
        .init(code: "as-IN", whisperCode: "as", name: "Assamese", nativeName: "অসমীয়া"),
        .init(code: "or-IN", whisperCode: "or", name: "Odia", nativeName: "ଓଡ଼ିଆ"),
        .init(code: "sa-IN", whisperCode: "sa", name: "Sanskrit", nativeName: "संस्कृतम्"),
        .init(code: "jv-ID", whisperCode: "jw", name: "Javanese", nativeName: "Basa Jawa"),
        .init(code: "su-ID", whisperCode: "su", name: "Sundanese", nativeName: "Basa Sunda"),
        .init(code: "haw-US", whisperCode: "haw", name: "Hawaiian", nativeName: "ʻŌlelo Hawaiʻi"),
        .init(code: "mi-NZ", whisperCode: "mi", name: "Māori", nativeName: "Te Reo Māori"),
        .init(code: "sm-WS", whisperCode: "sm", name: "Samoan", nativeName: "Gagana Sāmoa"),
        .init(code: "to-TO", whisperCode: "to", name: "Tongan", nativeName: "lea fakatonga"),
        .init(code: "ht-HT", whisperCode: "ht", name: "Haitian Creole", nativeName: "Kreyòl ayisyen"),
        .init(code: "yi-001", whisperCode: "yi", name: "Yiddish", nativeName: "ייִדיש"),
        .init(code: "la-VA", whisperCode: "la", name: "Latin", nativeName: "Latina"),
        .init(code: "eo-001", whisperCode: "eo", name: "Esperanto", nativeName: "Esperanto"),
        .init(code: "tt-RU", whisperCode: "tt", name: "Tatar", nativeName: "Татар"),
        .init(code: "ba-RU", whisperCode: "ba", name: "Bashkir", nativeName: "Башҡорт"),
        .init(code: "fo-FO", whisperCode: "fo", name: "Faroese", nativeName: "Føroyskt"),
        .init(code: "br-FR", whisperCode: "br", name: "Breton", nativeName: "Brezhoneg"),
        .init(code: "oc-FR", whisperCode: "oc", name: "Occitan", nativeName: "Occitan"),
        .init(code: "tk-TM", whisperCode: "tk", name: "Turkmen", nativeName: "Türkmen"),
        .init(code: "ky-KG", whisperCode: "ky", name: "Kyrgyz", nativeName: "Кыргызча"),
        .init(code: "sn-ZW", whisperCode: "sn", name: "Shona", nativeName: "chiShona"),
        .init(code: "ln-CD", whisperCode: "ln", name: "Lingala", nativeName: "Lingála"),
        .init(code: "mg-MG", whisperCode: "mg", name: "Malagasy", nativeName: "Malagasy"),
        .init(code: "nn-NO", whisperCode: "nn", name: "Norwegian Nynorsk", nativeName: "Nynorsk"),
        .init(code: "yue-HK", whisperCode: "yue", name: "Cantonese", nativeName: "粵語")
    ]

    public static func language(for code: String) -> SpokenLanguage {
        if let exact = all.first(where: { $0.code.caseInsensitiveCompare(code) == .orderedSame }) {
            return exact
        }
        let prefix = code.split(separator: "-").first.map(String.init) ?? code
        if let match = all.first(where: { $0.whisperCode.caseInsensitiveCompare(prefix) == .orderedSame }) {
            return match
        }
        return all.first(where: { $0.code == defaultLanguageCode }) ?? all[0]
    }

    /// "eng", "en-IN" and "en" are all "en". Speech services name languages in different ways.
    public static func twoLetters(_ code: String?) -> String? {
        guard let base = code?.lowercased().prefix(while: { $0.isLetter }), !base.isEmpty else { return nil }
        return base.count == 3 ? Locale.LanguageCode(String(base)).identifier(.alpha2) ?? String(base) : String(base)
    }

    public static func whisperCode(for code: String) -> String {
        language(for: code).whisperCode
    }

    public static func search(_ query: String) -> [SpokenLanguage] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return all }
        return all.filter {
            $0.name.localizedCaseInsensitiveContains(trimmed)
                || $0.nativeName.localizedCaseInsensitiveContains(trimmed)
                || $0.code.localizedCaseInsensitiveContains(trimmed)
        }
    }
}
