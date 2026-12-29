using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Documents;
using System.Windows.Media;
using System.Windows.Threading;

namespace FlowVoice;
// One meeting: playback, summary, tasks and transcript. Also importing, summarising and saving minutes.
sealed partial class Program {
    string opened="",lineQuery="";int linesShown=80;
    Recording? player;Action? follow;
    readonly DispatcherTimer playing=new(){Interval=TimeSpan.FromMilliseconds(200)};
    bool KeepRecordings=>store.Get("save","yes")=="yes" && store.Get("keep-audio","yes")=="yes";
    bool AutoSummary=>store.Get("save","yes")=="yes" && store.Get("auto-summary","yes")=="yes" && MeetingSummary.Service(store)!="";
    // Said before every recording and import, because it differs with the settings.
    string MeetingTerms(bool playback){
        string provider=MeetingSummary.Service(store);
        var lines=new List<string>{Route.Read(store).Cloud?"Audio goes to ElevenLabs for transcription."+(playback && store.Get("speakers","yes")=="yes"?" Your microphone and the PC audio are charged separately.":""):"Transcription stays on this PC."};
        if(AutoSummary)lines.Add(provider=="Qwen"?"The summary is written on this PC.":"The transcript then goes to "+CloudText.Name(store,provider)+" for a summary, which may be charged.");
        if(KeepRecordings)lines.Add("The recording is kept on this PC so you can play it back.");
        return string.Join(" ",lines);
    }
    static DateTime When(string key)=>new DateTime(long.Parse(key.Split('-')[1]),DateTimeKind.Utc).ToLocalTime();
    static string Span(double seconds)=>seconds<60?"Under a minute":seconds<3600?$"{seconds/60:0} min":$"{(int)seconds/3600} h {(int)seconds/60%60} min";
    void OpenMeeting(string key){
        if(opened!=key){ClosePlayer();lineQuery="";linesShown=80;}
        opened=key;page="Meeting";view.ScrollToTop();Render();
    }
    void ClosePlayer(){playing.Stop();follow=null;player?.Dispose();player=null;}
    void ShowMeeting(string key,bool step=false){if(step && System.Windows.Input.Keyboard.FocusedElement is TextBox)return;if(!exiting && !editing && mic==null && main.IsVisible && (page=="Notetaker" || page=="Meeting" && opened==key))Render();}

    // MARK: Saving and summarising
    // Called when a transcript is ready. The transcript is stored first, so nothing after it can lose it.
    async Task<string> SaveNote(List<Turn> turns,List<Voice> voices,double seconds){
        if(voices.Count>0){int.TryParse(store.Get("meeting-people"),out int people);turns=await Task.Run(()=>Voices.Label(turns,voices,people));}
        List<MeetingLine> Lines()=>turns.Select(t=>new MeetingLine{SpeakerLabel=t.Speaker,Text=Writing.Format(store,t.Text,"Natural"),StartTime=Math.Round(t.Start,2),EndTime=Math.Round(t.End,2)}).ToList();
        // A second transcription replaces the first. The name, tasks and recording stay.
        string again=store.Get("meeting-again");
        if(again!="" && store.ChangeMeeting(again,d=>d.Segments=Lines()))return again;
        string key=Store.MeetingKey(),name=store.Get("meeting-title"),code=SpeechOptions.Read(store).Language;
        var detail=new MeetingDetail{Title=name!=""?name:MeetingSummary.Untitled+DateTime.Now.ToString("d MMM, HH:mm"),Duration=seconds,Language=code is "hin" or "hi"?"hi-IN":code is "eng" or "en" or ""?"en-IN":code,
            Segments=Lines()};
        store.SaveMeeting(key,detail);
        if(KeepRecordings){
            phase="Saving the recording…";Draw();
            try{await Task.Run(()=>{using var db=new Store();db.KeepAudio(key);});}
            catch{audioLost=true;}
        }
        return key;
    }
    bool audioLost;
    string summing="",summaryStep="",summaryIssue="",summaryIssueFor="";CancellationTokenSource? summaryStop;
    async void Summarize(string key){
        if(summing!="" || store.Detail(key) is not {} detail)return;
        string provider=MeetingSummary.Service(store);if(provider=="")return;
        summing=key;summaryStep="Starting…";summaryIssue="";summaryStop=new();ShowMeeting(key);
        string done="";
        try{
            var result=await MeetingSummary.Write(store,provider,detail,step=>{summaryStep=step;ShowMeeting(key,true);},summaryStop.Token);
            summaryStop.Token.ThrowIfCancellationRequested();
            bool roman=store.Get("roman")=="yes";
            if(!exiting && store.ChangeMeeting(key,d=>MeetingSummary.Apply(d,result,When(key),x=>roman?Roman.Convert(x):x)))done="Summary ready";
        }
        catch(OperationCanceledException) when(summaryStop.IsCancellationRequested){}
        catch(InvalidOperationException e){summaryIssue=e.Message;}
        catch{summaryIssue="Could not write the summary. Try again.";}
        finally{
            summaryIssueFor=key;summing="";summaryStop.Dispose();summaryStop=null;
            if(!exiting){
                ShowMeeting(key);
                // Leave the bar alone while it shows something else.
                if((done!="" || summaryIssue!="") && !busy && mic==null && !Waiting && lessons.Length==0)Notify(done!=""?done:"Summary not written");
            }
        }
    }

