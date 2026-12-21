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
                if(logo.Width<16 || Chord.Read("6:68").ToString()!="Ctrl + Shift + D" || new Chord(0,65).Valid || Chord.Read("bad")!=Chord.Default)return 4;
                using var check=new Store(true);
                check.Put("entry-1","sample");
                if(check.Get(check.Entries().Single())!="sample") return 1;
                check.Remove("entry-1");
                if(check.Entries().Length!=0 || Core.Meeting("ms-teams","Meeting join | Microsoft Teams meeting")!="Teams"
                    || Core.Meeting("ms-teams","Chat")!="" || Core.Meeting("chrome","Meet - abc")!="Google Meet"
                    || Core.Style("OUTLOOK","outlook=Email","Natural")!="Email"
                    || Core.Format("I can't meet joe","Professional","joe=Jo","")!="I cannot meet Jo"
                    || Core.Format("br","Natural","","br=Best regards")!="Best regards") return 2;
                return 0;
            } catch(Exception e) { File.WriteAllText("check-error.txt",e.ToString()); return 3; }
        }
        using var mutex=new Mutex(true,@"Local\FlowVoiceDesktopPreview",out var first);
        using var reopen=new EventWaitHandle(false,EventResetMode.AutoReset,@"Local\FlowVoiceReopen");
        if(!first) {reopen.Set();return 0;}
        try { return new Program().Run(); }
        catch(Exception e) { MessageBox.Show(e.Message,"FlowVoice"); return 1; }
    }

    readonly Store store=new();
    readonly Window main=new(){Title="FlowVoice",Width=930,Height=670,MinWidth=740,MinHeight=500,WindowStartupLocation=WindowStartupLocation.CenterScreen};
    readonly Window bar=new(){WindowStyle=WindowStyle.None,AllowsTransparency=true,Background=Brushes.Transparent,ShowInTaskbar=false,
        ShowActivated=false,Topmost=true,ResizeMode=ResizeMode.NoResize,SizeToContent=SizeToContent.WidthAndHeight};
    readonly Forms.NotifyIcon tray=new();
    readonly StackPanel content=new(),nav=new();
    readonly DispatcherTimer timer=new(){Interval=TimeSpan.FromMilliseconds(400)};
    readonly Brush ink=Paint("#222336"),purple=Paint("#6051D9"),muted=Paint("#686982");
    static Brush Paint(string c)=>(Brush)new BrushConverter().ConvertFromString(c)!;
    string page="Home",prompt="",last="",notice="",recordStyle="";
    DateTime since,until,snooze;
    bool hover,busy,note,cancel,exiting,stopping;
    nint handle,source;
    AutomationElement? target;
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
            Background=accent?purple:Paint("#EFEEFB"),Foreground=accent?Brushes.White:ink};
        var template=new ControlTemplate(typeof(Button));
        var edge=new FrameworkElementFactory(typeof(Border));
        edge.SetValue(Border.CornerRadiusProperty,new CornerRadius(12));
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
        main.Background=Paint("#F5F5FB");main.FontFamily=new FontFamily("Segoe UI");
        var root=new DockPanel{Margin=new Thickness(16)};
        nav.Width=178;DockPanel.SetDock(nav,Dock.Left);root.Children.Add(nav);
        root.Children.Add(new Border{Background=Brushes.White,CornerRadius=new CornerRadius(24),Padding=new Thickness(25),
            Child=new ScrollViewer{Content=content,VerticalScrollBarVisibility=ScrollBarVisibility.Auto}});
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
        HwndSource.FromHwnd(handle)!.AddHook(Hook);
        chord=Chord.Read(store.Get("shortcut"));
        ApplyShortcut(chord,false);
        timer.Tick+=(_,_)=>Tick();timer.Start();
        Open(store.Get("key")==""?"Settings":"Home");
    }
    nint Hook(nint h,int msg,nint w,nint l,ref bool handled) {
        if(msg==0x21){handled=true;return 3;}
        if(msg==0x312 && activeId!=0 && w==activeId){handled=true;if(!capturing)Toggle(false);}
        return 0;
    }
    static System.Drawing.Icon TrayLogo() {
        using var stream=typeof(Program).Assembly.GetManifestResourceStream("FlowVoice.ico")!;
        using var sourceIcon=new System.Drawing.Icon(stream,Forms.SystemInformation.SmallIconSize);
        return (System.Drawing.Icon)sourceIcon.Clone();
    }
    void Quit() {
        exiting=true;timer.Stop();pending?.Cancel();cancel=true;mic?.Dispose();wav?.Dispose();
        if(activeId!=0)Desktop.UnregisterHotKey(handle,activeId);tray.Dispose();store.Dispose();Shutdown();
    }
    void Open(string name) {page=name;Render();main.Show();main.WindowState=WindowState.Normal;main.Activate();}
    void Render() {
        capturing=false;
        nav.Children.Clear();content.Children.Clear();
        nav.Children.Add(new Image{Source=main.Icon,Width=48,Height=48,HorizontalAlignment=HorizontalAlignment.Left,Margin=new Thickness(8)});
        nav.Children.Add(Text("FlowVoice",23,ink,true));
        nav.Children.Add(Text("WINDOWS    /    0.3.1",11,muted));
        foreach(string item in new[]{"Home","Notetaker","Dictionary","Snippets","Style","Settings"})
            nav.Children.Add(Btn(item,()=>Open(item),item==page));
        nav.Children.Add(Btn("Quit",Quit));
        content.Children.Add(Text(page=="Home"?"Your dictations":page,29,ink,true));
        if(page=="Settings") {
            ShortcutEditor();
            content.Children.Add(Text("ElevenLabs   /   Global",18,ink,true));
            content.Children.Add(Text("Only recordings you start and finish are sent to ElevenLabs. The API key and history are protected locally for this Windows account. Closing the window keeps the tray running.",14,muted));
            var key=new PasswordBox{Margin=new Thickness(6),Padding=new Thickness(10),Password=store.Get("key")};
            content.Children.Add(key);
            var detect=new CheckBox{Content="Suggest Notetaker for Teams, Zoom and Meet join windows",IsChecked=store.Get("detect")=="yes",Margin=new Thickness(8)};
            var save=new CheckBox{Content="Save transcript history on this PC",IsChecked=store.Get("save","yes")=="yes",Margin=new Thickness(8)};
            content.Children.Add(detect);content.Children.Add(save);
            content.Children.Add(Btn("Save settings",()=>{store.Put("key",key.Password.Trim());store.Put("save",save.IsChecked==true?"yes":"no");
                store.Put("detect",detect.IsChecked==true?"yes":"no");prompt="";Draw();Open("Home");},true));
            content.Children.Add(Text("Shortcut changes save immediately. Choose Quit in the tray to exit.",14,muted));
            return;
        }
        if(page is "Dictionary" or "Snippets" or "Style") {
            var modes=new ComboBox{ItemsSource=Core.Modes,SelectedItem=store.Get("mode","Natural"),Margin=new Thickness(6),Padding=new Thickness(8)};
            if(page=="Style") content.Children.Add(modes);
            content.Children.Add(Text(page switch {
                "Dictionary"=>"One correction per line. Example     flow voice=FlowVoice",
                "Snippets"=>"One spoken shortcut per line. Example     sign off=Kind regards",
                _=>"Default style above. Override by application process name, one per line. Example     OUTLOOK=Email"
            },15,muted));
            var box=new TextBox{Text=store.Get(page),AcceptsReturn=true,Height=230,Padding=new Thickness(12),Margin=new Thickness(6),VerticalScrollBarVisibility=ScrollBarVisibility.Auto};
            content.Children.Add(box);content.Children.Add(Btn("Save",()=>{store.Put(page,box.Text);if(page=="Style") store.Put("mode",(string)modes.SelectedItem);Open("Home");},true));return;
        }
        bool notes=page=="Notetaker";
        content.Children.Add(Text(notes?"Microphone only. No computer audio. Get consent before recording. Finish within 10 minutes or the recording is discarded.":(activeId==0?"Choose another shortcut in Settings or use the floating mic.":"Start from a text field with "+hotkey+".")+" Finish to transcribe using ElevenLabs. Finish within 10 minutes or the recording is discarded.",15,muted));
        content.Children.Add(Btn(mic!=null?"Finish recording":notes?"Record microphone note":"Dictate here",()=>Toggle(notes),true));
        if(last!="") {content.Children.Add(Text(last,16,ink));content.Children.Add(Btn("Copy latest",()=>Copy(last)));}
        var search=new TextBox{Padding=new Thickness(10),Margin=new Thickness(6)};
        content.Children.Add(Text("Search history",14,muted));content.Children.Add(search);
        var rows=new StackPanel();content.Children.Add(rows);
        void Filter() {
            rows.Children.Clear();
            foreach(var id in store.Entries()) {
                if(id.EndsWith("-note")!=notes) continue;
                var text=store.Get(id);
                if(!text.Contains(search.Text,StringComparison.OrdinalIgnoreCase)) continue;
                var actions=Row();
                actions.Children.Add(Text(new DateTime(long.Parse(id.Split('-')[1]),DateTimeKind.Utc).ToLocalTime().ToString("g"),13,muted));
                actions.Children.Add(Btn("Copy",()=>Copy(text)));
                actions.Children.Add(Btn("Delete",()=>{if(MessageBox.Show("Delete this entry?","FlowVoice",MessageBoxButton.YesNo)==MessageBoxResult.Yes){store.Remove(id);if(last==text) last="";Render();}}));
                rows.Children.Add(actions);rows.Children.Add(Text(text,16,ink));
            }
            if(rows.Children.Count==0) rows.Children.Add(Text("No saved entries here yet.",14,muted));
        }
        search.TextChanged+=(_,_)=>Filter();Filter();
    }
    void Copy(string value) {try {Clipboard.SetText(value);}catch {MessageBox.Show("Clipboard busy. Try again.");}}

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
            line.Children.Add(Text("Transcribing…",14,Brushes.White));
            line.Children.Add(Btn("Cancel",()=>pending?.Cancel()));
        } else if(prompt!="") {
            line.Children.Add(Text(prompt+" meeting?   ·   Mic only",14,Brushes.White,true));
            line.Children.Add(Btn("Start Notetaker",()=>Toggle(true),true));
            line.Children.Add(Btn("Dismiss",()=>{prompt="";Draw();}));
        } else if(notice!="") {
            line.Children.Add(Text(notice,14,Brushes.White));
            line.Children.Add(Btn("Open",()=>Open(note?"Notetaker":"Home")));
        } else if(hover) {
            var button=Btn("\uE720",()=>Toggle(false),true);
            button.FontFamily=new FontFamily("Segoe MDL2 Assets");button.ToolTip="Dictate · "+hotkey;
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
    void Toggle(bool meeting) {
        if(busy) return;
        if(mic!=null) {Stop(false);return;}
        prompt=notice="";
        if(store.Get("key")=="") {Open("Settings");Draw();return;}
        note=meeting;
        source=Desktop.GetForegroundWindow();
        target=note?null:Desktop.Target(source);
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
            since=DateTime.UtcNow;meter.Text="● Listening";mic.StartRecording();Draw();
            if(page is "Home" or "Notetaker") Render();
        } catch { Reset();Notify("Microphone unavailable"); }
    }
    void Stop(bool discard) {
        if(stopping || mic==null) return;
        cancel=discard;stopping=true;mic.StopRecording();
    }
    void Reset() {mic?.Dispose();mic=null;wav?.Dispose();wav=null;buffer?.Dispose();buffer=null;}
    async void Complete(Exception? issue) {
        if(exiting || mic==null) return;
        wav?.Dispose();wav=null;
        var bytes=buffer!.ToArray();Reset();
        if(cancel || issue!=null || !stopping || bytes.Length<8000) {
            Notify(cancel?"Cancelled":"No usable audio");if(page is "Home" or "Notetaker")Render();return;
        }
        busy=true;pending=new();Draw();
        try {
            string raw=await Core.Transcribe(bytes,store.Get("key"),pending.Token);
            pending.Token.ThrowIfCancellationRequested();
            if(raw.Length==0){notice="No speech detected";return;}
            last=Core.Format(raw,recordStyle,store.Get("Dictionary"),store.Get("Snippets"));
            if(store.Get("save","yes")=="yes") store.Put("entry-"+DateTime.UtcNow.Ticks+(note?"-note":"-dict"),last);
            bool inserted=!note && !last.Any(char.IsControl) && Desktop.Insert(source,target,last);
            notice=inserted?"Inserted":"Ready to copy";
            if(!inserted)Open(note?"Notetaker":"Home");
        } catch(OperationCanceledException){notice="Cancelled or timed out";}
        catch(InvalidOperationException ex){notice=ex.Message;}
        catch {notice="Could not finish. Check network and storage.";}
        finally {
            busy=false;pending.Dispose();pending=null;
            if(!exiting){Notify(notice);if(page is "Home" or "Notetaker") Render();}
        }
    }
}
