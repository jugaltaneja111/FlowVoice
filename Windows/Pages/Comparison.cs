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
        P("English","So, the meeting has been moved to next Tuesday."),
        P("English","I am sorry for the delay in sending the documents."),
        P("English","Can you check whether they have replied to our last email?"),
        P("English","We should not file the return until the figures are confirmed.","not"),
        P("English","The total fee is 45,000 rupees plus GST.","45000","gst"),
        P("English","The due date is 31 October 2026.","31","2026"),
        P("English","Please reconcile the input tax credit for the second quarter."),
        P("English","Depreciation was charged at 15 percent.","15"),
        P("English","Generate the UDIN before you sign the certificate.","udin"),
        P("English","The TDS was deducted under the wrong section.","tds"),
        P("English","No, thank you."),
        P("English","Call me after lunch."),
        P("English","Hi, I hope you are doing well. Please find attached the draft report, and let me know if you want any changes before we finalise it.","draft"),
        P("English","Okay, so first we will finish the audit, then we will prepare the tax return, and after that I will send you the invoice.","audit","invoice"),
        P("Hindi","आज की बैठक शाम को होगी।"),
        P("Hindi","कृपया सभी दस्तावेज़ कल तक भेज दीजिए।"),
        P("Hindi","क्या आपने उनसे बात कर ली है?"),
        P("Hindi","हमने अभी तक भुगतान नहीं किया है।","नहीं"),
        P("Hindi","यह बहुत बहुत ज़रूरी है।"),
        P("Hindi","नहीं, धन्यवाद।","नहीं"),
        P("Hindi","मैं आपको थोड़ी देर में फ़ोन करता हूँ।"),
        P("Hindi","पिछले साल का हिसाब अभी पूरा नहीं हुआ है।","नहीं"),
        P("Hindi","कृपया यह जानकारी किसी को मत बताइए।","मत"),
        P("Hindi","तो फिर कल सुबह मिलते हैं।"),
        P("Hindi","अच्छा, आप पहले मुझे सारे कागज़ भेज दीजिए, फिर मैं देखकर बताता हूँ।"),
        P("Hindi","मैंने उनको कल ही बता दिया था कि काम थोड़ा और समय लेगा, इसलिए आप चिंता मत कीजिए।"),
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
        P("Mixed","Thank you, बाकी details मैं शाम को share करता हूँ।"),
        P("Mixed","तो basically हमें यह feature अगले version में add करना है।"),
        P("Mixed","हाँ, okay, मैं check करके बताता हूँ।"),
        P("Mixed","Invoice में 25,000 रुपये का amount डाल दो और GST अलग से दिखाना।","25000","gst"),
        P("Mixed","I think हमें एक बार client से बात कर लेनी चाहिए।"),
        P("Mixed","अभी जो app का नया build आया है, उसको install करके test कर लो और मुझे feedback दे देना।"),
        P("Mixed","देखो, पहले bank reconciliation complete करो, उसके बाद GST का data match करो, और अगर कोई difference आए तो मुझे call कर लेना।","gst","call"),
        P("Mixed","So मैं यह कह रहा था कि इस month का closing जल्दी करना है, because next week मैं office में नहीं रहूँगा।","नहीं")
    ];
    internal static string[] Words(string text) {
        text=text.Normalize(NormalizationForm.FormC).ToLowerInvariant();
        text=Regex.Replace(text,@"(?<=\d)[,](?=\d)","").Replace("%"," percent ").Replace("₹"," ");
        // Spelling variants of the same Hindi sound are not mistakes.
        text=text.Replace("\u093c","").Replace("ँ","ं");
        text=text.Replace('\u0958','क').Replace('\u0959','ख').Replace('\u095a','ग').Replace('\u095b','ज').Replace('\u095c','ड').Replace('\u095d','ढ').Replace('\u095e','फ');
        // "नेचर" and "nature" are the same word heard, so both sides are compared in English letters.
        return Regex.Matches(Roman.Convert(text).ToLowerInvariant(),@"[\p{L}\p{M}\p{N}]+").Select(m=>m.Value).ToArray();
    }
    static bool Near(string a,string b)=>a==b || !a.Any(char.IsDigit) && Errors(a.Select(c=>c.ToString()).ToArray(),b.Select(c=>c.ToString()).ToArray())<=.4*Math.Max(a.Length,b.Length);
    // How many words at the start have nothing like them in what was heard.
    internal static int Opening(string[] expected,string[] heard) {
        int n=expected.Length,m=heard.Length;
        var cost=new int[n+1,m+1];
        for(int i=0;i<=n;i++)for(int j=0;j<=m;j++)
            cost[i,j]=i==0 || j==0?i+j:Math.Min(Math.Min(cost[i-1,j],cost[i,j-1])+1,cost[i-1,j-1]+(Near(expected[i-1],heard[j-1])?0:1));
        int first=n;
        for(int i=n,j=m;i>0;) {
            bool near=j>0 && Near(expected[i-1],heard[j-1]);
            if(j>0 && cost[i,j]==cost[i-1,j-1]+(near?0:1)){i--;j--;if(near)first=i;}
            else if(cost[i,j]==cost[i-1,j]+1)i--;
            else j--;
        }
        return first;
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
        // Whole words, so "not" is not found in "note". Letters said one by one can come back apart.
        return p.MustKeep.Count(k=>{string key=string.Concat(Words(k));return !words.Contains(key) && !(key is "gst" or "tds" or "udin" && joined.Contains(key));});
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
                int cut=part.Count(r=>Opening(Words(All[r.Phrase].Text),Words(r.Text))>0);
                result.Append($"   {kind}: {100d*errors/words:0}% word errors · {keep-lost} of {keep} key terms kept · first word missed in {cut} of {part.Length}\n");
            }
            var done=engine.Where(r=>!r.Failed).Select(r=>r.Seconds).Order().ToArray();
            if(done.Length>0)result.Append($"   Typical wait: {done[done.Length/2]:0.0}s\n");
            if(engine.Any(r=>r.Failed))result.Append($"   Failed: {engine.Count(r=>r.Failed)}\n");
        }
        return result.ToString().TrimEnd();
    }
    // Quotes every field and stops spreadsheets from reading text as a formula.
    static string Cell(string s)=>"\""+(s.Length>0 && "=+-@".Contains(s[0])?"'":"")+s.Replace("\"","\"\"")+"\"";
    internal static string Csv(IEnumerable<Row> rows)=>"\uFEFFEngine,Type,Expected,Heard,Word errors,Words,First words missed,Missing key terms,Seconds\r\n"+string.Concat(rows.Select(r=>{
        var p=All[r.Phrase];
        return string.Join(",",Cell(r.Engine),Cell(p.Kind),Cell(p.Text),Cell(r.Failed?"FAILED":r.Text),
            r.Failed?"":Errors(Words(p.Text),Words(r.Text)).ToString(),Words(p.Text).Length.ToString(),r.Failed?"":Opening(Words(p.Text),Words(r.Text)).ToString(),r.Failed?"":Missing(p,r.Text).ToString(),
            r.Seconds.ToString("0.0",System.Globalization.CultureInfo.InvariantCulture))+"\r\n";}));
    internal static void Check() {
        if(!Inference.MistookHindi("مत्रा बहुत","") || Inference.MistookHindi("मथुरा nature","") || Inference.MistookHindi("شکریہ","ur-PK"))throw new Exception("Script");
        if(All.Length!=50 || All.Select(p=>p.Text).Distinct().Count()!=50 || All.Any(p=>Missing(p,p.Text)!=0))throw new Exception("Phrase list");
        if(Errors(Words("The fee is 45,000 rupees."),Words("the fee is 45000 rupees"))!=0 || Errors(Words("ज़रूरी हाँ"),Words("जरूरी हां"))!=0 ||
           Errors(["a","b","c"],["a","c","d"])!=2 || Missing(All[4],"We should note the return")!=1 || Missing(All[6],"31 October 2025")!=1)throw new Exception("Scoring");
        if(Errors(Words("मुझे balance sheet की latest copy चाहिए"),Words("मुझे बैलेंस शीट की लेटेस्ट कॉपी चाहिए"))>1 || Opening(["so","the","meeting"],["the","meeting"])!=1 ||
           Opening(["so","the","meeting"],["so","meeting"])!=0 || Opening(["kal","tak"],[])!=2 || All.Any(p=>Opening(Words(p.Text),Words(p.Text))!=0))throw new Exception("Openings");
        if(!Summary([new("Test",0,All[0].Text,1,false)]).Contains("0% word errors") || !Csv([new("Test",0,"=1+1",1,false)]).Contains("\"'=1+1\""))throw new Exception("Comparison report");
    }
}

