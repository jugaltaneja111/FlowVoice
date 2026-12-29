using System;
using System.IO;
using System.Linq;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;
using NAudio.Wave;

namespace FlowVoice;

// Audio remains in this process. Each part is an independently decodable WAV, made when it is needed:
// a dictation is held here, a meeting is read from the store one part at a time.
sealed class Capture : IDisposable {
    internal static TimeSpan Limit(bool note)=>TimeSpan.FromMinutes(note?120:10);
    // Bytes before the sound in a part.
    internal const int Head=46;
    readonly WaveFormat format;
    readonly int partSize;
    readonly Queue<Func<byte[]>> parts=new();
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
    // A stored recording. Its blocks can be of any size, and one can lie across two parts.
    internal Capture(WaveFormat format,int seconds,IEnumerable<(long Id,int Size)> blocks,Func<IEnumerable<long>,IEnumerable<byte[]>> read):this(format,seconds){
        var slices=new List<(long Id,int From,int Count)>();int held=0;
        void Close(){
            if(held==0)return;
            var own=slices.ToArray();int total=held;slices.Clear();held=0;
            parts.Enqueue(()=>{
                using var wav=new MemoryStream(total+64);
                using(var file=new WaveFileWriter(wav,format))foreach(var (s,block) in own.Zip(read(own.Select(s=>s.Id)))){
                    // The measured length sets the times, whatever the block turns out to hold.
                    int have=Math.Clamp(block.Length-s.From,0,s.Count);
                    if(have>0)file.Write(block,s.From,have);
                    if(have<s.Count)file.Write(new byte[s.Count-have],0,s.Count-have);
                }
                return wav.ToArray();
            });
        }
        foreach(var (id,length) in blocks)for(int at=0;at<length;){
            int take=Math.Min(length-at,partSize-held);
            slices.Add((id,at,take));at+=take;held+=take;Length+=take;
            if(held==partSize)Close();
        }
        Close();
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
            var wav=buffer!.ToArray();parts.Enqueue(()=>wav);
            writer=null;buffer=null;size=0;
        }
    }
    internal async Task<string> Finish(Func<byte[],CancellationToken,Task<string>> submit,Action<int,int> progress,CancellationToken token) {
        int total=Remaining+transcripts.Count;
        while(Remaining>0) {
            token.ThrowIfCancellationRequested();
            progress(transcripts.Count+1,total);
            // Opening five minutes of a meeting takes a moment, so it does not hold up the screen.
            var wav=await Task.Run(parts.Peek(),token);
            var text=await submit(wav,token);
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
        // Stored blocks of uneven sizes give the same parts as the same sound written at once.
        var sound=new byte[100002];new Random(1).NextBytes(sound);
        int[] sizes=[30000,40002,2,20000,9998];var starts=sizes.Select((_,i)=>sizes.Take(i).Sum()).ToArray();int opened=0;
        using var stored=new Capture(new WaveFormat(16000,16,1),1,sizes.Select((n,i)=>((long)i,n)),ids=>ids.Select(i=>{opened++;return sound[starts[i]..(starts[i]+sizes[i])];}));
        using var whole=new Capture(new WaveFormat(16000,16,1),1);whole.Write(sound,sound.Length);whole.Seal();
        string Parts(Capture c){var found=new List<string>();c.Finish((wav,_)=>{found.Add(Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(wav)));return Task.FromResult("");},(_,_)=>{},default).GetAwaiter().GetResult();return string.Join(" ",found);}
        if(whole.parts.Peek()().Length!=32000+Head || stored.Length!=100002 || stored.Remaining!=4 || opened!=0 || Parts(stored)!=Parts(whole))throw new Exception("Stored parts");
        if(string.Join(" ",sample.Turns.Select(t=>t.Start+t.Text))!="0.251 1.253 2.254")throw new Exception("Turn times");
    }
}
