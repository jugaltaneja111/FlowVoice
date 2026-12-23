using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;

namespace FlowVoice;
// A stretch of one person speaking, with numbers that describe the voice.
sealed record Voice(double Start,double End,float[] Print);

// Tells speakers apart on this PC. A small model marks where the voice changes, a second one
// describes each stretch, and stretches that sound alike are joined into one speaker.
static class Voices {
    internal const double Alike=.62;
    internal static bool Ready=>Model.Voices.Ready;

    internal static async Task<Voice[]> Find(byte[] wav,CancellationToken ct){
        // Labels are a help, not a condition. A meeting without them is still a transcript.
        try{return JsonSerializer.Deserialize<Voice[]>(await Inference.Run(Model.Voices,new(wav,"",""),false,ct))??[];}
        catch(Exception) when(!ct.IsCancellationRequested){return [];}
    }

    static double Like(float[] a,float[] b){double s=0;for(int i=0;i<a.Length;i++)s+=a[i]*b[i];return s;}
    static float[] Unit(float[] v){double n=Math.Sqrt(v.Sum(x=>(double)x*x));return n<1e-9?v:v.Select(x=>(float)(x/n)).ToArray();}

    // A speaker number for every stretch, counted from the first person heard. Zero people means: find out.
    internal static int[] Group(IReadOnlyList<Voice> all,int people=0){
        var prints=all.Select(v=>v.Print.Length==0?v.Print:Unit(v.Print)).ToArray();
        double Length(int i)=>all[i].End-all[i].Start;
        int size=prints.FirstOrDefault(p=>p.Length>0)?.Length??0;
        if(size==0)return new int[all.Count];
        // Short remarks describe a voice poorly, so they are placed at the end.
        var usable=Enumerable.Range(0,all.Count).Where(i=>prints[i].Length==size).ToArray();
        var clear=usable.Where(i=>Length(i)>=1.5).ToArray();
        if(clear.Length==0)clear=usable;
        float[] Middle(List<int> group){
            var sum=new float[size];
            foreach(int i in group){float w=(float)Math.Clamp(Length(i),.1,10);for(int k=0;k<size;k++)sum[k]+=prints[i][k]*w;}
            return Unit(sum);
        }
        var groups=clear.Select(i=>new List<int>{i}).ToList();
        var middles=groups.Select(Middle).ToList();
        var near=new List<double[]>();
        for(int i=0;i<groups.Count;i++){var row=new double[groups.Count];for(int j=0;j<i;j++)row[j]=Like(middles[i],middles[j]);near.Add(row);}
        var gone=new bool[groups.Count];int left=groups.Count;
        void JoinClosest(Func<double,bool> stop,Func<int,bool>? among=null){
            while(left>1){
                int a=-1,b=-1;double best=double.MinValue;
                for(int i=0;i<groups.Count;i++)if(!gone[i] && among?.Invoke(i)!=false)
                    for(int j=0;j<i;j++)if(!gone[j] && among?.Invoke(j)!=false && near[i][j]>best){best=near[i][j];a=i;b=j;}
                if(a<0 || stop(best))return;
                groups[b].AddRange(groups[a]);gone[a]=true;left--;middles[b]=Middle(groups[b]);
                for(int k=0;k<groups.Count;k++)if(k!=b && !gone[k]){double v=Like(middles[k],middles[b]);if(k>b)near[k][b]=v;else near[b][k]=v;}
            }
        }
        JoinClosest(best=>best<Alike);
        double Total(int g)=>groups[g].Sum(Length);
        double spoken=clear.Sum(Length);
        // A cough or a crossed voice is not another person.
        var real=Enumerable.Range(0,groups.Count).Where(g=>!gone[g]).OrderByDescending(Total).ToList();
        if(people>0){
            // Told how many: join the closest voices among those that said enough to judge.
            var kept=real.Where((g,n)=>n<people || Total(g)>=Math.Max(8,.02*spoken)).ToHashSet();
            JoinClosest(_=>kept.Count(g=>!gone[g])<=people,kept.Contains);
            real=kept.Where(g=>!gone[g]).ToList();
        }else{
            var enough=real.Where(g=>Total(g)>=Math.Max(8,.02*spoken)).ToList();
            real=enough.Count>0?enough:real.Take(1).ToList();
        }
        var found=new int[all.Count];Array.Fill(found,-1);
        foreach(int g in real)foreach(int i in groups[g])found[i]=g;
        for(int i=0;i<all.Count;i++)if(found[i]<0)
            found[i]=prints[i].Length==size?real.MaxBy(g=>Like(prints[i],middles[g])):i>0?found[i-1]:real[0];
        var order=new Dictionary<int,int>();
        foreach(int i in Enumerable.Range(0,all.Count).OrderBy(i=>all[i].Start))order.TryAdd(found[i],order.Count);
        return found.Select(g=>order[g]).ToArray();
    }