    // MARK: Import
    async void ImportRecording(){
        if(busy || Waiting || mic!=null || editing || benchmarking)return;
        if(!Route.Read(store).Available(store.Get("key"))){Open(Route.Read(store).Cloud?"Settings":"Models");Notify("Set up a speech engine first");return;}
        if(store.HasMeeting()){Recover();Open("Notetaker");return;}
        var pick=new Microsoft.Win32.OpenFileDialog{Title="Import a recording",Filter="Audio and video|*.m4a;*.mp3;*.wav;*.aac;*.wma;*.mp4;*.mov;*.flac|All files|*.*"};
        if(pick.ShowDialog(main)!=true)return;
        if(!Ask("Transcribe this recording?",Path.GetFileName(pick.FileName)+"\n\n"+MeetingTerms(false)+" Make sure everyone agreed to be recorded.","Transcribe"))return;
        StopWatching();ClosePlayer();busy=true;note=micHeard=true;scratchCapture=editCapture=false;pending=new();phase="Reading the file…";notice="";Draw();Render();
        string issue="";var token=pending.Token;int shown=-1;
        try{
            await Task.Run(()=>{using var db=new Store();db.ImportMeeting(pick.FileName,part=>{
                int now=(int)(part*20);if(now==shown)return;shown=now;
                Dispatcher.BeginInvoke(()=>{if(busy && !exiting){phase=$"Reading the file… {now*5}%";Draw();}});
            },token);});
        }
        catch(OperationCanceledException){issue="Cancelled";}
        catch(InvalidOperationException e) when(e.Message.StartsWith("Choose") || e.Message.StartsWith("This file")){issue=e.Message;}
        catch{issue="Could not open this file. Try M4A, MP3 or WAV";}
        finally{busy=false;pending.Dispose();pending=null;}
        if(exiting)return;
        if(issue!=""){Notify(issue);Render();return;}
        Recover();SubmitClip();
    }

