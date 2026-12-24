using System;
using System.Collections.Generic;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Net.Http.Json;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;

namespace FlowVoice;

sealed partial class Store {
    internal void Together(Action changes){
        void Run(string sql){using var cmd=db.CreateCommand();cmd.CommandText=sql;cmd.ExecuteNonQuery();}
        Run("BEGIN IMMEDIATE");
        try{changes();Run("COMMIT");}catch{Run("ROLLBACK");throw;}
    }
}

sealed class RestCloud : ICloud {
    internal HttpClient http=null!;
    const string Table="/rest/v1/flowvoice_items";
    async Task<CloudRow[]> Rows(string query,CancellationToken ct){
        using var res=await http.GetAsync(Table+"?select=id,body,deleted,rev&"+query,ct);
        res.EnsureSuccessStatusCode();
        using var doc=JsonDocument.Parse(await res.Content.ReadAsStringAsync(ct));
        return doc.RootElement.EnumerateArray().Select(r=>new CloudRow(r.GetProperty("id").GetString()!,r.GetProperty("body").GetString()!,r.GetProperty("deleted").GetBoolean(),r.GetProperty("rev").GetInt64())).ToArray();
    }
    internal async Task<CloudRow?> Key(CancellationToken ct)=>(await Rows("id=eq."+SyncEngine.KeyId,ct)).FirstOrDefault() is {Deleted:false} row?row:null;
    public async Task<CloudRow?> Vault(CancellationToken ct)=>(await Rows("id=eq."+SyncEngine.VaultId,ct)).FirstOrDefault();
    public Task<CloudRow[]> Pull(long after,CancellationToken ct)=>Rows("rev=gt."+after+"&order=rev&limit=100",ct);
    public async Task<Dictionary<string,long?>> Push(CloudChange[] changes,CancellationToken ct){
        using var res=await http.PostAsJsonAsync("/rest/v1/rpc/flowvoice_push",new{items=changes.Select(c=>new{id=c.Id,body=c.Body,deleted=c.Deleted,@base=c.Base})},ct);
        res.EnsureSuccessStatusCode();
        using var doc=JsonDocument.Parse(await res.Content.ReadAsStringAsync(ct));
        return doc.RootElement.EnumerateArray().ToDictionary(r=>r.GetProperty("id").GetString()!,r=>r.GetProperty("rev").ValueKind==JsonValueKind.Number?r.GetProperty("rev").GetInt64():(long?)null);
    }
    internal async Task Wipe(CancellationToken ct){
        using var res=await http.DeleteAsync(Table+"?rev=gt.0",ct);
        res.EnsureSuccessStatusCode();
    }
}

sealed class WindowsSide(Store store,SyncCipher cipher,Func<Task> ready) : ISyncSide {
    // The rules files hold one entry a line, so a line break inside a snippet is stored as this mark.
    internal const char Break='␤';
    static readonly Dictionary<string,string> keys=new(){["key/elevenlabs"]="key",["key/openai"]="OpenAIKey",["key/groq"]="GroqKey",["key/custom"]="CustomKey"};
    static readonly Dictionary<string,(string Name,string Default)> settings=new(){
        ["set/style"]=("mode","Natural"),["set/instructions"]=("instructions",""),["set/region"]=("region","Global"),["set/model"]=("scribe","scribe_v3"),
        ["set/openaimodel"]=("OpenAIModel",CloudText.Default("OpenAI")),["set/groqmodel"]=("GroqModel",CloudText.Default("Groq")),["set/customurl"]=("CustomUrl",""),["set/custommodel"]=("CustomModel",""),
        ["set/fillers"]=("fillers","no"),["set/commands"]=("commands","no"),["set/englishletters"]=("roman","no"),["set/appstyles"]=("Style","")};
    static readonly long epoch=DateTime.UnixEpoch.Ticks;
    Dictionary<string,string> entries=[];   // account id to local key

