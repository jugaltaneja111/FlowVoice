using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;

namespace FlowVoice;
// TinyASR's languages. Each download is one small model that reads one language or a few related ones, so the page
// shows languages and the files behind them. A new file or language needs only a line here.
// Order and grouping follow TinyASR's own models.json. Sizes and checksums were compared with its repository.
static class Languages {
    // What it is called in English and in the language itself.
    internal sealed record Tongue(string Code,string Name,string Own);
    static readonly (string Code,string Name,string Own)[] names=[
        ("en","English","English"),("ru","Russian","Русский"),("uk","Ukrainian","Українська"),("es","Spanish","Español"),("it","Italian","Italiano"),
        ("pt","Portuguese","Português"),("fr","French","Français"),("de","German","Deutsch"),("pl","Polish","Polski"),("cs","Czech","Čeština"),
        ("sk","Slovak","Slovenčina"),("nl","Dutch","Nederlands"),("sv","Swedish","Svenska"),("no","Norwegian","Norsk"),("da","Danish","Dansk"),
        ("is","Icelandic","Íslenska"),("af","Afrikaans","Afrikaans"),("ro","Romanian","Română"),("sq","Albanian","Shqip"),("hu","Hungarian","Magyar"),
        ("fi","Finnish","Suomi"),("et","Estonian","Eesti"),("el","Greek","Ελληνικά"),("bg","Bulgarian","Български"),("sr","Serbian","Српски"),
        ("hr","Croatian","Hrvatski"),("bs","Bosnian","Bosanski"),("sl","Slovenian","Slovenščina"),("mk","Macedonian","Македонски"),("be","Belarusian","Беларуская"),
        ("lt","Lithuanian","Lietuvių"),("lv","Latvian","Latviešu"),("hi","Hindi","हिन्दी"),("mr","Marathi","मराठी"),("ur","Urdu","اردو"),
        ("bn","Bengali","বাংলা"),("gu","Gujarati","ગુજરાતી"),("pa","Punjabi","ਪੰਜਾਬੀ"),("si","Sinhala","සිංහල"),("or","Odia","ଓଡ଼ିଆ"),
        ("as","Assamese","অসমীয়া"),("ta","Tamil","தமிழ்"),("te","Telugu","తెలుగు"),("kn","Kannada","ಕನ್ನಡ"),("ml","Malayalam","മലയാളം"),
        ("zh","Chinese","中文"),("ja","Japanese","日本語"),("yue","Cantonese","粵語"),("ko","Korean","한국어"),("ar","Arabic","العربية"),
        ("fa","Persian","فارسی"),("am","Amharic","አማርኛ"),("ku","Kurdish","Kurdî"),("he","Hebrew","עברית"),("id","Indonesian","Indonesia"),
        ("ms","Malay","Melayu"),("vi","Vietnamese","Tiếng Việt"),("th","Thai","ไทย"),("lo","Lao","ລາວ"),("my","Burmese","မြန်မာ"),
        ("km","Khmer","ខ្មែរ"),("tr","Turkish","Türkçe"),("az","Azerbaijani","Azərbaycan"),("uz","Uzbek","Oʻzbek"),("kk","Kazakh","Қазақ"),
        ("ky","Kyrgyz","Кыргыз"),("tg","Tajik","Тоҷикӣ"),("tk","Turkmen","Türkmen"),("mn","Mongolian","Монгол"),("tt","Tatar","Татар"),
        ("ba","Bashkir","Башҡорт"),("ka","Georgian","ქართული"),("hy","Armenian","Հայերեն")];
    internal static readonly Tongue[] All=names.Select(n=>new Tongue(n.Code,n.Name,n.Own)).ToArray();

