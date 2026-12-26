using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Net.Http.Json;
using System.Net.Sockets;
using System.Reflection;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;

namespace FlowVoice;
// A meeting from the calendar. Kept in memory only.
sealed record Upcoming(string Id,string Title,DateTime Start,DateTime End,string? Link,bool Shared);

// Reads Google Calendar straight from this PC. Nothing passes through FlowVoice's own database.
sealed class GoogleCalendar(string client,string secret,HttpMessageHandler? handler=null) {
    internal const string Scope="https://www.googleapis.com/auth/calendar.events.owned.readonly";
    // Set when building. Google does not treat the secret of a desktop app as confidential.
    static string Built(string name)=>typeof(GoogleCalendar).Assembly.GetCustomAttributes<AssemblyMetadataAttribute>().FirstOrDefault(a=>a.Key==name)?.Value?.Trim()??"";
    internal static readonly GoogleCalendar Default=new(Built("GoogleCalendarClient"),Built("GoogleCalendarSecret"));
    internal bool Configured=>client!="" && secret!="";
    HttpClient Http()=>new(handler??new HttpClientHandler{AllowAutoRedirect=false},handler==null){Timeout=TimeSpan.FromSeconds(25)};
    // The connection has ended and has to be made again.
    internal sealed class Ended:Exception;
    // Something to tell the user as it is.
    internal sealed class Issue(string message):Exception(message);

