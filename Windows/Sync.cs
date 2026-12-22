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
    static readonly Dictionary<string,string> keys=new(){["key/elevenlabs"]="key",["key/openai"]="OpenAIKey",["key/groq"]="GroqKey"};
    static readonly Dictionary<string,(string Name,string Default)> settings=new(){
        ["set/style"]=("mode","Natural"),["set/instructions"]=("instructions",""),["set/region"]=("region","Global"),["set/model"]=("scribe","scribe_v3"),
        ["set/openaimodel"]=("OpenAIModel","gpt-5-mini"),["set/groqmodel"]=("GroqModel","llama-3.3-70b-versatile"),
        ["set/fillers"]=("fillers","no"),["set/commands"]=("commands","no"),["set/englishletters"]=("roman","no"),["set/appstyles"]=("Style","")};
    static readonly long epoch=DateTime.UnixEpoch.Ticks;
    Dictionary<string,string> entries=[];   // account id to local key

    public long Version=>store.Version;
    public string Kinds=>"key set dict snip note"+(store.Get("save","yes")=="yes"?" hist meet":"");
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
            items[id]=fields;
        }
        return items;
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
        if(Value(f,"raw")!="")store.Put("raw:"+key,Value(f,"raw"));
        if(kind!="meet")store.Put("style:"+key,Core.Modes.Contains(Value(f,"style"))?Value(f,"style"):"Natural");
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
        string typed=db.SaveText("Kal aana","कल आना","Hinglish",false),scratch=db.SaveText("idea",null,"Natural",true);
        var items=side.Read(None);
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
        db.Put("save","no");Need(!side.Read(None).Keys.Any(k=>k.StartsWith("hist/") || k.StartsWith("meet/")),"history switched off");
        version=db.Version;db.Put("sync-state","{}");Need(db.Version==version,"own record counted");
        foreach(var key in new[]{old,typed,scratch})db.Remove(key);
        foreach(var key in new[]{"Dictionary","Snippets","key","sync-state"})db.Put(key,"");db.Put("mode","Natural");db.Put("save","yes");
    }
}