    // File, size and checksum of the download, size and checksum once unpacked, and the codes it is used for.
    // The first code of a language is the usual one. The others are other ways to write it, or dialects.
    static (Model Pack,string[] Codes) P(string file,long packed,string packedHash,long size,string hash,string codes)=>
        (new("TinyASR-"+file,List(codes.Split(' ').Select(Base).Distinct().Select(c=>Of(c)!.Name)),"","TelegramMessenger/TinyASR","688bb321efd4609a4ff1378647faba0a6ce4e48e",new Asset(file+".tzf",size,hash,"models/"+file+".tzf.gz",packed,packedHash)),codes.Split(' '));
    static readonly (Model Pack,string[] Codes)[] packs=[
        P("en-ru-uk",33400935,"5215d4e6c90b9c119f1267862d83833ba5b6ea9c28c5df4ebefe4265e26f2f53",38257705,"78ab8bfdf294829dcc804ec9403283bb9ce4e69483ea59812c49ea5934b7ee69","en ru uk"),
        P("en-es-it-pt",32201841,"7f2dcfcf16abd076769291aff538afa48ae08697c1ec69b90c7b9896f28b2e20",36923569,"93d31b5893148bc52012611ad0075fd84d1b51eee5b32bac8fca39fa1c8afdf3","es it pt"),
        P("fr-de",32274593,"bad824503ae2250abab9004e36e863746e540209e01200a2294314e185a6b226",37013290,"18d414e8063fc51930fde88790432d1072043f8a23962c494371471d3cdbb4dc","fr de"),
        P("pl-cs-sk",31813763,"66ecf9a7b787e9dc77e8b1eb56357e38f309101ea8c531825b34961f8da891fd",39697123,"85fe86f3c4dd21c290d8e564def1b3c0b45c92590a39f17baf3205d16189ca84","pl cs sk"),
        P("nl-sv-no-da-is-af",38278216,"f3953e13b986071c11fc333ae6d9ca973fc0a67e9364fb5203e4ac7082e8d234",42774575,"e1e95c3cee91f2c3f812ef772588260b91312858924b791976af831baa1604be","nl sv no-Bokmål no-Nynorsk da is af"),
        P("ro-sq",36809390,"3ded1e7a2330cf38ebabbf1521d90f91ab6f3c32fbf01be009910fc190546d91",41175750,"4e87e1938a0ec5c6e709c9e8188cb206e70c85abaa02097ce4ea2d7e6da335bf","ro sq"),
        P("hu-fi-et",37774766,"1a9748a89206e1dd0d34111d36e9c26e6ce81118da9258287601adcaaebca353",42240304,"0195c174615b8ebf537631b4d7e701afccb4267fbca371d0db6b58ab89790566","hu fi et"),
        P("el",35845004,"d3f8672c1908d2bcc34c92ee33b32ea89deea0c0e94559b923d5b4a7f3cc2361",40113843,"1812d4438bf59356ffc03658f2a6889b59a7dec00269f3735a0c7465e55c5c6a","el"),
        P("bg-sr-hr-bs-sl-mk",36792910,"5a0818f88129b4ca15a6e5684901329a056661d9b8b8025d69ac8bb242d9d189",41178617,"e368b3d48c6cf6d33f7b601eda3eed32c29240ac84ee03950daedcc41e4f9eb3","bg sr sr-Latn hr bs sl mk"),
        P("be",36771925,"550c75a2e67f7d9a8f9a294a30d174ea3d4e6823035ce7905581f034c406f744",41182431,"9a7deed4e0a6d5e9a6c700b4f50a450fccd0866c13aebea8cd6600aca3491e40","be"),
        P("lt-lv",36807639,"908d833e27a77289c20ff114b9567e45836d33eb7b79af037df649906b7d6991",41175992,"6b9cd898258b9e7eef85879e0b41a2af56e91ca6975aa5a570ef3e5f3b388148","lt lv"),
        P("hi-mr-ur",31845582,"e3e961db0dfb0fc7508b70015280a1e7aae97d5a458840ca08b7d475e59a94ed",42916681,"8b936c34c4aa1857425c016e5e304db87419129d3509835fd539ade5ddd4a133","hi hi-Deva mr mr-Deva ur"),
        P("bn",35834382,"acf676cdf33b97072f83224a5af7af105f1a4d86d7e448b6a4afc5d387cba791",40115488,"4ffebaba81f6b29ea4a17e36c7027469b582ef53bd813c640176db3418bb8d04","bn"),
        P("gu-bn-pa-si-or-as",38290793,"5199fb8981ed019731d7baa1b078043607814b9c10ee76f0ef741a4583d9c83d",42788832,"51e11a0bd0b8f4d5ca1f5fd30211fb9f5f06e9de6a19a7a14af079e7c96bbab1","gu pa si or as"),
        P("ta-te-kn-ml",38749394,"650a602c38c3472f0edc7aed79419fa059dc1b8887dc2e49e2333503add04853",43324246,"f00f25e36f8c93b2fa5dc013551082da6084efc23154eab9f60aaf35500659e4","ta te kn ml"),
        P("zh",37248428,"533cd1ccf30fc6f4e0308dfa81f80f0323bacc51a927c1850a24e7a8e176bb59",49852403,"77e634e6b16298862169df056b9f279dc9d4fd13f982eccc4f690c86a35e1bdd","zh-Hans zh-Hant"),
        P("ja",38764152,"a45ae9ceefd835f445129186d305162ee40a2c7603b2c8bd762e4a51cbb303d7",43302166,"a26b9d0a81371d26fd8bb53feff6488051496d9843da86a74f5838dc560b6da8","ja ja-Hira ja-Kana"),
        P("yue",39728127,"8e7cce5aed5c546930259bb7f0eb5073b72194c2a403775b5b30e00c32fec29e",44359429,"a1976fee77ded43003a17bfd6c77645b264c79b3d09543e2bb07d26fa648132c","yue"),
        P("ko",37771646,"90628502ceb88b0d06f7d47a0d01f2a2c5be7ff5df940050c8a58837396a24f0",42241406,"e35c44fd5da9f41daed7a7a2f18ef5cf3c00946a828de698258a28dce367dc4b","ko"),
        P("ar",31288180,"ab77dcb6a17fd2b4b0d0ecf1534f6b1147ab28dbabcd6e5a4c4340bdd5eeb4e3",47732701,"9d7104277ee5cb5e6e2b66ad135ea1eea841ea43b1eb4108227e1ad47bcfaf41","ar ar-EG ar-Levantine ar-Gulf ar-IQ ar-MA ar-DZ ar-TN ar-LY ar-SD ar-YE ar-MR"),
        P("fa",35815690,"88dce8f9af55e337f325834222808017fe5764a35e5a8ac52375b4779808e71f",40114515,"a80a02ad9ebf8d07b44ab748f7117a76406dab060b4db24d919095e4aab18d8e","fa"),
        P("am",36730123,"51a75b6df8bdc1b1d220015c5a9849499dfe63b8e1c59b7e9d4fa5777f6bb827",41182851,"a055c0c0e7b50a5ee20f1a7185f8da096138e3f6f863abac93cb2eae8f4b59e6","am"),
        P("ku",36787158,"142e1985f19571e75761fecd7d40d27d67f6c21090e4245cdebbb28205b08ae8",41178347,"0c0a05fb7876b20ebe3abbe58ccddf56f2294561bd75ee175e4a8939f26d20ca","ku-Kurmanji ku-Sorani"),
        P("he",37799563,"dcda824d137c690816796803af6dfccaab82beb3a1d9387e446803b12aa2d365",42249722,"5e31c234cc34fa53237b0064ddf077f2d82379948b7897390817b63c9e6e02bf","he"),
        P("id-ms",31307736,"5f4dc3a9a59b4ffbac3dfcef3cbd487c1859cb3967f38c1400e7a85230ae7eac",37020915,"6cf71c6dff66da4e56b82cba4aa1b2042674cd3da3ba599e84e9fdf9b3533b3b","id ms"),
        P("vi",36794068,"57435cb0ccc03aabd571b15fe550dcb5474f7abc75d4e7f541aaa7d5cf6d25fe",41179177,"6c4f2ad58ad6444bae8c636c98d0ed6ef8305f266bac5769d948dcb366ade31f","vi"),
        P("th-lo",36804870,"0293cfe94a3a344c308365e348570427d6436f7bcc737da961d69eedc4c2b7d8",41183271,"2d80ed75a6ac3e7e7bf7a584f8ec3c879e82f100e5d0a5559147623e1764a42e","th lo"),
        P("my",35838550,"d0deec7b8c745e5f66424c3b98e745d300b0c5f881372a040216dfcbdffda7ce",40117529,"98a6517d220300f8fe9ff2a40b54097a0157149f2efbdf3bc453377b4c65ea09","my"),
        P("en-km",30127841,"3c967ecf85208ef859f8610084df306b844f01a82f072aeda1413f960774d590",34618350,"5ab914b9d8e694ebfbb97483e732b0988ba2921baf4d36ce65f75182ca8d92d1","km"),
        P("tr-az",31313496,"8c24de3262e4615cb0734a32be7ebf9e48eaddf60d9a9bfd4f95d16bb0691a78",37020527,"7026d94521e77c9a85daa14a24a5b255cb27fce9455de2bb4d1c92a3ff2cd3e6","tr az"),
        P("uz",34192838,"28593eb4d94907077162a508c3953913e25ee1ae7e1c49888812e86e4a955546",39151265,"1d792a998e99f902e9fb5222efcbf9c0672bcd933f7b547f796dc5e29586058a","uz-Latn uz-Latin-Russian uz-Cyrl"),
        P("kk-ky",37766858,"9af0bc3bb49824d7c5e02a9f81118b19d5d8984af75479a8ab18e8e0ccc7bd12",42249763,"10a4794ec58ad81a25be9e41e15c06f7a0e8fb567091730cdf69309a50a094fd","kk ky"),
        P("tg",36742394,"362f72d70df36b7c7dfeb78b440165d2c3035468dcb39eed0997aa371ebe2f69",41182427,"1b08f1e609a6d5f92e7f1e38ef9177318736edba49846278df07078a0ae0fd21","tg"),
        P("tk",36778359,"17c8a03f92f6a80f3d20536fea81b685b8fe801f7b2226c767cf0f27fb27c967",41178490,"949368e54cf9627e7efb169359b4efbc371a05f72db30a0065d5cb939d579fac","tk"),
        P("mn",36715471,"4ad0c074a4996f2e7de27a96504b5967fb53dc218b1c701c7c7b34d87f50f295",41184009,"499b413f1e53cedb90c535c62ed024622130e67bfe0762fcf4b8a075b583d32d","mn"),
        P("tt-ba",37754681,"3417ec872ce7cd9fff0935534a01d788d05b66d5c3e1b6c84f2b46d020442052",42248672,"ec7282b816c9a8f2086b3ca97ee88a585f14b576c27fed3679b79039700b326c","tt ba"),
        P("ka-hy",36813389,"28977ea8f4dae34968e1bc8f717dc8c34773fdbad97e5991c4fa369e22e5d73b",41183471,"597b4283e5d0656afa6442e6e01d080370b4706e089fc518c429cc75a971d2df","ka hy")];
    internal static readonly Model[] Packs=packs.Select(p=>p.Pack).ToArray();