    static string Url64(byte[] bytes)=>Convert.ToBase64String(bytes).TrimEnd('=').Replace('+','-').Replace('/','_');
    // Signs in through the browser and returns the lasting key.
    internal async Task<string> Connect(string account,Action<string> browse,CancellationToken ct){
        string verifier=Url64(RandomNumberGenerator.GetBytes(32)),state=Url64(RandomNumberGenerator.GetBytes(24));
        var listener=new TcpListener(IPAddress.Loopback,0){ExclusiveAddressUse=true};
        listener.Start();
        try{
            string back="http://127.0.0.1:"+((IPEndPoint)listener.LocalEndpoint).Port;
            var ask=new Dictionary<string,string>{["client_id"]=client,["redirect_uri"]=back,["response_type"]="code",["scope"]=Scope,["access_type"]="offline",["prompt"]="consent",
                ["state"]=state,["code_challenge_method"]="S256",["code_challenge"]=Url64(SHA256.HashData(Encoding.ASCII.GetBytes(verifier)))};
            if(account!="")ask["login_hint"]=account;
            browse("https://accounts.google.com/o/oauth2/v2/auth?"+string.Join("&",ask.Select(p=>p.Key+"="+Uri.EscapeDataString(p.Value))));
            string code=await Answer(listener,state,ct);
            using var reply=await Token(new(){["code"]=code,["code_verifier"]=verifier,["redirect_uri"]=back,["grant_type"]="authorization_code"},ct);
            var root=reply.RootElement;
            if(root.TryGetProperty("scope",out var given) && !(given.GetString()??"").Split(' ').Contains(Scope))throw new Issue("Google did not share your calendar. Connect again and allow it.");
            return root.TryGetProperty("refresh_token",out var key) && key.GetString() is {Length:>0} text?text:throw new IOException();
        }finally{listener.Stop();}
    }
    // Browsers may open extra connections, so anything without the right state is ignored.
    static async Task<string> Answer(TcpListener listener,string state,CancellationToken ct){
        while(true){
            using var guest=await listener.AcceptTcpClientAsync(ct);
            using var wait=CancellationTokenSource.CreateLinkedTokenSource(ct);wait.CancelAfter(TimeSpan.FromSeconds(4));
            try{
                using var stream=guest.GetStream();
                var data=new byte[8192];int length=0;
                while(length<data.Length && !Encoding.ASCII.GetString(data,0,length).Contains("\r\n\r\n")){
                    int count=await stream.ReadAsync(data.AsMemory(length),wait.Token);if(count==0)break;length+=count;
                }
                var first=Encoding.ASCII.GetString(data,0,length).Split("\r\n")[0].Split(' ');
                var query=first.Length==3 && first[0]=="GET" && first[1].StartsWith("/?",StringComparison.Ordinal)?System.Web.HttpUtility.ParseQueryString(first[1][2..]):[];
                bool mine=query["state"]==state;string? code=mine?query["code"]:null;
                string page=!mine?"Not found.":code==null?"Calendar not connected. You can close this tab.":"Return to FlowVoice. You can close this tab.";
                await stream.WriteAsync(Encoding.ASCII.GetBytes("HTTP/1.1 "+(mine?"200 OK":"404 Not Found")+"\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nConnection: close\r\nContent-Type: text/plain\r\n\r\n"+page),wait.Token);
                if(mine)return code??throw new Issue("Calendar not connected. You can try again at any time.");
            }
            catch(IOException){}
            catch(OperationCanceledException) when(!ct.IsCancellationRequested){}
        }
    }
    async Task<JsonDocument> Token(Dictionary<string,string> fields,CancellationToken ct){
        fields["client_id"]=client;fields["client_secret"]=secret;
        using var http=Http();
        using var res=await http.PostAsync("https://oauth2.googleapis.com/token",new FormUrlEncodedContent(fields),ct);
        string text=await res.Content.ReadAsStringAsync(ct);
        if(res.StatusCode==HttpStatusCode.BadRequest && text.Contains("invalid_grant"))throw new Ended();
        res.EnsureSuccessStatusCode();return JsonDocument.Parse(text);
    }
    string access="",accessFor="";DateTime accessUntil;
    internal async Task<List<Upcoming>> Events(string key,DateTime now,CancellationToken ct,bool again=false){
        if(accessFor!=key || accessUntil<=DateTime.UtcNow){
            using var reply=await Token(new(){["refresh_token"]=key,["grant_type"]="refresh_token"},ct);
            access=reply.RootElement.GetProperty("access_token").GetString()??"";accessFor=key;
            accessUntil=DateTime.UtcNow.AddSeconds((reply.RootElement.TryGetProperty("expires_in",out var s)?s.GetInt32():3600)-120);
        }
        static string Stamp(DateTime t)=>Uri.EscapeDataString(t.ToUniversalTime().ToString("yyyy-MM-dd'T'HH:mm:ss'Z'",System.Globalization.CultureInfo.InvariantCulture));
        using var ask=new HttpRequestMessage(HttpMethod.Get,"https://www.googleapis.com/calendar/v3/calendars/primary/events?singleEvents=true&orderBy=startTime&maxResults=50&maxAttendees=1&timeMin="+Stamp(now)+"&timeMax="+Stamp(now.Date.AddDays(2))+
            "&fields="+Uri.EscapeDataString("items(id,status,summary,start,end,hangoutLink,location,description,eventType,conferenceData(entryPoints(entryPointType,uri)),attendees(self,responseStatus))"));
        ask.Headers.Authorization=new("Bearer",access);
        using var http=Http();using var res=await http.SendAsync(ask,ct);
        if(res.StatusCode==HttpStatusCode.Unauthorized){
            // Google can end an access key early. Get a new one and try once more.
            accessFor="";
            if(again)throw new HttpRequestException("Expired");
            return await Events(key,now,ct,true);
        }
        string text=await res.Content.ReadAsStringAsync(ct);
        if(res.StatusCode==HttpStatusCode.Forbidden && (text.Contains("accessNotConfigured") || text.Contains("SERVICE_DISABLED")))throw new Issue("The Google Calendar API is not turned on for FlowVoice in Google Cloud.");
        res.EnsureSuccessStatusCode();
        using var doc=JsonDocument.Parse(text);return Read(doc.RootElement,now);
    }
    // Ends FlowVoice's access at Google as well. False when Google could not be told.
    internal async Task<bool> Forget(string key){
        accessFor=access="";
        try{using var http=Http();using var res=await http.PostAsync("https://oauth2.googleapis.com/revoke",new FormUrlEncodedContent(new Dictionary<string,string>{["token"]=key}));
            // Google answers 400 when the access had already ended.
            return res.IsSuccessStatusCode || res.StatusCode==HttpStatusCode.BadRequest;
        }catch{return false;}
    }