    // MARK: Using a kept recording again
    void AgainWindow(string key){
        if(busy || Waiting || mic!=null || benchmarking || summing!=""){Tell("Finish the current task first.");return;}
        if(store.Get("save","yes")!="yes"){Tell("Turn on history in Settings → Privacy first.");return;}
        if(!Route.Read(store).Available(store.Get("key"))){Open(Route.Read(store).Cloud?"Settings":"Models");Notify("Set up a speech engine first");return;}
        if(store.HasMeeting()){Recover();Open("Notetaker");return;}
        bool go=false;int people=0;
        var body=new StackPanel();var w=Editor("Transcribe again",body);w.Height=430;w.Width=520;
        body.Children.Add(Text("This replaces the transcript and names each voice Speaker 1, Speaker 2 and so on. Names you gave speakers and edits to the transcript are lost. The meeting name, your tasks and the recording stay."+(AutoSummary?" The summary is written again.":""),14,muted));
        var count=Choice(body,"How many people spoke?",["Find out automatically","2","3","4","5","6","7","8"],"Find out automatically");
        body.Children.Add(Text(Route.Read(store).Cloud?"The recording goes to ElevenLabs again, which charges for it.":"Transcription stays on this PC.",13,muted));
        var start=Btn("Transcribe again",()=>{go=true;int.TryParse((string)count.SelectedItem,out people);w.Close();},true);start.HorizontalAlignment=HorizontalAlignment.Left;body.Children.Add(start);
        PresentNow(w);
        if(go)Again(key,people);
    }
    async void Again(string key,int people){
        StopWatching();ClosePlayer();busy=true;note=micHeard=true;scratchCapture=editCapture=false;phase="Reading the recording…";notice="";Draw();Render();
        string issue="";
        try{await Task.Run(()=>{using var db=new Store();db.Reopen(key,people);});}
        catch{issue="Could not read the recording. Check free space";}
        finally{busy=false;}
        if(exiting)return;
        if(issue!=""){Notify(issue);Render();return;}
        Recover();SubmitClip();
    }
    async void SaveRecording(string key,string title,DateTime date){
        string name=string.Join(" ",((title==""?"Meeting":title)+" "+date.ToString("d MMM yyyy")).Split(Path.GetInvalidFileNameChars(),StringSplitOptions.RemoveEmptyEntries)).Trim();
        var save=new Microsoft.Win32.SaveFileDialog{Filter="M4A audio, small file|*.m4a|WAV audio, largest file|*.wav",FileName=name.Length>90?name[..90]:name};
        if(save.ShowDialog(main)!=true)return;
        Notify("Saving the recording…");
        try{await Task.Run(()=>{using var db=new Store();Recording.Export(db,key,save.FileName);});if(!exiting)Notify("Recording saved");}
        catch{if(!exiting)Tell("Could not save there. Close the file if it is open, choose another folder, or try WAV.");}
    }

