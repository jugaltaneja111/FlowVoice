using System;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace FlowVoice;
// Watches the field that just received a dictation for up to a minute and learns small spelling fixes.
sealed partial class Program {
    CancellationTokenSource? watching;
    Learner.Lesson[] lessons=[];
    bool Learning=>store.Get("learn","yes")=="yes";
    string[] Learned=>store.Get("learned").Split('\n',StringSplitOptions.RemoveEmptyEntries);

    void StopWatching(){watching?.Cancel();watching=null;}
    async void Watch(nint window,Desktop.Editor? field,string text){
        StopWatching();
        if(!Learning || field==null || field.Kind!=Desktop.Host.Editor || text.Length>5000)return;
        var mine=watching=new();
        try{
            await Task.Run(async ()=>{
                var session=new Learner.Session(text);var time=System.Diagnostics.Stopwatch.StartNew();
                int missing=0;
                void Send(Learner.Fix[] fixes){if(fixes.Length>0)Dispatcher.BeginInvoke(()=>Learn(fixes));}
                while(!session.Over && !mine.IsCancellationRequested && time.Elapsed<TimeSpan.FromSeconds(60)){
                    string? now=Desktop.Read(window,field);
                    // Suggestion lists take the focus for a moment.
                    if(now==null && ++missing<4){await Task.Delay(250);continue;}
                    if(now!=null)missing=0;
                    Send(session.Look(now,time.Elapsed.TotalSeconds));
                    await Task.Delay(250);
                }
                Send(session.End());
            });
        }catch{}
        finally{if(watching==mine)watching=null;mine.Dispose();}
    }
    void Learn(Learner.Fix[] fixes){
        // The Dictionary editor holds its own copy of the list while it is open.
        if(exiting || editing || !Learning)return;
        string dictionary=store.Get("Dictionary");var learned=Learned.ToList();var found=new System.Collections.Generic.List<Learner.Lesson>();
        foreach(var fix in fixes){
            var (next,lesson)=Learner.Apply(dictionary,p=>learned.Contains(p,StringComparer.OrdinalIgnoreCase),fix);
            if(lesson==null)continue;
            dictionary=next;found.Add(lesson);
            learned.RemoveAll(p=>p.Equals(lesson.Phrase,StringComparison.OrdinalIgnoreCase));
            if(!lesson.Forgotten)learned.Add(lesson.Phrase);
        }
        if(found.Count==0)return;
        store.Put("Dictionary",dictionary);store.Put("learned",string.Join("\n",learned));
        if(page=="Dictionary")Render();
        if(busy || mic!=null || Waiting)return;
        var last=found[^1];
        Notify(found.Count>1?$"Dictionary updated · {found.Count} words":last.Forgotten?"Forgot "+last.Phrase+" → "+last.To:"Learned "+last.To);
        lessons=[..found];until=DateTime.UtcNow.AddSeconds(8);Draw();
    }
    void UndoLearning(){
        string dictionary=store.Get("Dictionary");var learned=Learned.ToList();
        foreach(var lesson in lessons.Reverse()){
            dictionary=Learner.Undo(dictionary,lesson);
            if(lesson.Before==null)learned.RemoveAll(p=>p.Equals(lesson.Phrase,StringComparison.OrdinalIgnoreCase));
            else if(!learned.Contains(lesson.Phrase,StringComparer.OrdinalIgnoreCase))learned.Add(lesson.Phrase);
        }
        store.Put("Dictionary",dictionary);store.Put("learned",string.Join("\n",learned));
        Notify("Undone");if(page=="Dictionary")Render();
    }
}
