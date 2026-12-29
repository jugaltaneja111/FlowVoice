using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Threading.Tasks;

namespace FlowVoice;
// Measures the memory a two hour call with separate voices needs, from the end of the recording to the last part.
sealed partial class Program {
    static int LongMeeting(string report){
        string path=Path.Combine(Path.GetTempPath(),"FlowVoice-"+Guid.NewGuid().ToString("N")+".db");var log=new List<string>();
        static double Used(){GC.Collect();GC.WaitForPendingFinalizers();GC.Collect();using var me=Process.GetCurrentProcess();return me.PrivateMemorySize64/1e6;}
        static double Peak(){using var me=Process.GetCurrentProcess();return me.PeakPagedMemorySize64/1e6;}
        try{
            using(var db=new Store(true,path)){
                db.Put("meeting-channels","2");var second=new byte[64000];new Random(1).NextBytes(second);
                db.Together(()=>{for(int i=0;i<7200;i++){second[0]=(byte)i;db.SaveBlock(second);}});
                log.Add($"Before: {Used():0} MB");
                var clock=Stopwatch.StartNew();
                using(var clip=db.ReadMeeting()){
                    log.Add($"Opened {clip.Seconds/60:0} minutes in {clock.ElapsedMilliseconds} ms: {Used():0} MB");
                    long slowest=0,sound=0,all=0;int parts=0;clock.Restart();
                    clip.Finish((wav,_)=>{slowest=Math.Max(slowest,clock.ElapsedMilliseconds);all+=clock.ElapsedMilliseconds;sound+=wav.Length-Capture.Head;parts++;clock.Restart();return Task.FromResult("");},(_,_)=>{},default).GetAwaiter().GetResult();
                    log.Add($"Read {parts} parts in {all} ms, the slowest in {slowest} ms. Peak: {Peak():0} MB");
                    if(parts!=24 || sound!=7200L*64000)throw new Exception("Parts are missing");
                }
                double peak=Peak();
                // The way it was until 0.15.3: everything at once.
                clock.Restart();
                using(var whole=new Capture(new NAudio.Wave.WaveFormat(16000,16,2),300)){
                    for(int i=1;i<=7200;i++)whole.Write(db.Block(i),64000);
                    whole.Seal();log.Add($"All at once, as before: opened in {clock.ElapsedMilliseconds} ms, {Used():0} MB. Peak: {Peak():0} MB");
                }
                if(peak>400)throw new Exception("Too much memory");
            }
            File.WriteAllLines(report,log);return 0;
        }catch(Exception e){log.Add(e.ToString());File.WriteAllLines(report,log);return 1;}
        finally{File.Delete(path);}
    }
}
