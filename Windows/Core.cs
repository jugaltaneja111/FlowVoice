using System;
using System.IO;
using System.Net.Http;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;
using System.Security.Cryptography;
using System.Threading;
using System.Threading.Tasks;
using System.Linq;
using System.Collections.Generic;
using Microsoft.Data.Sqlite;

namespace FlowVoice;
sealed record SpeechOptions(string Region,string Model,string Language) {
    internal static readonly string[] Regions=["Global","India","US","EU","Singapore"];
    internal string Host=>Region switch {
        "India"=>"api.in.residency.elevenlabs.io","US"=>"api.us.elevenlabs.io",
        "EU"=>"api.eu.residency.elevenlabs.io","Singapore"=>"api.sg.residency.elevenlabs.io",
        _=>"api.elevenlabs.io"
    };
    internal static SpeechOptions Read(Store s)=>new(s.Get("region","Global"),s.Get("scribe","scribe_v3"),s.Get("language"));
}

sealed record Word(double Start,double End,string Text);
sealed record Segment(double Start,double End,string Text,Word[]? Words=null);
sealed record Heard(string Text,Segment[] Segments);

static class Core {
    // Correct spellings from the dictionary, offered to the speech engine as hints.
    // Over 100 terms ElevenLabs applies a minimum charge per request.
    internal static string[] Terms(string dictionary)=>dictionary.Split('\n')
        .Select(line=>line.Split('=',2,StringSplitOptions.TrimEntries)).Where(pair=>pair.Length==2).Select(pair=>pair[1])
        .Where(t=>t.Length is >1 and <=50 && t.IndexOfAny(['<','>','{','}','[',']','\\'])<0 && t.Split(' ',StringSplitOptions.RemoveEmptyEntries).Length<=5)
        .Distinct(StringComparer.OrdinalIgnoreCase).Take(100).ToArray();
    internal static readonly string[] Modes = ["Natural","Professional","Concise","Email","WhatsApp","Hinglish","Verbatim"];
    // Casual styles are offered per app only. The iPhone app does not have them as a default style.
    internal static readonly string[] Styles=[..Modes,"Casual","Very casual"];
    internal static readonly (string Key,string Label,string Apps)[] Groups=[
        ("@personal","Personal messages","WhatsApp, Telegram, Signal, Messenger, Instagram and Discord"),
        ("@work","Work messages","Slack, Microsoft Teams and Google Chat"),
        ("@email","Email","Outlook, Gmail, Thunderbird and other mail apps")];
    // Which group an app belongs to. In a browser the page title decides.
    internal static string Group(string app,string title){
        app=app.ToLowerInvariant();
        if(app.StartsWith("whatsapp") || app is "telegram" or "signal" or "messenger" or "instagram" or "discord")return "@personal";
        if(app is "slack" or "ms-teams" or "teams")return "@work";
        if(app is "outlook" or "olk" or "hxoutlook" or "thunderbird" or "mailspring" or "superhuman")return "@email";
        if(app is not ("chrome" or "msedge" or "brave" or "firefox" or "vivaldi" or "opera"))return "";
        title=Regex.Replace(title,@"^\(\d+\+?\)\s*| and \d+ more pages?","");
        foreach(string part in Regex.Split(title,@"\s+[-–—|]\s+|^\S\s(?=Discord)"))
            switch(part.Trim().ToLowerInvariant()){
                case "whatsapp" or "whatsapp web" or "telegram" or "telegram web" or "messenger" or "instagram" or "discord":return "@personal";
                case "slack" or "microsoft teams" or "google chat":return "@work";
                case "gmail" or "outlook" or "proton mail" or "yahoo mail" or "zoho mail" or "superhuman":return "@email";
            }
        return "";
    }
    static string Relax(string text,string mode,string dictionary){
        text=Regex.Replace(text,@"(?<![.…])[.।]\s*$","");
        if(mode!="Very casual")return text;
        var kept=dictionary.Split('\n').Where(x=>x.Contains('=')).Select(x=>x[(x.IndexOf('=')+1)..].Trim()).ToArray();
        return Regex.Replace(text,@"(?:^|(?<=[.?!]\s+)|(?<=\n))[A-Z][a-z]+\b(?!')",m=>
            m.Value=="I" || kept.Any(k=>string.CompareOrdinal(text,m.Index,k,0,k.Length)==0 && k.Length>=m.Length)?m.Value:m.Value.ToLowerInvariant());
    }
    internal static string Tone(string text,string mode,string dictionary)=>mode is "Casual" or "Very casual"?Relax(text,mode,dictionary):text;
    internal static string Meeting(string app,string title) {
        app=app.ToLowerInvariant(); title=title.ToLowerInvariant();
        if ((app is "ms-teams" or "teams") && (title.Contains("meeting join") || title.Contains("join meeting") || title.Contains("pre-join"))) return "Teams";
        if (app=="zoom" && title.Contains("join meeting")) return "Zoom";
        if ((app is "chrome" or "msedge" or "brave" or "firefox") && title.StartsWith("meet - ")) return "Google Meet";
        return "";
    }
    internal static string Format(string input,string mode,string dictionary,string snippets) {
        if(mode=="Verbatim") return input;
        var text=input.Trim();
        foreach(var block in new[]{dictionary,snippets})
            foreach(var line in block.Split('\n')) {
                var pair=line.Split('=',2,StringSplitOptions.TrimEntries);
                if(pair.Length==2 && pair[0].Length>0 && pair[1].Length>0)
                    text=Regex.Replace(text,@"(?<![\w\p{M}])"+Regex.Escape(pair[0])+@"(?![\w\p{M}])",_=>pair[1].Replace('␤','\n'),RegexOptions.IgnoreCase,TimeSpan.FromSeconds(1));
            }
        if(mode=="Concise") text=Regex.Replace(text,@"(?i)\bin order to\b","to");
        if(mode=="Professional" || mode=="Email") {
            text=Regex.Replace(text,@"(?i)\bcan't\b","cannot");
            text=Regex.Replace(text,@"(?i)\bI'm\b","I am");
        }
        if(mode=="Email" && !Regex.IsMatch(text,@"(?i)^(hello|hi|dear)\b")) text="Hello,\n\n"+text;
        if(mode=="WhatsApp") text=text.Replace("\n"," ");
        return Tone(text,mode,dictionary);
    }
    // A rule for the app itself wins over the choice for its group.
    internal static string Style(string app,string title,string rules,string fallback)=>Style(app,rules,Style(Group(app,title),rules,fallback));
    internal static string Style(string app,string rules,string fallback) {
        foreach(var line in rules.Split('\n')) {
            var pair=line.Split('=',2,StringSplitOptions.TrimEntries);
            if(pair.Length==2 && app.Length>0 && pair[0].Equals(app,StringComparison.OrdinalIgnoreCase))
                foreach(string mode in Styles) if(mode.Equals(pair[1],StringComparison.OrdinalIgnoreCase)) return mode;
        }
        return fallback;
    }
    static readonly HttpClient client=new(new HttpClientHandler{AllowAutoRedirect=false}){Timeout=TimeSpan.FromSeconds(120)};
    internal static async Task<Heard> Transcribe(byte[] audio,string key,SpeechOptions speech,string[] terms,CancellationToken token) {
        using var body=new MultipartFormDataContent();
        body.Add(new StringContent(speech.Model),"model_id");
        // Notes such as [laughs] are not something anyone said.
        body.Add(new StringContent("false"),"tag_audio_events");
        if(speech.Language!="")body.Add(new StringContent(speech.Language),"language_code");
        foreach(string term in terms)body.Add(new StringContent(term),"keyterms");
        var file=new ByteArrayContent(audio);
        file.Headers.ContentType=new("audio/wav");
        body.Add(file,"file","clip.wav");
        using var request=new HttpRequestMessage(HttpMethod.Post,"https://"+speech.Host+"/v1/speech-to-text"){Content=body};
        request.Headers.Add("xi-api-key",key);
        using var result=await client.SendAsync(request,token);
        if(!result.IsSuccessStatusCode) throw new InvalidOperationException($"ElevenLabs returned {(int)result.StatusCode}. Check your Global key and Scribe access.");
        using var doc=JsonDocument.Parse(await result.Content.ReadAsStringAsync(token));
        return Read(doc.RootElement);
    }
    // Joins timed words into sentences or phrases, split at pauses.
    internal static Segment[] Group(IEnumerable<(double Start,double End,string Text)> words) {
        var result=new List<Segment>();
        var text=new StringBuilder();double start=0,end=0;
        var whole=new List<Word>();bool gap=true;
        void Close(){
            string t=text.ToString().Trim();
            if(t!="")result.Add(new(start,end,t,whole.ToArray()));
            text.Clear();whole.Clear();gap=true;
        }
        foreach(var w in words) {
            bool blank=string.IsNullOrWhiteSpace(w.Text);
            if(text.Length>0 && !blank && (w.Start-end>.8 || (Regex.IsMatch(text.ToString(),@"[.!?।]\s*$") && w.Start-end>.25)))Close();
            if(text.Length==0){if(blank)continue;start=w.Start;}
            text.Append(w.Text);
            if(blank){gap=true;continue;}
            end=Math.Max(start,w.End);
            // Engines give words, or parts of words. A space starts the next word.
            if(gap || char.IsWhiteSpace(w.Text[0]) || whole.Count==0)whole.Add(new(w.Start,Math.Max(w.Start,w.End),w.Text.Trim()));
            else whole[^1]=whole[^1] with{End=Math.Max(whole[^1].End,w.End),Text=whole[^1].Text+w.Text.TrimEnd()};
            gap=char.IsWhiteSpace(w.Text[^1]);
        }
        Close();
        return result.ToArray();
    }
    internal static Heard Read(JsonElement root) {
        string text=root.GetProperty("text").GetString()?.Trim()??"";
        var words=new List<(double,double,string)>();
        if(root.TryGetProperty("words",out var list) && list.ValueKind==JsonValueKind.Array)
            foreach(var w in list.EnumerateArray())
                if(w.TryGetProperty("start",out var a) && w.TryGetProperty("end",out var b) &&
                   a.ValueKind==JsonValueKind.Number && b.ValueKind==JsonValueKind.Number)
                    words.Add((a.GetDouble(),b.GetDouble(),w.GetProperty("text").GetString()??""));
        return new(text,Group(words));
    }
}
sealed partial class Store : IDisposable {
    readonly SqliteConnection db;
    // Counts changes the account may need to know about.
    internal long Version{get;private set;}
    static bool Private(string key)=>key.StartsWith("sync-",StringComparison.Ordinal) || key is "supabase-session-v1" or "workspace-owner";
    internal Store(bool test=false,string? fixture=null) {
        var dir=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"FlowVoice");
        if(!test) Directory.CreateDirectory(dir);
        db=new(new SqliteConnectionStringBuilder{Pooling=!test,DataSource=test?(fixture??":memory:"):Path.Combine(dir,"desktop.db")}.ToString());
        db.Open();
        using var cmd=db.CreateCommand();
        cmd.CommandText="CREATE TABLE IF NOT EXISTS meeting(id INTEGER PRIMARY KEY,pcm BLOB NOT NULL); CREATE TABLE IF NOT EXISTS audio(k TEXT NOT NULL,n INTEGER NOT NULL,v BLOB NOT NULL,PRIMARY KEY(k,n)); CREATE TABLE IF NOT EXISTS data(k TEXT PRIMARY KEY,v BLOB NOT NULL)";
        cmd.ExecuteNonQuery();
    }
    internal void Put(string key,string value,SqliteTransaction? tx=null) {
        using var cmd=db.CreateCommand();
        cmd.Transaction=tx;
        cmd.CommandText="INSERT OR REPLACE INTO data VALUES($k,$v)";
        cmd.Parameters.AddWithValue("$k",key);
        cmd.Parameters.AddWithValue("$v",ProtectedData.Protect(Encoding.UTF8.GetBytes(value),null,DataProtectionScope.CurrentUser));
        cmd.ExecuteNonQuery();
        if(!Private(key))Version++;
    }
    internal string Get(string key,string fallback="") {
        using var cmd=db.CreateCommand();
        cmd.CommandText="SELECT v FROM data WHERE k=$k";
        cmd.Parameters.AddWithValue("$k",key);
        return cmd.ExecuteScalar() is byte[] bytes?Encoding.UTF8.GetString(ProtectedData.Unprotect(bytes,null,DataProtectionScope.CurrentUser)):fallback;
    }
    internal string[] Entries(bool scratch=false) {
        using var cmd=db.CreateCommand();
        cmd.CommandText="SELECT k FROM data WHERE k LIKE $prefix ORDER BY k DESC";
        cmd.Parameters.AddWithValue("$prefix",scratch?"scratch-%":"entry-%");
        using var rows=cmd.ExecuteReader();
        var ids=new System.Collections.Generic.List<string>();
        while(rows.Read()) ids.Add(rows.GetString(0));
        return ids.ToArray();
    }
    internal string SaveText(string text,string? original,string style,bool scratch,string? existing=null,double seconds=0) {
        string id=existing??((scratch?"scratch-":"entry-")+DateTime.UtcNow.Ticks+"-"+Guid.NewGuid().ToString("N")+"-dict");
        using var tx=db.BeginTransaction();
        Put(id,text,tx);
        if(original!=null && existing==null)Put("raw:"+id,original,tx);
        if(seconds>=.1)Put("seconds:"+id,seconds.ToString("0.0",System.Globalization.CultureInfo.InvariantCulture),tx);
        Put("style:"+id,style,tx);
        Put("modified:"+id,DateTimeOffset.UtcNow.ToString("O"),tx);
        tx.Commit();
        return id;
    }
    internal void Remove(string id) {
        if(!id.StartsWith("entry-",StringComparison.Ordinal) && !id.StartsWith("scratch-",StringComparison.Ordinal))return;
        using var cmd=db.CreateCommand();
        cmd.CommandText="DELETE FROM data WHERE k IN ($k,'raw:'||$k,'style:'||$k,'modified:'||$k,'seconds:'||$k,'detail:'||$k); DELETE FROM audio WHERE k=$k";
        cmd.Parameters.AddWithValue("$k",id);
        cmd.ExecuteNonQuery();
        Version++;
    }
    public void Dispose()=>db.Dispose();
}
