using System;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace FlowVoice;
// Splits a long dictation into paragraphs on this PC, whichever engine heard it. The words stay as they are.
static class Paragraphs {
    // TinyASR's paragraph model leaves anything shorter alone.
    internal const int Shortest=300;
    // Without pasting, text with line breaks cannot be typed into most apps.
    internal static bool On(Store s)=>s.Get("paragraphs","yes")=="yes" && s.Get("paste","yes")=="yes";
    // Someone who says "new line" makes their own paragraphs. WhatsApp style is always one block.
    internal static bool Wanted(Store s,string text,string mode)=>text.Length>=Shortest && mode is not ("Verbatim" or "WhatsApp") && !text.Contains('\n') && On(s);
    internal static async Task<string> Add(Store s,string text,string mode,CancellationToken ct){
        if(!Wanted(s,text,mode))return text;
        try{
            using var soon=CancellationTokenSource.CreateLinkedTokenSource(ct);soon.CancelAfter(TimeSpan.FromSeconds(10));
            string split=await Inference.Run(Model.Tiny.Ready?Model.Tiny:Model.Paragraphs,new(null,"",text),false,soon.Token);
            return Same(text,split)?split:text;
        }catch when(!ct.IsCancellationRequested){return text;}
    }
    // Only spaces may have changed.
    static bool Same(string a,string b)=>a.Where(c=>!char.IsWhiteSpace(c)).SequenceEqual(b.Where(c=>!char.IsWhiteSpace(c)));
    internal static void Check(Store s){
        const string talk="Good morning everyone. I wanted to give you a quick update on the audit for this quarter. The team has finished checking the sales invoices and most of the purchase invoices. There were a few entries without supporting documents, and we have asked the accounts department for them. They said that they would send them by Friday. "+
            "Now let me talk about the office move. The new place is ready and the internet connection will be installed on Monday. Please pack your files by Saturday evening and label each box with your name. The movers will come on Sunday morning at nine. If you have any questions about the move, call Meera. "+
            "One last thing about the holiday list. I have shared the draft with everybody. Please check your dates and reply before the end of the week.";
        static void Need(bool ok,string what){if(!ok)throw new Exception("Paragraphs: "+what);}
        Need(Wanted(s,talk,"Natural") && !Wanted(s,talk,"Verbatim") && !Wanted(s,talk,"WhatsApp") && !Wanted(s,talk+"\nBye","Natural") && !Wanted(s,talk[..299],"Natural"),"when");
        string split=Task.Run(()=>Inference.Run(Model.Paragraphs,new(null,"",talk),false,default)).GetAwaiter().GetResult();
        Need(Same(talk,split) && split.Contains("Friday.\n\nNow let me talk") && split.Contains("Meera.\n\nOne last thing"),split);
        Need(Task.Run(()=>Writing.Clean(s,talk,"Natural",default,paragraphs:true)).GetAwaiter().GetResult().Text.Contains("\n\nNow let me") && !Task.Run(()=>Writing.Clean(s,talk,"Natural",default)).GetAwaiter().GetResult().Text.Contains('\n'),"in a dictation");
        s.Put("paste","no");Need(!Wanted(s,talk,"Natural"),"typing only");s.Put("paste","yes");
        Inference.Stop();
    }
}
