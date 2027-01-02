using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Text;
using System.Text.Encodings.Web;
using System.Text.Json;
using System.Threading.Tasks;
using NAudio.Wave;

namespace FlowVoice;
// Uses the real speech models, which are downloaded as the app does it. Started by hand only.
//   --speech packs result.txt                       downloads every TinyASR language, loads it and removes it again
//   --speech TinyASR:hi,en folder                   writes down folder/0.wav, 1.wav and so on, into folder/<engine>.json
static class SpeechCheck {
    static readonly JsonSerializerOptions plain=new(){Encoder=JavaScriptEncoder.UnsafeRelaxedJsonEscaping};
    static byte[] Silence(){
        using var buffer=new MemoryStream();
        using(var writer=new WaveFileWriter(buffer,new WaveFormat(16000,16,1)))writer.Write(new byte[32000],0,32000);
        return buffer.ToArray();
    }
    static async Task Packs(Action<string> say){
        foreach(var pack in Languages.Packs){
            var clock=Stopwatch.StartNew();
            await pack.Install(new Progress<double>(),default);long loaded=clock.ElapsedMilliseconds;
            var codes=Languages.In(pack).SelectMany(t=>Languages.Variants(t.Code)).ToArray();
            foreach(string code in codes){
                var heard=await new Route("TinyASR",true,"None",false,Spoken:[code]).Local("TinyASR",Silence(),new("Global","",""),default);
                if(heard.Text!="" || heard.Missed)throw new Exception(code+" heard words in silence: "+heard.Text);
            }
            say($"OK {pack.Title} ({string.Join(' ',codes)}): downloaded in {loaded/1000d:0.0} s, loaded and read in {(clock.ElapsedMilliseconds-loaded)/1000d:0.0} s");
            Inference.Stop();pack.Remove();
            if(pack.Ready)throw new Exception("Not removed: "+pack.Title);
        }
        say("All "+Languages.Packs.Length+" files and "+Languages.All.Length+" languages work.");
    }
    static async Task Clips(string engine,string folder,Action<string> say){
        var parts=engine.Split(':');string[] codes=parts.Length>1?parts[1].Split(','):[];
        foreach(var model in codes.Length>0?codes.Select(Languages.Pack).Distinct():[Model.For(parts[0])])if(!model.Ready)await model.Install(new Progress<double>(),default);
        var route=new Route(parts[0],true,"None",false,Spoken:codes);var heard=new List<string>();double sound=0;var clock=new Stopwatch();double first=0;
        for(int i=0;File.Exists(Path.Combine(folder,i+".wav"));i++){
            byte[] wav=File.ReadAllBytes(Path.Combine(folder,i+".wav"));using(var reader=new WaveFileReader(new MemoryStream(wav)))sound+=reader.TotalTime.TotalSeconds;
            clock.Start();string text;
            try{text=(await route.Local(parts[0],wav,new("Global","",""),default)).Text;}catch(InvalidOperationException e){text="";say($"{i}: {e.Message}");}
            clock.Stop();heard.Add(text);
            // The first one includes the start of the separate process and loading.
            if(i==0){first=clock.Elapsed.TotalSeconds;}
        }
        string name=engine.Replace(':','-').Replace(',','+');
        File.WriteAllText(Path.Combine(folder,name+".json"),JsonSerializer.Serialize(new{text=heard,letters=heard.Select(Roman.Convert)},plain),new UTF8Encoding(false));
        say($"RESULT {Path.GetFileName(folder)} {engine}: {heard.Count} clips, {sound/60:0.0} min; first answer after {first:0.0} s; then {(clock.Elapsed.TotalSeconds-first)/sound:0.000} of real time; most memory {Inference.Most()/1000000} MB");
    }
    internal static int Run(string what,string where){
        string log=what=="packs"?where:Path.Combine(where,"log.txt");
        void Say(string line)=>File.AppendAllText(log,line+"\n",new UTF8Encoding(false));
        try{Task.Run(()=>what=="packs"?Packs(Say):what=="letters"?Task.Run(()=>File.WriteAllText(Path.Combine(where,"said-letters.json"),JsonSerializer.Serialize(JsonSerializer.Deserialize<string[]>(File.ReadAllText(Path.Combine(where,"said.json")))!.Select(Roman.Convert),plain),new UTF8Encoding(false))):Clips(what,where,Say)).GetAwaiter().GetResult();return 0;}
        catch(Exception e){Say("FAILED "+e);return 1;}
        finally{Inference.Stop();}
    }
}
