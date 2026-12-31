using System;
using System.Collections.Generic;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Net.Http.Json;
using System.Text.Json;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;

namespace FlowVoice;
// A reason that can be shown to the person as it is.
sealed class CloudProblem(string message,bool full=false,TimeSpan rest=default):InvalidOperationException(message){
    // The model has reached a limit, or is too busy, so another model of the same service may still answer. Rest is how long it stays that way.
    internal bool Full=>full;internal TimeSpan Rest=>rest;
}

// Text requests to OpenAI, Groq or a service the person adds, for dictation cleanup, voice edits and meeting summaries.
static class CloudText {
    static readonly HttpClient http=new(new HttpClientHandler{AllowAutoRedirect=false}){Timeout=TimeSpan.FromMinutes(4),MaxResponseContentBufferSize=16_000_000,DefaultRequestHeaders={{"User-Agent","FlowVoice"}}};
    internal static readonly string[] Groq=["openai/gpt-oss-120b","openai/gpt-oss-20b","qwen/qwen3.8-27b"],OpenAI=["gpt-6-luna","gpt-6.1-terra"];
    internal static string Default(string provider)=>provider switch{"Groq"=>Groq[0],"OpenAI"=>OpenAI[0],_=>""};
    internal static bool Is(string provider)=>provider is "OpenAI" or "Groq" or "Custom";
    // Models these services have shut down, or will by January 2027, that FlowVoice used or people may have typed.
    internal static string Current(string model)=>model.Trim().ToLowerInvariant() switch{
        "llama-3.3-70b-versatile" or "qwen/qwen3-32b" or "meta-llama/llama-4-scout-17b-16e-instruct"=>"openai/gpt-oss-120b",
        "llama-3.1-8b-instant"=>"openai/gpt-oss-20b","qwen/qwen3.6-27b"=>"qwen/qwen3.8-27b",
        "gpt-5-mini" or "gpt-5-mini-2025-08-07" or "gpt-5-nano" or "gpt-5-nano-2025-08-07" or "gpt-4o-mini" or "gpt-4o-mini-2024-07-18"=>"gpt-6-luna",
        _=>model.Trim()};
    internal static string Model(Store s,string provider)=>s.Get(provider+"Model") is {Length:>0} m?provider=="Custom"?m:Current(m):Default(provider);
    internal static string Base(Store s,string provider)=>provider switch{"Groq"=>"https://api.groq.com/openai/v1","OpenAI"=>"https://api.openai.com/v1",_=>Address(s.Get("CustomUrl"))??""};
    // A custom service on this PC or network may need no key.
    internal static bool Ready(Store s,string provider)=>provider=="Custom"?Base(s,provider)!="" && Model(s,provider)!="":s.Get(provider+"Key")!="";
    // A custom service is named by its address, so it is clear where text goes.
    internal static string Name(Store s,string provider)=>provider=="Custom" && Base(s,provider) is {Length:>0} url?Host(url):provider;
    internal static string Host(string url)=>new Uri(url).Authority;
    // The part before /chat/completions. Null when it is not an address that is safe to send a key to.
    internal static string? Address(string typed){
        string text=typed.Trim();
        if(text=="")return null;
        if(!text.Contains("://"))text=(Regex.IsMatch(text,@"^(localhost|127\.0\.0\.1)([:/]|$)",RegexOptions.IgnoreCase)?"http://":"https://")+text;
        if(!Uri.TryCreate(text,UriKind.Absolute,out var uri) || uri.Host=="" || uri.UserInfo!="" ||
           !(uri.Scheme=="https" || uri.Scheme=="http" && Near(uri)))return null;
        return Regex.Replace(uri.GetLeftPart(UriPartial.Path).TrimEnd('/'),"/(chat/completions|models)$","").TrimEnd('/');
    }
    // This PC or the local network, where services such as Ollama have no https.
    static bool Near(Uri uri)=>uri.IsLoopback || IPAddress.TryParse(uri.Host,out var ip) && ip.GetAddressBytes() is {Length:4} b &&
        (b[0]==10 || b[0]==192 && b[1]==168 || b[0]==172 && b[1] is >=16 and <=31);
    // The models a service offers. Also tries /v1, which people often leave out.
    internal static async Task<(string Url,string[] Models)> Models(string typed,string key,CancellationToken ct){
        string url=Address(typed)??throw new CloudProblem(BadAddress);
        CloudProblem? first=null;
        foreach(string at in url.EndsWith("/v1",StringComparison.Ordinal)?new[]{url}:new[]{url,url+"/v1"}){
            try{
                using var request=new HttpRequestMessage(HttpMethod.Get,at+"/models");
                if(key.Trim()!="" && !request.Headers.TryAddWithoutValidation("Authorization","Bearer "+key.Trim()))throw new CloudProblem(Problem(Host(at),"",401,""));
                using var response=await http.SendAsync(request,ct);
                string body=await response.Content.ReadAsStringAsync(ct);
                if((int)response.StatusCode is 404 or 405)throw new CloudProblem(NoList);
                if(!response.IsSuccessStatusCode)throw new CloudProblem(Problem(Host(at),"",(int)response.StatusCode,body,true));
                var found=List(body);if(found.Length>0)return(at,found);
                throw new CloudProblem(NoList);
            }
            catch(CloudProblem e){first??=e;}
            catch(HttpRequestException){throw new CloudProblem("Could not reach "+Host(at)+". Check the address and that the service is running");}
            catch(JsonException){first??=new CloudProblem(NoList);}
            catch(OperationCanceledException) when(!ct.IsCancellationRequested){throw new CloudProblem(Host(at)+" took too long to answer");}
        }
        throw first!;
    }
    internal const string BadAddress="Enter an address that starts with https://. Plain http:// works only on this PC or your local network";
    const string NoList="There is no model list at this address. Check it, or type the model name yourself";
    internal static string[] List(string body){
        using var json=JsonDocument.Parse(body);var root=json.RootElement;
        if(root.ValueKind==JsonValueKind.Object && !(root.TryGetProperty("data",out var inner) || root.TryGetProperty("models",out inner)))return [];
        else if(root.ValueKind==JsonValueKind.Object)root=root.TryGetProperty("data",out inner)?inner:root.GetProperty("models");
        if(root.ValueKind!=JsonValueKind.Array)return [];
        var names=new List<string>();
        foreach(var item in root.EnumerateArray()){
            if(item.ValueKind!=JsonValueKind.Object)continue;
            string Read(string name)=>item.TryGetProperty(name,out var v) && v.ValueKind==JsonValueKind.String?v.GetString()!:"";
            // Some services say what each model is for. Only the ones that write text are useful here.
            if(Read("type") is "embedding" or "decision" or "image" or "audio" or "video" or "rerank" or "moderation" or "transcribe")continue;
            string id=Read("id") is {Length:>0} known?known:Read("name");
            if(id!="")names.Add(id);
        }
        return names.Distinct().Order(StringComparer.OrdinalIgnoreCase).ToArray();
    }
    // Saves the replacement, so other devices on the account get it too.
    internal static void Refresh(Store s){
        foreach(string provider in new[]{"OpenAI","Groq"})
            if(s.Get(provider+"Model") is {Length:>0} old && Current(old)!=old)s.Put(provider+"Model",Current(old));
    }
    // Name is what the person sees. A custom service often explains itself, so its own words are added.
    internal static string Problem(string provider,string model,int status,string body,bool custom=false){
        string code="",said="";
        try{using var json=JsonDocument.Parse(body);if(json.RootElement.ValueKind==JsonValueKind.Object && json.RootElement.TryGetProperty("error",out var e) && e.ValueKind==JsonValueKind.Object && e.TryGetProperty("code",out var c))code=c.ToString();
            if(custom && json.RootElement.ValueKind==JsonValueKind.Object && json.RootElement.TryGetProperty("error",out e)){
                said=e.ValueKind==JsonValueKind.String?e.GetString()!:e.ValueKind==JsonValueKind.Object && e.TryGetProperty("message",out var m)?m.ToString():"";
                said=Regex.Replace(said,@"\s+"," ").Trim();if(said.Length>200)said=said[..200]+"…";
            }}catch(JsonException){}
        if(code is "model_not_found" or "model_decommissioned" || status==404)return provider+" does not offer "+model+". Choose another model in Settings → Speech";
        if(said!="" && status is 400 or 403 or 422)return provider+" said: "+said.TrimEnd('.');
        if(code=="insufficient_quota" || status==402)return "Your "+provider+" account has no credit left";
        return status switch{
            401=>provider+" refused the key. Check it in Settings → Speech",
            403=>provider+" does not allow this key to use "+model,
            413=>"The text is too long for your "+provider+" plan",
            429=>"Your "+provider+" limit is used up for now. Try again later",
            >=500=>provider+" is having trouble. Try again soon",
            _=>provider+" could not process this. Error "+status};
    }
    // The model that steps in when the chosen one has reached its limit. It is always one of the same service, so the text goes nowhere new.
    // Groq counts each model on its own, and its models cost about the same. For the others the person decides.
    internal static string Backup(Store s,string provider)=>s.Get(provider+"Backup") switch{"None"=>"",{Length:>0} m=>provider=="Custom"?m:Current(m),_=>Usual(provider,Model(s,provider))};
    internal static string Usual(string provider,string model)=>provider=="Groq"?model==Groq[0]?Groq[1]:Groq[0]:"";
    // Models that said how long they need to rest, so that no time is lost on asking them again. Forgotten when FlowVoice closes.
    static readonly System.Collections.Concurrent.ConcurrentDictionary<string,long> resting=new();
    // How long the service says to wait. Groq writes 7.66s or 2m59.5s, and has a limit for the day as well.
    internal static TimeSpan Rest(Func<string,string> header){
        static double? Seconds(string text){
            text=text.Trim();
            if(double.TryParse(text,System.Globalization.NumberStyles.AllowDecimalPoint,System.Globalization.CultureInfo.InvariantCulture,out double plain))return plain;
            if(!Regex.IsMatch(text,@"^(?:\d+(?:\.\d+)?(?:ms|[dhms]))+$"))return null;
            return Regex.Matches(text,@"(\d+(?:\.\d+)?)(ms|[dhms])").Sum(m=>double.Parse(m.Groups[1].Value,System.Globalization.CultureInfo.InvariantCulture)*m.Groups[2].Value switch{"d"=>86400,"h"=>3600,"m"=>60,"s"=>1,_=>.001});
        }
        double? wait=(header("x-ratelimit-remaining-requests").Trim()=="0"?Seconds(header("x-ratelimit-reset-requests")):null)??Seconds(header("retry-after"))??Seconds(header("x-ratelimit-reset-tokens"));
        return TimeSpan.FromSeconds(Math.Clamp(wait??60,1,86400));
    }
    // For a dictation, where the person is waiting. Never waits for a limit to pass: it asks the backup model at once, and says which one answered.
    internal static async Task<(string Text,string Model)> Quick(Store s,string provider,string system,string user,CancellationToken ct){
        string name=Name(s,provider),url=Base(s,provider),key=s.Get(provider+"Key");CloudProblem? problem=null;
        foreach(string model in new[]{Model(s,provider),Backup(s,provider)}.Where(m=>m!="").Distinct()){
            string id=url+"\n"+key+"\n"+model;
            if(resting.TryGetValue(id,out long until) && until>Environment.TickCount64){problem??=new(Problem(name,model,429,""),true);continue;}
            try{string text=await Send(provider,name,url,key,model,system,user,false,ct);resting.TryRemove(id,out _);return(text,model);}
            catch(CloudProblem e) when(e.Full){problem??=e;if(e.Rest>TimeSpan.Zero)resting[id]=Environment.TickCount64+(long)e.Rest.TotalMilliseconds;}
        }
        throw problem!;
    }
    // With patience, waits when a free plan allows only so much text a minute.
    internal static Task<string> Send(Store s,string provider,string system,string user,bool patient,CancellationToken ct)=>
        Send(provider,Name(s,provider),Base(s,provider),s.Get(provider+"Key"),Model(s,provider),system,user,patient,ct);
    static async Task<string> Send(string service,string provider,string url,string key,string model,string system,string user,bool patient,CancellationToken ct){
        bool custom=service=="Custom";
        if(url=="")throw new CloudProblem(BadAddress);
        // These models think before answering. A little is enough here, and thinking counts towards the limits.
        string? effort=custom?null:model.StartsWith("openai/gpt-oss",StringComparison.Ordinal) || model.StartsWith("gpt-6",StringComparison.Ordinal)?"low":model.StartsWith("qwen/",StringComparison.Ordinal)?"none":null;
        try{
            for(int attempt=0;;attempt++){
                using var request=new HttpRequestMessage(HttpMethod.Post,url+"/chat/completions");
                if(key!="" && !request.Headers.TryAddWithoutValidation("Authorization","Bearer "+key))throw new CloudProblem(Problem(provider,model,401,""));
                request.Content=JsonContent.Create(new{model,messages=new[]{new{role="system",content=system},new{role="user",content=user}},reasoning_effort=effort},
                    options:new(){DefaultIgnoreCondition=System.Text.Json.Serialization.JsonIgnoreCondition.WhenWritingNull});
                using var response=await http.SendAsync(request,ct);
                string body=await response.Content.ReadAsStringAsync(ct);
                if((int)response.StatusCode==429 && patient && attempt<6 && !body.Contains("insufficient_quota") &&
                   (response.Headers.RetryAfter?.Delta??TimeSpan.FromSeconds(20)) is var wait && wait<TimeSpan.FromSeconds(90)){await Task.Delay(wait+TimeSpan.FromSeconds(1),ct);continue;}
                if(!response.IsSuccessStatusCode){
                    int status=(int)response.StatusCode;string why=Problem(provider,model,status,body,custom);
                    // An account without credit has none for the other model either.
                    if(status is 413 or 429 or 503 && !body.Contains("insufficient_quota"))throw new CloudProblem(why,true,status==429?Rest(n=>response.Headers.TryGetValues(n,out var v)?v.First():""):default);
                    throw new CloudProblem(why);
                }
                using var json=JsonDocument.Parse(body);
                var choice=json.RootElement.GetProperty("choices")[0];var message=choice.GetProperty("message");
                if(message.TryGetProperty("refusal",out var no) && no.ValueKind!=JsonValueKind.Null)throw new CloudProblem(provider+" declined this text");
                if(choice.GetProperty("finish_reason").GetString()!="stop")throw new CloudProblem("The reply was cut short. Nothing was changed");
                // Some models put their thinking in the answer.
                return Regex.Replace(message.GetProperty("content").GetString()??"",@"^\s*<think>.*?</think>\s*","",RegexOptions.Singleline);
            }
        }
        catch(HttpRequestException){throw new CloudProblem("Could not reach "+provider+". Check "+(custom?"the address and that the service is running":"your internet connection"));}
        catch(OperationCanceledException) when(!ct.IsCancellationRequested){throw new CloudProblem(provider+" took too long to answer");}
        catch(Exception e) when(e is JsonException or KeyNotFoundException or InvalidOperationException and not CloudProblem or IndexOutOfRangeException){throw new CloudProblem(provider+" sent a reply FlowVoice could not read");}
    }
    internal static async Task<string> Try(string service,string typed,string key,string model){
        bool custom=service=="Custom";
        if(custom?typed.Trim()=="":key.Trim()=="")return "";
        string url=service switch{"Groq"=>"https://api.groq.com/openai/v1","OpenAI"=>"https://api.openai.com/v1",_=>Address(typed)??""};
        if(url=="")return BadAddress+".";
        string provider=custom?Host(url):service;
        if(model.Trim()=="")return "Choose a model for "+provider+".";
        using var soon=new CancellationTokenSource(TimeSpan.FromSeconds(40));
        try{await Send(service,provider,url,key.Trim(),model.Trim(),"Reply with the word OK.","OK?",false,soon.Token);return provider+" works with "+model.Trim()+".";}
        catch(CloudProblem e){return e.Message+".";}
        catch(OperationCanceledException){return provider+" took too long to answer.";}
    }
    // A pretend service on this PC, which notes what each model was asked.
    static void CheckBackup(Store s){
        void Need(bool ok,string what){if(!ok)throw new Exception("Backup model: "+what);}
        TimeSpan Wait(params (string,string)[] headers)=>Rest(n=>headers.FirstOrDefault(h=>h.Item1==n).Item2??"");
        Need(Wait(("retry-after","7")).TotalSeconds==7 && Wait(("x-ratelimit-reset-tokens","2m59.5s")).TotalSeconds==179.5 && Wait(("retry-after","120ms")).TotalSeconds==1 && Wait().TotalSeconds==60 && Wait(("retry-after","-5")).TotalSeconds==60 &&
             Wait(("retry-after","2"),("x-ratelimit-remaining-requests","0"),("x-ratelimit-reset-requests","1h2m")).TotalSeconds==3720 && Wait(("retry-after","9999999")).TotalSeconds==86400,"waiting times");
        Need(Backup(s,"Groq")==Groq[1] && Usual("Groq",Groq[2])==Groq[0] && Backup(s,"OpenAI")=="" && Backup(s,"Custom")=="","usual ones");
        s.Put("GroqBackup","None");Need(Backup(s,"Groq")=="","switched off");s.Put("GroqBackup","");
        int port;using(var free=new System.Net.Sockets.TcpListener(IPAddress.Loopback,0)){free.Start();port=((IPEndPoint)free.LocalEndpoint).Port;}
        using var server=new HttpListener();server.Prefixes.Add($"http://localhost:{port}/");server.Start();
        var asked=new List<string>();var answers=new Dictionary<string,(int Status,string Body,string Wait)>();
        _=Task.Run(async ()=>{
            try{
                while(true){
                    var call=await server.GetContextAsync();
                    using var json=await JsonDocument.ParseAsync(call.Request.InputStream);string model=json.RootElement.GetProperty("model").GetString()!;
                    lock(asked)asked.Add(model);
                    var (status,body,wait)=answers[model];
                    call.Response.StatusCode=status;if(wait!="")call.Response.Headers["retry-after"]=wait;
                    var bytes=System.Text.Encoding.UTF8.GetBytes(status==200?JsonSerializer.Serialize(new{choices=new[]{new{finish_reason="stop",message=new{content=body}}}}):body);
                    call.Response.OutputStream.Write(bytes);call.Response.Close();
                }
            }catch(Exception e) when(e is HttpListenerException or ObjectDisposedException or InvalidOperationException){}
        });
        s.Put("cleanup","Custom");s.Put("offline","no");s.Put("CustomUrl",$"http://localhost:{port}/v1");s.Put("CustomModel","first");s.Put("CustomBackup","second");
        const string limit="{\"error\":{\"message\":\"Rate limit reached\"}}";
        (string Text,bool Fallback) Tidy()=>Task.Run(()=>Writing.Clean(s,"please send the file","Natural",default)).GetAwaiter().GetResult();
        void Expect(string models,string text,bool fallback,string stood,string what){
            asked.Clear();var got=Tidy();
            Need(string.Join(",",asked)==models && got.Text==text && got.Fallback==fallback && Writing.Stood==stood,what+": "+string.Join(",",asked)+" · "+got+" · "+Writing.Stood+" · "+Writing.Issue);
        }
        answers["first"]=(200,"Please send the file.","");answers["second"]=(200,"Please send the file!","");
        Expect("first","Please send the file.",false,"","not needed");
        answers["first"]=(429,limit,"1");
        Expect("first,second","Please send the file!",false,"second","takes over");
        Expect("second","Please send the file!",false,"second","the first one is left alone while it rests");
        answers["first"]=(200,"Please send the file.","");System.Threading.Thread.Sleep(1300);
        Expect("first","Please send the file.",false,"","back to the first one");
        answers["first"]=answers["second"]=(429,limit,"30");
        Expect("first,second","please send the file",true,"","both at their limit");Need(Writing.Issue.Contains("limit"),"says why");
        Expect("","please send the file",true,"","both resting");
        s.Put("CustomModel","third");s.Put("CustomBackup","fourth");answers["third"]=(429,"{\"error\":{\"code\":\"insufficient_quota\"}}","");answers["fourth"]=(200,"Please send the file!","");
        Expect("third","please send the file",true,"","no credit left");
        answers["third"]=(401,"{}","");Expect("third","please send the file",true,"","a refused key");
        answers["third"]=(503,"{}","");Expect("third,fourth","Please send the file!",false,"fourth","too busy");
        answers["third"]=(429,limit,"30");s.Put("CustomBackup","None");Expect("third","please send the file",true,"","no backup chosen");
        s.Put("offline","yes");Expect("","please send the file",true,"","offline only");s.Put("offline","no");
        foreach(string name in new[]{"CustomUrl","CustomModel","CustomBackup"})s.Put(name,"");s.Put("cleanup","Local");
        server.Stop();
    }
    internal static void Check(Store s){
        void Need(bool ok,string what){if(!ok)throw new Exception("Cloud: "+what);}
        Need(Model(s,"Groq")=="openai/gpt-oss-120b" && Model(s,"OpenAI")=="gpt-6-luna","defaults");
        s.Put("GroqModel","llama-3.3-70b-versatile");s.Put("OpenAIModel","my-model");Need(Model(s,"Groq")=="openai/gpt-oss-120b","retired");
        Refresh(s);Need(s.Get("GroqModel")=="openai/gpt-oss-120b" && s.Get("OpenAIModel")=="my-model","refresh");s.Put("GroqModel",Default("Groq"));s.Put("OpenAIModel",Default("OpenAI"));
        Need(Groq.Concat(OpenAI).All(m=>Current(m)==m),"offered models are current");
        Need(Problem("Groq","m",400,"""{"error":{"message":"x","code":"model_decommissioned"}}""").Contains("does not offer m") && Problem("Groq","m",401,"").Contains("key") &&
             Problem("OpenAI","m",429,"""{"error":{"code":"insufficient_quota"}}""").Contains("credit") && Problem("Groq","m",429,"<html>").Contains("limit") && Problem("Groq","m",400,"""{"error":"x"}""").Contains("400"),"reasons");
        Need(Problem("x.ai","m",400,"""{"error":{"message":"Missing\nsession."}}""",true)=="x.ai said: Missing session" && !Problem("Groq","m",400,"""{"error":{"message":"secret"}}""").Contains("secret"),"own words");
        // Custom service addresses and model lists.
        Need(Address(" https://openrouter.ai/api/v1/ ")=="https://openrouter.ai/api/v1" && Address("https://a.b/v1/chat/completions?x=1")=="https://a.b/v1" && Address("api.a.b/v1")=="https://api.a.b/v1" &&
             Address("localhost:11434/v1")=="http://localhost:11434/v1" && Address("http://192.168.1.5:1234/v1")=="http://192.168.1.5:1234/v1","addresses");
        foreach(string bad in new[]{"","http://a.b/v1","http://8.8.8.8/v1","ftp://a.b","https://me:pass@a.b/v1","not an address","http://localhost.evil.com"})Need(Address(bad)==null,"refuses "+bad);
        Need(List("""{"data":[{"id":"b"},{"id":"a","type":"chat"},{"id":"v","type":"embedding"},{"id":7}]}""").SequenceEqual(["a","b"]) && List("""{"models":[{"name":"q"}]}""").Single()=="q" &&
             List("""[{"id":"z"}]""").Single()=="z" && List("""{"data":null}""").Length==0 && List("{}").Length==0,"model lists");
        Need(!Ready(s,"Custom"),"custom not set");s.Put("CustomUrl","https://api.example.com/v1");s.Put("CustomModel","gpt-4o-mini");
        s.Put("cleanup","Custom");s.Put("offline","no");Need(VoiceEdit.Provider(s)=="Custom" && Name(s,"Custom")=="api.example.com" && Model(s,"Custom")=="gpt-4o-mini","custom without a key");
        s.Put("offline","yes");Need(VoiceEdit.Provider(s)!="Custom","custom offline");s.Put("offline","no");s.Put("CustomUrl","");s.Put("CustomModel","");
        CheckBackup(s);
        // Cleanup and summaries are chosen separately.
        s.Put("GroqKey","test");s.Put("OpenAIKey","test");s.Put("cleanup","Groq");Need(MeetingSummary.Service(s)=="Groq","follows cleanup until chosen");
        s.Put("summary-service","OpenAI");Need(MeetingSummary.Service(s)=="OpenAI" && VoiceEdit.Provider(s)=="Groq","separate");
        s.Put("offline","yes");Need(MeetingSummary.Service(s)!="OpenAI","offline");s.Put("offline","no");
        s.Put("cleanup","Local");Need(MeetingSummary.Service(s)=="OpenAI","local cleanup");
        s.Put("summary-service","None");Need(MeetingSummary.Service(s)=="","none");
        s.Put("summary-service","");s.Put("GroqKey","");s.Put("OpenAIKey","");
    }
}