    // MARK: Page
    FrameworkElement MeetingRow(string key,MeetingDetail d){
        var row=new DockPanel{Margin=new Thickness(16,13,9,13),Background=Brushes.Transparent,Cursor=System.Windows.Input.Cursors.Hand};
        var open=IconButton("\uE76C","Open "+(d.Title==""?"meeting":d.Title),()=>OpenMeeting(key));open.VerticalAlignment=VerticalAlignment.Center;
        DockPanel.SetDock(open,Dock.Right);row.Children.Add(open);
        row.MouseLeftButtonUp+=(_,_)=>OpenMeeting(key);
        var words=new StackPanel();
        words.Children.Add(new TextBlock{Text=d.Title==""?"Meeting":d.Title,FontSize=15.5,FontWeight=FontWeights.SemiBold,Foreground=ink,TextTrimming=TextTrimming.CharacterEllipsis});
        string about=d.Summary!=""?d.Summary:string.Join(" ",d.Segments.Take(4).Select(s=>s.Text));
        words.Children.Add(new TextBlock{Text=about.Replace('\n',' '),FontSize=14,Foreground=muted,TextWrapping=TextWrapping.Wrap,LineHeight=20,MaxHeight=40,TextTrimming=TextTrimming.CharacterEllipsis,Margin=new Thickness(0,3,12,5)});
        int left=d.Actions.Count(a=>!a.IsCompleted);
        var facts=new List<string>{When(key).ToString("HH:mm")};
        if(d.Duration>0)facts.Add(Span(d.Duration));
        if(left>0)facts.Add(left==1?"1 task open":left+" tasks open");
        if(summing==key)facts.Add(summaryStep);
        words.Children.Add(new TextBlock{Text=string.Join("  ·  ",facts),FontSize=12.5,Foreground=summing==key?purple:muted});
        row.Children.Add(words);return row;
    }
    void MeetingPage(){
        string key=opened;
        if(store.Detail(key) is not {} d){ClosePlayer();page="Notetaker";Render();return;}
        var back=Btn("Notetaker",()=>Open("Notetaker"));var label=Row();label.Children.Add(Glyph("\uE76B",purple,11));
        label.Children.Add(new TextBlock{Text="Notetaker",Foreground=purple,FontSize=14,Margin=new Thickness(7,0,0,1)});
        back.Content=label;back.Background=Brushes.Transparent;back.Padding=new Thickness(6,4,8,4);back.Margin=new Thickness(0,0,0,2);back.HorizontalAlignment=HorizontalAlignment.Left;AutomationProperties.SetName(back,"Back to Notetaker");
        content.Children.Add(back);
        var side=Row();
        side.Children.Add(Btn("Save minutes",()=>MinutesWindow(key),true));
        var menu=new ContextMenu();
        void Item(string name,Action action){var i=new MenuItem{Header=name};i.Click+=(_,_)=>action();menu.Items.Add(i);}
        bool heard=store.AudioBlocks(key)>0;
        Item("Rename meeting",()=>OneLine("Rename meeting","Name",d.Title,value=>store.ChangeMeeting(key,x=>x.Title=value)));
        Item("Copy everything",()=>Copy(store.Detail(key)?.PlainText()??""));
        if(heard)Item("Transcribe again…",()=>AgainWindow(key));
        if(heard)Item("Save recording…",()=>SaveRecording(key,d.Title,When(key)));
        if(heard)Item("Delete recording only",()=>{
            if(!Ask("Delete the recording?","The transcript and summary stay. The audio on this PC can't be brought back.","Delete",risky:true))return;
            ClosePlayer();store.ForgetAudio(key);Render();});
        Item("Delete meeting",()=>{
            if(!Ask("Delete this meeting?","The transcript, summary, tasks and recording are deleted. With sync on, the meeting is also removed from your other devices.","Delete",risky:true))return;
            if(summing==key)summaryStop?.Cancel();
            ClosePlayer();if(lastWasNote)last="";store.Remove(key);Open("Notetaker");});
        var more=IconButton("\uE712","More actions",()=>menu.IsOpen=true);more.VerticalAlignment=VerticalAlignment.Center;menu.PlacementTarget=more;menu.Placement=PlacementMode.Bottom;side.Children.Add(more);
        var date=When(key);
        Title(d.Title==""?"Meeting":d.Title,date.ToString("dddd, d MMMM yyyy, HH:mm")+(d.Duration>0?"  ·  "+Span(d.Duration):""),side);
        if(heard)PlayerCard(key);
        SummaryCard(key,d);
        TaskCard(key,d);
        TranscriptCard(key,d,heard);
    }
    StackPanel Block(string title,FrameworkElement? side=null){
        var head=new DockPanel{Margin=new Thickness(2,14,0,2)};
        if(side!=null){side.VerticalAlignment=VerticalAlignment.Center;DockPanel.SetDock(side,Dock.Right);head.Children.Add(side);}
        head.Children.Add(Text(title,18,ink,true));content.Children.Add(head);
        var panel=new StackPanel();var card=Card(panel);card.Padding=new Thickness(0,3,0,3);card.Margin=new Thickness(0,1,0,4);content.Children.Add(card);return panel;
    }
    TextBlock Para(string text,Brush color)=>new(){Text=text,FontSize=15,LineHeight=22,Foreground=color,TextWrapping=TextWrapping.Wrap};