    static string Field(JsonElement e,string name)=>e.TryGetProperty(name,out var v) && v.ValueKind==JsonValueKind.String?v.GetString()??"":"";
    internal static List<Upcoming> Read(JsonElement root,DateTime now){
        var found=new List<Upcoming>();
        if(!root.TryGetProperty("items",out var items))return found;
        foreach(var e in items.EnumerateArray()){
            if(Field(e,"status")=="cancelled" || Field(e,"eventType") is "workingLocation" or "outOfOffice" or "focusTime" or "birthday")continue;
            bool shared=e.TryGetProperty("attendees",out var people) && people.GetArrayLength()>0;
            if(shared && people.EnumerateArray().Any(p=>p.TryGetProperty("self",out var me) && me.ValueKind==JsonValueKind.True && Field(p,"responseStatus")=="declined"))continue;
            // All-day entries have a date without a time.
            if(!e.TryGetProperty("start",out var from) || !e.TryGetProperty("end",out var to) || !DateTimeOffset.TryParse(Field(from,"dateTime"),System.Globalization.CultureInfo.InvariantCulture,out var start) || !DateTimeOffset.TryParse(Field(to,"dateTime"),System.Globalization.CultureInfo.InvariantCulture,out var end))continue;
            if(end.LocalDateTime<=now)continue;
            var places=new List<string>{Field(e,"hangoutLink")};
            if(e.TryGetProperty("conferenceData",out var call) && call.TryGetProperty("entryPoints",out var ways))
                places.AddRange(ways.EnumerateArray().Where(w=>Field(w,"entryPointType")=="video").Select(w=>Field(w,"uri")));
            places.Add(Field(e,"location"));places.Add(Field(e,"description"));
            string title=string.Join(" ",string.Concat(Field(e,"summary").Select(c=>char.IsControl(c)?' ':c)).Split(' ',StringSplitOptions.RemoveEmptyEntries));
            if(title.Length>120)title=title[..120].TrimEnd();
            found.Add(new(Field(e,"id"),title==""?"Untitled meeting":title,start.LocalDateTime,end.LocalDateTime,Link(places),shared));
        }
        return found.OrderBy(x=>x.Start).ToList();
    }
    static readonly string[] hosts=["meet.google.com","zoom.us","teams.microsoft.com","teams.live.com","webex.com","gotomeeting.com","whereby.com","meet.jit.si"];
    // The same rules as on iPhone: only known meeting services, only https.
    internal static string? Link(IEnumerable<string> texts){
        foreach(string text in texts)foreach(string part in WebUtility.HtmlDecode(text).Split(" \n\r\t<>\"'()[],;".ToCharArray(),StringSplitOptions.RemoveEmptyEntries)){
            if(!part.StartsWith("https://",StringComparison.OrdinalIgnoreCase) || !Uri.TryCreate(part.Trim('.'),UriKind.Absolute,out var url) || url.AbsolutePath.Length<2 || url.UserInfo!="")continue;
            string host=url.Host.ToLowerInvariant();
            if(hosts.Any(h=>host==h || host.EndsWith("."+h,StringComparison.Ordinal)))return url.AbsoluteUri;
        }
        return null;
    }
    // The meeting to name a recording after: one in progress or about to start, if there is no doubt which.
    internal static Upcoming? Current(IEnumerable<Upcoming> all,DateTime now){
        var on=all.Where(x=>(x.Link!=null || x.Shared) && x.Start<=now.AddMinutes(10) && x.End>now).ToArray();
        return on.Length==1?on[0]:null;
    }
    // Reminders appear from a minute before until five minutes after the start.
    internal static Upcoming? Due(IEnumerable<Upcoming> all,DateTime now,ICollection<string> told)=>
        all.FirstOrDefault(x=>(x.Link!=null || x.Shared) && now>=x.Start.AddMinutes(-1) && now<x.Start.AddMinutes(5) && now<x.End && !told.Contains(x.Id));
}