    // Gives each word on the shared side to the person speaking at that moment.
    internal static List<Turn> Label(List<Turn> turns,IReadOnlyList<Voice> voices,int people=0){
        if(voices.Count==0)return turns;
        var who=Group(voices,people);
        if(who.Max()==0)return turns;
        var spans=voices.Select((v,i)=>(v.Start,v.End,Who:who[i])).OrderBy(v=>v.Start).ToArray();
        int last=spans[0].Who;
        int At(Word w){
            double best=0;int pick=-1;double gap=double.MaxValue;int close=-1;
            foreach(var s in spans){
                if(s.Start>w.End+2)break;
                double shared=Math.Min(s.End,w.End)-Math.Max(s.Start,w.Start);
                if(shared>best+.001 || shared>0 && Math.Abs(shared-best)<=.001 && s.Who==last){best=Math.Max(best,shared);pick=s.Who;}
                double away=Math.Max(s.Start-w.End,w.Start-s.End);
                if(away<gap){gap=away;close=s.Who;}
            }
            return last=pick>=0?pick:gap<=1.5?close:last;
        }
        var result=new List<Turn>();
        foreach(var turn in turns){
            if(turn.Speaker is not ("Others" or "Speaker")){result.Add(turn);continue;}
            var words=turn.Words is {Length:>0} w?w:[new Word(turn.Start,turn.End,turn.Text)];
            var labels=words.Select(At).ToArray();
            Settle(words,labels);
            for(int i=0;i<words.Length;){
                int end=i;while(end<words.Length && labels[end]==labels[i])end++;
                var own=words[i..end];
                result.Add(new("Speaker "+(labels[i]+1),own[0].Start,Math.Max(own[^1].End,own[0].Start),string.Join(" ",own.Select(x=>x.Text)),own));
                i=end;
            }
        }
        return Conversation.Join(result.OrderBy(t=>t.Start));
    }
    static bool Ends(string word)=>word.Length>0 && ".!?।…".Contains(word.TrimEnd('"','\'','”',')')is {Length:>0} t?t[^1]:' ');
    // The change of voice is known to about a quarter of a second, so one or two words can land on
    // the wrong side. Sentence ends show where the change really was.
    static void Settle(Word[] words,int[] labels){
        for(int i=0;i<labels.Length;){
            int end=i;while(end<labels.Length && labels[end]==labels[i])end++;
            // A stray word or two inside someone else's sentence.
            if(i>0 && end<labels.Length && end-i<=2 && labels[i-1]==labels[end] && !Ends(words[i-1].Text) && words[end-1].End-words[i].Start<.8)
                for(int k=i;k<end;k++)labels[k]=labels[i-1];
            i=end;
        }
        for(int at=1;at<labels.Length;at++){
            if(labels[at]==labels[at-1] || Ends(words[at-1].Text))continue;
            int from=labels[at-1],to=labels[at];
            bool Later(int n)=>at+n<=labels.Length && Enumerable.Range(at,n).All(k=>labels[k]==to) && Ends(words[at+n-1].Text) && at+n<labels.Length && labels[at+n]==to;
            bool Earlier(int n)=>at-n-1>=0 && Enumerable.Range(at-n,n).All(k=>labels[k]==from) && Ends(words[at-n-1].Text) && labels[at-n-1]==from;
            for(int n=1;n<=2;n++){
                if(Later(n)){for(int k=at;k<at+n;k++)labels[k]=from;at+=n;break;}
                if(Earlier(n)){for(int k=at-n;k<at;k++)labels[k]=to;break;}
            }
        }
    }

    internal static void Check(){
        static void Need(bool ok,string what){if(!ok)throw new Exception("Speakers: "+what);}
        float[] A=[1,0,.1f],B=[0,1,.1f],C=[.1f,.1f,1];
        Voice[] talk=[new(0,10,A),new(10,20,B),new(20,20.6,[.9f,.3f,0]),new(21,40,C),new(40,52,A),new(53,54,[])];
        Need(Group(talk).SequenceEqual([0,1,0,2,0,0]),"grouping "+string.Join(",",Group(talk)));
        Need(Group(talk,2).Distinct().Count()==2 && Group(talk,1).All(x=>x==0),"given number");
        Need(Group([new(0,3,A)]).SequenceEqual([0]) && Group([]).Length==0,"one voice");
        Word W(double at,string t)=>new(at,at+.4,t);
        var said=new Turn("Others",8,12.4,"",[W(8,"Nice"),W(8.5,"to"),W(9.2,"meet"),W(10.1,"you."),W(10.6,"Thanks"),W(11.2,"a"),W(12,"lot.")]);
        var done=Label([new("Me",7,7.5,"Hi"),said],talk);
        Need(Conversation.Text(done)=="Me: Hi\nSpeaker 1: Nice to meet you.\nSpeaker 2: Thanks a lot.","words "+Conversation.Text(done));
        Need(Label([said],[new(0,20,A)])[0].Speaker=="Others","single speaker");
        Need(Ready,"model files");
        // Silence has no voices, and the engine loads.
        using var quiet=new MemoryStream();
        using(var w=new NAudio.Wave.WaveFileWriter(quiet,new NAudio.Wave.WaveFormat(16000,16,1)))w.Write(new byte[320000],0,320000);
        Need(JsonSerializer.Deserialize<Voice[]>(Task.Run(()=>Inference.Run(Model.Voices,new(quiet.ToArray(),"",""),false,default)).GetAwaiter().GetResult())!.Length==0,"engine");
    }
}
