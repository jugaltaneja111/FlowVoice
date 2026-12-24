using System;
using System.Linq;
using System.Net.Http;
using System.Net.Http.Json;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;

namespace FlowVoice;
// A reason that can be shown to the person as it is.
sealed class CloudProblem(string message):InvalidOperationException(message);

// Text requests to OpenAI and Groq, for dictation cleanup, voice edits and meeting summaries.
static class CloudText {
    static readonly HttpClient http=new(new HttpClientHandler{AllowAutoRedirect=false}){Timeout=TimeSpan.FromMinutes(4)};
    internal static readonly string[] Groq=["openai/gpt-oss-120b","openai/gpt-oss-20b","qwen/qwen3.8-27b"],OpenAI=["gpt-6-luna","gpt-6.1-terra"];
    internal static string Default(string provider)=>provider=="Groq"?Groq[0]:OpenAI[0];
    // Models these services have shut down, or will by January 2027, that FlowVoice used or people may have typed.
    internal static string Current(string model)=>model.Trim().ToLowerInvariant() switch{
        "llama-3.3-70b-versatile" or "qwen/qwen3-32b" or "meta-llama/llama-4-scout-17b-16e-instruct"=>"openai/gpt-oss-120b",
        "llama-3.1-8b-instant"=>"openai/gpt-oss-20b","qwen/qwen3.6-27b"=>"qwen/qwen3.8-27b",
        "gpt-5-mini" or "gpt-5-mini-2025-08-07" or "gpt-5-nano" or "gpt-5-nano-2025-08-07" or "gpt-4o-mini" or "gpt-4o-mini-2024-07-18"=>"gpt-6-luna",
        _=>model.Trim()};
    internal static string Model(Store s,string provider)=>Current(s.Get(provider+"Model") is {Length:>0} m?m:Default(provider));
    // Saves the replacement, so other devices on the account get it too.
    internal static void Refresh(Store s){
        foreach(string provider in new[]{"OpenAI","Groq"})
            if(s.Get(provider+"Model") is {Length:>0} old && Current(old)!=old)s.Put(provider+"Model",Current(old));
    }
    internal static string Problem(string provider,string model,int status,string body){
        string code="";
        try{using var json=JsonDocument.Parse(body);if(json.RootElement.TryGetProperty("error",out var e) && e.ValueKind==JsonValueKind.Object && e.TryGetProperty("code",out var c))code=c.ToString();}catch(JsonException){}
        if(code is "model_not_found" or "model_decommissioned" || status==404)return provider+" does not offer "+model+". Choose another model in Settings → Speech";
        if(code=="insufficient_quota" || status==402)return "Your "+provider+" account has no credit left";
        return status switch{
            401=>provider+" refused the key. Check it in Settings → Speech",
            403=>provider+" does not allow this key to use "+model,
            413=>"The text is too long for your "+provider+" plan",
            429=>"Your "+provider+" limit is used up for now. Try again later",
            >=500=>provider+" is having trouble. Try again soon",
            _=>provider+" could not process this. Error "+status};
    }
    // With patience, waits when a free plan allows only so much text a minute.
    internal static async Task<string> Send(string provider,string key,string model,string system,string user,bool patient,CancellationToken ct){
        bool groq=provider=="Groq";
        // These models think before answering. A little is enough here, and thinking counts towards the limits.
        string? effort=model.StartsWith("openai/gpt-oss",StringComparison.Ordinal) || model.StartsWith("gpt-6",StringComparison.Ordinal)?"low":model.StartsWith("qwen/",StringComparison.Ordinal)?"none":null;
        try{
            for(int attempt=0;;attempt++){
                using var request=new HttpRequestMessage(HttpMethod.Post,groq?"https://api.groq.com/openai/v1/chat/completions":"https://api.openai.com/v1/chat/completions");
                if(!request.Headers.TryAddWithoutValidation("Authorization","Bearer "+key))throw new CloudProblem(Problem(provider,model,401,""));
                request.Content=JsonContent.Create(new{model,messages=new[]{new{role="system",content=system},new{role="user",content=user}},reasoning_effort=effort},
                    options:new(){DefaultIgnoreCondition=System.Text.Json.Serialization.JsonIgnoreCondition.WhenWritingNull});
                using var response=await http.SendAsync(request,ct);
                string body=await response.Content.ReadAsStringAsync(ct);
                if((int)response.StatusCode==429 && patient && attempt<6 && !body.Contains("insufficient_quota") &&
                   (response.Headers.RetryAfter?.Delta??TimeSpan.FromSeconds(20)) is var wait && wait<TimeSpan.FromSeconds(90)){await Task.Delay(wait+TimeSpan.FromSeconds(1),ct);continue;}
                if(!response.IsSuccessStatusCode)throw new CloudProblem(Problem(provider,model,(int)response.StatusCode,body));
                using var json=JsonDocument.Parse(body);
                var choice=json.RootElement.GetProperty("choices")[0];var message=choice.GetProperty("message");
                if(message.TryGetProperty("refusal",out var no) && no.ValueKind!=JsonValueKind.Null)throw new CloudProblem(provider+" declined this text");
                if(choice.GetProperty("finish_reason").GetString()!="stop")throw new CloudProblem("The reply was cut short. Nothing was changed");
                return message.GetProperty("content").GetString()??"";
            }
        }
        catch(HttpRequestException){throw new CloudProblem("Could not reach "+provider+". Check your internet connection");}
        catch(OperationCanceledException) when(!ct.IsCancellationRequested){throw new CloudProblem(provider+" took too long to answer");}
        catch(Exception e) when(e is JsonException or System.Collections.Generic.KeyNotFoundException){throw new CloudProblem(provider+" sent a reply FlowVoice could not read");}
    }
    internal static async Task<string> Try(string provider,string key,string model){
        if(key.Trim()=="")return "";
        using var soon=new CancellationTokenSource(TimeSpan.FromSeconds(40));
        try{await Send(provider,key.Trim(),model.Trim(),"Reply with the word OK.","OK?",false,soon.Token);return provider+" works with "+model.Trim()+".";}
        catch(CloudProblem e){return e.Message+".";}
        catch(OperationCanceledException){return provider+" took too long to answer.";}
    }
    internal static void Check(Store s){
        void Need(bool ok,string what){if(!ok)throw new Exception("Cloud: "+what);}
        Need(Model(s,"Groq")=="openai/gpt-oss-120b" && Model(s,"OpenAI")=="gpt-6-luna","defaults");
        s.Put("GroqModel","llama-3.3-70b-versatile");s.Put("OpenAIModel","my-model");Need(Model(s,"Groq")=="openai/gpt-oss-120b","retired");
        Refresh(s);Need(s.Get("GroqModel")=="openai/gpt-oss-120b" && s.Get("OpenAIModel")=="my-model","refresh");s.Put("GroqModel","");s.Put("OpenAIModel","");
        Need(Groq.Concat(OpenAI).All(m=>Current(m)==m),"offered models are current");
        Need(Problem("Groq","m",400,"""{"error":{"message":"x","code":"model_decommissioned"}}""").Contains("does not offer m") && Problem("Groq","m",401,"").Contains("key") &&
             Problem("OpenAI","m",429,"""{"error":{"code":"insufficient_quota"}}""").Contains("credit") && Problem("Groq","m",429,"<html>").Contains("limit") && Problem("Groq","m",400,"""{"error":"x"}""").Contains("400"),"reasons");
        // Cleanup and summaries are chosen separately.
        s.Put("GroqKey","test");s.Put("OpenAIKey","test");s.Put("cleanup","Groq");Need(MeetingSummary.Service(s)=="Groq","follows cleanup until chosen");
        s.Put("summary-service","OpenAI");Need(MeetingSummary.Service(s)=="OpenAI" && VoiceEdit.Provider(s)=="Groq","separate");
        s.Put("offline","yes");Need(MeetingSummary.Service(s)!="OpenAI","offline");s.Put("offline","no");
        s.Put("cleanup","Local");Need(MeetingSummary.Service(s)=="OpenAI","local cleanup");
        s.Put("summary-service","None");Need(MeetingSummary.Service(s)=="","none");
        s.Put("summary-service","");s.Put("GroqKey","");s.Put("OpenAIKey","");
    }
}
