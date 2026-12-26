using System;
using System.IO;
using System.Linq;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;
using NAudio.Wave;

namespace FlowVoice;

// Audio remains in this process. Seal each part as an independently decodable WAV.
sealed class Capture : IDisposable {
    internal static TimeSpan Limit(bool note)=>TimeSpan.FromMinutes(note?120:10);
    readonly WaveFormat format;
    readonly int partSize;
    readonly Queue<byte[]> parts=new();
    readonly List<string> transcripts=new();
    // Sound arrives on its own thread, and FlowVoice can be closed while it does.
    readonly object gate=new();
    bool closed;
    MemoryStream? buffer;
    WaveFileWriter? writer;
    int size;
    internal long Length {get;private set;}
    internal double Seconds=>(double)Length/format.AverageBytesPerSecond;
    internal int Channels=>format.Channels;
    internal int Remaining=>parts.Count;
    // Who said what in the parts already transcribed. Times count from the start of the recording.
    internal readonly List<Turn> Turns=new();
    internal readonly List<Voice> Voices=new();
    internal void Keep(IEnumerable<Turn> heard,IEnumerable<Voice>? voices=null){
        double offset=(double)transcripts.Count*partSize/format.AverageBytesPerSecond;
        foreach(var t in heard)Turns.Add(t with{Start=t.Start+offset,End=t.End+offset,Words=t.Words?.Select(w=>w with{Start=w.Start+offset,End=w.End+offset}).ToArray()});
        foreach(var v in voices??[])Voices.Add(v with{Start=v.Start+offset,End=v.End+offset});
    }

    internal Capture(WaveFormat format,int seconds) {
        this.format=format;
        partSize=checked(format.AverageBytesPerSecond*seconds);
        if(partSize<=0)throw new ArgumentOutOfRangeException(nameof(seconds));
    }
    internal void Write(byte[] bytes,int count) {
        lock(gate){
        int offset=0;
        while(offset<count && !closed) {
            if(writer==null) {
                buffer=new MemoryStream();
                writer=new WaveFileWriter(buffer,format);
            }
            int take=Math.Min(count-offset,partSize-size);
            writer.Write(bytes,offset,take);
            size+=take;offset+=take;Length+=take;
            if(size==partSize)Seal();
        }
        }
    }
    internal void Seal() {
        lock(gate){
            if(writer==null)return;
            writer.Dispose();
            parts.Enqueue(buffer!.ToArray());
            writer=null;buffer=null;size=0;
        }
    }
    internal async Task<string> Finish(Func<byte[],CancellationToken,Task<string>> submit,Action<int,int> progress,CancellationToken token) {
        int total=Remaining+transcripts.Count;
        while(Remaining>0) {
            token.ThrowIfCancellationRequested();
            progress(transcripts.Count+1,total);
            var text=await submit(parts.Peek(),token);
            transcripts.Add(text);
            parts.Dequeue();
        }
        return string.Join("\n",transcripts).Trim();
    }
    public void Dispose(){
        lock(gate){closed=true;writer?.Dispose();buffer?.Dispose();writer=null;buffer=null;parts.Clear();transcripts.Clear();}
    }

    internal static void Check(){
        if(Limit(false).TotalMinutes!=10 || Limit(true).TotalMinutes!=120)throw new Exception("Limits");
        using var sample=new Capture(new WaveFormat(16000,16,1),1);
        sample.Write(new byte[70000],70000);
        sample.Seal();
        if(sample.Remaining!=3)throw new Exception("Part count");
        int calls=0;
        Task<string> Fake(byte[] bytes,CancellationToken ct) {
            using var reader=new WaveFileReader(new MemoryStream(bytes));
            if(reader.Length!=(calls==3?6000:32000))throw new Exception("Invalid WAV");
            if(++calls==2)throw new IOException("Retry");
            sample.Keep([new("Me",.25,.5,calls.ToString())]);
            return Task.FromResult(calls.ToString());
        }
        try {sample.Finish(Fake,(_,_)=>{},default).GetAwaiter().GetResult();}catch(IOException){}
        if(sample.Remaining!=2 || sample.Finish(Fake,(_,_)=>{},default).GetAwaiter().GetResult()!="1\n3\n4")
            throw new Exception("Retry duplicated a part");
        var late=new Capture(new WaveFormat(16000,16,1),1);late.Write(new byte[100],100);late.Dispose();late.Write(new byte[70000],70000);late.Seal();late.Dispose();
        if(late.Remaining!=0)throw new Exception("Sound kept after closing");
        if(string.Join(" ",sample.Turns.Select(t=>t.Start+t.Text))!="0.251 1.253 2.254")throw new Exception("Turn times");
    }
}
