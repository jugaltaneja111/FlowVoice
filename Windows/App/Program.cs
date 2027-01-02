using System;
using System.IO;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Automation;
using System.Windows.Threading;
using NAudio.Wave;
using Forms=System.Windows.Forms;

namespace FlowVoice;
sealed partial class Program : Application {
    [STAThread] static int Main(string[] args) {
        if(args.Length==3 && args[0]=="--local-worker")return Inference.Worker(args[1],args[2]=="gpu").GetAwaiter().GetResult();
        if(args.Length==2 && args[0]=="--meeting-fixture" && Guid.TryParse(args[1],out var fixtureId))return Meeting.SimulateExit(fixtureId);
        if(args.Length==2 && args[0]=="--screens")return Screens(args[1]);
        if(args.Length==3 && args[0]=="--front")return Front(args[1],args[2]);
        if(args.Length==2 && args[0]=="--long")return LongMeeting(args[1]);
        if(args.Length==3 && args[0]=="--speech")return SpeechCheck.Run(args[1],args[2]);
        if(args.Contains("--check")) {
            try {
                using var logo=TrayLogo();
                if(!Desktop.Browser("brave") || !Desktop.Browser("ChatGPT") || Desktop.Browser("notepad") ||
                   !Desktop.SafeText("Line one\nLine two") || Desktop.SafeText("bad\0text"))return 5;
                if(Pace([(90,40),(500,0),(36,double.NaN),(10,-1)])!=135 || Pace([(500,0)])!=null)return 15;
                if(logo.Width<16 || Chord.Read("6:68").ToString()!="Ctrl + Shift + D" || new Chord(0,65).Valid || Chord.Read("bad")!=Chord.Default)return 4;
                if(!Chord.Default.Held(k=>k is 16 or 17 or 68) ||
                   Chord.Default.Held(k=>k!=68) || Chord.Default.Held(k=>k!=16) ||
                   Chord.Default.Held(k=>k!=17) || !new Chord(3,32).Held(k=>k is 18 or 17 or 32))return 7;
                using var check=new Store(true);
                using(var connection=new Microsoft.Data.Sqlite.SqliteConnection("Data Source=:memory:")){
                    connection.Open();
                    if(Version.Parse(connection.ServerVersion)<new Version(3,50,2))return 6;
                }
                check.Put("entry-1","sample");
                if(check.Get(check.Entries().Single())!="sample") return 1;
                check.Remove("entry-1");
                if(check.Entries().Length!=0
                    || Core.Style("OUTLOOK","outlook=Email","Natural")!="Email"
                    || Core.Style("chrome","Inbox (3) - a@example.com - Gmail - Google Chrome","@email=Professional\n@work=Casual","Natural")!="Professional"
                    || Core.Style("msedge","(2) WhatsApp and 3 more pages - Personal - Microsoft Edge","@personal=Very casual","Natural")!="Very casual"
                    || Core.Style("OUTLOOK","Inbox","@email=Professional\nOUTLOOK=Concise","Natural")!="Concise"
                    || Core.Style("chrome","How to use Gmail - Google Search - Google Chrome","@email=Email","Natural")!="Natural"
                    || Core.Style("notepad","Gmail","@email=Email","Natural")!="Natural"
                    || Core.Format("See you at 5. Bring v1.5.","Casual","","")!="See you at 5. Bring v1.5"
                    || Core.Format("See you. I'm late. GST is due. Jugal knows... ","Very casual","jugle=Jugal","")!="see you. I'm late. GST is due. Jugal knows..."
                    || Core.Format("I can't meet joe","Professional","joe=Jo","")!="I cannot meet Jo"
                    || Core.Format("br","Natural","","br=Best regards")!="Best regards") return 2;
                Route.Check(check);Conversation.Check();Echo.Check();Voices.Check();Comparison.Check();Roman.Check();Learner.Check();VoiceEdit.Check(check);CleanReply.Check();CloudText.Check(check);Task.Run(()=>CalendarCheck.Check()).GetAwaiter().GetResult();WindowsSide.Check(check);Task.Run(()=>SyncCheck.Check()).GetAwaiter().GetResult();CheckWriting(check);MeetingSummary.Check();Desktop.CheckTargets();Capture.Check();Meeting.Check();Call.Check();Microphone.Check();SelfCorrection.Check();TapLock.Check();Hush.Check();SpokenEnter.Check();Languages.Check(check);TinyAsr.Check();ScratchThat.Check();Paragraphs.Check(check);
                foreach(uint m in new uint[]{1,2,4})if(!new Chord(m,77).Valid)return 8;
                var app=new Program(true);
                app.Render();
                if(app.nav.Children.Count==0 || app.SignedIn || app.content.Children.Count==0 || app.activeId!=0)return 11;
                CheckProfile();app.TestLogin();app.token="local-ui-test";app.account="test@example.invalid";
                app.view.Content=null;app.main.Content=app.content;app.main.ShowActivated=false;app.main.ShowInTaskbar=false;app.main.Opacity=0;
                app.main.Show();
                app.main.WindowState=WindowState.Maximized;
                app.store.Put("entry-"+DateTime.UtcNow.Ticks+"-dict","Sample dictation");
                app.store.Put("entry-"+DateTime.UtcNow.Ticks+"-note","Sample note");
                foreach(string view in new[]{"Home","Settings","Notetaker","Scratchpad","Models","Languages","Compare","Style","Snippets","Dictionary"}){
                    app.Open(view);if(app.main.WindowState!=WindowState.Maximized)return 9;
                    app.content.Measure(new Size(620,double.PositiveInfinity));
                    app.content.Arrange(new Rect(0,0,620,app.content.DesiredSize.Height));
                }
                app.SampleMeeting();
                foreach(string id in app.store.Entries().Where(x=>x.EndsWith("-note"))){
                    app.OpenMeeting(id);app.content.Measure(new Size(620,double.PositiveInfinity));
                    if(app.page!="Meeting" || app.content.Children.Count<8)return 14;
                }
                Program.Paper(app.store.Detail(app.opened)!.Minutes("Board meeting",DateTime.Now));app.ClosePlayer();
                foreach(string look in new[]{"Dark","Light","System"}){
                    app.store.Put("appearance",look);
                    app.Open("Settings");
                    foreach(string section in new[]{"Speech","Privacy","General","Account","Shortcuts"}){
                        app.settingsTab=section;app.Render();
                        app.content.Measure(new Size(620,double.PositiveInfinity));
                        if(app.content.Children.Count<3)return 13;
                    }
                    app.Open("Home");
                }
                app.hover=true;app.Draw();app.hover=false;app.Draw();
                app.store.Put("listening","yes");if(app.ListenOnly().IsChecked!=false || NoSpeech(true,true)==NoSpeech(false,true) || NoSpeech(false,true)==NoSpeech(false,false))return 16;app.CheckLast();
                app.note=true;app.clip=new Capture(new WaveFormat(16000,16,1),300);app.Draw();app.ClearClip();
                app.main.Hide();
                app.store.Dispose(); app.tray.Dispose();
                return 0;
            } catch(Exception e) { File.WriteAllText("check-error.txt",e.ToString()); return 3; }
        }
        using var mutex=new Mutex(true,@"Local\FlowVoiceDesktopPreview",out var first);
        using var reopen=new EventWaitHandle(false,EventResetMode.AutoReset,@"Local\FlowVoiceReopen");
        if(!first) {reopen.Set();return 0;}
        Quiet=args.Contains("--quiet");
        try { return new Program().Run(); }
        catch(Exception e) { MessageBox.Show(e.Message,"FlowVoice"); return 1; }
    }

