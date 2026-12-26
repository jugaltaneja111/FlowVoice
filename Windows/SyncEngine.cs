using System;
using System.Collections.Generic;
using System.Linq;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;

namespace FlowVoice;

// Account sync. AccountSync.swift is the same design; both share the test values in Check().
// Items are flat text fields. Each device remembers what it last agreed with the account, so it can
// tell its own edits from edits made elsewhere.

// Everything is encrypted here with a key made from the account code. The code is kept in the account
// (KeyId), readable only after signing in, so signing in is all a new device needs.
sealed class SyncCipher {
    const string Alphabet="0123456789ABCDEFGHJKMNPQRSTVWXYZ";
    readonly byte[] key,names;readonly string owner;
    internal SyncCipher(string code,string account){
        byte[] secret=Decode(code) ?? throw new FormatException();
        owner=account.ToLowerInvariant();
        key=HKDF.DeriveKey(HashAlgorithmName.SHA256,secret,32,Encoding.UTF8.GetBytes("FlowVoice sync v1"),Encoding.UTF8.GetBytes("items:"+owner));
        names=HKDF.DeriveKey(HashAlgorithmName.SHA256,secret,32,Encoding.UTF8.GetBytes("FlowVoice sync v1"),Encoding.UTF8.GetBytes("names:"+owner));
    }
    internal static string NewCode()=>Encode(RandomNumberGenerator.GetBytes(16));
    internal static string Encode(byte[] secret){
        var text=new StringBuilder();int buffer=0,bits=0;
        foreach(byte b in secret){
            buffer=(buffer<<8)|b;bits+=8;
            while(bits>=5){bits-=5;text.Append(Alphabet[(buffer>>bits)&31]);buffer&=(1<<bits)-1;}
        }
        if(bits>0)text.Append(Alphabet[(buffer<<(5-bits))&31]);
        return string.Join("-",text.ToString().Chunk(5).Select(x=>new string(x)));
    }
    internal static byte[]? Decode(string code){
        var result=new List<byte>();int buffer=0,bits=0,count=0;
        foreach(char raw in code.ToUpperInvariant()){
            if(raw=='-' || char.IsWhiteSpace(raw))continue;
            int v=Alphabet.IndexOf(raw switch{'O'=>'0','I' or 'L'=>'1',_=>raw});
            if(v<0)return null;
            count++;buffer=(buffer<<5)|v;bits+=5;
            if(bits>=8){bits-=8;result.Add((byte)(buffer>>bits));buffer&=(1<<bits)-1;}
        }
        return count==26 && result.Count==16 && buffer==0?result.ToArray():null;
    }
    // The same phrase gets the same id on every device, without revealing the phrase.
    internal string Name(string kind,string phrase)=>kind+"/"+System.Convert.ToHexString(
        HMACSHA256.HashData(names,Encoding.UTF8.GetBytes(kind+":"+phrase.Trim().Normalize().ToLowerInvariant())))[..32].ToLowerInvariant();
    byte[] Bound(string id)=>Encoding.UTF8.GetBytes(owner+"\n"+id);
    internal string Seal(string id,IDictionary<string,string> fields){
        var plain=JsonSerializer.SerializeToUtf8Bytes(new SortedDictionary<string,string>(fields,StringComparer.Ordinal));
        var nonce=RandomNumberGenerator.GetBytes(12);var sealedText=new byte[plain.Length];var tag=new byte[16];
        using var aes=new AesGcm(key,16);aes.Encrypt(nonce,plain,sealedText,tag,Bound(id));
        return System.Convert.ToBase64String([..nonce,..sealedText,..tag]);
    }
    internal Dictionary<string,string> Open(string id,string body){
        var data=System.Convert.FromBase64String(body);
        if(data.Length<28)throw new CryptographicException();
        var plain=new byte[data.Length-28];
        using var aes=new AesGcm(key,16);aes.Decrypt(data.AsSpan(0,12),data.AsSpan(12,plain.Length),data.AsSpan(data.Length-16),plain,Bound(id));
        return JsonSerializer.Deserialize<Dictionary<string,string>>(plain) ?? throw new CryptographicException();
    }
}