    void PlayerCard(string key){
        if(player?.Key!=key){ClosePlayer();bool shared=picturing || test;try{player=new Recording(shared?store:new Store(),key,!shared);}catch{return;}}
        var p=player!;
        var row=new DockPanel{Margin=new Thickness(2)};
        var button=Btn("",()=>{},true);button.Width=button.Height=44;button.Tag=new CornerRadius(22);button.Padding=new Thickness(0);button.Margin=new Thickness(0,0,14,0);row.Children.Add(button);
        var time=new TextBlock{FontSize=13,Foreground=muted,VerticalAlignment=VerticalAlignment.Center,Margin=new Thickness(12,0,4,0),MinWidth=86,TextAlignment=TextAlignment.Right};DockPanel.SetDock(time,Dock.Right);row.Children.Add(time);
        var bar=new Slider{Minimum=0,Maximum=Math.Max(1,p.Length),VerticalAlignment=VerticalAlignment.Center,IsMoveToPointEnabled=true,SmallChange=5,LargeChange=30};AutomationProperties.SetName(bar,"Position in the recording");row.Children.Add(bar);
        bool moving=false;
        void Show(){
            moving=true;bar.Value=p.Position;moving=false;
            time.Text=MeetingDetail.Stamp(p.Position)+" / "+MeetingDetail.Stamp(p.Length);
            button.Content=Glyph(p.Playing?"\uE769":"\uE768",Brushes.White,16);AutomationProperties.SetName(button,p.Playing?"Pause":"Play");
        }
        bar.ValueChanged+=(_,e)=>{if(!moving){p.Seek(e.NewValue);Show();}};
        button.Click+=(_,_)=>{if(p.Playing){p.Pause();playing.Stop();Show();}else PlayFrom(-1);};
        follow=Show;Show();
        content.Children.Add(Card(row));
    }
    void PlayFrom(double seconds){
        if(player==null || mic!=null)return;
        try{if(seconds>=0)player.Seek(seconds);player.Play();playing.Start();}
        catch{Tell("Could not play the recording. Check your speakers or headphones.");}
        follow?.Invoke();
    }

    void SummaryCard(string key,MeetingDetail d){
        string provider=MeetingSummary.Service(store);
        void Start(){
            if(provider!="Qwen" && !Ask("Send the transcript to "+CloudText.Name(store,provider)+"?","It writes the summary, key points and tasks. "+CloudText.Name(store,provider)+" may charge you.","Write summary"))return;
            Summarize(key);
        }
        FrameworkElement? side=null;
        if(d.Summary!="" && provider!="" && summing=="")side=Btn("Write again",()=>{
            if(Ask("Write the summary again?","It replaces the summary, key points and tasks that were found automatically. Tasks you ticked, edited or added stay.","Continue"))Start();});
        var box=Block("Summary",side);
        var inner=new StackPanel{Margin=new Thickness(16,12,16,13)};box.Children.Add(inner);
        if(summing==key){
            var line=new DockPanel();var stop=Btn("Stop",()=>summaryStop?.Cancel());DockPanel.SetDock(stop,Dock.Right);line.Children.Add(stop);
            line.Children.Add(new TextBlock{Text=summaryStep,FontSize=14.5,Foreground=purple,FontWeight=FontWeights.SemiBold,VerticalAlignment=VerticalAlignment.Center});inner.Children.Add(line);
            inner.Children.Add(new ProgressBar{IsIndeterminate=!picturing,Height=4,Foreground=purple,Margin=new Thickness(0,9,0,4)});
            if(provider=="Qwen")inner.Children.Add(new TextBlock{Text="Qwen can take a few minutes for a long meeting. You can keep using FlowVoice.",FontSize=13,Foreground=muted,TextWrapping=TextWrapping.Wrap,Margin=new Thickness(0,4,0,0)});
        }
        if(summaryIssue!="" && summaryIssueFor==key && summing!=key)inner.Children.Add(new TextBlock{Text=summaryIssue,FontSize=14,Foreground=danger,TextWrapping=TextWrapping.Wrap,Margin=new Thickness(0,0,0,8)});
        if(d.Summary!="")inner.Children.Add(Para(d.Summary,ink));
        else if(summing!=key){
            var line=new DockPanel();
            var act=provider==""?Btn("Set up",()=>Open("Models")):Btn("Write summary",Start,true);act.IsEnabled=summing=="";DockPanel.SetDock(act,Dock.Right);line.Children.Add(act);
            var words=Para(provider==""?"To get a summary, download Qwen in Models, or choose a service in Settings → Speech → Meeting summaries.":summing!=""?"Another summary is being written. Start this one when it is done.":"No summary yet.",muted);
            words.VerticalAlignment=VerticalAlignment.Center;line.Children.Add(words);inner.Children.Add(line);
        }
        foreach(string point in d.Takeaways){
            var line=new DockPanel{Margin=new Thickness(0,8,0,0)};var dot=Glyph("\uE73E",purple,12);dot.Margin=new Thickness(1,5,11,0);dot.VerticalAlignment=VerticalAlignment.Top;line.Children.Add(dot);line.Children.Add(Para(point,ink));inner.Children.Add(line);
        }
        if(d.Summary!="")inner.Children.Add(new TextBlock{Text="Written by AI. Check names, dates and amounts before sharing.",FontSize=12.5,Foreground=muted,TextWrapping=TextWrapping.Wrap,Margin=new Thickness(0,11,0,0)});
    }