    // How a language with several codes can be written or spoken.
    static readonly Dictionary<string,string> kinds=new(StringComparer.OrdinalIgnoreCase){
        ["hi"]="English words in English letters",["hi-Deva"]="All in Hindi script",["mr"]="English words in English letters",["mr-Deva"]="All in Marathi script",
        ["no-Bokmål"]="Bokmål",["no-Nynorsk"]="Nynorsk",["sr"]="Cyrillic",["sr-Latn"]="Latin",["zh-Hans"]="Simplified",["zh-Hant"]="Traditional",
        ["ja"]="Kanji and kana",["ja-Hira"]="Hiragana",["ja-Kana"]="Katakana",["ku-Kurmanji"]="Kurmanji",["ku-Sorani"]="Sorani",
        ["uz-Latn"]="Latin",["uz-Latin-Russian"]="Latin, Russian words in Cyrillic",["uz-Cyrl"]="Cyrillic",
        ["ar"]="Standard",["ar-EG"]="Egyptian",["ar-Levantine"]="Levantine",["ar-Gulf"]="Gulf",["ar-IQ"]="Iraqi",["ar-MA"]="Moroccan",["ar-DZ"]="Algerian",
        ["ar-TN"]="Tunisian",["ar-LY"]="Libyan",["ar-SD"]="Sudanese",["ar-YE"]="Yemeni",["ar-MR"]="Mauritanian"};
    internal static string Kind(string code)=>kinds.GetValueOrDefault(code,"");

