using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading.Tasks;
using NAudio.Wave;

namespace FlowVoice;

// Left channel is the microphone, right channel is Windows playback.
// Each side is transcribed separately, then placed in time order.
static class Conversation {
    const double FrameSeconds=.03;
    // Playback is exact silence when nothing plays. A microphone always has some noise.
    const double MicFloor=60,PlaybackFloor=20;

    internal static Segment[] Group(IEnumerable<(double Start,double End,string Text)> words) {
        var result=new List<Segment>();
        var text=new StringBuilder();double start=0,end=0;
        void Close(){
            string t=text.ToString().Trim();
            if(t!="")result.Add(new(start,end,t));
            text.Clear();
        }
        foreach(var w in words) {
            bool blank=string.IsNullOrWhiteSpace(w.Text);
            if(text.Length>0 && !blank && (w.Start-end>.8 || (Regex.IsMatch(text.ToString(),@"[.!?।]\s*$") && w.Start-end>.25)))Close();
            if(text.Length==0){if(blank)continue;start=w.Start;}
            text.Append(w.Text);
            if(!blank)end=Math.Max(start,w.End);
        }
        Close();
        return result.ToArray();
    }

    // Parakeet needs short input. Cut in the quietest tenth of a second so words stay whole.
    internal static IEnumerable<(int From,int To)> Windows(byte[] pcm) {
        const int second=32000,slice=3200;
        int from=0;
        while(pcm.Length-from>25*second) {
            int best=from+25*second-slice;double low=double.MaxValue;
            for(int at=from+19*second;at+slice<=from+25*second;at+=slice/2) {
                double level=Level(pcm,at,slice);
                if(level<low){low=level;best=at+slice/2;}
            }
            best-=best%2;
            yield return (from,best);from=best;
        }
        if(from<pcm.Length)yield return (from,pcm.Length-pcm.Length%2);
    }
    static double Level(byte[] pcm,int from,int length) {
        double sum=0;int n=0;
        for(int i=from;i+1<from+length && i+1<pcm.Length;i+=2){double v=BitConverter.ToInt16(pcm,i);sum+=v*v;n++;}
        return n==0?0:Math.Sqrt(sum/n);
    }
    static bool Sound(byte[] pcm,double start,double end,double floor) {
        int frame=(int)(16000*FrameSeconds)*2;
        int from=Math.Max(0,(int)(start*16000)*2),to=Math.Min(pcm.Length,(int)(end*16000)*2);
        for(int at=from;at<to;at+=frame)if(Level(pcm,at,frame)>floor)return true;
        return false;
    }

    internal static async Task<string> Transcribe(byte[] stereo,Func<byte[],Task<Heard>> recognize) {
        using var reader=new WaveFileReader(new MemoryStream(stereo));
        var both=new byte[reader.Length-reader.Length%4];reader.ReadExactly(both,0,both.Length);
        async Task<Segment[]> Side(int offset,double floor) {
            var pcm=new byte[both.Length/2];
            for(int i=0,j=offset;i<pcm.Length;i+=2,j+=4){pcm[i]=both[j];pcm[i+1]=both[j+1];}
            double length=pcm.Length/32000d;
            if(!Sound(pcm,0,length,floor))return [];
            using var buffer=new MemoryStream();
            using(var writer=new WaveFileWriter(buffer,new WaveFormat(16000,16,1)))writer.Write(pcm,0,pcm.Length);
            var heard=await recognize(buffer.ToArray());
            var parts=heard.Segments.Length>0?heard.Segments:heard.Text==""?[]:new[]{new Segment(0,length,heard.Text)};
            // Speech models can invent captions for silence. Keep only text that has sound behind it.
            return parts.Where(s=>Sound(pcm,s.Start-.3,s.End+.3,floor)).ToArray();
        }
        var me=await Side(0,MicFloor);
        return Merge(me,await Side(2,PlaybackFloor));
    }

    static string[] Words(string text)=>Regex.Matches(text.ToLowerInvariant(),@"[\p{L}\p{M}\p{N}]+").Select(m=>m.Value).ToArray();
    internal static string Merge(Segment[] me,Segment[] others) {
        // Without headphones the microphone hears the other side too. Those words are already under Others.
        bool Echo(Segment s) {
            var spoken=Words(s.Text);
            if(spoken.Length<3)return false;
            var near=others.Where(o=>o.Start<s.End+1 && o.End>s.Start-1).SelectMany(o=>Words(o.Text)).ToHashSet();
            return spoken.Count(near.Contains)>=.8*spoken.Length;
        }
        var turns=me.Where(s=>!Echo(s)).Select(s=>("Me",s)).Concat(others.Select(s=>("Others",s))).OrderBy(x=>x.s.Start);
        var result=new StringBuilder();string speaker="";
        foreach(var (who,s) in turns) {
            if(who!=speaker){if(result.Length>0)result.Append('\n');result.Append(who).Append(": ");speaker=who;}
            else result.Append(' ');
            result.Append(s.Text.Trim());
        }
        return result.ToString();
    }

    internal static void Check() {
        var groups=Group([(0,.3,"Hello"),(.3,.35," "),(.35,.6,"there."),(1,1.4,"Next"),(3,3.2,"later")]);
        if(!groups.Select(g=>g.Text).SequenceEqual(["Hello there.","Next","later"]))throw new Exception("Segment groups");
        string text=Merge([new(0,1,"Can you hear me"),new(5,7,"please send the invoice today"),new(9,10,"Yes I will")],
            [new(2,3,"Yes"),new(5,7,"Please send the invoice today.")]);
        if(text!="Me: Can you hear me\nOthers: Yes Please send the invoice today.\nMe: Yes I will")throw new Exception("Speaker order "+text);

        var pcm=new byte[60*32000];
        for(int i=0;i<pcm.Length;i+=2)pcm[i+1]=(byte)(i/32000==22?0:20);
        var cuts=Windows(pcm).ToArray();
        if(cuts[0].From!=0 || cuts[^1].To!=pcm.Length || cuts[0].To/32000!=22 || cuts.Any(c=>c.To-c.From>25*32000) ||
           cuts.Zip(cuts.Skip(1)).Any(p=>p.First.To!=p.Second.From))throw new Exception("Window cuts");

        // Two seconds: microphone speaks first, playback stays silent.
        using var buffer=new MemoryStream();
        using(var writer=new WaveFileWriter(buffer,new WaveFormat(16000,16,2)))
            for(int i=0;i<32000;i++){writer.WriteByte(0);writer.WriteByte((byte)(i<16000?10:0));writer.WriteByte(0);writer.WriteByte(0);}
        int calls=0;
        string note=Transcribe(buffer.ToArray(),wav=>{calls++;return Task.FromResult(new Heard("x",[new(0,.9,"Real words"),new(1.4,1.9,"Thanks for watching")]));}).GetAwaiter().GetResult();
        if(calls!=1 || note!="Me: Real words")throw new Exception("Silent side");
    }
}