    void TaskCard(string key,MeetingDetail d){
        var box=Block("Action items",Btn("Add task",()=>TaskWindow(key,null)));
        if(d.Actions.Count==0){var none=Para("Nothing to follow up yet.",muted);none.Margin=new Thickness(16,12,16,13);box.Children.Add(none);return;}
        foreach(var task in d.Actions.OrderBy(a=>a.IsCompleted)){
            if(box.Children.Count>0)box.Children.Add(Hairline());
            var row=new DockPanel{Margin=new Thickness(16,8,9,8)};
            var edit=IconButton("\uE70F","Edit "+task.Title,()=>TaskWindow(key,task));edit.VerticalAlignment=VerticalAlignment.Center;DockPanel.SetDock(edit,Dock.Right);row.Children.Add(edit);
            var tick=Btn("",()=>{store.ChangeMeeting(key,x=>{if(x.Actions.FirstOrDefault(a=>a.Id==task.Id) is {} a)a.IsCompleted=!a.IsCompleted;});Render();});
            tick.Width=tick.Height=24;tick.Tag=new CornerRadius(12);tick.Padding=new Thickness(0);tick.Margin=new Thickness(0,0,13,0);tick.VerticalAlignment=VerticalAlignment.Center;
            tick.Background=task.IsCompleted?accentFill:Brushes.Transparent;tick.BorderBrush=task.IsCompleted?accentFill:muted;tick.BorderThickness=new Thickness(1.5);
            tick.Content=task.IsCompleted?Glyph("\uE73E",Brushes.White,11):null;AutomationProperties.SetName(tick,(task.IsCompleted?"Reopen ":"Mark as done: ")+task.Title);row.Children.Add(tick);
            var words=new StackPanel{VerticalAlignment=VerticalAlignment.Center};
            var name=Para(task.Title,task.IsCompleted?muted:ink);if(task.IsCompleted)name.TextDecorations=TextDecorations.Strikethrough;words.Children.Add(name);
            var facts=new List<string>();if(!string.IsNullOrEmpty(task.Owner))facts.Add(task.Owner);if(task.Due is {} due)facts.Add("Due "+due.ToString("ddd, d MMM"));
            if(facts.Count>0)words.Children.Add(new TextBlock{Text=string.Join("  ·  ",facts),FontSize=12.5,Foreground=!task.IsCompleted && task.Due<DateTime.Today?danger:muted,Margin=new Thickness(0,1,0,0)});
            row.Children.Add(words);box.Children.Add(row);
        }
    }