    internal static string Base(string code)=>code.Split('-')[0];
    internal static Tongue? Of(string code)=>All.FirstOrDefault(t=>t.Code==Base(code));
    static (Model Pack,string[] Codes) Row(string code)=>packs.First(p=>p.Codes.Any(c=>Base(c)==Base(code)));
    internal static Model Pack(string code)=>Row(code).Pack;
    internal static string[] Variants(string code)=>Row(code).Codes.Where(c=>Base(c)==Base(code)).ToArray();
    internal static Tongue[] In(Model pack)=>packs.First(p=>p.Pack==pack).Codes.Select(c=>Of(c)!).Distinct().ToArray();
    internal static bool Known(string code)=>packs.Any(p=>p.Codes.Contains(code));

    // The languages the person speaks, most likely first, as exact codes. Only those whose file is on this PC.
    const string Key="tinyasr-languages";
    internal static string[] Chosen(Store s)=>s.Get(Key).Split(',').Where(c=>Known(c) && Pack(c).Ready).DistinctBy(Base).ToArray();
    // What to listen for. A file without any choice, which should not happen, still gives its first language.
    internal static string[] Spoken(Store s)=>Chosen(s) is {Length:>0} some?some:Packs.Where(p=>p.Ready).Select(p=>Variants(In(p)[0].Code)[0]).ToArray();
    internal static void Choose(Store s,string code,bool on){
        var now=s.Get(Key).Split(',').Where(Known).ToList();int at=now.FindIndex(c=>Base(c)==Base(code));
        if(!on){if(at>=0)now.RemoveAt(at);}
        else if(at>=0)now[at]=code;
        else now.Add(code);
        s.Put(Key,string.Join(',',now));
    }
    // After a file is deleted its languages are no longer spoken.
    internal static void Forget(Store s,Model pack){foreach(var t in In(pack))Choose(s,t.Code,false);}
    internal static string List(IEnumerable<string> names){
        var all=names.ToArray();
        return all.Length<2?string.Concat(all):string.Join(", ",all[..^1])+" and "+all[^1];
    }
    internal static string Names(IEnumerable<string> codes)=>List(codes.Select(c=>Of(c)!.Name));

