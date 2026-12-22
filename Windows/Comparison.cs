using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Windows;
using System.Windows.Controls;
using NAudio.Wave;

namespace FlowVoice;

// Reads 50 fixed phrases, then scores each engine against the known text.
// Recordings are protected in the local store and can be deleted on the page.
static class Comparison {
    internal sealed record Phrase(string Kind,string Text,string[] MustKeep);
    static Phrase P(string kind,string text,params string[] keep)=>new(kind,text,keep);
    internal static readonly Phrase[] All=[
        P("English","Please send the signed balance sheet before Friday."),
        P("English","The meeting has been moved to quarter past four."),
        P("English","I am sorry for the delay in sending the documents."),
        P("English","Can you check whether the client has replied to our last email?"),
        P("English","We should not file the return until the figures are confirmed.","not"),
        P("English","The total fee is 45,000 rupees plus GST.","45000"),
        P("English","The due date is 31 October 2026.","31","2026"),
        P("English","Please reconcile input tax credit for the second quarter."),
        P("English","Depreciation was charged at 15 percent.","15"),
        P("English","Our office is on the third floor, next to the lift."),
        P("English","Generate the UDIN before you sign the certificate.","udin"),
        P("English","The TDS was deducted under the wrong section.","tds"),
        P("English","Yes."),
        P("English","No, thank you."),
        P("English","Call me after lunch."),
        P("English","He has not paid the advance tax for this year.","not"),
        P("English","Attach Form 26AS and the bank statement.","26as"),
        P("Hindi","आज की बैठक शाम पाँच बजे होगी।"),
        P("Hindi","कृपया सभी दस्तावेज़ कल तक भेज दीजिए।"),
        P("Hindi","मुझे इस काम के लिए दो दिन और चाहिए।"),
        P("Hindi","क्या आपने उनसे बात कर ली है?"),
        P("Hindi","हमने अभी तक भुगतान नहीं किया है।","नहीं"),
        P("Hindi","यह बहुत बहुत ज़रूरी है।"),
        P("Hindi","हाँ।"),
        P("Hindi","नहीं, धन्यवाद।","नहीं"),
        P("Hindi","मैं आपको थोड़ी देर में फ़ोन करता हूँ।"),
        P("Hindi","पिछले साल का हिसाब अभी पूरा नहीं हुआ है।","नहीं"),
        P("Hindi","कार्यालय सोमवार को बंद रहेगा।"),
        P("Hindi","उन्होंने पत्र पर हस्ताक्षर कर दिए हैं।"),
        P("Hindi","बारिश की वजह से हम देर से पहुँचे।"),
        P("Hindi","कृपया यह जानकारी किसी को मत बताइए।","मत"),
        P("Hindi","मेरे पिताजी कल दिल्ली से आ रहे हैं।"),
        P("Hindi","इस महीने का किराया दे दिया गया है।"),
        P("Hindi","आपका सुझाव मुझे अच्छा लगा।"),
        P("Mixed","कल तक GST return file कर देना।","gst"),
        P("Mixed","Client को email भेज दो और मुझे copy में रखना।"),
        P("Mixed","Meeting postpone हो गई है, अब Monday को होगी।"),
        P("Mixed","इस invoice का payment अभी नहीं आया है।","नहीं"),
        P("Mixed","Please इस file को एक बार check कर लो।"),
        P("Mixed","TDS का challan download करके folder में save कर दो।","tds"),
        P("Mixed","मुझे balance sheet की latest copy चाहिए।"),
        P("Mixed","Audit report पर sign होने के बाद UDIN generate करना।","udin"),
        P("Mixed","Portal आज फिर से down है, so कल try करेंगे।"),
        P("Mixed","उनको बोलो कि deadline extend नहीं होगी।","नहीं"),
        P("Mixed","Bank statement upload हो गया क्या?"),
        P("Mixed","मैंने calculation दो बार check की है, सब सही है।"),
        P("Mixed","Refund का status देख कर मुझे WhatsApp कर देना।"),
        P("Mixed","Advance tax की last date 15 December है।","15"),
        P("Mixed","आज office थोड़ा late आऊँगा, traffic बहुत है।"),
        P("Mixed","Thank you, बाकी details मैं शाम को share करता हूँ।")
    ];
    internal static string[] Words(string text) {
        text=text.Normalize(NormalizationForm.FormC).ToLowerInvariant();
        text=Regex.Replace(text,@"(?<=\d)[,](?=\d)","").Replace("%"," percent ").Replace("₹"," ");
        // Spelling variants of the same Hindi sound are not mistakes.
        text=text.Replace("\u093c","").Replace("ँ","ं");
        text=text.Replace('\u0958','क').Replace('\u0959','ख').Replace('\u095a','ग').Replace('\u095b','ज').Replace('\u095c','ड').Replace('\u095d','ढ').Replace('\u095e','फ');
        return Regex.Matches(text,@"[\p{L}\p{M}\p{N}]+").Select(m=>m.Value).ToArray();
    }
    internal static int Errors(string[] expected,string[] heard) {
        var row=Enumerable.Range(0,heard.Length+1).ToArray();
        for(int i=1;i<=expected.Length;i++) {
            int corner=row[0];row[0]=i;
            for(int j=1;j<=heard.Length;j++) {
                int next=Math.Min(Math.Min(row[j],row[j-1])+1,corner+(expected[i-1]==heard[j-1]?0:1));
                corner=row[j];row[j]=next;
            }
        }
        return row[^1];
    }
    internal static int Missing(Phrase p,string heard) {
        var words=Words(heard);string joined=string.Concat(words);
        return p.MustKeep.Count(k=>k.All(char.IsDigit)?!words.Contains(k):!joined.Contains(string.Concat(Words(k))));
    }
    internal sealed record Row(string Engine,int Phrase,string Text,double Seconds,bool Failed);
    internal static string Summary(IReadOnlyList<Row> rows) {
        var result=new StringBuilder();
        foreach(var engine in rows.GroupBy(r=>r.Engine)) {
            result.Append(engine.Key).Append('\n');
            foreach(string kind in new[]{"English","Hindi","Mixed"}) {
                var part=engine.Where(r=>!r.Failed && All[r.Phrase].Kind==kind).ToArray();
                if(part.Length==0)continue;
                int words=part.Sum(r=>Words(All[r.Phrase].Text).Length),errors=part.Sum(r=>Errors(Words(All[r.Phrase].Text),Words(r.Text)));
                int keep=part.Sum(r=>All[r.Phrase].MustKeep.Length),lost=part.Sum(r=>Missing(All[r.Phrase],r.Text));
                result.Append($"   {kind}: {100d*errors/words:0}% word errors · {keep-lost} of {keep} key terms kept · {part.Length} phrases\n");
            }
            var done=engine.Where(r=>!r.Failed).Select(r=>r.Seconds).Order().ToArray();
            if(done.Length>0)result.Append($"   Typical wait: {done[done.Length/2]:0.0}s\n");
            if(engine.Any(r=>r.Failed))result.Append($"   Failed: {engine.Count(r=>r.Failed)}\n");
        }
        return result.ToString().TrimEnd();
    }
    // Quotes every field and stops spreadsheets from reading text as a formula.
    static string Cell(string s)=>"\""+(s.Length>0 && "=+-@".Contains(s[0])?"'":"")+s.Replace("\"","\"\"")+"\"";
    internal static string Csv(IEnumerable<Row> rows)=>"\uFEFFEngine,Type,Expected,Heard,Word errors,Words,Missing key terms,Seconds\r\n"+string.Concat(rows.Select(r=>{
        var p=All[r.Phrase];
        return string.Join(",",Cell(r.Engine),Cell(p.Kind),Cell(p.Text),Cell(r.Failed?"FAILED":r.Text),
            r.Failed?"":Errors(Words(p.Text),Words(r.Text)).ToString(),Words(p.Text).Length.ToString(),r.Failed?"":Missing(p,r.Text).ToString(),
            r.Seconds.ToString("0.0",System.Globalization.CultureInfo.InvariantCulture))+"\r\n";}));
    internal static void Check() {
        if(All.Length!=50 || All.Select(p=>p.Text).Distinct().Count()!=50 || All.Any(p=>Missing(p,p.Text)!=0))throw new Exception("Phrase list");
        if(Errors(Words("The fee is 45,000 rupees."),Words("the fee is 45000 rupees"))!=0 || Errors(Words("ज़रूरी हाँ"),Words("जरूरी हां"))!=0 ||
           Errors(["a","b","c"],["a","c","d"])!=2 || Missing(All[4],"We should file the return")!=1 || Missing(All[6],"31 October 2025")!=1)throw new Exception("Scoring");
        if(!Summary([new("Test",0,All[0].Text,1,false)]).Contains("0% word errors") || !Csv([new("Test",0,"=1+1",1,false)]).Contains("\"'=1+1\""))throw new Exception("Comparison report");
    }
}