sealed partial class Program {
    int phraseIndex;
    IWaveIn? sampleMic;
    CancellationTokenSource? comparing;
    string comparisonMessage="";
    List<Comparison.Row> comparison=new();
    // The phrases changed in 0.15, so recordings of the earlier ones are only deleted.
    static string SampleKey(int i)=>"sample2-"+i.ToString("00");
    static string OldSampleKey(int i)=>"sample-"+i.ToString("00");

    void ComparePage() {
        int ready=Enumerable.Range(0,Comparison.All.Length).Count(i=>store.Get(SampleKey(i))!="");
        Title("Compare engines","Read each phrase aloud as you normally speak. FlowVoice runs your recordings through every installed model and counts the mistakes. Recordings stay protected on this PC.",Btn("Back to Models",()=>{if(sampleMic==null)Open("Models");}));
        var phrase=Comparison.All[phraseIndex];
        bool recorded=store.Get(SampleKey(phraseIndex))!="";
        var card=new StackPanel();
        card.Children.Add(Small($"{phrase.Kind}  ·  {phraseIndex+1} of {Comparison.All.Length}  ·  {ready} recorded"));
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
        var include=new CheckBox{Content="Also send these recordings to ElevenLabs (uses your credit)",IsChecked=false,IsEnabled=cloud && idle,Margin=new Thickness(6,8,6,10)};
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
                if(!Ask("Delete the recordings?","All comparison recordings are deleted from this PC.","Delete",risky:true))return;
                for(int i=0;i<Comparison.All.Length;i++){store.Remove(SampleKey(i));store.Remove(OldSampleKey(i));}
                comparison.Clear();comparisonMessage="Recordings deleted.";phraseIndex=0;Render();
            });
            remove.IsEnabled=sampleMic==null && (ready>0 || Enumerable.Range(0,Comparison.All.Length).Any(i=>store.Get(OldSampleKey(i))!=""));buttons.Children.Add(remove);
        }
        run.Children.Add(buttons);
        if(comparisonMessage!="")run.Children.Add(Text(comparisonMessage,14,purple,true));
        if(comparison.Count>0 && idle){
            run.Children.Add(Text(Comparison.Summary(comparison),14,ink));
            run.Children.Add(Text("Words are compared in English letters, so “नेचर” counts as “nature”. Different spellings of a Hindi word can still count as errors. The saved file has everything that was heard.",13,muted));
            run.Children.Add(Btn("Save results",()=>{
                var dialog=new Microsoft.Win32.SaveFileDialog{FileName="FlowVoice comparison.csv",Filter="CSV file|*.csv"};
                if(dialog.ShowDialog(main)!=true)return;
                try{File.WriteAllText(dialog.FileName,Comparison.Csv(comparison));comparisonMessage="Results saved.";}
                catch{comparisonMessage="Could not save there. Choose another folder.";}
                Render();
            }));
        }
        content.Children.Add(Card(run));
    }
    void RecordSample() {
        if(busy || mic!=null || Waiting || benchmarking || comparing!=null || sampleMic!=null)return;
        int index=phraseIndex;
        var buffer=new MemoryStream();WaveFileWriter? writer=null;IWaveIn? device=null;bool heard=false;
        try {
            device=OpenMic().Device;
            writer=new WaveFileWriter(buffer,device.WaveFormat);
            var input=device;var file=writer;
            input.DataAvailable+=(_,e)=>{
                file.Write(e.Buffer,0,e.BytesRecorded);heard|=Microphone.Sound(e.Buffer,e.BytesRecorded);
                if(file.Length>=32000*20)input.StopRecording();
            };
            input.RecordingStopped+=(_,e)=>Dispatcher.BeginInvoke(new Action(()=>{
                if(sampleMic!=input)return;
                long length=file.Length;
                file.Dispose();input.Dispose();sampleMic=null;
                if(exiting)return;
                if(e.Exception!=null || length<8000)comparisonMessage="No usable audio. Try again.";
                else if(!heard)comparisonMessage=Microphone.Silent+".";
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
        string key=store.Get("key");var route=Route.Read(store);var terms=route.Terms??[];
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
                        var heard=engine=="ElevenLabs"?await Core.Transcribe(wav,key,options,terms,token):await route.Local(engine,wav,options,token);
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
