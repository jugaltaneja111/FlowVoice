package com.jugaltaneja.flowvoice.data

/** A language people can speak to FlowVoice. `iphone` is how the iPhone app names it, also in shared history and meetings. */
data class SpokenLanguage(val title: String, val native: String, val iphone: String) {
    /** What a speech engine is told. Empty leaves it to find out. */
    val code: String get() = if (this == Auto) "" else iphone.substringBefore('-')

    companion object {
        val Auto = SpokenLanguage("Automatic", "", "en-US")
        /** The iPhone app's list (LanguageCatalog.swift), which ElevenLabs understands. */
        val all: List<SpokenLanguage> by lazy { LIST.split(';', '\n').map { it.trim() }.filter { it.isNotEmpty() }.map { it.split('|').let { (code, name, native) -> SpokenLanguage(name, native, code) } } }
        /** What the offline engines were tested with. */
        val offline = setOf("en", "hi")

        /** Versions before 0.3 saved Auto, English or Hindi. */
        fun of(saved: String?): SpokenLanguage = when (saved) {
            null, "", "Auto" -> Auto
            "English" -> of("en-US")
            "Hindi" -> of("hi-IN")
            else -> all.firstOrNull { it.iphone.equals(saved, true) } ?: Auto
        }
        fun find(words: String): List<SpokenLanguage> = words.trim().let { w -> if (w.isEmpty()) all else all.filter { it.title.contains(w, true) || it.native.contains(w, true) || it.iphone.contains(w, true) } }

        private const val LIST = """
        en-US|English (US)|English; en-GB|English (UK)|English; en-AU|English (Australia)|English; en-IN|English (India)|English
        es-ES|Spanish (Spain)|Español; es-MX|Spanish (Mexico)|Español; es-US|Spanish (US)|Español; fr-FR|French (France)|Français
        fr-CA|French (Canada)|Français; de-DE|German|Deutsch; it-IT|Italian|Italiano; pt-BR|Portuguese (Brazil)|Português
        pt-PT|Portuguese (Portugal)|Português; nl-NL|Dutch|Nederlands; nl-BE|Flemish|Vlaams; sv-SE|Swedish|Svenska
        nb-NO|Norwegian Bokmål|Norsk; da-DK|Danish|Dansk; fi-FI|Finnish|Suomi; is-IS|Icelandic|Íslenska
        pl-PL|Polish|Polski; cs-CZ|Czech|Čeština; sk-SK|Slovak|Slovenčina; hu-HU|Hungarian|Magyar
        ro-RO|Romanian|Română; bg-BG|Bulgarian|Български; hr-HR|Croatian|Hrvatski; sr-RS|Serbian|Српски
        sl-SI|Slovenian|Slovenščina; uk-UA|Ukrainian|Українська; ru-RU|Russian|Русский; el-GR|Greek|Ελληνικά
        tr-TR|Turkish|Türkçe; he-IL|Hebrew|עברית; ar-SA|Arabic (Saudi)|العربية; ar-AE|Arabic (UAE)|العربية
        ar-EG|Arabic (Egypt)|العربية; fa-IR|Persian|فارسی; hi-IN|Hindi|हिन्दी; bn-IN|Bengali|বাংলা
        ta-IN|Tamil|தமிழ்; te-IN|Telugu|తెలుగు; mr-IN|Marathi|मराठी; gu-IN|Gujarati|ગુજરાતી
        kn-IN|Kannada|ಕನ್ನಡ; ml-IN|Malayalam|മലയാളം; pa-IN|Punjabi|ਪੰਜਾਬੀ; ur-PK|Urdu|اردو
        zh-CN|Chinese (Simplified)|简体中文; zh-TW|Chinese (Traditional)|繁體中文; zh-HK|Chinese (Hong Kong)|廣東話; ja-JP|Japanese|日本語
        ko-KR|Korean|한국어; th-TH|Thai|ไทย; vi-VN|Vietnamese|Tiếng Việt; id-ID|Indonesian|Bahasa Indonesia
        ms-MY|Malay|Bahasa Melayu; fil-PH|Filipino|Filipino; ca-ES|Catalan|Català; eu-ES|Basque|Euskara
        gl-ES|Galician|Galego; af-ZA|Afrikaans|Afrikaans; sw-KE|Swahili|Kiswahili; am-ET|Amharic|አማርኛ
        zu-ZA|Zulu|isiZulu; xh-ZA|Xhosa|isiXhosa; yo-NG|Yoruba|Yorùbá; ha-NG|Hausa|Harshen Hausa
        ig-NG|Igbo|Igbo; so-SO|Somali|Soomaali; ne-NP|Nepali|नेपाली; si-LK|Sinhala|සිංහල
        km-KH|Khmer|ខ្មែរ; lo-LA|Lao|ລາວ; my-MM|Burmese|မြန်မာ; ka-GE|Georgian|ქართული
        hy-AM|Armenian|Հայերեն; az-AZ|Azerbaijani|Azərbaycan; kk-KZ|Kazakh|Қазақ; uz-UZ|Uzbek|Oʻzbek
        mn-MN|Mongolian|Монгол; lt-LT|Lithuanian|Lietuvių; lv-LV|Latvian|Latviešu; et-EE|Estonian|Eesti
        sq-AL|Albanian|Shqip; mk-MK|Macedonian|Македонски; bs-BA|Bosnian|Bosanski; mt-MT|Maltese|Malti
        cy-GB|Welsh|Cymraeg; ga-IE|Irish|Gaeilge; lb-LU|Luxembourgish|Lëtzebuergesch; be-BY|Belarusian|Беларуская
        tg-TJ|Tajik|Тоҷикӣ; ps-AF|Pashto|پښتو; sd-PK|Sindhi|سنڌي; as-IN|Assamese|অসমীয়া
        or-IN|Odia|ଓଡ଼ିଆ; sa-IN|Sanskrit|संस्कृतम्; jv-ID|Javanese|Basa Jawa; su-ID|Sundanese|Basa Sunda
        haw-US|Hawaiian|ʻŌlelo Hawaiʻi; mi-NZ|Māori|Te Reo Māori; sm-WS|Samoan|Gagana Sāmoa; to-TO|Tongan|lea fakatonga
        ht-HT|Haitian Creole|Kreyòl ayisyen; yi-001|Yiddish|ייִדיש; la-VA|Latin|Latina; eo-001|Esperanto|Esperanto
        tt-RU|Tatar|Татар; ba-RU|Bashkir|Башҡорт; fo-FO|Faroese|Føroyskt; br-FR|Breton|Brezhoneg
        oc-FR|Occitan|Occitan; tk-TM|Turkmen|Türkmen; ky-KG|Kyrgyz|Кыргызча; sn-ZW|Shona|chiShona
        ln-CD|Lingala|Lingála; mg-MG|Malagasy|Malagasy; nn-NO|Norwegian Nynorsk|Nynorsk; yue-HK|Cantonese|粵語
        """
    }
}