    public long Version=>store.Version;
    // The first word changes when new settings are added, so an updated PC reads the account again.
    public string Kinds=>"v2 key set dict snip note"+(store.Get("save","yes")=="yes"?" hist meet":"");
    public bool Handles(string id)=>id.Split('/')[0] switch{"key"=>keys.ContainsKey(id),"set"=>settings.ContainsKey(id),var kind=>Kinds.Split(' ').Contains(kind)};
    public Task Ready()=>ready();
    public void Commit(Action changes)=>store.Together(changes);
    public void Save(SyncState state)=>store.Put("sync-state",JsonSerializer.Serialize(state));

    static string Kind(string key)=>key.StartsWith("scratch-",StringComparison.Ordinal)?"note/":key.EndsWith("-note",StringComparison.Ordinal)?"meet/":"hist/";
    static string Id(string key){
        var parts=key.Split('-');
        var id=parts.Length==4 && Guid.TryParseExact(parts[2],"N",out var known)?known:new Guid(SHA256.HashData(Encoding.UTF8.GetBytes(key)).AsSpan(0,16));
        return Kind(key)+id.ToString("D");
    }
    static string Created(string key)=>((long.Parse(key.Split('-')[1])-epoch)/TimeSpan.TicksPerMillisecond).ToString();
    static string[] Lines(string text)=>text.Split('\n',StringSplitOptions.RemoveEmptyEntries);
    static (string Left,string Right)? Rule(string line){
        var pair=line.Split('=',2,StringSplitOptions.TrimEntries);
        return pair.Length==2 && pair[0]!="" && pair[1]!=""?(pair[0],pair[1].Replace(Break,'\n')):null;
    }
    static (string Page,string Left,string Right) Names(string id)=>id.StartsWith("dict/",StringComparison.Ordinal)?("Dictionary","spoken","term"):("Snippets","trigger","text");