sealed partial class Program {
    int phraseIndex;
    WaveInEvent? sampleMic;
    CancellationTokenSource? comparing;
    string comparisonMessage="";
    List<Comparison.Row> comparison=new();
    static string SampleKey(int i)=>"sample-"+i.ToString("00");

    void ComparePage() {
        int ready=Enumerable.Range(0,Comparison.All.Length).Count(i=>store.Get(SampleKey(i))!="");
        content.Children.Add(Text("Compare speech engines",29,ink,true));
        content.Children.Add(Text("Read each phrase aloud as you normally speak. FlowVoice then runs your recordings through every installed model and counts the mistakes. Recordings stay protected on this PC.",14,muted));
        var phrase=Comparison.All[phraseIndex];
        bool recorded=store.Get(SampleKey(phraseIndex))!="";
        var card=new StackPanel();
        card.Children.Add(Small($"{phrase.Kind.ToUpperInvariant()}    /    {phraseIndex+1} OF {Comparison.All.Length}    /    {ready} RECORDED"));
        card.Children.Add(Text(phrase.Text,23,ink,true));
        var controls=Row();
        bool idle=comparing==null;
        void Add(string label,Action action,bool enabled,bool accent=false){var b=Btn(label,action,accent);b.IsEnabled=enabled;controls.Children.Add(b);}
        Add(sampleMic!=null?"Stop":recorded?"Record again":"Record",()=>{if(sampleMic!=null)sampleMic.StopRecording();else RecordSample();},idle,true);
        Add("Previous",()=>{phraseIndex--;Render();},idle && sampleMic==null && phraseIndex>0);
        Add("Next",()=>{phraseIndex++;Render();},idle && sampleMic==null && phraseIndex<Comparison.All.Length-1);
        card.Children.Add(controls);content.Children.Add(Card(card));

        bool cloud=store.Get("key")!="" && store.Get("offline")!="yes";
        var engines=Model.All.Where(m=>m!=Model.Qwen && m.Ready).Select(m=>m.Id).ToList();
        var run=new StackPanel();
        run.Children.Add(Text("Run the comparison",18,ink,true));
        run.Children.Add(Text(engines.Count==0 && !cloud?"Download at least one speech model in Models.":"Installed: "+(engines.Count==0?"none":string.Join(", ",engines)),14,muted));
        var include=new CheckBox{Content="Also send these recordings to ElevenLabs (uses your credit)",IsChecked=false,IsEnabled=cloud && idle,Margin=new Thickness(6),Foreground=ink};
        run.Children.Add(include);
        var buttons=Row();
        if(!idle)buttons.Children.Add(Btn("Cancel",()=>comparing?.Cancel()));
        else {
            var start=Btn("Compare "+ready+" recordings",()=>{
                var list=engines.ToList();if(include.IsChecked==true)list.Add("ElevenLabs");
                if(list.Count==0){comparisonMessage="Choose an engine first.";Render();return;}
                RunComparison(list);
            },true);
            start.IsEnabled=ready>0 && sampleMic==null && !busy && !Waiting && !benchmarking && downloads==null;buttons.Children.Add(start);
            var remove=Btn("Delete recordings",()=>{
                if(MessageBox.Show(main,"Delete all comparison recordings from this PC?","FlowVoice",MessageBoxButton.YesNo,MessageBoxImage.Question,MessageBoxResult.No)!=MessageBoxResult.Yes)return;
                for(int i=0;i<Comparison.All.Length;i++)store.Remove(SampleKey(i));
                comparison.Clear();comparisonMessage="Recordings deleted.";phraseIndex=0;Render();
            });
            remove.IsEnabled=ready>0 && sampleMic==null;buttons.Children.Add(remove);
        }
        run.Children.Add(buttons);
        if(comparisonMessage!="")run.Children.Add(Text(comparisonMessage,14,purple,true));
        if(comparison.Count>0 && idle){
            run.Children.Add(Text(Comparison.Summary(comparison),14,ink));
            run.Children.Add(Text("Mixed phrases count English words written in Hindi script as errors, so also read the text in the saved file.",13,muted));
            run.Children.Add(Btn("Save results",()=>{
                var dialog=new Microsoft.Win32.SaveFileDialog{FileName="FlowVoice comparison.csv",Filter="CSV file|*.csv"};
                if(dialog.ShowDialog(main)!=true)return;
                try{File.WriteAllText(dialog.FileName,Comparison.Csv(comparison));comparisonMessage="Results saved.";}
                catch{comparisonMessage="Could not save there. Choose another folder.";}
                Render();
            }));
        }
        content.Children.Add(Card(run));
        content.Children.Add(Btn("Back to Models",()=>{if(sampleMic==null)Open("Models");}));
    }
    void RecordSample() {
        if(busy || mic!=null || Waiting || benchmarking || comparing!=null || sampleMic!=null)return;
        int index=phraseIndex;
        var buffer=new MemoryStream();WaveFileWriter? writer=null;WaveInEvent? device=null;
        try {
            device=new WaveInEvent{WaveFormat=new WaveFormat(16000,16,1),BufferMilliseconds=100};
            writer=new WaveFileWriter(buffer,device.WaveFormat);
            var input=device;var file=writer;
            input.DataAvailable+=(_,e)=>{
                file.Write(e.Buffer,0,e.BytesRecorded);
                if(file.Length>=32000*20)input.StopRecording();
            };
            input.RecordingStopped+=(_,e)=>Dispatcher.BeginInvoke(new Action(()=>{
                if(sampleMic!=input)return;
                long length=file.Length;
                file.Dispose();input.Dispose();sampleMic=null;
                if(exiting)return;
                if(e.Exception!=null || length<8000)comparisonMessage="No usable audio. Try again.";
                else {
                    store.Put(SampleKey(index),Convert.ToBase64String(buffer.ToArray()));comparisonMessage="";
                    if(phraseIndex<Comparison.All.Length-1)phraseIndex++;
                }
                if(page=="Compare")Render();
            }));
            sampleMic=input;input.StartRecording();comparisonMessage="Recording…";
        }catch{writer?.Dispose();device?.Dispose();sampleMic=null;comparisonMessage="Microphone unavailable.";}
        Render();
    }
    async void RunComparison(List<string> engines) {
        if(comparing!=null || busy || benchmarking)return;
        benchmarking=true;comparing=new();
        var token=comparing.Token;var rows=new List<Comparison.Row>();
        var samples=Enumerable.Range(0,Comparison.All.Length).Where(i=>store.Get(SampleKey(i))!="").ToArray();
        string key=store.Get("key");var terms=Route.Read(store).Terms??[];
        // Blank language, as in normal use. A saved language code would hide detection mistakes.
        var options=SpeechOptions.Read(store) with {Language=""};
        string end="Comparison finished.";
        try {
            foreach(string engine in engines) {
                int done=0;
                foreach(int i in samples) {
                    comparisonMessage=$"{engine}: {++done} of {samples.Length}";
                    if(page=="Compare")Render();
                    var wav=Convert.FromBase64String(store.Get(SampleKey(i)));
                    var watch=Stopwatch.StartNew();
                    try {
                        var heard=engine=="ElevenLabs"?await Core.Transcribe(wav,key,options,terms,token):await Route.Local(engine,wav,options,token,terms);
                        rows.Add(new(engine,i,heard.Text,watch.Elapsed.TotalSeconds,false));
                    }catch when(!token.IsCancellationRequested){
                        rows.Add(new(engine,i,"",watch.Elapsed.TotalSeconds,true));
                        if(rows.Count(r=>r.Engine==engine && r.Failed)>=3)break;
                    }
                }
            }
        }catch(OperationCanceledException){end="Comparison stopped.";}
        catch{end="Comparison stopped. Check available memory and retry.";}
        finally {
            comparing.Dispose();comparing=null;benchmarking=false;comparison=rows;comparisonMessage=end;
            if(!exiting && page=="Compare")Render();
        }
    }
}