sealed partial class Program {
    readonly RestCloud rest=new();SyncEngine? engine;CancellationToken syncStop;
    bool needCode,showCode;int missing;
    DateTime nextSync=DateTime.MinValue;long sentVersion=-1;
    bool Linked=>store.Get("sync-code")!="";
    void Forget(){store.Put("sync-code","");store.Put("sync-state","");engine=null;missing=0;showCode=false;}
    void Link(string code,long vault){
        store.Put("sync-state",JsonSerializer.Serialize(new SyncState{Vault=vault}));store.Put("sync-code",code);
        engine=null;needCode=false;missing=0;
    }
    // Wait while something is open that would overwrite what sync brings in.
    async Task SafeToApply(CancellationToken ct){
        while(editing || busy || (page=="Settings" && settingsTab!="Account" && main.IsVisible) || (page=="Style" && main.IsVisible))await Task.Delay(300,ct);
        if(exiting)throw new OperationCanceledException();
    }
    async Task Exchange(RestCloud cloud,CancellationToken ct,bool allowManyDeletions=false){
        syncStop=ct;
        if(engine==null){
            var cipher=new SyncCipher(store.Get("sync-code"),saved!.Owner);
            engine=new SyncEngine(cloud,new WindowsSide(store,cipher,()=>SafeToApply(syncStop)),cipher,JsonSerializer.Deserialize<SyncState>(store.Get("sync-state","{}"))!);
        }
        bool changed=await engine.Run(ct,allowManyDeletions);
        missing=0;sentVersion=store.Version;
        syncMessage="Up to date · "+DateTime.Now.ToString("HH:mm");
        if(changed && !exiting && page is "Home" or "Notetaker" or "Scratchpad" or "Dictionary" or "Snippets")Render();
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
            if(!exiting)Forget();needCode=!e.Empty;
            syncMessage=e.Empty?"The account copy was deleted on another device. Data on this PC is unchanged. Turn on sync to start again.":"Sync was restarted on another device. Enter the new recovery code.";
        }
        catch(SyncManyDeletions e){missing=e.Count;syncMessage=e.Count+" items are missing on this PC. Choose what to do before sync continues.";}
        catch(CryptographicException){engine=null;syncMessage="Some account data could not be read with this recovery code. Nothing was changed.";nextSync=DateTime.UtcNow.AddMinutes(10);}
        catch(UnauthorizedAccessException){syncMessage="Session ended. Sign in again to sync.";}
        catch(Exception e){
            if(!exiting && e is HttpRequestException{StatusCode:HttpStatusCode.Unauthorized} && saved!=null)saved=saved with{Until=0};
            engine=null;syncMessage="Sync could not finish. Your data is safe on this PC and FlowVoice will try again.";nextSync=DateTime.UtcNow.AddMinutes(3);
        }
        finally{syncing=false;if(!exiting && page=="Settings" && settingsTab=="Account")Render();}
    }
    void AutoSync(){
        if(syncing || !SignedIn || missing>0 || DateTime.UtcNow<nextSync && (sentVersion==store.Version || DateTime.UtcNow<nextSync.AddSeconds(-55)) || !Linked)return;
        Cloudwork("",true,(cloud,ct)=>Exchange(cloud,ct));
    }
    void SyncNow()=>Cloudwork("Syncing…",false,(cloud,ct)=>Exchange(cloud,ct));
    // The first device creates the recovery code. Later devices ask for it once.
    void StartSync()=>Cloudwork("Checking your account…",false,async (cloud,ct)=>{
        if(await cloud.Vault(ct)!=null){needCode=true;syncMessage="Your account already has data. Enter the recovery code from your other device.";return;}
        string code=SyncCipher.NewCode();
        var cipher=new SyncCipher(code,saved!.Owner);
        var made=await cloud.Push([new(SyncEngine.VaultId,cipher.Seal(SyncEngine.VaultId,new Dictionary<string,string>{["check"]="flowvoice"}),false,0)],ct);
        if(made[SyncEngine.VaultId] is not {} rev){needCode=true;syncMessage="Another device just turned on sync. Enter its recovery code.";return;}
        Link(code,rev);showCode=true;Render();
        await Exchange(cloud,ct);
    });
    void JoinSync(string code)=>Cloudwork("Checking the code…",false,async (cloud,ct)=>{
        if(SyncCipher.Decode(code)==null){syncMessage="Check the code. It has 26 letters and numbers.";return;}
        var vault=await cloud.Vault(ct);
        if(vault==null){needCode=false;syncMessage="Your account is empty. Turn on sync to start.";return;}
        try{new SyncCipher(code,saved!.Owner).Open(vault.Id,vault.Body);}
        catch(CryptographicException){syncMessage="That code does not match this account.";return;}
        Link(SyncCipher.Encode(SyncCipher.Decode(code)!),vault.Rev);
        await Exchange(cloud,ct);
    });
    void WipeAccount(){
        if(MessageBox.Show("Delete everything FlowVoice stored in your account? Data on each device stays. Other devices stop syncing.","FlowVoice",MessageBoxButton.YesNo,MessageBoxImage.Warning,MessageBoxResult.No)!=MessageBoxResult.Yes)return;
        Cloudwork("Deleting…",false,async (cloud,ct)=>{await cloud.Wipe(ct);Forget();needCode=false;syncMessage="Your account copy is deleted. Data on this PC is unchanged.";});
    }
    void SyncPanel(StackPanel box){
        var buttons=new WrapPanel{IsEnabled=!syncing};
        if(needCode){
            var code=Input(box,"RECOVERY CODE","");
            buttons.Children.Add(Btn("Connect this PC",()=>JoinSync(code.Text),true));
            buttons.Children.Add(Btn("I lost my code",WipeAccount));
        }else if(!Linked){
            box.Children.Add(Text("Sync keeps your API keys, settings, dictionary, snippets, history, notes and meeting text the same on every device you sign in to. Everything is encrypted on this PC first, so only your devices can read it. Recordings, the speech engine choice and shortcuts stay on each device. Deleting an item deletes it on all of them.",14,muted));
            buttons.Children.Add(Btn("Turn on sync",StartSync,true));
        }else if(missing>0){
            buttons.Children.Add(Btn("Bring them back",()=>Cloudwork("Restoring…",false,async (cloud,ct)=>{
                if(engine==null)try{await Exchange(cloud,ct);}catch(SyncManyDeletions){}
                engine!.Restore();
                await Exchange(cloud,ct);}),true));
            buttons.Children.Add(Btn("Delete them everywhere",()=>Cloudwork("Syncing…",false,(cloud,ct)=>Exchange(cloud,ct,true))));
        }else{
            if(showCode){
                var code=Input(box,"RECOVERY CODE · SAVE THIS SOMEWHERE SAFE",store.Get("sync-code"));code.IsReadOnly=true;
                box.Children.Add(Text("You need it once on each new device. If you lose it and all your devices, the account copy cannot be opened.",13,muted));
                buttons.Children.Add(Btn("Copy code",()=>Copy(store.Get("sync-code"))));
            }
            buttons.Children.Add(Btn("Sync now",SyncNow,true));
            buttons.Children.Add(Btn(showCode?"Hide code":"Show recovery code",()=>{showCode=!showCode;Render();}));
            buttons.Children.Add(Btn("Stop on this PC",()=>{Forget();syncMessage="Sync is off on this PC. Your data stays here and in your account.";Render();}));
            buttons.Children.Add(Btn("Delete account copy",WipeAccount));
        }
        buttons.Children.Add(Btn("Sign out",()=>{SignOut();Render();}));
        box.Children.Add(buttons);
    }
}
