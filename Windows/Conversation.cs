using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading.Tasks;
using NAudio.Wave;

namespace FlowVoice;
sealed record Turn(string Speaker,double Start,double End,string Text);

// Left channel is the microphone, right channel is Windows playback.
// Each side is transcribed separately, then placed in time order.
static class Conversation {
    const double FrameSeconds=.03;
    // Silence is relative to the loudest moment, so a soft voice or a low microphone level is kept.
    static double Floor(byte[] pcm) {
        double peak=0;int frame=(int)(16000*FrameSeconds)*2;
        for(int at=0;at<pcm.Length;at+=frame)peak=Math.Max(peak,Level(pcm,at,frame));
        return Math.Clamp(peak*.03,3,60);
    }

    // Nemotron settles on one language as it listens and can lose words after a switch.
    // Start afresh at each real pause. Silence is judged against the nearby floor, so a quiet
    // speaker next to a loud one is not mistaken for a pause. No audio is left out.
    internal static IEnumerable<(int From,int To)> Phrases(byte[] pcm) {
        const int frame=960,perSecond=33,second=32000;
        // Short dictations are split only at long gaps: breaks inside one thought cost more than they gain.
        double pause=pcm.Length>30*second?.6:1.5;
        int count=pcm.Length/frame;
        var levels=new double[count];
        for(int i=0;i<count;i++)levels[i]=Level(pcm,i*frame,frame);
        var floor=new double[count/perSecond+1];
        for(int s=0;s<floor.Length;s++) {
            int a=Math.Max(0,(s-5)*perSecond),b=Math.Min(count,(s+6)*perSecond);
            if(a>=b)continue;
            var near=levels[a..b];Array.Sort(near);
            // Without a pause nearby the floor is speech itself, so also stay well below the loud moments.
            floor[s]=Math.Min(near[near.Length/20]*3,near[near.Length*19/20]*.3);
        }
        int from=0;
        for(int i=0;i<count;i++) {
            int end=i;
            while(end<count && levels[end]<Math.Max(7,floor[end/perSecond]))end++;
            if(end==i)continue;
            int middle=(i+end)/2*frame;
            if((end-i)*.03>=pause && middle-from>=second && pcm.Length-middle>=second){yield return (from,middle);from=middle;}
            i=end;
        }
        if(from<pcm.Length)yield return (from,pcm.Length-pcm.Length%2);
    }