    public Dictionary<string,Dictionary<string,string>> Read(Func<string,bool> known){
        var items=new Dictionary<string,Dictionary<string,string>>();
        foreach(var (id,name) in keys)if(store.Get(name) is {Length:>0} v)items[id]=new(){["value"]=v};
        // A setting never changed anywhere is not an item, so a new device never replaces choices made elsewhere.
        foreach(var (id,(name,standard)) in settings)if(store.Get(name,standard) is var v && (v!=standard || known(id)))items[id]=new(){["value"]=v};
        foreach(string kind in new[]{"dict","snip"}){
            var (page,left,right)=Names(kind+"/");
            foreach(var line in Lines(store.Get(page)))if(Rule(line) is {} rule)items.TryAdd(cipher.Name(kind,rule.Left),new(){[left]=rule.Left,[right]=rule.Right});
        }
        entries=[];
        foreach(var key in store.Entries().Concat(store.Entries(true))){
            string id=Id(key);
            if(!Handles(id) || !entries.TryAdd(id,key))continue;
            var fields=new Dictionary<string,string>{["text"]=store.Get(key),["created"]=Created(key)};
            if(!id.StartsWith("meet/",StringComparison.Ordinal)){fields["raw"]=store.Get("raw:"+key);if(id.StartsWith("hist/",StringComparison.Ordinal))fields["style"]=store.Get("style:"+key);}
            if(id.StartsWith("meet/",StringComparison.Ordinal) && store.Get("detail:"+key) is {Length:>0} detail)fields["detail"]=detail;
            // How long the dictation took, for words per minute on iPhone.
            if(id.StartsWith("hist/",StringComparison.Ordinal) && store.Get("seconds:"+key) is {Length:>0} seconds)fields["duration"]=seconds;
            items[id]=fields;
        }
        return items;
    }
    // Before 0.10 this PC kept only the text of meetings from iPhone. The account record already holds the rest.
    internal void Fill(SyncState state){
        Read(None);
        foreach(var (id,seen) in state.Items)
            if(id.StartsWith("meet/",StringComparison.Ordinal) && seen.Fields is {} f && entries.TryGetValue(id,out var key) && store.Get("detail:"+key)=="" && MeetingDetail.Read(Value(f,"detail"))!=null)
                store.Put("detail:"+key,Value(f,"detail"));
    }
    static string Value(Dictionary<string,string> f,string name)=>f.GetValueOrDefault(name,"");
    public void Apply(string id,Dictionary<string,string>? f){
        string kind=id.Split('/')[0];
        if(keys.TryGetValue(id,out var secret)){store.Put(secret,f==null?"":Value(f,"value"));return;}
        if(settings.TryGetValue(id,out var setting)){
            string value=f==null?setting.Default:Value(f,"value");
            if((id=="set/style" && !Core.Modes.Contains(value)) || (id=="set/region" && !SpeechOptions.Regions.Contains(value)))return;
            store.Put(setting.Name,value);return;
        }
        if(kind is "dict" or "snip"){
            var (page,left,right)=Names(id);
            string? line=null;
            if(f!=null){
                string from=Value(f,left).Trim(),to=Value(f,right).Trim().Replace("\r\n","\n").Replace('\n',Break);
                if(from=="" || to=="" || from.IndexOfAny(['=','\n','\r'])>=0 || cipher.Name(kind,from)!=id)return;
                line=from+"="+to;
            }
            var lines=Lines(store.Get(page)).ToList();
            int at=lines.FindIndex(x=>Rule(x) is {} r && cipher.Name(kind,r.Left)==id);
            if(line==null)lines.RemoveAll(x=>Rule(x) is {} r && cipher.Name(kind,r.Left)==id);
            else if(at<0)lines.Add(line);else lines[at]=line;
            store.Put(page,string.Join("\n",lines));return;
        }
        if(kind is not ("hist" or "note" or "meet"))return;
        entries.TryGetValue(id,out var key);
        if(f==null){if(key!=null)store.Remove(key);return;}
        if(Value(f,"text")=="" || !Guid.TryParse(id[(id.IndexOf('/')+1)..],out var guid))return;
        if(key==null){
            if(!long.TryParse(Value(f,"created"),out long ms) || ms<0 || ms>4102444800000)ms=DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();
            key=(kind=="note"?"scratch-":"entry-")+(epoch+ms*TimeSpan.TicksPerMillisecond)+"-"+guid.ToString("N")+(kind=="meet"?"-note":"-dict");
            entries[id]=key;
        }
        store.Put(key,Value(f,"text"));
        if(kind=="meet" && MeetingDetail.Read(Value(f,"detail"))!=null)store.Put("detail:"+key,Value(f,"detail"));
        if(Value(f,"raw")!="")store.Put("raw:"+key,Value(f,"raw"));
        if(kind=="hist" && double.TryParse(Value(f,"duration"),System.Globalization.NumberStyles.Float,System.Globalization.CultureInfo.InvariantCulture,out double seconds) && double.IsFinite(seconds) && seconds>0)store.Put("seconds:"+key,Value(f,"duration"));
        if(kind!="meet")store.Put("style:"+key,Core.Styles.Contains(Value(f,"style"))?Value(f,"style"):"Natural");
    }
    public void KeepCopy(string id,Dictionary<string,string> f){
        string text=id.Split('/')[0] switch{
            "dict"=>"Dictionary entry replaced by another device: "+Value(f,"spoken")+" = "+Value(f,"term"),
            "snip"=>"Snippet replaced by another device: "+Value(f,"trigger")+" = "+Value(f,"text"),
            "hist" or "note" or "meet"=>Value(f,"text"),_=>""};
        if(text!="")store.Put("scratch-"+DateTime.UtcNow.Ticks+"-"+Guid.NewGuid().ToString("N")+"-dict",text);
    }