static class CalendarCheck {
    sealed class Fake:HttpMessageHandler {
        internal readonly List<string> Seen=[];internal string Refresh="",Reply="{}";internal HttpStatusCode Status=HttpStatusCode.OK;internal string Bearer="";internal int Expired;
        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage ask,CancellationToken ct){
            string body=ask.Content==null?"":await ask.Content.ReadAsStringAsync(ct);Seen.Add(ask.RequestUri+"\n"+body);
            string text="{}";var status=HttpStatusCode.OK;
            if(ask.RequestUri!.AbsolutePath=="/token"){
                text=body.Contains("grant_type=authorization_code")?"""{"access_token":"a1","refresh_token":"r1","expires_in":3599,"scope":"openid https://www.googleapis.com/auth/calendar.events.owned.readonly"}""":"""{"access_token":"a2","expires_in":3599}""";
                if(Refresh!=""){text=Refresh;status=HttpStatusCode.BadRequest;}
            }else if(ask.RequestUri.AbsolutePath.StartsWith("/calendar/")){text=Reply;status=Expired-->0?HttpStatusCode.Unauthorized:Status;Bearer=ask.Headers.Authorization?.Parameter??"";}
            return new(status){Content=new StringContent(text)};
        }
    }
    static void Need(bool ok,string what){if(!ok)throw new Exception("Calendar: "+what);}
    internal static async Task Check(){
        var now=new DateTime(2026,12,23,10,0,0,DateTimeKind.Local);
        string At(double minutes)=>new DateTimeOffset(now.AddMinutes(minutes)).ToString("yyyy-MM-dd'T'HH:mm:sszzz");
        string Item(string id,string name,double from,double to,string more="")=>$$"""{"id":"{{id}}","status":"confirmed","summary":"{{name}}","start":{"dateTime":"{{At(from)}}"},"end":{"dateTime":"{{At(to)}}"}{{more}}}""";
        string json="{\"items\":["+string.Join(",",
            Item("late","Later",120,150,""","description":"Join <a href=\"https://us02web.zoom.us/j/123?pwd=a&amp;b=1\">here</a>" """),
            Item("a"," Weekly\\n review ",-5,25,""","hangoutLink":"https://meet.google.com/abc-defg-hij","attendees":[{"self":true,"responseStatus":"accepted"}]"""),
            Item("no","Declined",30,60,""","attendees":[{"self":true,"responseStatus":"declined"}]"""),
            Item("old","Over",-60,-30),Item("solo","",40,50),Item("focus","Focus",10,50,""","eventType":"focusTime" """),
            """{"id":"day","summary":"Holiday","start":{"date":"2026-12-23"},"end":{"date":"2026-12-24"}}""","""{"id":"gone","status":"cancelled"}""")+"]}";
        using(var doc=JsonDocument.Parse(json)){
            var all=GoogleCalendar.Read(doc.RootElement,now);
            Need(string.Join("|",all.Select(x=>x.Id+":"+x.Title))=="a:Weekly review|solo:Untitled meeting|late:Later","events");
            Need(all[0].Link=="https://meet.google.com/abc-defg-hij" && all[0].Shared && all[1].Link==null && all[2].Link=="https://us02web.zoom.us/j/123?pwd=a&b=1","links");
            Need(GoogleCalendar.Current(all,now)?.Id=="a" && GoogleCalendar.Current(all,now.AddMinutes(45))==null && GoogleCalendar.Current(all,now.AddMinutes(112))?.Id=="late","current");
            var told=new HashSet<string>();
            Need(GoogleCalendar.Due(all,now.AddMinutes(-1),told)?.Id=="a" && GoogleCalendar.Due(all,now,told)==null && GoogleCalendar.Due(all,now.AddMinutes(119),told)?.Id=="late","due");
            told.Add("late");Need(GoogleCalendar.Due(all,now.AddMinutes(119),told)==null,"told");
        }
        Need(GoogleCalendar.Link(["https://zoom.us.evil.com/j/1 http://zoom.us/j/1 https://meet.google.com/ https://x@zoom.us/j/1"])==null,"unsafe links");
        var fake=new Fake{Reply=json};var google=new GoogleCalendar("id","s/1",fake);
        using var stop=new CancellationTokenSource(TimeSpan.FromSeconds(20));
        string asked="",shown="";
        // Stands in for the browser: a stray connection, a wrong state, then the real answer.
        Task Visit(bool allow)=>Task.Run(async()=>{
            var q=System.Web.HttpUtility.ParseQueryString(new Uri(asked).Query);string back=q["redirect_uri"]!;
            using(var idle=new TcpClient())await idle.ConnectAsync(IPAddress.Loopback,new Uri(back).Port);
            using var http=new HttpClient(new HttpClientHandler{UseProxy=false});
            using(var wrong=await http.GetAsync(back+"/?code=bad&state=other"))Need(wrong.StatusCode==HttpStatusCode.NotFound,"wrong state");
            shown=await http.GetStringAsync(back+"/?"+(allow?"code=good":"error=access_denied")+"&state="+Uri.EscapeDataString(q["state"]!));
        });
        Task visit=Task.CompletedTask;
        string key=await google.Connect("a@example.invalid",url=>{asked=url;visit=Visit(true);},stop.Token);await visit;
        var sent=System.Web.HttpUtility.ParseQueryString(new Uri(asked).Query);var traded=System.Web.HttpUtility.ParseQueryString(fake.Seen[0].Split('\n')[1]);
        Need(key=="r1" && shown.StartsWith("Return to FlowVoice") && sent["scope"]==GoogleCalendar.Scope && sent["access_type"]=="offline" && traded["code"]=="good" && traded["client_secret"]=="s/1" && traded["redirect_uri"]==sent["redirect_uri"],"connect");
        Need(Convert.ToBase64String(SHA256.HashData(Encoding.ASCII.GetBytes(traded["code_verifier"]!))).TrimEnd('=').Replace('+','-').Replace('/','_')==sent["code_challenge"],"challenge");
        bool refused=false;try{await google.Connect("",url=>{asked=url;visit=Visit(false);},stop.Token);}catch(GoogleCalendar.Issue){refused=true;}await visit;Need(refused,"refused");
        int before=fake.Seen.Count;
        Need((await google.Events(key,now,stop.Token)).Count==3 && fake.Bearer=="a2","read");
        await google.Events(key,now,stop.Token);Need(fake.Seen.Count==before+3,"key reused");
        before=fake.Seen.Count;fake.Expired=1;
        Need((await google.Events(key,now,stop.Token)).Count==3 && fake.Seen.Count==before+3,"new key after an early end");
        fake.Expired=2;bool gaveUp=false;try{await google.Events(key,now,stop.Token);}catch(HttpRequestException){gaveUp=true;}Need(gaveUp,"one retry only");
        fake.Expired=0;fake.Status=HttpStatusCode.Forbidden;fake.Reply="""{"error":{"errors":[{"reason":"accessNotConfigured"}]}}""";
        string said="";try{await google.Events(key,now,stop.Token);}catch(GoogleCalendar.Issue e){said=e.Message;}Need(said.Contains("not turned on"),"api off");
        Need(await google.Forget(key) && fake.Seen[^1].EndsWith("token=r1"),"forget");
        fake.Refresh="""{"error":"invalid_grant"}""";bool ended=false;try{await google.Events(key,now,stop.Token);}catch(GoogleCalendar.Ended){ended=true;}Need(ended,"ended");
        Need(!new GoogleCalendar("","").Configured,"not configured");
    }
}
