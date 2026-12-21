using System;
using System.IO;
using System.Net.Http;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;
using System.Security.Cryptography;
using System.Threading;
using System.Threading.Tasks;
using Microsoft.Data.Sqlite;

namespace FlowVoice;
static class Core {
    internal static readonly string[] Modes = ["Natural","Professional","Concise","Email","WhatsApp","Verbatim"];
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
                    text=Regex.Replace(text,@"(?<!\w)"+Regex.Escape(pair[0])+@"(?!\w)",_=>pair[1],RegexOptions.IgnoreCase,TimeSpan.FromSeconds(1));
            }
        if(mode=="Concise") text=Regex.Replace(text,@"(?i)\bin order to\b","to");
        if(mode=="Professional" || mode=="Email") {
            text=Regex.Replace(text,@"(?i)\bcan't\b","cannot");
            text=Regex.Replace(text,@"(?i)\bI'm\b","I am");
        }
        if(mode=="Email" && !Regex.IsMatch(text,@"(?i)^(hello|hi|dear)\b")) text="Hello,\n\n"+text;
        if(mode=="WhatsApp") text=text.Replace("\n"," ");
        return text;
    }
    internal static string Style(string app,string rules,string fallback) {
        foreach(var line in rules.Split('\n')) {
            var pair=line.Split('=',2,StringSplitOptions.TrimEntries);
            if(pair.Length==2 && app.Length>0 && pair[0].Equals(app,StringComparison.OrdinalIgnoreCase))
                foreach(string mode in Modes) if(mode.Equals(pair[1],StringComparison.OrdinalIgnoreCase)) return mode;
        }
        return fallback;
    }
    static readonly HttpClient client=new(new HttpClientHandler{AllowAutoRedirect=false}){Timeout=TimeSpan.FromSeconds(120)};
    internal static async Task<string> Transcribe(byte[] audio,string key,CancellationToken token) {
        using var body=new MultipartFormDataContent();
        body.Add(new StringContent("scribe_v3"),"model_id");
        var file=new ByteArrayContent(audio);
        file.Headers.ContentType=new("audio/wav");
        body.Add(file,"file","clip.wav");
        using var request=new HttpRequestMessage(HttpMethod.Post,"https://api.elevenlabs.io/v1/speech-to-text"){Content=body};
        request.Headers.Add("xi-api-key",key);
        using var result=await client.SendAsync(request,token);
        if(!result.IsSuccessStatusCode) throw new InvalidOperationException($"ElevenLabs returned {(int)result.StatusCode}. Check your Global key and Scribe access.");
        using var doc=JsonDocument.Parse(await result.Content.ReadAsStringAsync(token));
        return doc.RootElement.GetProperty("text").GetString()?.Trim()??"";
    }
}
sealed partial class Store : IDisposable {
    readonly SqliteConnection db;
    internal Store(bool test=false,string? fixture=null) {
        var dir=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"FlowVoice");
        if(!test) Directory.CreateDirectory(dir);
        db=new(new SqliteConnectionStringBuilder{Pooling=!test,DataSource=test?(fixture??":memory:"):Path.Combine(dir,"desktop.db")}.ToString());
        db.Open();
        using var cmd=db.CreateCommand();
        cmd.CommandText="CREATE TABLE IF NOT EXISTS meeting(id INTEGER PRIMARY KEY,pcm BLOB NOT NULL); CREATE TABLE IF NOT EXISTS data(k TEXT PRIMARY KEY,v BLOB NOT NULL)";
        cmd.ExecuteNonQuery();
    }
    internal void Put(string key,string value) {
        using var cmd=db.CreateCommand();
        cmd.CommandText="INSERT OR REPLACE INTO data VALUES($k,$v)";
        cmd.Parameters.AddWithValue("$k",key);
        cmd.Parameters.AddWithValue("$v",ProtectedData.Protect(Encoding.UTF8.GetBytes(value),null,DataProtectionScope.CurrentUser));
        cmd.ExecuteNonQuery();
    }
    internal string Get(string key,string fallback="") {
        using var cmd=db.CreateCommand();
        cmd.CommandText="SELECT v FROM data WHERE k=$k";
        cmd.Parameters.AddWithValue("$k",key);
        return cmd.ExecuteScalar() is byte[] bytes?Encoding.UTF8.GetString(ProtectedData.Unprotect(bytes,null,DataProtectionScope.CurrentUser)):fallback;
    }
    internal string[] Entries() {
        using var cmd=db.CreateCommand();
        cmd.CommandText="SELECT k FROM data WHERE k LIKE 'entry-%' ORDER BY k DESC";
        using var rows=cmd.ExecuteReader();
        var ids=new System.Collections.Generic.List<string>();
        while(rows.Read()) ids.Add(rows.GetString(0));
        return ids.ToArray();
    }
    internal void Remove(string id) {
        using var cmd=db.CreateCommand();
        cmd.CommandText="DELETE FROM data WHERE k=$k AND k LIKE 'entry-%'";
        cmd.Parameters.AddWithValue("$k",id);
        cmd.ExecuteNonQuery();
    }
    public void Dispose()=>db.Dispose();
}