    readonly Store store;
    readonly Hush hush;
    readonly bool test;
    Program(bool test=false){this.test=test;store=new Store(test);if(!test)CloudText.Refresh(store);input=new(()=>{uint at=(uint)Environment.TickCount;Dispatcher.BeginInvoke(DispatcherPriority.Send,()=>SidePressed(at));},()=>Dispatcher.BeginInvoke(DispatcherPriority.Send,EscapePressed));releaseTimer.Tick+=(_,_)=>Holding();hush=new(Hush.Windows,()=>store.Get("muted-speakers"),x=>store.Put("muted-speakers",x));playing.Tick+=(_,_)=>{follow?.Invoke();if(player?.Playing!=true)playing.Stop();};}
    readonly Window main=new(){Title="FlowVoice",Width=1120,Height=780,MinWidth=940,MinHeight=580,WindowStartupLocation=WindowStartupLocation.CenterScreen};
    readonly Window bar=new(){WindowStyle=WindowStyle.None,AllowsTransparency=true,Background=Brushes.Transparent,ShowInTaskbar=false,
        ShowActivated=false,Topmost=true,ResizeMode=ResizeMode.NoResize,SizeToContent=SizeToContent.WidthAndHeight};
    readonly Forms.NotifyIcon tray=new();
    readonly StackPanel content=new(),nav=new(),foot=new();
    readonly ScrollViewer view=new();
    readonly DispatcherTimer timer=new(){Interval=TimeSpan.FromMilliseconds(400)};
    static Brush Paint(string c)=>(Brush)new BrushConverter().ConvertFromString(c)!;
    string page="Home",prompt="",last="",notice="",recordStyle="";
    DateTime until;
    readonly CallWatch calls=new();
    // The question before a recording is open.
    bool starting;
    bool hover,busy,note,cancel,exiting,stopping,offerCopy,lastWasNote;
    string phase="Transcribing…";
    nint handle,source;
    Task<Desktop.Editor?>? target;
    IWaveIn? mic;
    // Set as soon as the microphone gives any sound during a recording.
    volatile bool micHeard=true;
    bool micMissing,quiet;
    // Stands in for a microphone in checks, where there is none.
    Func<IWaveIn>? pretend;
    // And for what a speech engine would hear.
    string? pretendSaid;
    // The latest dictation that FlowVoice typed: where, what and when. "Scratch that" can take it back.
    (nint Window,Desktop.Editor Field,string Text,long At)? typed;
    long began;
    (IWaveIn Device,bool Missing) OpenMic()=>pretend!=null?(pretend(),false):Microphone.Open(store.Get("mic"));
    Capture? clip;
    Meeting? meeting;
    bool SystemAudio=>store.Get("system-audio","yes")=="yes";
    string Sources=>SystemAudio?"Mic + PC audio":"Mic only";
    void Recover(){
        note=true;scratchCapture=editCapture=false;recordStyle="Natural";offerCopy=false;
        try {
            var restored=store.ReadMeeting();
            ClearClip();clip=restored;notice="Recovered meeting";
        } catch {ClearClip();notice="Could not open saved audio. Restart to retry.";}
        Draw();
    }
    bool reachedLimit;
    bool Waiting=>clip!=null && mic==null && !busy;
    readonly System.Diagnostics.Stopwatch clock=new();
    WindowState restoreState=WindowState.Normal;
    CancellationTokenSource? pending;
    int level;
    static TextBlock Text(string t,double size=15,Brush? color=null,bool bold=false)=>new(){
        Text=t,FontSize=size,Foreground=color??Brushes.Black,TextWrapping=TextWrapping.Wrap,
        FontWeight=bold?FontWeights.SemiBold:FontWeights.Normal,Margin=new Thickness(6,5,6,5),VerticalAlignment=VerticalAlignment.Center};
    static StackPanel Row()=>new(){Orientation=Orientation.Horizontal};
    Button Btn(string label,Action action,bool accent=false) {
        var b=new Button{Content=label,FontSize=14,FontWeight=FontWeights.SemiBold,Cursor=System.Windows.Input.Cursors.Hand,Tag=new CornerRadius(10),
            Margin=new Thickness(4),Padding=new Thickness(15,8,15,9),BorderThickness=new Thickness(0),Template=buttonFace.Value,FocusVisualStyle=focusRing.Value,
            HorizontalContentAlignment=HorizontalAlignment.Center,Background=accent?accentFill:tint,Foreground=accent?Brushes.White:purple};
        b.Click+=(_,_)=>action();return b;
    }
    void Shell(){
        main.Icon=new BitmapImage(new Uri("pack://application:,,,/Icon.png"));
        main.FontFamily=new FontFamily("Segoe UI Variable Text, Segoe UI");
        main.SourceInitialized+=(_,_)=>TitleBar(main);
        var root=new DockPanel();nav.Margin=new Thickness(12,14,12,8);foot.Margin=new Thickness(12,6,10,12);
        var side=new DockPanel{Width=218};DockPanel.SetDock(side,Dock.Left);root.Children.Add(side);
        DockPanel.SetDock(foot,Dock.Bottom);side.Children.Add(foot);
        side.Children.Add(Slim(new(){Content=nav}));
        DockPanel.SetDock(actions,Dock.Bottom);
        var body=new DockPanel();body.Children.Add(actions);
        DockPanel.SetDock(subnav,Dock.Left);body.Children.Add(subnav);
        content.Margin=new Thickness(30,22,30,30);
        view.Content=content;body.Children.Add(Slim(view));
        surface.Child=body;root.Children.Add(surface);
        main.Content=root;
    }
    protected override void OnStartup(StartupEventArgs e) {
        ShutdownMode=ShutdownMode.OnExplicitShutdown;
        if(picturing)return;
        MainWindow=main;
        var signal=EventWaitHandle.OpenExisting(@"Local\FlowVoiceReopen");
        ThreadPool.RegisterWaitForSingleObject(signal,(_,_)=>Dispatcher.BeginInvoke(new Action(()=>{
            if(exiting)return;
            if(main.WindowState==WindowState.Minimized)main.WindowState=restoreState;
            main.Show();main.Activate();
        })),null,Timeout.Infinite,false);
        Shell();
        main.StateChanged+=(_,_)=>{if(main.WindowState!=WindowState.Minimized)restoreState=main.WindowState;};
        main.Closing+=(_,args)=>{if(!exiting){args.Cancel=true;main.Hide();}};
        tray.Icon=TrayLogo();
        tray.Text="FlowVoice";tray.Visible=true;
        var menu=new Forms.ContextMenuStrip();
        menu.Items.Add("Open FlowVoice",null,(_,_)=>Open("Home"));
        menu.Items.Add("Quit",null,(_,_)=>Quit());
        tray.ContextMenuStrip=menu;tray.DoubleClick+=(_,_)=>Open("Home");
        bar.SizeChanged+=(_,_)=>{var r=SystemParameters.WorkArea;bar.Left=r.Left+(r.Width-bar.ActualWidth)/2;bar.Top=r.Bottom-bar.ActualHeight-5;};
        bar.MouseEnter+=(_,_)=>{if(!hover){hover=true;if(!busy && !Waiting && mic==null && notice=="" && prompt=="")Draw();}};
        bar.MouseLeave+=async (_,_)=>{await Task.Delay(190);if(hover && !bar.IsMouseOver){hover=false;if(!busy && !Waiting && mic==null && notice=="" && prompt=="")Draw();}};
        hush.Recover();RestoreLogin();OpenWorkspace();LoadProfile();
    }
    void OpenWorkspace(){
        if(exiting)return;
        Draw();bar.Show();
        handle=new WindowInteropHelper(bar).Handle;
        Desktop.KeepInactive(handle);
        if(!hooksReady){hooksReady=true;HwndSource.FromHwnd(handle)!.AddHook(Hook);
        holdMode=store.Get("hotkey-mode","hold")=="hold";
        foreach(var slot in Hotkeys)slot.Chord=Chord.Read(store.Get(slot.Name),slot.Standard);
        timer.Tick+=(_,_)=>Tick();}
        foreach(var slot in Hotkeys)ApplyShortcut(slot,slot.Chord,false);input.Side(SideButton);timer.Start();
        store.DropArriving();
        if(store.HasMeeting()){Recover();Open("Notetaker");}
        else if(!Route.Read(store).Available(store.Get("key")))Open("Settings");
        else if(Quiet)Render();else Open("Home");
    }
    nint Hook(nint h,int msg,nint w,nint l,ref bool handled) {
        if(msg==0x21){handled=true;return 3;}
        if(msg==0x312 && w!=0 && Hotkeys.FirstOrDefault(s=>s.Id==w) is {} slot){handled=true;if(!capturing && !busy && (mic==null || !stopping)){uint at=Desktop.GetMessageTime();Dispatcher.BeginInvoke(slot==voiceEditing?()=>EditPressed(at):slot==pasting?PasteLast:()=>ShortcutPressed(at));}}
        return 0;
    }
    static System.Drawing.Icon TrayLogo() {
        using var stream=typeof(Program).Assembly.GetManifestResourceStream("FlowVoice.ico")!;
        using var sourceIcon=new System.Drawing.Icon(stream,Forms.SystemInformation.SmallIconSize);
        return (System.Drawing.Icon)sourceIcon.Clone();
    }
    protected override void OnExit(ExitEventArgs e){hush.End();base.OnExit(e);}
    // Windows is signing out or shutting down.
    protected override void OnSessionEnding(SessionEndingCancelEventArgs e){hush.End();base.OnSessionEnding(e);}
    void Quit() {
        if((clip!=null || busy) && !Ask("Quit FlowVoice?",note?"Your saved meeting audio is kept, so you can finish it next time.":"The unfinished audio or transcription will be lost.","Quit",risky:!note))return;
        exiting=true;hush.End();calendarStop?.Cancel();StopWatching();ClosePlayer();summaryStop?.Cancel();downloads?.Cancel();Inference.Stop();releaseTimer.Stop();timer.Stop();pending?.Cancel();comparing?.Cancel();cancel=true;mic?.Dispose();sampleMic?.Dispose();meeting?.Dispose();clip?.Dispose();
        input.Dispose();foreach(var slot in Hotkeys)if(slot.Id!=0)Desktop.UnregisterHotKey(handle,slot.Id);tray.Dispose();store.Dispose();Shutdown();
    }
    void Open(string name) {if(page!=name){query="";view.ScrollToTop();if(name=="Settings")settingsTab="Speech";}page=name;Render();if(!main.IsVisible)main.Show();if(main.WindowState==WindowState.Minimized)main.WindowState=restoreState;if(!main.IsActive && main.ShowActivated)main.Activate();}
    async void InsertAgain(){
        if(exiting || busy || mic!=null || Waiting || !offerCopy || lastWasNote || last.Length==0)return;
        if(source!=Desktop.GetForegroundWindow()){Notify("Return to the original window");return;}
        await InsertLast();
    }
    // The newest dictation made on this PC, as it reads in History now. With history off it is remembered until FlowVoice closes.
    string lastSpoken="";
    const string LastKey="last-dictation";
    void Spoken(string text,string id){lastSpoken=text;store.Put(LastKey,id);}
    string LastDictation=>store.Get(LastKey) is {Length:>0} id?store.Get(id):lastSpoken;
    async void PasteLast(){
        if(exiting || busy || mic!=null || Waiting || editing || starting || sampleMic!=null)return;
        string text=LastDictation;
        if(text==""){Notify("No dictation to paste yet");return;}
        StopWatching();lessons=[];last=text;lastWasNote=false;offerCopy=true;source=Desktop.GetForegroundWindow();
        await InsertLast();
    }
    async Task InsertLast(){
        busy=true;phase="Inserting…";Draw();
        string result;Desktop.Editor? field=null;
        try {field=await Desktop.InitialTarget(source);result=await Desktop.Insert(source,field,last,store.Get("paste","yes")=="yes",CancellationToken.None);}
        finally {busy=false;}
        if(exiting)return;
        // An offer to take notes stays on the bar when there is nothing to say.
        if(result is "Paste sent" or "Typing sent" && prompt!="")Draw();else{prompt="";due=null;Notify(result);}
        if(result is "Paste sent" or "Typing sent"){typed=(source,field!,last,Environment.TickCount64);Watch(source,field,last);}
    }
    async Task<string> TakeBack((nint Window,Desktop.Editor Field,string Text,long At) latest,CancellationToken ct){
        if(source!=latest.Window)return "Your last dictation is in another window. Nothing was removed";
        switch(await Desktop.Scratch(source,latest.Field,latest.Text,ct)){
            case Desktop.Scratched.Done:typed=null;return "Removed"+(pasting.Id!=0 && LastDictation==latest.Text?" · "+pasting+" brings it back":"");
            case Desktop.Scratched.Changed:return "The text before the cursor has changed. Nothing was removed";
            case Desktop.Scratched.Away:return "Click behind your last dictation, then say it again";
            default:return "This app doesn't let FlowVoice remove text. Press Ctrl+Z instead";
        }
    }
    void Copy(string value) {try {Clipboard.SetText(value);offerCopy=false;Notify("Copied");}catch {Tell("The clipboard is busy. Try again.");}}