    static bool None(string id)=>false;
    internal static void Check(Store db){
        var cipher=new SyncCipher(SyncCipher.NewCode(),Guid.NewGuid().ToString());
        var side=new WindowsSide(db,cipher,()=>Task.CompletedTask);
        void Need(bool ok,string what){if(!ok)throw new Exception("Sync storage: "+what);}
        db.Put("Dictionary","kal=Kal\nudin = UDIN\nbroken");db.Put("Snippets","br=Best regards");db.Put("key","secret");db.Put("mode","Email");
        string old="entry-"+DateTime.UtcNow.Ticks+"-note";db.Put(old,"Me: hello");
        string typed=db.SaveText("Kal aana","कल आना","Hinglish",false,seconds:12.46),scratch=db.SaveText("idea",null,"Natural",true);
        var items=side.Read(None);
        Need(items.Values.Single(x=>x.ContainsKey("duration"))["duration"]=="12.5","length");
        Need(items.Count==8,"count "+items.Count);
        Need(items[cipher.Name("dict","UDIN")]["term"]=="UDIN" && items["key/elevenlabs"]["value"]=="secret" && items["set/style"]["value"]=="Email" && !items.ContainsKey("set/region"),"values");
        Need(side.Read(id=>id=="set/region")["set/region"]["value"]=="Global","setting back to default");
        // Moving everything to an empty PC gives the same items, ids and dates.
        using var other=new Store(true);var copy=new WindowsSide(other,cipher,()=>Task.CompletedTask);copy.Read(None);
        copy.Commit(()=>{foreach(var (id,f) in items)copy.Apply(id,f);});
        string View(Dictionary<string,Dictionary<string,string>> d)=>JsonSerializer.Serialize(d.OrderBy(x=>x.Key,StringComparer.Ordinal).Select(x=>new{x.Key,V=x.Value.OrderBy(v=>v.Key,StringComparer.Ordinal)}));
        Need(View(copy.Read(None))==View(items),"round trip");
        copy.Apply(cipher.Name("snip","sign"),new(){["trigger"]="sign",["text"]="Regards\nJ"});
        Need(other.Get("Snippets")=="br=Best regards\nsign=Regards"+Break+"J" && Core.Format("sign","Natural","",other.Get("Snippets"))=="Regards\nJ" && copy.Read(None)[cipher.Name("snip","sign")]["text"]=="Regards\nJ","line breaks");
        long version=other.Version;
        try{copy.Commit(()=>{foreach(var id in items.Keys)copy.Apply(id,null);throw new InvalidOperationException();});}catch(InvalidOperationException){}
        Need(copy.Read(None).Count==9 && other.Version>version,"rollback");
        foreach(var id in copy.Read(None).Keys)copy.Apply(id,null);
        Need(copy.Read(None).Count==0 && other.Get("key")=="" && other.Get("mode")=="Natural","delete");
        // A meeting from iPhone, first stored by an earlier version as text only, then edited here.
        string meet="meet/"+Guid.NewGuid().ToString("D"),full=new MeetingDetail{Title="Plan",Summary="Short",Segments=[new(){Text="Hi"}]}.Json();
        copy.Apply(meet,new(){["text"]="Plan",["created"]="1766000000000"});
        Need(!copy.Read(None)[meet].ContainsKey("detail"),"plain meeting");
        copy.Fill(new(){Items={[meet]=new(){Fields=new(){["text"]="Plan",["detail"]=full}}}});
        Need(copy.Read(None)[meet]["detail"]==full,"meeting details filled in");
        string at=other.Entries().Single();
        other.ChangeMeeting(at,d=>d.Title="Launch");
        Need(copy.Read(None)[meet] is var edited && edited["detail"].Contains("Launch") && edited["text"]=="Launch\n\nShort\n\nSpeaker: Hi","edited meeting");
        copy.Apply(meet,null);Need(other.Get("detail:"+at)=="","deleted meeting");
        db.Put("save","no");Need(!side.Read(None).Keys.Any(k=>k.StartsWith("hist/") || k.StartsWith("meet/")),"history switched off");
        version=db.Version;db.Put("sync-state","{}");Need(db.Version==version,"own record counted");
        foreach(var key in new[]{old,typed,scratch})db.Remove(key);
        foreach(var key in new[]{"Dictionary","Snippets","key","sync-state"})db.Put(key,"");db.Put("mode","Natural");db.Put("save","yes");
    }
}