    // Parakeet needs short input. Cut in the quietest tenth of a second so words stay whole.
    internal static IEnumerable<(int From,int To)> Windows(byte[] pcm)=>Windows(pcm,0,pcm.Length);
    internal static IEnumerable<(int From,int To)> Windows(byte[] pcm,int from,int stop) {
        const int second=32000,slice=3200;
        while(stop-from>25*second) {
            int best=from+25*second-slice;double low=double.MaxValue;
            for(int at=from+19*second;at+slice<=from+25*second;at+=slice/2) {
                double level=Level(pcm,at,slice);
                if(level<low){low=level;best=at+slice/2;}
            }
            best-=best%2;
            yield return (from,best);from=best;
        }
        if(from<stop)yield return (from,stop-stop%2);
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

    internal static async Task<List<Turn>> Transcribe(byte[] wav,Func<byte[],Task<Heard>> recognize) {
        using var reader=new WaveFileReader(new MemoryStream(wav));
        if(reader.WaveFormat.Channels==1) {
            var all=await recognize(wav);
            return Order(all.Segments.Length>0?all.Segments:all.Text==""?[]:[new(0,reader.TotalTime.TotalSeconds,all.Text)],[],"Speaker");
        }
        var both=new byte[reader.Length-reader.Length%4];reader.ReadExactly(both,0,both.Length);
        async Task<Segment[]> Side(int offset) {
            var pcm=new byte[both.Length/2];
            for(int i=0,j=offset;i<pcm.Length;i+=2,j+=4){pcm[i]=both[j];pcm[i+1]=both[j+1];}
            double length=pcm.Length/32000d,floor=Floor(pcm);
            if(!Sound(pcm,0,length,floor))return [];
            using var buffer=new MemoryStream();
            using(var writer=new WaveFileWriter(buffer,new WaveFormat(16000,16,1)))writer.Write(pcm,0,pcm.Length);
            var heard=await recognize(buffer.ToArray());
            var parts=heard.Segments.Length>0?heard.Segments:heard.Text==""?[]:new[]{new Segment(0,length,heard.Text)};
            // Speech models can invent captions for silence. Keep only text that has sound behind it.
            return parts.Where(s=>Sound(pcm,s.Start-.3,s.End+.3,floor)).ToArray();
        }
        var me=await Side(0);
        return Order(me,await Side(2));
    }

    static string[] Words(string text)=>Regex.Matches(text.ToLowerInvariant(),@"[\p{L}\p{M}\p{N}]+").Select(m=>m.Value).ToArray();
    internal static List<Turn> Order(Segment[] me,Segment[] others,string first="Me") {
        // Without headphones the microphone hears the other side too. Those words are already under Others.
        bool Echo(Segment s) {
            var spoken=Words(s.Text);
            if(spoken.Length<3)return false;
            var near=others.Where(o=>o.Start<s.End+1 && o.End>s.Start-1).SelectMany(o=>Words(o.Text)).ToHashSet();
            return spoken.Count(near.Contains)>=.8*spoken.Length;
        }
        var turns=me.Where(s=>!Echo(s)).Select(s=>(first,s)).Concat(others.Select(s=>("Others",s))).OrderBy(x=>x.s.Start);
        var result=new List<Turn>();
        foreach(var (who,s) in turns) {
            // A long turn becomes several lines, so each has a time to jump to.
            if(result.Count>0 && result[^1] is var last && last.Speaker==who && s.End-last.Start<=40)
                result[^1]=last with{End=Math.Max(last.End,s.End),Text=last.Text+" "+s.Text.Trim()};
            else result.Add(new(who,s.Start,s.End,s.Text.Trim()));
        }
        return result;
    }
    internal static string Text(IEnumerable<Turn> turns)=>string.Join("\n",turns.Select(t=>t.Speaker=="Speaker"?t.Text:t.Speaker+": "+t.Text));

    internal static void Check() {
        var groups=Core.Group([(0,.3,"Hello"),(.3,.35," "),(.35,.6,"there."),(1,1.4,"Next"),(3,3.2,"later")]);
        if(!groups.Select(g=>g.Text).SequenceEqual(["Hello there.","Next","later"]))throw new Exception("Segment groups");
        string text=Text(Order([new(0,1,"Can you hear me"),new(5,7,"please send the invoice today"),new(9,10,"Yes I will")],
            [new(2,3,"Yes"),new(5,7,"Please send the invoice today.")]));
        var long1=Order([new(0,30,"one"),new(31,39,"two"),new(41,50,"three")],[],"Speaker");
        if(long1.Count!=2 || long1[0].Text!="one two" || long1[1].Start!=41 || Text(long1)!="one two\nthree")throw new Exception("Long turns");
        if(text!="Me: Can you hear me\nOthers: Yes Please send the invoice today.\nMe: Yes I will")throw new Exception("Speaker order "+text);

        var pcm=new byte[60*32000];
        for(int i=0;i<pcm.Length;i+=2)pcm[i+1]=(byte)(i/32000==22?0:20);
        var cuts=Windows(pcm).ToArray();
        if(cuts[0].From!=0 || cuts[^1].To!=pcm.Length || cuts[0].To/32000!=22 || cuts.Any(c=>c.To-c.From>25*32000) ||
           cuts.Zip(cuts.Skip(1)).Any(p=>p.First.To!=p.Second.From))throw new Exception("Window cuts");

        // Loud speech, a one second pause, then a speaker twenty times quieter.
        var talk=new byte[40*32000];
        for(int i=0;i<talk.Length;i+=2){int at=i/32000;short v=(short)(at==4?2:(i/2%40<20?1:-1)*(at<4?8000:400)*(i/2%3000<2700?1:0));talk[i]=(byte)v;talk[i+1]=(byte)(v>>8);}
        var phrases=Phrases(talk).ToArray();
        if(phrases.Length!=2 || Math.Abs(phrases[0].To-144000)>3200 || phrases[1].From!=phrases[0].To || phrases[1].To!=talk.Length ||
           Phrases(new byte[320]).Count()!=1 || Phrases(new byte[0]).Any())throw new Exception("Phrase cuts");

        // Two seconds: microphone speaks first, playback stays silent.
        using var buffer=new MemoryStream();
        using(var writer=new WaveFileWriter(buffer,new WaveFormat(16000,16,2)))
            for(int i=0;i<32000;i++){writer.WriteByte(0);writer.WriteByte((byte)(i<16000?10:0));writer.WriteByte(0);writer.WriteByte(0);}
        int calls=0;
        string note=Text(Transcribe(buffer.ToArray(),wav=>{calls++;return Task.FromResult(new Heard("x",[new(0,.9,"Real words"),new(1.4,1.9,"Thanks for watching")]));}).GetAwaiter().GetResult());
        if(calls!=1 || note!="Me: Real words")throw new Exception("Silent side");
        // The same speech from a very quiet microphone.
        using var soft=new MemoryStream();
        using(var writer=new WaveFileWriter(soft,new WaveFormat(16000,16,2)))
            for(int i=0;i<32000;i++){writer.WriteByte((byte)(i<16000?45:0));writer.WriteByte(0);writer.WriteByte(0);writer.WriteByte(0);}
        if(Text(Transcribe(soft.ToArray(),_=>Task.FromResult(new Heard("x",[new(0,.9,"Soft words")]))).GetAwaiter().GetResult())!="Me: Soft words")throw new Exception("Quiet speaker");
    }
}