    void Tick() {
        AutoSync();
        var now=DateTime.UtcNow;
        var call=OngoingCall(now);
        if(mic!=null) {
            if(note)calls.Told(now);
            var elapsed=clock.Elapsed;
            // A person starts to speak at once when dictating. In a call they may listen for a while first.
            bool silent=!micHeard && meeting?.Listening!=true && elapsed.TotalSeconds>=(note?15:3);
            if(silent!=quiet){quiet=silent;Draw();}
            UpdateMeter(elapsed);
            if(!stopping && elapsed>=Capture.Limit(note)){reachedLimit=true;Stop(false);}
            return;
        }
        if(busy || Waiting) return;
        if(now>=until && (notice!="" || prompt!="")) {notice="";prompt="";due=null;Draw();}
        if(starting || CalendarTick(now) || call==null)return;
        var enough=now.AddSeconds(45);
        // A calendar reminder on the bar already offers to take notes. Keep it there while the person joins.
        if(due!=null && prompt!=""){calls.Told(now);if(until<enough)until=enough;return;}
        if(notice!="" || prompt!="")return;
        if(Planned(call) is {} planned)reminded.Add(planned.Id);
        calls.Told(now);prompt=call.App;until=enough;Draw();
    }
    Call? OngoingCall(DateTime now){
        if(store.Get("detect")!="yes")return null;
        nint front=Desktop.GetForegroundWindow();
        return calls.See(now,Call.Read(Desktop.App(front),Desktop.Title(front),upcoming.Where(m=>m.Link?.Contains("meet.google.com/")==true && m.Start<=DateTime.Now.AddMinutes(15)).Select(m=>m.Title)),Call.Listening);
    }
    void Notify(string t){lessons=[];notice=t;until=DateTime.UtcNow.AddSeconds(6);Draw();}
    bool scratchCapture;
    void Toggle(bool meeting,bool fromHold=false,bool scratch=false,bool edit=false,bool side=false,uint pressed=0) {
        if(busy || Waiting || editing || benchmarking || sampleMic!=null || starting) return;
        if(mic!=null) {Stop(false);return;}
        StopWatching();ClosePlayer();lessons=[];prompt=notice="";due=null;offerCopy=false;
        if(!Route.Read(store).Available(store.Get("key"))) {Open(Route.Read(store).Cloud?"Settings":"Models");Notify("Set up a speech engine first");return;}
        if(meeting && store.HasMeeting()){Recover();Open("Notetaker");return;}
        bool playback=meeting && SystemAudio;
        CheckBox? listening=playback?ListenOnly():null;
        string named=meeting?CalendarName():"";
        // The bar stops offering while the question is open, and this call is not offered again.
        if(meeting){calls.Told(DateTime.UtcNow);Draw();}
        starting=meeting;
        try{if(meeting && !Ask("Start Notetaker",(named==""?"":"For “"+named+"”.\n\n")+(playback?"Record your microphone and ALL audio playing on the default Windows output, including notifications? Choose the same output in your call. Headphones give the best result.":"Record your microphone only?")+"\n\nGet everyone's consent. "+MeetingTerms(playback),"Start recording",extra:listening))return;}
        finally{starting=false;}
        note=meeting;scratchCapture=scratch;editCapture=edit;locked=tapped=false;var slot=edit?voiceEditing:dictation;heldBy=side?null:slot;string held=side?"the mouse button":slot.ToString();holding=side?()=>input.Held:()=>slot.Chord.Held(Desktop.Down);
        source=Desktop.GetForegroundWindow();began=Environment.TickCount64;
        target=null;
        recordStyle=Core.Style(Desktop.App(source),Desktop.Title(source),store.Get("Style"),store.Get("mode","Natural"));
        cancel=stopping=reachedLimit=micHeard=quiet=false;level=0;
        try {
            (mic,micMissing)=OpenMic();
            clip=new Capture(mic.WaveFormat,note?300:610);
            var current=mic;
            if(note){
                var db=new Store();
                try {
                    this.meeting=new Meeting(playback,store.Get("speakers","yes")=="yes",db,()=>Dispatcher.BeginInvoke(new Action(()=>{if(mic==current)Stop(false);})),listening?.IsChecked==true);
                    this.meeting.Begin();
                    if(named!="")store.Put("meeting-title",named);
                }catch{db.Dispose();throw;}
            }
            var session=this.meeting;
            mic.DataAvailable+=(_,e)=>{
                if(session==null)clip?.Write(e.Buffer,e.BytesRecorded);
                else if(!session.Append(e.Buffer,e.BytesRecorded))
                    Dispatcher.BeginInvoke(new Action(()=>{if(mic==current)Stop(false);}));
                if(!micHeard && Microphone.Sound(e.Buffer,e.BytesRecorded))micHeard=true;
                int max=0;
                for(int i=0;i+1<e.BytesRecorded;i+=2) max=Math.Max(max,Math.Abs((int)BitConverter.ToInt16(e.Buffer,i)));
                level=max/1200;
            };
            mic.RecordingStopped+=(_,e)=>Dispatcher.BeginInvoke(new Action(()=>{if(mic==current)Complete(e.Exception);}));
            holdHint="Hold "+held+" while speaking"+(DoubleTap?", or press it twice to keep going":"");
            if(fromHold && !DoubleTap && !holding()){Reset();Notify(holdHint);return;}
            clock.Restart();mic.StartRecording();
            if(fromHold){taps=new(DoubleTap,pressed,(uint)Environment.TickCount);releaseTimer.Start();}
            // Not in a meeting, where Esc belongs to the other apps for an hour or more.
            if(!note){input.Escape(true);target=Desktop.InitialTarget(source);if(store.Get("quiet","yes")=="yes" && !Call.Ongoing())hush.Begin();}
            Draw();
            if(main.IsActive && page is "Home" or "Notetaker" or "Scratchpad") Render();
        } catch { Reset();Notify(note?"Check audio devices and storage or choose mic only":"Microphone unavailable"); }
    }
    // One press starts a dictation that lasts while the button is held. A meeting is never ended this way.
    void SidePressed(uint at){
        if(releaseTimer.IsEnabled){PressedAgain(null,at);return;}
        if(busy || capturing || exiting || mic!=null && note)return;
        if(mic!=null){Stop(false);return;}
        Toggle(false,true,side:true,pressed:at);
    }
    void EscapePressed(){if(mic!=null && !note)Stop(true);}
    // Never remembered. A choice left on from an earlier call would leave the person's own words out of the next one.
    CheckBox ListenOnly()=>new(){Content="I'm only listening. Leave out my microphone",IsChecked=false,Margin=new Thickness(0,0,4,18),FontSize=14,Foreground=ink};
    static string NoSpeech(bool listened,bool heard)=>listened?"No speech in the PC audio. Your microphone was left out.":heard?"No speech detected":Microphone.Silent;
    void Stop(bool discard) {
        if(discard && note && !Ask("Discard this meeting?","The recording and its recovery audio will be deleted.","Discard",risky:true,no:"Keep"))return;
        releaseTimer.Stop();
        if(stopping || mic==null) return;
        input.Escape(false);
        cancel=discard;stopping=true;mic.StopRecording();
    }
    void ClearClip(){clip?.Dispose();clip=null;}
    void Reset() {releaseTimer.Stop();input.Escape(false);hush.End();clock.Stop();mic?.Dispose();mic=null;meeting?.Dispose();meeting=null;ClearClip();}
    void Discard(){
        if(!Waiting || !Ask("Discard this recording?","It has not been transcribed or saved.","Discard",risky:true,no:"Keep"))return;
        if(note)store.ForgetMeeting();ClearClip();Notify("Discarded");if(page is "Home" or "Notetaker" or "Scratchpad")Render();
    }
    void Complete(Exception? issue) {
        if(exiting || mic==null || clip==null) return;
        releaseTimer.Stop();input.Escape(false);clock.Stop();mic.Dispose();mic=null;hush.End();
        if(meeting!=null){
            var session=meeting;meeting=null;session.Dispose();
            if(cancel)store.ForgetMeeting();
            else if(store.HasMeeting()){
                Recover();
                if(clip==null || clip.Length==0 || session.Failure!=""){
                    notice=session.Failure!=""?session.Failure:"Unable to read meeting. Restart to retry.";
                    Draw();Render();return;
                }
            }else if(session.Failure!=""){ClearClip();Notify(session.Failure);Render();return;}
        }
        if(cancel || clip.Length==0 || (!note && clip.Length<8000)) {
            ClearClip();Notify(tapped?holdHint:cancel?"Cancelled":"No usable audio");if(page is "Home" or "Notetaker" or "Scratchpad")Render();return;
        }
        // Nothing was said, so nothing is sent. Speech engines can invent words for silence.
        if(!note && !micHeard){ClearClip();Notify(Microphone.Silent);if(page is "Home" or "Scratchpad")Render();return;}
        clip.Seal();
        if(issue!=null || !stopping || reachedLimit){
            notice=reachedLimit?"Time limit reached":"Recording interrupted";
            Draw();if(page is "Home" or "Notetaker" or "Scratchpad")Render();return;
        }
        SubmitClip();
    }
    async void SubmitClip() {
        if(!Waiting || clip==null)return;
        var apiKey=store.Get("key");
        var route=Route.Read(store);
        if(!route.Available(apiKey)){Open("Models");return;}
        string usedBackup="",summarise="";bool quick=false;
        busy=true;phase="Transcribing…";pending=new();Draw();
        if(page is "Home" or "Notetaker" or "Scratchpad") Render();
        try {
            Desktop.Editor? field=null;string? selected=null;
            if(editCapture){
                phase="Reading selection…";Draw();
                field=target==null?null:await target;
                if(field!=null)selected=await Desktop.Selection(source,field,pending.Token);
                if(field==null || selected==null){
                    ClearClip();notice=field==null?"Select text in an editable field first":"No selected text found";return;
                }
                phase="Transcribing…";Draw();
            }
            var speech=SpeechOptions.Read(store);
            Action<string> backup=id=>{usedBackup=id;phase="Transcribing · "+id;Draw();};
            double seconds=clip.Seconds;
            string raw=await clip.Finish(async (part,ct)=>{
                if(!note && pretendSaid!=null)return pretendSaid;
                if(!note)return (await route.Recognize(part,apiKey,speech,backup,ct)).Text;
                var (turns,voices)=await Conversation.Transcribe(part,side=>route.Recognize(side,apiKey,speech,backup,ct),
                    store.Get("speakers","yes")=="yes" && Voices.Ready?side=>Voices.Find(side,ct):null);
                clip.Keep(turns,voices);return Conversation.Text(turns);
            },(index,total)=>{
                phase=total>1?$"Transcribing {index} of {total}":"Transcribing…";Draw();
            },pending.Token);
            pending.Token.ThrowIfCancellationRequested();
            if(exiting)return;
            if(raw.Length==0 && !note)ClearClip();
            if(raw.Length==0){if(note)Recover();notice=NoSpeech(note && store.Get("meeting-listen")=="yes",!note || micHeard);return;}
            if(editCapture){
                ClearClip();
                notice=await ApplyEdit(raw,field!,selected!,pending.Token);
                return;
            }
            if(!note && !scratchCapture && recordStyle!="Verbatim" && typed is {} latest && began-latest.At<=ScratchThat.Window && ScratchThat.Said(raw) && store.Get("scratch-that","yes")=="yes"){
                ClearClip();phase="Removing…";Draw();
                notice=await TakeBack(latest,pending.Token);return;
            }
            lastWasNote=note;
            bool fallback=false;string meetingKey="";
            var (words,enter)=note || scratchCapture || recordStyle=="Verbatim" || store.Get("say-enter")!="yes"?(raw,false):SpokenEnter.Read(raw);
            // There is no text to check first, so nothing is pressed.
            if(enter && words==""){ClearClip();notice="Say your text first, then “press enter”";return;}
            if(note)last=Writing.Format(store,raw,recordStyle);
            else {
                phase="Polishing…";Draw();
                (last,fallback)=await Writing.Clean(store,words,recordStyle,pending.Token,paragraphs:true);
                pending.Token.ThrowIfCancellationRequested();
                if(exiting)return;
            }
            if(scratchCapture)store.SaveText(last,raw,recordStyle,true);
            else if(store.Get("save","yes")=="yes"){
                if(note){meetingKey=await SaveNote(clip.Turns,clip.Voices,seconds);last=store.Get(meetingKey);}
                else Spoken(last,store.SaveText(last,raw,recordStyle,false,seconds:seconds));
            }
            else if(!note)Spoken(last,"");
            if(note && store.Get("save","yes")=="yes")store.ForgetMeeting();
            if(note && store.Get("save","yes")!="yes" && Ask("Meeting transcribed","History is off. Remove the recovery audio now, or keep it for the next launch?","Remove",risky:true,no:"Keep"))store.ForgetMeeting();
            ClearClip();offerCopy=true;
            if(scratchCapture){notice="Saved to Scratchpad";last="";offerCopy=false;}
            else if(note){
                notice=audioLost?"Note ready · recording not kept, check free space":"Note ready";audioLost=false;
                if(meetingKey!="" && page is "Notetaker" or "Meeting"){opened=meetingKey;page="Meeting";}
                if(meetingKey!="" && AutoSummary)summarise=meetingKey;
            }
            else if(source==new WindowInteropHelper(main).Handle)notice="Dictation ready";
            else {
                phase="Inserting…";Draw();
                // The field may have appeared, or been clicked, while speaking.
                field=(target==null?null:await target)??Desktop.Target(source);
                string? before=enter && field!=null?Desktop.Read(source,Desktop.Target(source)??field):null;
                notice=await Desktop.Insert(source,field,last,store.Get("paste","yes")=="yes",pending.Token);
                bool arrived=notice is "Paste sent" or "Typing sent";
                if(enter && arrived){bool sent=await Desktop.PressEnter(source,field!,last,before,pending.Token);notice+=sent?" · Enter pressed":" · Enter not pressed, check the text first";quick=sent;arrived=!sent;}
                else quick=arrived;
                typed=arrived?(source,field!,last,Environment.TickCount64):null;
                if(arrived)Watch(source,field,last);
            }

            if(!note && Writing.Stood!="")notice+=" · tidied by "+Writing.Stood.Split('/')[^1];
            if(usedBackup!="")notice+=" · "+usedBackup;
            if(fallback)quick=false;
            if(fallback)notice+=" · "+(Writing.Issue!=""?Writing.Issue:"AI unavailable, used local formatting");
        } catch(OperationCanceledException){notice="Cancelled or timed out";}
        catch(InvalidOperationException ex){notice=ex.Message;}
        catch {notice="Could not finish. Check network and storage.";}
        finally {
            busy=false;pending.Dispose();pending=null;
            if(!exiting){if(Waiting)Draw();else Notify(notice);if(offerCopy)until=DateTime.UtcNow.AddSeconds(quick && !notice.Contains(" · ")?3:quick?5:15);if(page is "Home" or "Notetaker" or "Meeting" or "Scratchpad") Render();}
        }
        if(summarise!="" && !exiting)Summarize(summarise);
    }
}