sealed record CloudRow(string Id,string Body,bool Deleted,long Rev);
sealed record CloudChange(string Id,string Body,bool Deleted,long Base);
interface ICloud {
    Task<CloudRow?> Vault(CancellationToken ct);
    Task<CloudRow[]> Pull(long after,CancellationToken ct);
    Task<Dictionary<string,long?>> Push(CloudChange[] changes,CancellationToken ct);
}
interface ISyncSide {
    long Version{get;}
    string Kinds{get;}
    bool Handles(string id);
    // known tells whether the account already has the item.
    Dictionary<string,Dictionary<string,string>> Read(Func<string,bool> known);
    // Null fields remove the item.
    void Apply(string id,Dictionary<string,string>? fields);
    // The account's version wins. Keep this device's text somewhere the person can find it.
    void KeepCopy(string id,Dictionary<string,string> fields);
    void Commit(Action changes);
    void Save(SyncState state);
    Task Ready();
}
sealed class Seen {
    public long Rev{get;set;}
    public Dictionary<string,string>? Fields{get;set;}   // null after a deletion
    public bool Unsupported{get;set;}                    // stored for the account but not shown on this device
}
sealed class SyncState {
    public long Cursor{get;set;}
    public long Vault{get;set;}
    public string Kinds{get;set;}="";
    public Dictionary<string,Seen> Items{get;set;}=[];
}
// Sync was reset from another device, so this one has to connect again.
sealed class SyncReset(bool empty) : Exception{internal bool Empty=>empty;}
sealed class SyncManyDeletions(int count) : Exception{internal int Count=>count;}

sealed class SyncEngine(ICloud cloud,ISyncSide side,SyncCipher cipher,SyncState state) {
    internal const string VaultId="vault/check",KeyId="vault/key";
    long synced=-1;
    bool Known(string id)=>state.Items.TryGetValue(id,out var s) && s.Fields!=null;
    static string Value(Dictionary<string,string>? f,string key)=>f!=null && f.TryGetValue(key,out var v)?v:"";
    static bool Changed(Dictionary<string,string>? local,Seen? seen)=>
        seen?.Fields==null?local!=null:local==null?!seen.Unsupported:local.Any(x=>x.Value!=Value(seen.Fields,x.Key));
    static bool Matches(Dictionary<string,string> local,Dictionary<string,string> remote)=>local.All(x=>!remote.ContainsKey(x.Key) || remote[x.Key]==x.Value);
    static Dictionary<string,string> Overlay(Dictionary<string,string>? under,Dictionary<string,string> over){
        var f=under==null?new Dictionary<string,string>():new(under);
        foreach(var (k,v) in over)f[k]=v;
        return f;
    }
    // Returns true when something on this device changed.
    internal async Task<bool> Run(CancellationToken ct,bool allowManyDeletions=false){
        var vault=await cloud.Vault(ct);
        if(vault==null || vault.Rev!=state.Vault)throw new SyncReset(vault==null);
        bool changedHere=false;
        for(int round=0;round<6;round++){
            if(state.Kinds!=side.Kinds)state.Cursor=0;
            // An item can change while its page is being read, so keep only its newest version.
            var newest=new Dictionary<string,CloudRow>();long after=state.Cursor;
            while(true){
                var page=await cloud.Pull(after,ct);
                if(page.Length==0)break;
                if(page[^1].Rev<=after)throw new InvalidOperationException("The account sent the same page again.");
                foreach(var row in page)newest[row.Id]=row;
                after=page[^1].Rev;
            }
            var incoming=newest.Values.OrderBy(r=>r.Rev).Where(r=>r.Id!=VaultId && !(state.Items.TryGetValue(r.Id,out var s) && s.Rev>=r.Rev && !s.Unsupported) && side.Handles(r.Id))
                .Select(r=>(Row:r,Fields:r.Deleted?null:cipher.Open(r.Id,r.Body))).ToArray();
            if(incoming.Length>0)await side.Ready();
            ct.ThrowIfCancellationRequested();
            if(newest.Count==0 && incoming.Length==0 && synced==side.Version && state.Kinds==side.Kinds)return changedHere;
            long version=side.Version;
            var local=side.Read(Known);
            var (items,cursor,kinds)=(new Dictionary<string,Seen>(state.Items),state.Cursor,state.Kinds);
            if(incoming.Length>0)try{side.Commit(()=>{
                foreach(var (row,fields) in incoming){
                    local.TryGetValue(row.Id,out var mine);state.Items.TryGetValue(row.Id,out var seen);
                    bool edited=Changed(mine,seen);
                    if(fields==null){
                        if(mine!=null && !edited){side.Apply(row.Id,null);changedHere=true;}
                    }else if(mine==null || !Matches(mine,fields)){
                        if(mine!=null && edited)side.KeepCopy(row.Id,mine);
                        side.Apply(row.Id,fields);changedHere=true;
                    }
                    state.Items[row.Id]=new(){Rev=row.Rev,Fields=fields};
                }
                // What this device now holds, plus fields only other devices use, is what was agreed.
                local=side.Read(Known);
                foreach(var (row,fields) in incoming)if(fields!=null){
                    var seen=state.Items[row.Id];
                    if(local.TryGetValue(row.Id,out var mine))seen.Fields=Overlay(fields,mine);else seen.Unsupported=true;
                }
                state.Cursor=after;state.Kinds=side.Kinds;side.Save(state);
                version=side.Version;
            });}catch{
                // Nothing was saved on this PC, so nothing was agreed.
                (state.Items,state.Cursor,state.Kinds)=(items,cursor,kinds);throw;
            }
            else if(state.Cursor!=after || state.Kinds!=side.Kinds){state.Cursor=after;state.Kinds=side.Kinds;side.Save(state);}

            var changes=new List<(string Id,Dictionary<string,string>? Fields,long Base)>();
            foreach(var (id,mine) in local){
                state.Items.TryGetValue(id,out var seen);
                if(side.Handles(id) && Changed(mine,seen))changes.Add((id,Overlay(seen?.Fields,mine),seen?.Rev??0));
            }
            var gone=state.Items.Where(x=>x.Value.Fields!=null && !local.ContainsKey(x.Key) && side.Handles(x.Key) && Changed(null,x.Value)).ToArray();
            int known=state.Items.Count(x=>x.Value.Fields!=null);
            if(gone.Length>10 && gone.Length*2>known && !allowManyDeletions)throw new SyncManyDeletions(gone.Length);
            changes.AddRange(gone.Select(x=>(x.Key,(Dictionary<string,string>?)null,x.Value.Rev)));
            bool conflict=false;
            var skipped=new HashSet<string>();
            for(int at=0;at<changes.Count;){
                var batch=new List<CloudChange>();int size=0,start=at;
                while(at<changes.Count && batch.Count<100 && (batch.Count==0 || size<400_000)){
                    var c=changes[at++];string body=c.Fields==null?"":cipher.Seal(c.Id,c.Fields);
                    // Too large for the account. It stays on this device.
                    if(body.Length>1_900_000){skipped.Add(c.Id);continue;}
                    size+=body.Length;batch.Add(new(c.Id,body,c.Fields==null,c.Base));
                }
                if(batch.Count==0)continue;
                var saved=await cloud.Push(batch.ToArray(),ct);
                for(int i=start;i<at;i++){
                    if(saved.TryGetValue(changes[i].Id,out var rev) && rev!=null)state.Items[changes[i].Id]=new(){Rev=rev.Value,Fields=changes[i].Fields};
                    else if(!skipped.Contains(changes[i].Id))conflict=true;
                }
                side.Save(state);
            }
            if(!conflict){synced=version;return changedHere;}
            // Another device got there first. Read everything again, then retry.
            state.Cursor=0;
        }
        throw new InvalidOperationException("Another device is still syncing.");
    }
    // Brings back items missing from this device instead of deleting them everywhere.
    internal void Restore(){
        var local=side.Read(Known);
        foreach(var id in state.Items.Where(x=>x.Value.Fields!=null && !local.ContainsKey(x.Key)).Select(x=>x.Key).ToArray())state.Items.Remove(id);
        state.Cursor=0;synced=-1;side.Save(state);
    }
}

