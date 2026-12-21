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
        if(args.Contains("--check")) {
            try {
                using var logo=TrayLogo();
                if(!Desktop.Browser("brave") || !Desktop.Browser("ChatGPT") || Desktop.Browser("notepad") ||
                   !Desktop.SafeText("Line one\nLine two") || Desktop.SafeText("bad\0text"))return 5;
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
                if(check.Entries().Length!=0 || Core.Meeting("ms-teams","Meeting join | Microsoft Teams meeting")!="Teams"
                    || Core.Meeting("ms-teams","Chat")!="" || Core.Meeting("chrome","Meet - abc")!="Google Meet"
                    || Core.Style("OUTLOOK","outlook=Email","Natural")!="Email"
                    || Core.Format("I can't meet joe","Professional","joe=Jo","")!="I cannot meet Jo"
                    || Core.Format("br","Natural","","br=Best regards")!="Best regards") return 2;
                var app=new Program(true);
                app.store.Put("entry-"+DateTime.UtcNow.Ticks+"-dict","Sample dictation");
                app.store.Put("entry-"+DateTime.UtcNow.Ticks+"-note","Sample note");
                foreach(string view in new[]{"Home","Settings","Notetaker","Style","Snippets","Dictionary"}){
                    app.page=view;app.Render();
                    app.content.Measure(new Size(620,double.PositiveInfinity));
                    app.content.Arrange(new Rect(0,0,620,app.content.DesiredSize.Height));
                }
                app.store.Dispose(); app.tray.Dispose();
                return 0;
            } catch(Exception e) { File.WriteAllText("check-error.txt",e.ToString()); return 3; }
        }
        using var mutex=new Mutex(true,@"Local\FlowVoiceDesktopPreview",out var first);
        using var reopen=new EventWaitHandle(false,EventResetMode.AutoReset,@"Local\FlowVoiceReopen");
        if(!first) {reopen.Set();return 0;}
        try { return new Program().Run(); }
        catch(Exception e) { MessageBox.Show(e.Message,"FlowVoice"); return 1; }
    }

    readonly Store store;
    Program(bool test=false){store=new Store(test);}
    readonly Window main=new(){Title="FlowVoice",Width=1080,Height=750,MinWidth=880,MinHeight=580,WindowStartupLocation=WindowStartupLocation.CenterScreen};
    readonly Window bar=new(){WindowStyle=WindowStyle.None,AllowsTransparency=true,Background=Brushes.Transparent,ShowInTaskbar=false,
        ShowActivated=false,Topmost=true,ResizeMode=ResizeMode.NoResize,SizeToContent=SizeToContent.WidthAndHeight};
    readonly Forms.NotifyIcon tray=new();
    readonly StackPanel content=new(),nav=new();
    readonly DispatcherTimer timer=new(){Interval=TimeSpan.FromMilliseconds(400)};
    readonly Brush ink=Paint("#1B1B31"),purple=Paint("#5943D7"),muted=Paint("#62647A");
    static Brush Paint(string c)=>(Brush)new BrushConverter().ConvertFromString(c)!;
    string page="Home",prompt="",last="",notice="",recordStyle="";
    DateTime since,until,snooze;
    bool hover,busy,note,cancel,exiting,stopping,offerCopy,lastWasNote;
    string phase="Transcribing…";
    nint handle,source;
    Desktop.Editor? target;
    WaveInEvent? mic;
    MemoryStream? buffer;
    WaveFileWriter? wav;
    CancellationTokenSource? pending;
    int level;
    static TextBlock Text(string t,double size=15,Brush? color=null,bool bold=false)=>new(){
        Text=t,FontSize=size,Foreground=color??Brushes.Black,TextWrapping=TextWrapping.Wrap,
        FontWeight=bold?FontWeights.SemiBold:FontWeights.Normal,Margin=new Thickness(6,5,6,5),VerticalAlignment=VerticalAlignment.Center};
    static StackPanel Row()=>new(){Orientation=Orientation.Horizontal};
    Button Btn(string label,Action action,bool accent=false) {
        var b=new Button{Content=label,FontSize=14,FontWeight=FontWeights.SemiBold,Cursor=System.Windows.Input.Cursors.Hand,
            Margin=new Thickness(4),Padding=new Thickness(14,9,14,9),BorderThickness=new Thickness(0),
            Background=accent?purple:Paint("#F0EFF9"),Foreground=accent?Brushes.White:ink};
        var template=new ControlTemplate(typeof(Button));
        var edge=new FrameworkElementFactory(typeof(Border));
        edge.SetValue(Border.CornerRadiusProperty,new CornerRadius(10));
        edge.SetBinding(Border.BackgroundProperty,new System.Windows.Data.Binding("Background"){RelativeSource=System.Windows.Data.RelativeSource.TemplatedParent});
        edge.SetBinding(Border.PaddingProperty,new System.Windows.Data.Binding("Padding"){RelativeSource=System.Windows.Data.RelativeSource.TemplatedParent});
        var presenter=new FrameworkElementFactory(typeof(ContentPresenter));
        presenter.SetValue(FrameworkElement.HorizontalAlignmentProperty,HorizontalAlignment.Center);
        edge.AppendChild(presenter);template.VisualTree=edge;b.Template=template;
        b.MouseEnter+=(_,_)=>b.Opacity=.8;b.MouseLeave+=(_,_)=>b.Opacity=1;
        b.Click+=(_,_)=>action();return b;
    }
    protected override void OnStartup(StartupEventArgs e) {
        ShutdownMode=ShutdownMode.OnExplicitShutdown;
        MainWindow=main;
        var signal=EventWaitHandle.OpenExisting(@"Local\FlowVoiceReopen");
        ThreadPool.RegisterWaitForSingleObject(signal,(_,_)=>Dispatcher.BeginInvoke(new Action(()=>{
            if(exiting)return;
            if(main.WindowState==WindowState.Minimized)main.WindowState=WindowState.Normal;
            main.Show();main.Activate();
        })),null,Timeout.Infinite,false);
        main.Icon=new BitmapImage(new Uri("pack://application:,,,/Icon.png"));
        main.Background=Paint("#F5F5FA");main.FontFamily=new FontFamily("Segoe UI Variable Text, Segoe UI");
        var root=new DockPanel{Margin=new Thickness(16)};
        nav.Width=196;DockPanel.SetDock(nav,Dock.Left);root.Children.Add(new ScrollViewer{Content=nav,VerticalScrollBarVisibility=ScrollBarVisibility.Auto,HorizontalScrollBarVisibility=ScrollBarVisibility.Disabled});
        root.Children.Add(new Border{Background=Brushes.White,CornerRadius=new CornerRadius(24),Padding=new Thickness(28,22,28,22),
            Child=new ScrollViewer{Content=content,HorizontalScrollBarVisibility=ScrollBarVisibility.Disabled,VerticalScrollBarVisibility=ScrollBarVisibility.Auto}});
        main.Content=root;
        main.Closing+=(_,args)=>{if(!exiting){args.Cancel=true;main.Hide();}};
        tray.Icon=TrayLogo();
        tray.Text="FlowVoice";tray.Visible=true;
        var menu=new Forms.ContextMenuStrip();
        menu.Items.Add("Open FlowVoice",null,(_,_)=>Open("Home"));
        menu.Items.Add("Quit",null,(_,_)=>Quit());
        tray.ContextMenuStrip=menu;tray.DoubleClick+=(_,_)=>Open("Home");
        bar.SizeChanged+=(_,_)=>{var r=SystemParameters.WorkArea;bar.Left=r.Left+(r.Width-bar.ActualWidth)/2;bar.Top=r.Bottom-bar.ActualHeight-12;};
        bar.MouseEnter+=(_,_)=>{if(!hover){hover=true;Draw();}};
        bar.MouseLeave+=(_,_)=>{if(hover){hover=false;Draw();}};
        Draw();bar.Show();
        handle=new WindowInteropHelper(bar).Handle;
        Desktop.KeepInactive(handle);
        HwndSource.FromHwnd(handle)!.AddHook(Hook);
        holdMode=store.Get("hotkey-mode","hold")=="hold";
        chord=Chord.Read(store.Get("shortcut"));
        ApplyShortcut(chord,false);
        releaseTimer.Tick+=(_,_)=>{if(!chord.Held(Desktop.Down))Stop(false);};
        timer.Tick+=(_,_)=>Tick();timer.Start();
        Open(store.Get("key")==""?"Settings":"Home");
    }
    nint Hook(nint h,int msg,nint w,nint l,ref bool handled) {
        if(msg==0x21){handled=true;return 3;}
        if(msg==0x312 && activeId!=0 && w==activeId){handled=true;if(!capturing && !busy && (mic==null || !stopping))Dispatcher.BeginInvoke(new Action(ShortcutPressed));}
        return 0;
    }
    static System.Drawing.Icon TrayLogo() {
        using var stream=typeof(Program).Assembly.GetManifestResourceStream("FlowVoice.ico")!;
        using var sourceIcon=new System.Drawing.Icon(stream,Forms.SystemInformation.SmallIconSize);
        return (System.Drawing.Icon)sourceIcon.Clone();
    }
    void Quit() {
        exiting=true;releaseTimer.Stop();timer.Stop();pending?.Cancel();cancel=true;mic?.Dispose();wav?.Dispose();
        if(activeId!=0)Desktop.UnregisterHotKey(handle,activeId);tray.Dispose();store.Dispose();Shutdown();
    }
    void Open(string name) {if(page!=name)query="";page=name;Render();main.Show();main.WindowState=WindowState.Normal;main.Activate();}
    void Copy(string value) {try {Clipboard.SetText(value);offerCopy=false;Notify("Copied");}catch {MessageBox.Show("Clipboard busy. Try again.");}}

    readonly TextBlock meter=Text("",14,Brushes.White,true);
    void Draw() {
        if(exiting) return;
        var line=Row();
        bar.Content=null;
        if(meter.Parent is StackPanel old) old.Children.Remove(meter);
        if(mic!=null) {
            line.Children.Add(Btn("Cancel",()=>Stop(true)));
            line.Children.Add(meter);
            line.Children.Add(Btn("Finish",()=>Stop(false),true));
        } else if(busy) {
            line.Children.Add(Text(phase,14,Brushes.White));
            if(phase=="Transcribing…")line.Children.Add(Btn("Cancel",()=>pending?.Cancel()));
        } else if(prompt!="") {
            line.Children.Add(Text(prompt+" meeting?   ·   Mic only",14,Brushes.White,true));
            line.Children.Add(Btn("Start Notetaker",()=>Toggle(true),true));
            line.Children.Add(Btn("Dismiss",()=>{prompt="";Draw();}));
        } else if(notice!="") {
            line.Children.Add(Text(notice,14,Brushes.White));
            if(offerCopy)line.Children.Add(Btn("Copy",()=>Copy(last),true));
            line.Children.Add(Btn("Open",()=>Open(note?"Notetaker":"Home")));
        } else if(hover) {
            var button=Btn("\uE720",()=>Toggle(false),true);
            button.FontFamily=new FontFamily("Segoe MDL2 Assets");button.ToolTip=(holdMode?"Hold ":"Toggle · ")+hotkey;
            line.Children.Add(button);line.Children.Add(Btn("Notetaker",()=>Toggle(true)));line.Children.Add(Btn("•••",()=>Open("Home")));
        } else line.Children.Add(new Border{Width=50,Height=8,CornerRadius=new CornerRadius(4),Background=Paint("#EB232331")});
        bar.Content=new Border{Child=line,Background=line.Children.Count>1?Paint("#F3222230"):Brushes.Transparent,
            Padding=new Thickness(5),CornerRadius=new CornerRadius(25)};
    }
    void Tick() {
        var now=DateTime.UtcNow;
        if(mic!=null) {
            var elapsed=now-since;
            meter.Text="●  "+elapsed.ToString(@"mm\:ss")+"  "+new string('▮',Math.Clamp(level,1,10));
            if(elapsed.TotalMinutes>=10) Stop(true);
            return;
        }
        if(busy) return;
        if(now>=until && (notice!="" || prompt!="")) {notice="";prompt="";Draw();}
        if(now<snooze || notice!="" || prompt!="" || store.Get("detect")!="yes") return;
        prompt=Desktop.Meeting(Desktop.GetForegroundWindow());
        if(prompt!="") {until=now.AddSeconds(18);snooze=now.AddMinutes(10);Draw();}
    }
    void Notify(string t){notice=t;until=DateTime.UtcNow.AddSeconds(6);Draw();}
    void Toggle(bool meeting,bool fromHold=false) {
        if(busy) return;
        if(mic!=null) {Stop(false);return;}
        prompt=notice="";offerCopy=false;
        if(store.Get("key")=="") {Open("Settings");Draw();return;}
        note=meeting;
        source=Desktop.GetForegroundWindow();
        target=null;
        recordStyle=Core.Style(Desktop.App(source),store.Get("Style"),store.Get("mode","Natural"));
        cancel=stopping=false;level=0;
        try {
            mic=new WaveInEvent{WaveFormat=new WaveFormat(16000,16,1),BufferMilliseconds=100};
            buffer=new MemoryStream();
            wav=new WaveFileWriter(buffer,mic.WaveFormat);
            mic.DataAvailable+=(_,e)=>{
                wav?.Write(e.Buffer,0,e.BytesRecorded);
                int max=0;
                for(int i=0;i+1<e.BytesRecorded;i+=2) max=Math.Max(max,Math.Abs((int)BitConverter.ToInt16(e.Buffer,i)));
                level=max/1200;
            };
            mic.RecordingStopped+=(_,e)=>Dispatcher.BeginInvoke(new Action(()=>Complete(e.Exception)));
            if(fromHold && !chord.Held(Desktop.Down)){Reset();Notify("Hold "+hotkey+" while speaking");return;}
            since=DateTime.UtcNow;meter.Text="● Listening";mic.StartRecording();
            if(fromHold)releaseTimer.Start();
            if(!note)target=Desktop.Target(source);
            Draw();
            if(main.IsActive && page is "Home" or "Notetaker") Render();
        } catch { Reset();Notify("Microphone unavailable"); }
    }
    void Stop(bool discard) {
        releaseTimer.Stop();
        if(stopping || mic==null) return;
        cancel=discard;stopping=true;mic.StopRecording();
    }
    void Reset() {releaseTimer.Stop();mic?.Dispose();mic=null;wav?.Dispose();wav=null;buffer?.Dispose();buffer=null;}
    async void Complete(Exception? issue) {
        if(exiting || mic==null) return;
        wav?.Dispose();wav=null;
        var bytes=buffer!.ToArray();Reset();
        if(cancel || issue!=null || !stopping || bytes.Length<8000) {
            Notify(cancel?"Cancelled":"No usable audio");if(page is "Home" or "Notetaker")Render();return;
        }
        busy=true;phase="Transcribing…";pending=new();Draw();
        try {
            string raw=await Core.Transcribe(bytes,store.Get("key"),pending.Token);
            pending.Token.ThrowIfCancellationRequested();
            if(raw.Length==0){notice="No speech detected";return;}
            lastWasNote=note;
            last=Core.Format(raw,recordStyle,store.Get("Dictionary"),store.Get("Snippets"));
            if(store.Get("save","yes")=="yes") store.Put("entry-"+DateTime.UtcNow.Ticks+(note?"-note":"-dict"),last);
            offerCopy=true;
            if(note)notice="Note ready";
            else if(source==new WindowInteropHelper(main).Handle)notice="Dictation ready";
            else {
                phase="Inserting…";Draw();
                notice=await Desktop.Insert(source,target,last,store.Get("paste","yes")=="yes",pending.Token);
            }

        } catch(OperationCanceledException){notice="Cancelled or timed out";}
        catch(InvalidOperationException ex){notice=ex.Message;}
        catch {notice="Could not finish. Check network and storage.";}
        finally {
            busy=false;pending.Dispose();pending=null;
            if(!exiting){Notify(notice);if(offerCopy)until=DateTime.UtcNow.AddSeconds(notice is "Paste sent" or "Typing sent"?3:15);if(page is "Home" or "Notetaker") Render();}
        }
    }
}
