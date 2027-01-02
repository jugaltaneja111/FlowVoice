using System;
using System.IO;
using System.Diagnostics;
using System.Linq;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Text.Json;
using System.Collections.Generic;
using LLama;
using LLama.Common;
using Whisper.net;
using SherpaOnnx;
using NAudio.Wave;

namespace FlowVoice;
sealed record InferenceRequest(byte[]? Audio,string Language,string Prompt);
static class Inference {
    // One child per engine isolates the two different native ggml runtimes.
    // No files, network listener or command-line arguments carry user content.
    static readonly Dictionary<string,Process> children=new();
    static readonly SemaphoreSlim gate=new(1);
    static CancellationTokenSource? idle;
    internal static void Stop(){
        idle?.Cancel();
        foreach(var p in children.Values){
            // Until it is gone, it still holds its model files.
            try{if(!p.HasExited){p.Kill();p.WaitForExit(3000);}}catch{}
            p.Dispose();
        }
        children.Clear();
    }
    // The most memory any of the running processes has needed, for checks.
    internal static long Most(){long most=0;foreach(var p in children.Values)try{p.Refresh();most=Math.Max(most,p.PeakWorkingSet64);}catch{}return most;}
    static async Task Unload(CancellationToken ct){
        try{await Task.Delay(TimeSpan.FromMinutes(3),ct);if(!ct.IsCancellationRequested)Stop();}
        catch(OperationCanceledException){}
    }
    internal static async Task<string> Run(Model model,InferenceRequest request,bool gpu,CancellationToken ct){
        await gate.WaitAsync(ct);
        try{
            idle?.Cancel();
            if(!model.Ready)throw new InvalidOperationException("Download "+model.Title+" in Models first.");
            using var deadline=CancellationTokenSource.CreateLinkedTokenSource(ct);
            deadline.CancelAfter(TimeSpan.FromMinutes(8));
            var token=deadline.Token;
            string key=model.Id+(gpu?"-gpu":"");
            if(!children.TryGetValue(key,out var p) || p.HasExited){
                p?.Dispose();
                var start=new ProcessStartInfo(Environment.ProcessPath!){
                    UseShellExecute=false,CreateNoWindow=true,RedirectStandardInput=true,RedirectStandardOutput=true,
                    StandardInputEncoding=new UTF8Encoding(false),StandardOutputEncoding=new UTF8Encoding(false)
                };
                start.ArgumentList.Add("--local-worker");start.ArgumentList.Add(model.Id);start.ArgumentList.Add(gpu?"gpu":"cpu");
                children[key]=p=Process.Start(start)!;
            }
            await p.StandardInput.WriteLineAsync(JsonSerializer.Serialize(request).AsMemory(),token);
            await p.StandardInput.FlushAsync(token);
            while(await p.StandardOutput.ReadLineAsync(token) is string line){
                if(line.StartsWith("FV:",StringComparison.Ordinal))return JsonSerializer.Deserialize<string>(line[3..])??"";
            }
            throw new IOException();
        }catch(Exception) when(!ct.IsCancellationRequested){
            Stop();
            throw new InvalidOperationException(model.Id+" unavailable. Check Models or try CPU. Audio kept for retry.");
        }catch{Stop();throw;}
        finally{idle=new();_=Unload(idle.Token);gate.Release();}
    }
    static (string Text,float[]? Times,string[]? Tokens) Offline(OfflineRecognizer engine,float[] audio){
        using var stream=engine.CreateStream();
        stream.AcceptWaveform(16000,audio);engine.Decode(stream);
        var r=stream.Result;return (r.Text.Trim(),r.Timestamps,r.Tokens);
    }
    // The model sometimes starts Hindi in Arabic script. Languages that use the script are left alone.
    internal static bool MistookHindi(string text,string language)=>
        !new[]{"ur","ar","fa","ps","sd","ks","ug"}.Contains(language.Split('-')[0].ToLowerInvariant()) && text.Any(c=>c is >='\u0600' and <='\u06FF');
    // Silence around the clip lets the streaming model settle on the first word and finish the last.
    internal const float Lead=.5f;
    internal static (string Text,float[]? Times,string[]? Tokens) Streaming(OnlineRecognizer engine,float[] audio,string language){
        using var stream=engine.CreateStream();
        stream.SetOption("language",language==""?"auto":language);
        int lead=(int)(16000*Lead);
        var padded=new float[lead+audio.Length+32000];audio.CopyTo(padded,lead);
        stream.AcceptWaveform(16000,padded);stream.InputFinished();
        while(engine.IsReady(stream))engine.Decode(stream);
        var r=engine.GetResult(stream);
        return (r.Text.Trim(),r.Timestamps?.Select(t=>t-Lead).ToArray(),r.Tokens);
    }
    static List<Voice> Tell(OfflineSpeakerDiarization changes,SpeakerEmbeddingExtractor voice,byte[] audio){
        using var wav=new WaveFileReader(new MemoryStream(audio));
        var pcm=new byte[wav.Length];wav.ReadExactly(pcm,0,pcm.Length);
        var floats=new float[pcm.Length/2];for(int i=0;i<floats.Length;i++)floats[i]=BitConverter.ToInt16(pcm,2*i)/32768f;
        var found=new List<Voice>();
        if(floats.All(x=>x==0))return found;
        foreach(var s in changes.Process(floats).OrderBy(s=>s.Start)){
            int from=Math.Clamp((int)(s.Start*16000),0,floats.Length),to=Math.Clamp((int)(s.End*16000),from,floats.Length);
            using var stream=voice.CreateStream();
            stream.AcceptWaveform(16000,floats[from..to]);stream.InputFinished();
            found.Add(new(s.Start,s.End,voice.IsReady(stream)?voice.Compute(stream):[]));
        }
        return found;
    }
    internal static async Task<int> Worker(string id,bool gpu){
        try{
            using var input=new StreamReader(Console.OpenStandardInput(),Encoding.UTF8);
            using var output=new StreamWriter(Console.OpenStandardOutput(),new UTF8Encoding(false)){AutoFlush=true};
            if(id=="echo"){
                await output.WriteLineAsync("FV:"+JsonSerializer.Serialize(await input.ReadLineAsync()));return 0;
            }
            var model=Model.For(id);
            var locks=new List<FileStream>();
            for(int i=0;i<model.Parts.Length;i++){
                var f=File.Open(model.PathAt(i),FileMode.Open,FileAccess.Read,FileShare.Read);
                locks.Add(f);await Model.Verify(f,model.Parts[i],default);
            }
            WhisperFactory? whisper=null;OfflineRecognizer? parakeet=null;OnlineRecognizer? nemotron=null;
            LLamaWeights? weights=null;ModelParams? options=null;
            OfflineSpeakerDiarization? changes=null;SpeakerEmbeddingExtractor? voice=null;
            if(model==Model.Tiny || model==Model.Paragraphs){
                using var tiny=new TinyAsr();
                while(await input.ReadLineAsync() is string asked){
                    var job=JsonSerializer.Deserialize<InferenceRequest>(asked)!;
                    // Without audio it is a text that needs paragraphs.
                    string answer=job.Audio==null?tiny.Split(job.Prompt):JsonSerializer.Serialize(tiny.Read(job.Audio,job.Language.Split(','),job.Prompt));
                    await output.WriteLineAsync("\nFV:"+JsonSerializer.Serialize(answer));
                }
                GC.KeepAlive(locks);return 0;
            }
            if(model==Model.Whisper || model==Model.Hinglish)whisper=WhisperFactory.FromPath(model.PathAt(0));
            else if(model==Model.Parakeet){
                var config=new OfflineRecognizerConfig();
                config.FeatConfig.SampleRate=16000;config.FeatConfig.FeatureDim=80;
                config.ModelConfig.Transducer.Encoder=model.PathAt(0);
                config.ModelConfig.Transducer.Decoder=model.PathAt(1);
                config.ModelConfig.Transducer.Joiner=model.PathAt(2);
                config.ModelConfig.Tokens=model.PathAt(3);
                config.ModelConfig.NumThreads=Model.Threads;config.ModelConfig.Provider="cpu";
                config.ModelConfig.ModelType="nemo_transducer";config.DecodingMethod="greedy_search";
                parakeet=new OfflineRecognizer(config);
            }else if(model==Model.Nemotron){
                var config=new OnlineRecognizerConfig();
                config.FeatConfig.SampleRate=16000;config.FeatConfig.FeatureDim=80;
                config.ModelConfig.Transducer.Encoder=model.PathAt(0);
                config.ModelConfig.Transducer.Decoder=model.PathAt(1);
                config.ModelConfig.Transducer.Joiner=model.PathAt(2);
                config.ModelConfig.Tokens=model.PathAt(3);
                config.ModelConfig.NumThreads=Model.Threads;config.ModelConfig.Provider="cpu";
                config.DecodingMethod="greedy_search";
                nemotron=new OnlineRecognizer(config);
            }else if(model.Id=="Voices"){
                var config=new OfflineSpeakerDiarizationConfig();
                config.Segmentation.Pyannote.Model=model.PathAt(0);config.Segmentation.NumThreads=Model.Threads;
                config.Embedding.Model=model.PathAt(1);config.Embedding.NumThreads=Model.Threads;
                config.Clustering.NumClusters=-1;config.Clustering.Threshold=.5f;
                config.MinDurationOn=.2f;config.MinDurationOff=.3f;
                changes=new OfflineSpeakerDiarization(config);
                var describe=new SpeakerEmbeddingExtractorConfig();
                describe.Model=model.PathAt(1);describe.NumThreads=Model.Threads;
                voice=new SpeakerEmbeddingExtractor(describe);
            }else{
                LLama.Native.NativeLibraryConfig.All.WithCuda(false).WithVulkan(gpu).WithAutoFallback(true);
                options=new ModelParams(model.PathAt(0)){ContextSize=4096,GpuLayerCount=gpu?99:0,Threads=Model.Threads};
                weights=LLamaWeights.LoadFromFile(options);
            }
            while(await input.ReadLineAsync() is string line){
                var req=JsonSerializer.Deserialize<InferenceRequest>(line)!;
                var result=new StringBuilder();
                if(changes!=null && voice!=null){
                    await output.WriteLineAsync("\nFV:"+JsonSerializer.Serialize(JsonSerializer.Serialize(Tell(changes,voice,req.Audio!))));continue;
                }
                var heard=new List<Segment>();
                if(whisper!=null){
                    var builder=whisper.CreateBuilder().WithThreads(Model.Threads).WithLanguage(req.Language==""?"auto":req.Language);
                    if(req.Prompt!="")builder=builder.WithPrompt(req.Prompt);
                    using var processor=builder.Build();
                    using var wav=new MemoryStream(req.Audio!);
                    await foreach(var segment in processor.ProcessAsync(wav)){
                        result.Append(segment.Text.Trim()).Append(' ');
                        heard.Add(new(segment.Start.TotalSeconds,segment.End.TotalSeconds,segment.Text.Trim()));
                    }
                }else if(parakeet!=null || nemotron!=null){
                    using var wav=new WaveFileReader(new MemoryStream(req.Audio!));
                    if(wav.WaveFormat.SampleRate!=16000 || wav.WaveFormat.Channels!=1 || wav.WaveFormat.BitsPerSample!=16)return 3;
                    var pcm=new byte[wav.Length];wav.ReadExactly(pcm,0,pcm.Length);
                    foreach(var (from,to) in parakeet!=null?Conversation.Windows(pcm):Conversation.Phrases(pcm).SelectMany(p=>Conversation.Windows(pcm,p.From,p.To))){
                        var floats=new float[(to-from)/2];
                        for(int i=0;i<floats.Length;i++)floats[i]=BitConverter.ToInt16(pcm,from+2*i)/32768f;
                        var part=parakeet!=null?Offline(parakeet,floats):Streaming(nemotron!,floats,req.Language);
                        if(nemotron!=null && MistookHindi(part.Text,req.Language)){
                            var again=Streaming(nemotron,floats,"hi-IN");
                            if(again.Text!="")part=again;
                        }
                        result.Append(part.Text).Append(' ');
                        double offset=from/32000d,length=(to-from)/32000d;
                        var times=part.Times;var tokens=part.Tokens;
                        if(times!=null && tokens!=null && times.Length==tokens.Length && times.Length>0)
                            heard.AddRange(Core.Group(tokens.Select((t,i)=>(offset+Math.Clamp(times[i],0,length),offset+Math.Clamp(times[i]+.1,0,length),t.Replace('▁',' ')))));
                        else if(part.Text!="")heard.Add(new(offset,offset+length,part.Text));
                    }
                }else{
                    var executor=new StatelessExecutor(weights!,options!){ApplyTemplate=false};
                    var settings=new InferenceParams{MaxTokens=1200,AntiPrompts=["<|im_end|>","<|im_start|>"],
                        SamplingPipeline=new LLama.Sampling.DefaultSamplingPipeline{Temperature=0.2f}};
                    int count=0;
                    await foreach(string piece in executor.InferAsync(req.Prompt,settings)){
                        result.Append(piece);if(++count>=1200)return 4;
                    }
                    if(result.ToString().Contains("<think>"))return 5;
                }
                await output.WriteLineAsync("\nFV:"+JsonSerializer.Serialize(model==Model.Qwen?result.ToString().Trim():
                    JsonSerializer.Serialize(new Heard(result.ToString().Trim(),heard.ToArray()))));
                GC.KeepAlive(locks);
            }
            return 0;
        }catch{return 2;}
    }
}