    void TranscriptCard(string key,MeetingDetail d,bool heard){
        var search=Box(lineQuery);var field=SearchField(search,"Search transcript");field.Width=230;field.Margin=new Thickness(0);
        var box=Block("Transcript",d.Segments.Count>3?field:null);
        var lit=new List<(double From,double To,Border Row)>();
        void Fill(){
            box.Children.Clear();lit.Clear();
            var found=d.Segments.Where(s=>s.Text.Contains(lineQuery,StringComparison.OrdinalIgnoreCase)).OrderBy(s=>s.StartTime).ToArray();
            foreach(var s in found.Take(linesShown)){
                var row=new DockPanel();
                if(d.Timed){
                    string stamp=MeetingDetail.Stamp(s.StartTime);
                    var time=Btn(stamp,()=>PlayFrom(s.StartTime));time.IsEnabled=heard;time.Background=Brushes.Transparent;time.Foreground=heard?purple:muted;time.FontSize=12.5;time.Padding=new Thickness(4,1,4,2);time.Margin=new Thickness(0,0,8,0);
                    time.MinWidth=52;time.VerticalAlignment=VerticalAlignment.Top;if(!heard)time.IsHitTestVisible=false;AutomationProperties.SetName(time,heard?"Play from "+stamp:stamp);row.Children.Add(time);
                }
                var words=new StackPanel();
                var who=Btn(s.SpeakerLabel,()=>OneLine("Rename speaker","Name for "+s.SpeakerLabel+", everywhere in this meeting",s.SpeakerLabel,value=>store.ChangeMeeting(key,x=>{foreach(var l in x.Segments.Where(l=>l.SpeakerLabel==s.SpeakerLabel))l.SpeakerLabel=value;})));
                who.Background=Brushes.Transparent;who.Foreground=purple;who.FontSize=12.5;who.FontWeight=FontWeights.SemiBold;who.Padding=new Thickness(0,1,4,1);who.Margin=new Thickness(0);who.HorizontalAlignment=HorizontalAlignment.Left;who.ToolTip="Rename speaker";
                words.Children.Add(who);words.Children.Add(Para(s.Text,ink));row.Children.Add(words);
                var cell=new Border{Child=row,Padding=new Thickness(12,8,16,9),CornerRadius=new CornerRadius(10),Margin=new Thickness(4,1,4,1)};
                box.Children.Add(cell);lit.Add((s.StartTime,s.EndTime,cell));
            }
            if(found.Length==0){var none=Para("No matches.",muted);none.Margin=new Thickness(16,12,16,13);box.Children.Add(none);}
            if(found.Length>linesShown){var next=Btn($"Show more · {found.Length-linesShown} left",()=>{linesShown+=200;Fill();});next.HorizontalAlignment=HorizontalAlignment.Left;next.Margin=new Thickness(12,6,0,8);box.Children.Add(next);}
        }
        search.TextChanged+=(_,_)=>{lineQuery=search.Text;Fill();};Fill();
        if(!heard)return;
        var show=follow;Border? now=null;
        follow=()=>{
            show?.Invoke();
            double at=player?.Position??0;var row=player?.Playing==true?lit.LastOrDefault(x=>at>=x.From && at<x.To).Row:null;
            if(row==now)return;
            if(now!=null)now.Background=null;if(row!=null)row.Background=tint;now=row;
        };
    }