    // The language of Windows and the keyboards come first, then the languages of the person's country, then the rest by name.
    internal static Tongue[] Likely(IEnumerable<string> own,string region){
        IEnumerable<string> country=[];
        try{country=CultureInfo.GetCultures(CultureTypes.SpecificCultures).Where(c=>c.Name.EndsWith("-"+region,StringComparison.OrdinalIgnoreCase)).Select(c=>c.TwoLetterISOLanguageName);}catch{}
        if(region.Length!=2)country=[];
        var near=country.ToHashSet();
        string[] wanted=[..own.Select(o=>Base(o.ToLowerInvariant())).Select(o=>o is "nb" or "nn"?"no":o),..All.Where(t=>near.Contains(t.Code)).Select(t=>t.Code)];
        return wanted.Distinct().Select(Of).OfType<Tongue>().ToArray();
    }
    internal static bool Matches(Tongue t,string typed){
        typed=typed.Trim();
        // Accents don't matter. Comparing plainly also finds हिन in हिन्दी, where Windows wants the whole joined letter.
        static string Plain(string x)=>string.Concat(x.Normalize(System.Text.NormalizationForm.FormD).Where(c=>c is <'\u0300' or >'\u036f')).ToLowerInvariant();
        static bool Has(string all,string part)=>Plain(all).Contains(Plain(part),StringComparison.Ordinal);
        return typed=="" || Has(t.Name,typed) || Has(t.Own,typed) || t.Code.Equals(typed,StringComparison.OrdinalIgnoreCase);
    }

