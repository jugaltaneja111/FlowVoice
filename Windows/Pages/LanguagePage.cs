using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using Forms=System.Windows.Forms;

namespace FlowVoice;
// Which languages TinyASR can hear. One download can hold several, which the page shows as one box with a switch for each.
sealed partial class Program {
    // Downloads that wait for the one before, and the languages that each was asked for.
    readonly List<Model> queue=[];
    readonly Dictionary<Model,List<string>> asked=[];
    string languageQuery="";
    // The language of Windows and the languages of its keyboards.
    static string[] OwnLanguages(){
        try{return [CultureInfo.CurrentUICulture.Name,..Forms.InputLanguage.InstalledInputLanguages.Cast<Forms.InputLanguage>().Select(x=>x.Culture.Name)];}catch{return ["en"];}
    }
    static string Country(){try{return RegionInfo.CurrentRegion.TwoLetterISORegionName;}catch{return "";}}
    static string Megabytes(long bytes)=>(bytes/1000000d).ToString("N0")+" MB";
    // Nothing may use the models while one is removed.
    bool ModelsInUse=>busy || mic!=null || Waiting || editing || benchmarking || downloads!=null;

    void AddLanguage(string code){
        if(benchmarking)return;
        var pack=Languages.Pack(code);
        if(pack.Ready){Languages.Choose(store,code,true);Render();return;}
        if(!asked.TryGetValue(pack,out var codes))asked[pack]=codes=[];
        if(!codes.Contains(code))codes.Add(code);
        if(transferring==pack || queue.Contains(pack)){Render();return;}
        if(downloads!=null){queue.Add(pack);Render();return;}
        InstallModel(pack);
    }
    void DropLanguage(Model pack){
        if(transferring==pack){downloads?.Cancel();return;}
        queue.Remove(pack);asked.Remove(pack);Render();
    }
    // Called when a download ends. Turns on what was asked for, and starts the next one.
    void Downloaded(Model model,bool done){
        if(asked.Remove(model,out var codes) && done){
            foreach(string code in codes)Languages.Choose(store,code,true);
            progressMessage=Languages.Names(codes)+(codes.Count==1?" is":" are")+" ready.";
            // On a PC where nothing could transcribe yet, dictation works from here on.
            if(!Route.Read(store).Available(store.Get("key"))){store.Put("engine","TinyASR");progressMessage+=" Dictation now uses TinyASR.";}
        }
        if(queue.Count==0 || exiting)return;
        var next=queue[0];queue.RemoveAt(0);InstallModel(next);
    }
    void RemovePack(Model pack){
        if(ModelsInUse){Tell("Finish the recording or download first.");return;}
        var on=Languages.Chosen(store).Where(c=>Languages.Pack(c)==pack).ToArray();var all=Languages.In(pack);
        if(!Ask("Remove "+pack.Title+"?",(all.Length>1?"They share one download, so they go together. ":"")+"You can download "+(all.Length>1?"them":"it")+" again at any time.","Remove",risky:true))return;
        try{Inference.Stop();pack.Remove();Languages.Forget(store,pack);progressMessage="Removed "+pack.Title+"."+(store.Get("engine")=="TinyASR" && !Model.Tiny.Ready?" Add a language, or choose another engine in Settings → Speech.":"");}
        catch{progressMessage="Close active model tasks and retry removal.";}
        Render();
    }
    void LanguagePage(){
        Title("Languages","TinyASR listens for the languages you choose here. Each download works on this PC, without the internet.",Btn("Back to Models",()=>Open("Models")));
        DownloadState();
        var spoken=Languages.Chosen(store);
        string engine=Route.Read(store).Engine;
        if(Model.Tiny.Ready && engine!="TinyASR"){
            var row=new DockPanel();var use=Btn("Use TinyASR",()=>{
                if(ModelsInUse)return;
                store.Put("engine","TinyASR");if(store.Get("backup")=="TinyASR")store.Put("backup","None");Render();
            },true);
            use.VerticalAlignment=VerticalAlignment.Center;DockPanel.SetDock(use,Dock.Right);row.Children.Add(use);
            row.Children.Add(Text("Dictation uses "+engine+" now.",14.5,ink));content.Children.Add(Card(row));
        }
        var here=Languages.Packs.Where(p=>p.Ready).ToArray();
        if(here.Length>0){
            var head=Text("On this PC",20,ink,true);head.Margin=new Thickness(6,12,6,0);content.Children.Add(head);
            content.Children.Add(Text(spoken.Length==1?"FlowVoice listens for "+Languages.Names(spoken)+" only.":
                "FlowVoice listens for "+Languages.Names(spoken)+", and tells them apart as you speak. The fewer you switch on, the fewer mix-ups."+
                // Measured: with both on, Marathi sentences had 36 wrong words in 100 instead of 21, mostly written as Hindi.
                (spoken.Any(c=>Languages.Base(c)=="hi") && spoken.Any(c=>Languages.Base(c)=="mr")?" Hindi and Marathi sound alike to it, so Marathi may come out as Hindi while both are on.":""),13.5,muted));
        }
        foreach(var pack in here){
            var box=Section(pack.Title);var all=Languages.In(pack);
            foreach(var tongue in all){
                string? now=spoken.FirstOrDefault(c=>Languages.Base(c)==tongue.Code);var kinds=Languages.Variants(tongue.Code);
                var on=Switch(box,tongue.Name+(tongue.Own!=tongue.Name?"  ·  "+tongue.Own:""),now==null?"":"Listening for it",now!=null);
                on.Click+=(_,_)=>{
                    if(on.IsChecked!=true && spoken.Length==1){Render();Tell("Keep at least one language on. To stop using TinyASR, choose another engine in Settings → Speech.");return;}
                    Languages.Choose(store,now??kinds[0],on.IsChecked==true);Render();
                };
                if(now==null || kinds.Length==1)continue;
                var written=Line(box,tongue.Code is "ar" or "ku"?"Dialect":"Written in","",Menu(kinds.Select(Languages.Kind).ToArray(),Languages.Kind(now)));
                AutomationProperties.SetName(written,tongue.Name+", "+(tongue.Code is "ar" or "ku"?"dialect":"written in"));
                written.SelectionChanged+=(_,_)=>{if(written.SelectedIndex>=0)Languages.Choose(store,kinds[written.SelectedIndex],true);};
            }
            var remove=Btn("Remove",()=>RemovePack(pack));remove.IsEnabled=downloads==null;AutomationProperties.SetName(remove,"Remove "+pack.Title);
            Line(box,Megabytes(pack.Size)+" on this PC",all.Length>1?"One download for all "+all.Length+". Switching one on or off needs no new download.":"",remove);
        }

        var add=new DockPanel{Margin=new Thickness(0,18,0,0)};
        var search=Box(languageQuery);var field=SearchField(search,"Search languages");field.Width=250;DockPanel.SetDock(field,Dock.Right);add.Children.Add(field);
        add.Children.Add(Text(here.Length>0?"Add a language":"Choose your languages",20,ink,true));content.Children.Add(add);
        var rows=new StackPanel();content.Children.Add(rows);
        var likely=Languages.Likely(OwnLanguages(),Country());
        void Group(string title,Languages.Tongue[] tongues){
            if(tongues.Length==0)return;
            var name=Small(title);name.Margin=new Thickness(6,8,6,4);rows.Children.Add(name);
            var list=new StackPanel();var card=Card(list);card.Padding=new Thickness(0,3,0,3);card.Margin=new Thickness(0,2,0,6);rows.Children.Add(card);
            foreach(var tongue in tongues){
                var pack=Languages.Pack(tongue.Code);bool wanted=asked.TryGetValue(pack,out var codes) && codes.Contains(tongue.Code);
                var also=Languages.In(pack).Where(t=>t!=tongue).Select(t=>t.Name).ToArray();
                var button=wanted?Btn("Cancel",()=>DropLanguage(pack)):Btn("Download",()=>AddLanguage(tongue.Code));
                AutomationProperties.SetName(button,(wanted?"Cancel ":"Download ")+tongue.Name);
                Line(list,tongue.Name+(tongue.Own!=tongue.Name?"  ·  "+tongue.Own:""),
                    (wanted?(transferring==pack?"Downloading":"Waiting")+"  ·  ":"")+Megabytes(pack.Download)+(also.Length>0?"  ·  also brings "+Languages.List(also):""),button);
            }
        }
        void Filter(){
            rows.Children.Clear();languageQuery=search.Text;
            var left=Languages.All.Where(t=>!Languages.Pack(t.Code).Ready && Languages.Matches(t,languageQuery)).ToArray();
            Group("Likely for you",likely.Where(left.Contains).ToArray());
            Group("All languages",left.Except(likely).OrderBy(t=>t.Name,StringComparer.Ordinal).ToArray());
            if(left.Length==0)rows.Children.Add(Text(languageQuery.Trim()==""?"Every language is on this PC.":"No other language matches “"+languageQuery.Trim()+"”.",14,muted));
        }
        search.TextChanged+=(_,_)=>Filter();Filter();
        content.Children.Add(Text("Downloads come from Hugging Face and are checked before use.",12.5,muted));
    }
}