sealed partial class Program {
    readonly RestCloud rest=new();SyncEngine? engine;CancellationToken syncStop;
    bool noKey,rejoin;int missing;
    DateTime nextSync=DateTime.MinValue;long sentVersion=-1;
    bool Linked=>store.Get("sync-code")!="";
    void Forget(){store.Put("sync-code","");store.Put("sync-state","");store.Put("sync-shared","");engine=null;missing=0;}
    void Link(string code,long vault){
        store.Put("sync-state",JsonSerializer.Serialize(new SyncState{Vault=vault}));store.Put("sync-code",code);
        engine=null;noKey=false;missing=0;
    }
    // Wait while something is open that would overwrite what sync brings in.
    async Task SafeToApply(CancellationToken ct){
        while(editing || busy || (page=="Settings" && settingsTab!="Account" && main.IsVisible) || (page=="Style" && main.IsVisible))await Task.Delay(300,ct);
        if(exiting)throw new OperationCanceledException();
    }
    async Task Exchange(RestCloud cloud,CancellationToken ct,bool allowManyDeletions=false){
        syncStop=ct;
        // Accounts started by 0.7.0 do not hold their key yet.
        if(store.Get("sync-shared")!="yes"){
            if(await cloud.Vault(ct) is {} vault && vault.Rev==JsonSerializer.Deserialize<SyncState>(store.Get("sync-state","{}"))!.Vault && await cloud.Key(ct)==null)
                await cloud.Push([new(SyncEngine.KeyId,store.Get("sync-code"),false,0)],ct);
            store.Put("sync-shared","yes");
        }
        if(engine==null){
            var cipher=new SyncCipher(store.Get("sync-code"),saved!.Owner);
            var state=JsonSerializer.Deserialize<SyncState>(store.Get("sync-state","{}"))!;
            var side=new WindowsSide(store,cipher,()=>SafeToApply(syncStop));side.Fill(state);
            engine=new SyncEngine(cloud,side,cipher,state);
        }
        bool changed=await engine.Run(ct,allowManyDeletions);
        missing=0;sentVersion=store.Version;
        syncMessage="Up to date · "+DateTime.Now.ToString("HH:mm");
        if(changed && !exiting && page is "Home" or "Notetaker" or "Meeting" or "Scratchpad" or "Dictionary" or "Snippets")Render();
    }
    async void Cloudwork(string start,bool quiet,Func<RestCloud,CancellationToken,Task> work){
        if(syncing || !SignedIn)return;
        syncing=true;if(!quiet){syncMessage=start;Render();}
        try{
            using var timeout=new CancellationTokenSource(TimeSpan.FromMinutes(5));
            using var http=await Authorized(timeout.Token);
            rest.http=http;
            await work(rest,timeout.Token);
            nextSync=DateTime.UtcNow.AddMinutes(1);
        }
        catch(SyncReset e){
            if(!exiting)Forget();rejoin=!e.Empty;
            syncMessage=e.Empty?"The account copy was deleted on another device. Data on this PC is unchanged. Turn on sync to start again.":"Sync was restarted on another device. Connecting again…";
        }
        catch(SyncManyDeletions e){missing=e.Count;syncMessage=e.Count+" items are missing on this PC. Choose what to do before sync continues.";}
        catch(CryptographicException){engine=null;syncMessage="Some account data could not be read on this PC. Nothing was changed.";nextSync=DateTime.UtcNow.AddMinutes(10);}
        catch(UnauthorizedAccessException){syncMessage="Session ended. Sign in again to sync.";}
        catch(Exception e){
            if(!exiting && e is HttpRequestException{StatusCode:HttpStatusCode.Unauthorized} && saved!=null)saved=saved with{Until=0};
            engine=null;syncMessage="Sync could not finish. Your data is safe on this PC and FlowVoice will try again.";nextSync=DateTime.UtcNow.AddMinutes(3);
        }
        finally{syncing=false;if(!exiting && page=="Settings" && settingsTab=="Account")Render();}
        if(rejoin && !exiting){rejoin=false;Connect(false);}
    }
    void AutoSync(){
        if(syncing || !SignedIn || missing>0 || DateTime.UtcNow<nextSync && (sentVersion==store.Version || DateTime.UtcNow<nextSync.AddSeconds(-55)) || !Linked)return;
        Cloudwork("",true,(cloud,ct)=>Exchange(cloud,ct));
    }
    void SyncNow()=>Cloudwork("Syncing…",false,(cloud,ct)=>Exchange(cloud,ct));
    // The first device creates the account key. Later devices read it after signing in.
    void StartSync()=>Connect(true);
    void Connect(bool create)=>Cloudwork("Checking your account…",false,async (cloud,ct)=>{
        for(int attempt=0;attempt<2;attempt++){
            if(await cloud.Vault(ct) is {} vault){
                var key=await cloud.Key(ct);
                if(key==null){
                    noKey=true;syncMessage="Your account was set up by an earlier version. Update FlowVoice on the device that already syncs, open it once, then choose Try again here.";return;
                }
                if(SyncCipher.Decode(key.Body)==null)throw new CryptographicException();
                new SyncCipher(key.Body,saved!.Owner).Open(vault.Id,vault.Body);
                Link(key.Body,vault.Rev);
                await Exchange(cloud,ct);return;
            }
            noKey=false;
            if(!create){syncMessage="";return;}
            string code=SyncCipher.NewCode();
            var check=new SyncCipher(code,saved!.Owner).Seal(SyncEngine.VaultId,new Dictionary<string,string>{["check"]="flowvoice"});
            // Saved together, so an account never has data without its key. If another device was first, use its key.
            await cloud.Push([new(SyncEngine.VaultId,check,false,0),new(SyncEngine.KeyId,code,false,0)],ct);
        }
    });
    void WipeAccount(){
        if(!Ask("Delete your account copy?","Everything FlowVoice stored in your account is deleted. Data on each device stays. Other devices stop syncing.","Delete",risky:true))return;
        Cloudwork("Deleting…",false,async (cloud,ct)=>{await cloud.Wipe(ct);Forget();noKey=false;syncMessage="Your account copy is deleted. Data on this PC is unchanged.";});
    }
    void SyncPanel(StackPanel box){
        var buttons=new WrapPanel{IsEnabled=!syncing};
        if(noKey && !Linked){
            buttons.Children.Add(Btn("Try again",StartSync,true));
            buttons.Children.Add(Btn("Delete account copy and start over",WipeAccount));
        }else if(!Linked){
            box.Children.Add(Text("Sync keeps your API keys, settings, dictionary, snippets, history, notes and meeting text the same on every device you sign in to. Everything is encrypted on this PC first, and only your Google sign-in opens it. Recordings, the speech engine choice and shortcuts stay on each device. Deleting an item deletes it on all of them.",14,muted));
            buttons.Children.Add(Btn("Turn on sync",StartSync,true));
        }else if(missing>0){
            buttons.Children.Add(Btn("Bring them back",()=>Cloudwork("Restoring…",false,async (cloud,ct)=>{
                if(engine==null)try{await Exchange(cloud,ct);}catch(SyncManyDeletions){}
                engine!.Restore();
                await Exchange(cloud,ct);}),true));
            buttons.Children.Add(Btn("Delete them everywhere",()=>Cloudwork("Syncing…",false,(cloud,ct)=>Exchange(cloud,ct,true))));
        }else{
            buttons.Children.Add(Btn("Sync now",SyncNow,true));
            buttons.Children.Add(Btn("Stop on this PC",()=>{Forget();syncMessage="Sync is off on this PC. Your data stays here and in your account.";Render();}));
            buttons.Children.Add(Btn("Delete account copy",WipeAccount));
        }
        buttons.Children.Add(Btn("Sign out",()=>{SignOut();Render();}));
        box.Children.Add(buttons);
    }
}