static class SyncCheck {
    sealed class Server : ICloud {
        readonly SortedDictionary<long,CloudRow> rows=[];long rev;
        internal Func<Task>? Pause;
        internal string Everything=>string.Join("\n",rows.Values.Select(r=>r.Id+r.Body));
        public Task<CloudRow?> Vault(CancellationToken ct)=>Task.FromResult(rows.Values.FirstOrDefault(r=>r.Id==SyncEngine.VaultId));
        internal bool Repeat;
        public async Task<CloudRow[]> Pull(long after,CancellationToken ct){if(Repeat)return rows.Values.Take(7).ToArray();if(Pause!=null)await Pause();return rows.Values.Where(r=>r.Rev>after).Take(7).ToArray();}
        public async Task<Dictionary<string,long?>> Push(CloudChange[] changes,CancellationToken ct){
            if(Pause!=null)await Pause();
            var result=new Dictionary<string,long?>();
            foreach(var c in changes){
                var old=rows.Values.FirstOrDefault(r=>r.Id==c.Id);
                if((old?.Rev??0)!=c.Base){result[c.Id]=null;continue;}
                if(old!=null)rows.Remove(old.Rev);
                rows[++rev]=new(c.Id,c.Body,c.Deleted,rev);result[c.Id]=rev;
            }
            return result;
        }
    }
    sealed class Device(HashSet<string> own) : ISyncSide {
        internal Dictionary<string,Dictionary<string,string>> Items=[];internal List<string> Copies=[];internal string Saved="";
        internal string Allowed="hist note snip";internal bool Full;
        public long Version{get;set;}
        public string Kinds=>Allowed;
        public bool Handles(string id)=>Allowed.Contains(id.Split('/')[0]);
        public Dictionary<string,Dictionary<string,string>> Read(Func<string,bool> known)=>Items.ToDictionary(x=>x.Key,x=>x.Value.Where(f=>own.Contains(f.Key)).ToDictionary());
        public void Apply(string id,Dictionary<string,string>? f){Version++;if(f==null)Items.Remove(id);else if(Value(f)!="refuse")Items[id]=f.Where(x=>own.Contains(x.Key)).ToDictionary();}
        static string Value(Dictionary<string,string> f)=>f.GetValueOrDefault("text","");
        public void KeepCopy(string id,Dictionary<string,string> f)=>Copies.Add(f["text"]);
        public void Commit(Action a){
            var before=Items.ToDictionary(x=>x.Key,x=>x.Value);string saved=Saved;
            try{a();if(Full)throw new System.IO.IOException();}catch{Items=before;Saved=saved;throw;}
        }
        public void Save(SyncState s)=>Saved=JsonSerializer.Serialize(s);
        public Task Ready()=>Task.CompletedTask;
    }
    internal static async Task Check(int seeds=12){
        void Need(bool ok,string what){if(!ok)throw new Exception("Sync: "+what);}
        // Shared with AccountSyncTests.swift.
        const string account="11111111-2222-4333-8444-555555555555";
        string code=SyncCipher.Encode(Enumerable.Range(0,16).Select(x=>(byte)(x*17)).ToArray());
        var cipher=new SyncCipher(code,account);
        var fields=new Dictionary<string,string>{["text"]="कल \"GST\" <a> & é 😀\n",["created"]="1766400000123"};
        Need(code==Code,"code "+code);
        Need(cipher.Name("dict"," Kal ")==Name,"name "+cipher.Name("dict"," Kal "));
        Need(cipher.Open("hist/abc",Sealed)["text"]==fields["text"],"shared value");
        Need(SyncCipher.Decode(code.ToLowerInvariant().Replace('0','o').Replace("-"," "))!=null && SyncCipher.Decode(code[..^1])==null && SyncCipher.Decode("")==null,"code entry");
        string body=cipher.Seal("hist/abc",fields);
        foreach(var attempt in new Action[]{()=>cipher.Open("hist/abd",body),()=>new SyncCipher(SyncCipher.NewCode(),account).Open("hist/abc",body),()=>new SyncCipher(code,Guid.NewGuid().ToString()).Open("hist/abc",body)}){
            bool refused=false;try{attempt();}catch(CryptographicException){refused=true;}
            Need(refused,"moved, wrong code or wrong account accepted");
        }
        for(int seed=1;seed<=seeds;seed++){
            var random=new Random(seed);var server=new Server();
            await server.Push([new(SyncEngine.VaultId,"x",false,0)],default);
            // The third device has a field the others do not know, and the second starts with history switched off.
            var devices=new[]{new Device(["text"]),new Device(["text"]),new Device(["text","extra"])};
            if(seed%2==0)devices[1].Allowed="note snip";
            var engines=devices.Select(d=>new SyncEngine(server,d,cipher,new(){Vault=1})).ToArray();
            int n=0;
            void Edit(Device d){
                d.Version++;string id=(random.Next(3) switch{0=>"hist/",1=>"note/",_=>"snip/"})+random.Next(9);
                if(random.Next(4)==0)d.Items.Remove(id);
                else{if(!d.Items.TryGetValue(id,out var f))d.Items[id]=f=[];f["text"]="t"+seed+"-"+n++;if(d==devices[2])f["extra"]="e"+n;}
            }
            // Other devices edit and sync while one is part way through.
            for(int step=0;step<60;step++){
                int i=random.Next(3);Edit(devices[i]);
                if(random.Next(3)==0){
                    int j=(i+1)%3;bool once=false;
                    server.Pause=async ()=>{if(once || random.Next(2)==0)return;once=true;Edit(devices[i]);var p=server.Pause;server.Pause=null;Edit(devices[j]);await engines[j].Run(default,true);server.Pause=p;};
                    await engines[i].Run(default,true);server.Pause=null;
                }
                // Restart from saved state.
                if(random.Next(10)==0 && devices[i].Saved!="")engines[i]=new(server,devices[i],cipher,JsonSerializer.Deserialize<SyncState>(devices[i].Saved)!);
            }
            devices[1].Allowed="hist note snip";
            for(int k=0;k<3;k++)foreach(var e in engines)await e.Run(default,true);
            string View(Device d)=>string.Join("|",d.Items.OrderBy(x=>x.Key,StringComparer.Ordinal).Select(x=>x.Key+"="+x.Value["text"]));
            Need(View(devices[0])==View(devices[1]) && View(devices[1])==View(devices[2]),"devices differ, seed "+seed+"\n"+View(devices[0])+"\n"+View(devices[1])+"\n"+View(devices[2]));
            string before=server.Everything;foreach(var e in engines)Need(!await e.Run(default),"repeat run changed a device");
            Need(before==server.Everything,"repeat run uploaded again");
            // A device joining later gets everything, and its own different text is kept as a copy.
            var late=new Device(["text"]);if(devices[0].Items.Count>0)late.Items[devices[0].Items.Keys.First()]=new(){["text"]="mine"};
            await new SyncEngine(server,late,cipher,new(){Vault=1}).Run(default);
            Need(View(late)==View(devices[0]) && (devices[0].Items.Count==0 || late.Copies.Contains("mine")),"late device");
            // Losing local data must not empty the account.
            for(int k=0;k<20;k++)devices[0].Items["snip/m"+k]=new(){["text"]="m"};devices[0].Version++;await engines[0].Run(default,true);
            string whole=View(devices[0]);devices[0].Items.Clear();devices[0].Version++;bool stopped=false;
            try{await engines[0].Run(default);}catch(SyncManyDeletions){stopped=true;}
            Need(stopped,"mass deletion");engines[0].Restore();await engines[0].Run(default);Need(View(devices[0])==whole,"restore");
            // Fields only one device uses survive edits elsewhere.
            devices[2].Items["note/x"]=new(){["text"]="a",["extra"]="keep"};devices[2].Version++;await engines[2].Run(default);await engines[0].Run(default);
            devices[0].Items["note/x"]["text"]="b";devices[0].Version++;await engines[0].Run(default);await engines[2].Run(default);
            Need(devices[2].Items["note/x"]["text"]=="b" && devices[2].Items["note/x"]["extra"]=="keep","unknown field lost");
            devices[2].Items["note/x"]["extra"]="";devices[2].Items["note/x"]["text"]="";devices[2].Version++;await engines[2].Run(default);await engines[0].Run(default);
            Need(devices[0].Items["note/x"]["text"]=="","cleared text");
            // An item this device cannot hold stays in the account.
            devices[2].Items["note/r"]=new(){["text"]="refuse"};devices[2].Version++;await engines[2].Run(default);
            for(int k=0;k<2;k++)await engines[0].Run(default);await engines[2].Run(default);Need(devices[2].Items.ContainsKey("note/r"),"unsupported item deleted");
            Need(!server.Everything.Contains("mine") && !server.Everything.Contains("refuse"),"plain text uploaded");
            // When saving fails, the next try starts from what was really saved.
            var full=new Device(["text"]){Full=true};var retry=new SyncEngine(server,full,cipher,new(){Vault=1});bool failed=false;
            try{await retry.Run(default);}catch(System.IO.IOException){failed=true;}
            string kept=server.Everything;full.Full=false;await retry.Run(default,true);
            Need(failed && View(full)==View(devices[0]) && server.Everything==kept,"failed save");
            // An account that repeats itself must not keep sync running for ever.
            server.Repeat=true;bool stuck=false;try{await new SyncEngine(server,full,cipher,new(){Vault=1}).Run(default);}catch(InvalidOperationException){stuck=true;}
            server.Repeat=false;Need(stuck,"repeated page");
            bool reset=false;try{await new SyncEngine(server,late,cipher,new(){Vault=99}).Run(default);}catch(SyncReset){reset=true;}Need(reset,"reset");
        }
    }
    const string Code="008J4-CT4AN-K7F24-SNAXW-SQFEZ-W";
    const string Name="dict/8c48db3357e72d5e7059a73cc39c72e2";
    const string Sealed="AAECAwQFBgcICQoLIMe01jA/7l5N0zJo10XI6iUo5hbXc2bepOSX6srei137Gkvmfinyc0iX51iSZMGvr2FkCyJ1lLRJugfY3IAJWKtSCGg0Zyv9PFJylnHeqZs73LZW6wePpu5Rr0RDlcH/VYP1aweqRGOu/PsS/R58RIuqcxeB4wRVKMGIfw==";
}