    // MARK: Windows for editing
    void OneLine(string title,string label,string value,Action<string> save){
        var body=new StackPanel();var w=Editor(title,body);w.Height=250;w.MinHeight=230;w.Width=480;
        var field=Input(body,label,value);field.SelectAll();w.Loaded+=(_,_)=>field.Focus();
        var go=Btn("Save",()=>{string text=field.Text.Trim();if(text=="")return;save(text);w.Close();},true);go.IsDefault=true;go.HorizontalAlignment=HorizontalAlignment.Left;body.Children.Add(go);
        PresentNow(w);
    }
    // Meeting windows only change one stored item, so they can open while a summary is being written.
    void PresentNow(Window w){
        if(editing || busy || mic!=null){Tell("Finish the current task first.");return;}
        editing=true;try{w.ShowDialog();}finally{editing=false;}
        if(!exiting)Render();
    }
    void TaskWindow(string key,MeetingTask? task){
        var body=new StackPanel();var w=Editor(task==null?"Add task":"Edit task",body);w.Height=420;w.Width=500;
        var name=Input(body,"Task",task?.Title??"",3);var owner=Input(body,"Who","");owner.Text=task?.Owner??"";
        body.Children.Add(Small("Due date, if there is one"));
        var date=new DatePicker{SelectedDate=task?.Due?.Date,Margin=new Thickness(4,1,4,12),HorizontalAlignment=HorizontalAlignment.Left,MinWidth=200,FontSize=14};AutomationProperties.SetName(date,"Due date");body.Children.Add(date);
        var row=Row();body.Children.Add(row);
        row.Children.Add(Btn("Save",()=>{
            string text=name.Text.Trim();if(text=="")return;
            store.ChangeMeeting(key,d=>{
                var t=task==null?null:d.Actions.FirstOrDefault(a=>a.Id==task.Id);
                if(t==null)d.Actions.Add(t=new());
                t.Title=text;t.Owner=owner.Text.Trim() is {Length:>0} who?who:null;t.SourceExcerpt="";
                if(t.Due?.Date!=date.SelectedDate?.Date)t.Due=date.SelectedDate;
            });w.Close();},true));
        if(task!=null)row.Children.Add(Btn("Delete task",()=>{store.ChangeMeeting(key,d=>d.Actions.RemoveAll(a=>a.Id==task.Id));w.Close();}));
        w.Loaded+=(_,_)=>name.Focus();PresentNow(w);
    }
    void MinutesWindow(string key){
        if(store.Detail(key) is not {} d)return;
        var date=When(key);var body=new StackPanel();var w=Editor("Meeting minutes",body);w.Height=720;
        var pick=Choice(body,"Template",MeetingDetail.Templates.Select(t=>t.Name).ToArray(),"General");
        var text=Input(body,"Text",d.Minutes("General",date),16);string fresh=text.Text;
        pick.SelectionChanged+=(_,_)=>{text.Text=fresh=d.Minutes((string)pick.SelectedItem,date);};
        text.TextChanged+=(_,_)=>pick.IsEnabled=text.Text==fresh;
        // Without a summary the minutes would hold only the name and date.
        var all=new CheckBox{Content="Add the full transcript",IsChecked=d.NeedsTranscript,Margin=new Thickness(4,2,0,10)};body.Children.Add(all);
        if(d.NeedsTranscript)body.Children.Add(Text(summing==key?"The summary is still being written. Save the minutes again when it is done to include it.":
            "This meeting has no summary yet, so the transcript is included. To add one, close this and choose Write summary.",13,ink));
        var status=Text("Choose a template before editing. Your edits are for this copy only.",13,muted);body.Children.Add(status);
        string Final()=>text.Text.Replace("\r","")+(all.IsChecked==true?"\n\n"+d.Transcript():"");
        var row=new WrapPanel();body.Children.Add(row);
        row.Children.Add(Btn("Save Word document",()=>{
            string name=string.Join(" ",(d.Title+" "+date.ToString("d MMM yyyy")).Split(Path.GetInvalidFileNameChars(),StringSplitOptions.RemoveEmptyEntries)).Trim();
            var save=new Microsoft.Win32.SaveFileDialog{Filter="Word document|*.docx",FileName="Minutes - "+(name.Length>90?name[..90]:name)};
            if(save.ShowDialog(w)!=true)return;
            try{File.WriteAllBytes(save.FileName,MeetingDetail.Word(Final()));status.Text="Saved to "+save.FileName;}
            catch{status.Text="Could not save there. Close the file if it is open, or choose another folder.";}
        },true));
        row.Children.Add(Btn("Print or save as PDF",()=>{
            try{
                var print=new PrintDialog();if(print.ShowDialog()!=true)return;
                var paper=Paper(Final());paper.PageWidth=print.PrintableAreaWidth;paper.PageHeight=print.PrintableAreaHeight;paper.ColumnWidth=double.PositiveInfinity;
                print.PrintDocument(((IDocumentPaginatorSource)paper).DocumentPaginator,"Meeting minutes");status.Text="Sent to "+print.PrintQueue.Name+".";
            }catch{status.Text="Could not print. For a PDF, choose Microsoft Print to PDF.";}
        }));
        row.Children.Add(Btn("Copy",()=>Copy(Final())));
        PresentNow(w);
    }
    static FlowDocument Paper(string text){
        var paper=new FlowDocument{FontFamily=new FontFamily("Segoe UI, Nirmala UI"),FontSize=14.5,PagePadding=new Thickness(68),Foreground=Brushes.Black,Background=Brushes.White};bool first=true;
        foreach(string line in text.Split('\n')){
            bool head=MeetingDetail.Heading(line);
            paper.Blocks.Add(new Paragraph(new Run(line)){Margin=new Thickness(0,head?8:0,0,line==""?0:5),FontSize=first?24:head?17:14.5,FontWeight=first || head?FontWeights.SemiBold:FontWeights.Normal});first=false;
        }
        return paper;
    }
}