    internal static void Check(Store s){
        static void Need(bool ok,string what){if(!ok)throw new Exception("Languages: "+what);}
        var codes=packs.SelectMany(p=>p.Codes).ToArray();
        Need(codes.Distinct().Count()==codes.Length && packs.Length==37 && All.Length==73 && All.Select(t=>t.Code).Distinct().Count()==All.Length,"list");
        Need(All.All(t=>codes.Any(c=>Base(c)==t.Code)) && codes.All(c=>Of(c)!=null),"names");
        Need(All.All(t=>Variants(t.Code).Length==1 || Variants(t.Code).All(c=>Kind(c)!="")),"kinds");
        Need(Packs.All(p=>p.Parts is [{Packed:>20_000_000,Size:>30_000_000} a] && Convert.FromHexString(a.Hash).Length==32 && Convert.FromHexString(a.PackedHash).Length==32 && a.From=="models/"+a.File+".gz"),"files");
        Need(Pack("mr")==Pack("hi") && Pack("hi-Deva")==Pack("hi") && Pack("en")!=Pack("hi") && Pack("ta")==Pack("te") && In(Pack("hi")).Select(t=>t.Name).SequenceEqual(["Hindi","Marathi","Urdu"]),"shared files");
        Need(Matches(Of("no")!,"norsk") && Matches(Of("hi")!,"ह") && Matches(Of("hi")!,"हिन") && Matches(Of("pt")!,"portugues") && !Matches(Of("hi")!,"tamil"),"search");
        var india=Likely(["en-IN"],"IN").Select(t=>t.Code).ToArray();
        Need(india[0]=="en" && india.Contains("hi") && india.Contains("mr") && india.Contains("ta") && !india.Contains("fr") && Likely(["nb-NO"],"")[0].Code=="no","likely");
        string[] before=Model.Pretend;
        try{
            Model.Pretend=[Pack("hi").Id];
            s.Put(Key,"");Need(Chosen(s).Length==0 && Spoken(s) is ["hi"],"a file without a choice");
            Choose(s,"hi",true);Choose(s,"en",true);Choose(s,"mr",true);
            Need(Chosen(s).SequenceEqual(["hi","mr"]),"only what is on this PC");
            Choose(s,"hi-Deva",true);Need(Chosen(s).SequenceEqual(["hi-Deva","mr"]),"another way to write it");
            Choose(s,"hi",false);Need(Chosen(s).SequenceEqual(["mr"]) && Spoken(s).SequenceEqual(["mr"]),"switched off");
            Forget(s,Pack("hi"));Need(s.Get(Key)=="en","forgotten");
            s.Put(Key,"xx,hi");Need(Chosen(s).SequenceEqual(["hi"]) && Names(["hi","en","mr"])=="Hindi, English and Marathi","unknown codes");
        }finally{Model.Pretend=before;s.Put(Key,"");}
    }
}
