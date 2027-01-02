using System;
using System.IO;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;

namespace FlowVoice;
// Saves a picture of every page, filled with made-up content, for design review.
sealed partial class Program {
    static bool picturing;
    static int Screens(string folder){
        picturing=true;Directory.CreateDirectory(folder);
        try{
            var app=new Program(true);app.Sample();app.Shell();
            app.main.ShowActivated=false;app.main.ShowInTaskbar=false;app.main.WindowStartupLocation=WindowStartupLocation.Manual;
            app.main.Left=app.main.Top=0;
            app.dictation.Id=1;app.voiceEditing.Id=3;app.pasting.Id=5;
            app.main.Show();
            string said0=app.store.Get(app.store.Entries().First());
            foreach(string look in new[]{"Light","Dark"}){
                app.store.Put("appearance",look);
                foreach(string view in new[]{"Home","Notetaker","Scratchpad","Dictionary","Snippets","Style","Models","Languages","Compare"}){
                    app.Open(view);app.Picture(app.main,Path.Combine(folder,look+"-"+view+".png"));
                }
                // With two downloads on this PC, and one on its way.
                Model.Pretend=[Model.Tiny.Id,Languages.Pack("hi").Id,Languages.Pack("en").Id];
                app.store.Put("tinyasr-languages","hi,en");app.store.Put("engine","ElevenLabs");app.progressMessage="Tamil, Telugu, Kannada and Malayalam   ·   42%";app.downloaded=.42;app.transferring=Languages.Pack("ta");app.asked[app.transferring]=["ta"];
                app.Open("Languages");app.view.ScrollToTop();app.Picture(app.main,Path.Combine(folder,look+"-Languages-ready.png"));app.view.ScrollToEnd();app.Picture(app.main,Path.Combine(folder,look+"-Languages-ready2.png"));app.view.ScrollToTop();
                app.Open("Models");app.Picture(app.main,Path.Combine(folder,look+"-Models-ready.png"));
                Model.Pretend=[];app.store.Put("tinyasr-languages","");app.progressMessage="";app.transferring=null;app.asked.Clear();
                var hour=DateTime.Today.AddHours(DateTime.Now.Hour);
                app.store.Put(CalendarKey,"x");app.calendarRead=true;app.upcoming=[new("1","Weekly review",hour,hour.AddHours(1),"https://meet.google.com/abc-defg-hij",true),
                    new("2","Budget call with the finance and operations teams",hour.AddDays(1),hour.AddDays(1).AddMinutes(45),"https://zoom.us/j/1",true),new("3","Site visit",hour.AddDays(1).AddHours(1),hour.AddDays(1).AddHours(2),null,false)];
                app.Open("Notetaker");app.Picture(app.main,Path.Combine(folder,look+"-Calendar.png"));
                app.page="Settings";app.settingsTab="Account";app.Render();app.view.ScrollToEnd();app.Picture(app.main,Path.Combine(folder,look+"-CalendarSettings.png"));app.view.ScrollToTop();
                app.store.Put(CalendarKey,"");
                string talk=app.store.Entries().First(x=>x.EndsWith("-note"));
                app.OpenMeeting(talk);app.Picture(app.main,Path.Combine(folder,look+"-Meeting.png"));
                app.view.ScrollToEnd();app.Picture(app.main,Path.Combine(folder,look+"-Meeting2.png"));app.view.ScrollToTop();
                foreach(string tab in new[]{"General","Speech","Shortcuts","Privacy","Account"}){
                    app.page="Settings";app.settingsTab=tab;app.Render();app.Picture(app.main,Path.Combine(folder,look+"-Settings-"+tab+".png"));
                    if(tab=="Speech"){
                        app.view.ScrollToEnd();app.Picture(app.main,Path.Combine(folder,look+"-Settings-Speech2.png"));app.view.ScrollToTop();
                    }
                }
                // What the screen really shows, title bar included.
                app.Open("Home");app.main.Topmost=true;app.main.Activate();app.Settle(1200);
                using(var screen=new System.Drawing.Bitmap((int)app.main.ActualWidth,(int)app.main.ActualHeight)){
                    using(var g=System.Drawing.Graphics.FromImage(screen))g.CopyFromScreen(0,0,0,0,screen.Size);
                    screen.Save(Path.Combine(folder,look+"-Screen.png"));
                }
                app.main.Topmost=false;
                void Next(string name)=>app.Dispatcher.BeginInvoke(DispatcherPriority.ApplicationIdle,()=>{
                    foreach(var w in app.Windows.Cast<Window>().Where(w=>w.IsVisible && w!=app.main && w!=app.bar).ToArray()){app.Picture(w,Path.Combine(folder,look+"-"+name+".png"));w.Close();}
                });
                Next("Ask");app.Ask("Delete this dictation?","This can't be undone.","Delete",risky:true);
                app.Open("Home");Next("Minutes");app.MinutesWindow(talk);
                Next("Again");app.AgainWindow(talk);
                Next("Start");app.Ask("Start Notetaker","Record your microphone and ALL audio playing on the default Windows output, including notifications? Choose the same output in your call. Headphones give the best result.\n\nGet everyone's consent. "+app.MeetingTerms(true),"Start recording",extra:app.ListenOnly());
                Next("Task");app.TaskWindow(talk,app.store.Detail(talk)!.Actions[0]);
                Next("Edit");app.EditText(app.store.Entries().First(),said0,false);
            }
            app.main.Width=app.main.MinWidth;app.main.Height=app.main.MinHeight;
            app.store.Put("appearance","Light");app.Open("Home");app.Settle(300);app.Picture(app.main,Path.Combine(folder,"Small-Home.png"));
            app.bar.Show();
            app.Draw();app.Picture(app.bar,Path.Combine(folder,"Bar-idle.png"));app.hover=true;app.Draw();app.Hint("Dictate",app.hotkey);app.Picture(app.bar,Path.Combine(folder,"Bar-hover.png"));
            app.hover=false;app.Notify("Learned Nemotron");app.offerCopy=true;app.Draw();app.Picture(app.bar,Path.Combine(folder,"Bar-notice.png"));
            app.lessons=[];app.notice="";app.offerCopy=false;app.due=new("1","Weekly review",DateTime.Now.AddMinutes(1),DateTime.Now.AddMinutes(30),"https://meet.google.com/abc",true);app.prompt="Weekly review";app.Draw();app.Picture(app.bar,Path.Combine(folder,"Bar-meeting.png"));
            app.prompt="";app.due=null;app.mic=new PretendMic(true);app.quiet=true;app.clock.Restart();app.Draw();app.Picture(app.bar,Path.Combine(folder,"Bar-silent.png"));
            app.quiet=false;app.locked=true;app.heldBy=app.dictation;app.Draw();app.Picture(app.bar,Path.Combine(folder,"Bar-locked.png"));app.locked=false;app.micMissing=true;app.Draw();app.Picture(app.bar,Path.Combine(folder,"Bar-default-mic.png"));app.mic=null;app.Notify(Microphone.Silent);app.Picture(app.bar,Path.Combine(folder,"Bar-silent-end.png"));
            File.WriteAllLines(Path.Combine(folder,"layout.txt"),app.layout);
            app.exiting=true;app.store.Dispose();app.tray.Dispose();
            return 0;
        }catch(Exception e){File.WriteAllText(Path.Combine(folder,"error.txt"),e.ToString());return 1;}
    }
    void Sample(){
        TestLogin();token="local-ui-test";account="you@example.com";saved=new("","you@example.com","","",long.MaxValue,"Asha Rao");
        store.Put("Dictionary","flow voice=FlowVoice\nnemotrun=Nemotron\nUDIN=UDIN");store.Put("learned","nemotrun");
        store.Put("Snippets","sign off=Kind regards,\nmy address=12 Example Street, New Delhi");
        string[] said=["Please send the revised draft to the team before lunch. I'll review the numbers tonight and we can close it tomorrow.",
            "Kal ki meeting 11 baje rakh lete hain, client bhi join karega.","Remind me to call the bank about the pending transfer.",
            "The invoice is ready. Could you check the GST split once before we issue it?","Thanks, that works for me. See you at five."];
        for(int i=0;i<said.Length;i++){string id="entry-"+DateTime.UtcNow.AddMinutes(-9-i*47-(i>2?1440:0)).Ticks+"-dict";store.Put(id,said[i]);if(i<4)store.Put("seconds:"+id,(4.5+i).ToString(System.Globalization.CultureInfo.InvariantCulture));}
        store.Put("entry-"+DateTime.UtcNow.AddMinutes(-70).Ticks+"-note","Me: Let's start with the launch plan.\nOthers: The design is ready. We need two more days for testing.\nMe: Then Friday works.");
        SampleMeeting();
        store.SaveText("Ideas for the workshop: short demos, one worksheet, questions at the end.",null,"Natural",true);
    }
    void SampleMeeting(){
        string key=Store.MeetingKey();
        store.SaveMeeting(key,new(){Title="Launch plan",Duration=1510,Summary="The design is finished and testing needs two more days, so the launch moves to Friday. The budget of Rs 50,000 is approved.",
            Takeaways=["Launch is on Friday, after two days of testing","The budget of Rs 50,000 is approved"],
            Actions=[new(){Title="Send the test report",Owner="Others",Due=DateTime.Today.AddDays(1),SourceExcerpt="x"},new(){Title="Ask Neha to book the hall",Owner="Me",SourceExcerpt="x"},new(){Title="Share the design file",Owner="Others",IsCompleted=true,SourceExcerpt="x"}],
            Segments=[new(){SpeakerLabel="Me",Text="Let's start with the launch plan. Where are we?",EndTime=4},new(){SpeakerLabel="Others",Text="The design is ready. We need two more days for testing, so Friday works.",StartTime=5,EndTime=12},
                new(){SpeakerLabel="Me",Text="Fine, Friday then. Aap mujhe test report kal tak bhej dijiye.",StartTime=13,EndTime=19},new(){SpeakerLabel="Others",Text="Haan, kal tak bhej dunga. What about the budget?",StartTime=20,EndTime=26}]});
        store.Put("meeting-channels","1");var tone=new byte[320000];for(int i=0;i<tone.Length;i+=2)BitConverter.TryWriteBytes(tone.AsSpan(i),(short)(6000*Math.Sin(i*.1)));
        for(int i=0;i<3;i++)store.SaveBlock(tone);store.KeepAudio(key);store.ForgetMeeting();
    }
    void Settle(int ms){
        var frame=new DispatcherFrame();var wait=new DispatcherTimer{Interval=TimeSpan.FromMilliseconds(ms)};
        wait.Tick+=(_,_)=>{wait.Stop();frame.Continue=false;};wait.Start();Dispatcher.PushFrame(frame);
    }
    // Where the text of a picture is, and which text does not fit, so that a layout can also be checked in words.
    readonly System.Collections.Generic.List<string> layout=[];
    void Layout(FrameworkElement root,string name){
        layout.Add("== "+name+$" {root.ActualWidth:0}x{root.ActualHeight:0}");
        foreach(var t in Find<TextBlock>(root).Where(t=>t.IsVisible && t.ActualWidth>0)){
            var text=new System.Windows.Documents.TextRange(t.ContentStart,t.ContentEnd).Text;if(text=="" || text[0]>='\uE000' && text[0]<='\uF8FF')continue;
            var at=t.TransformToAncestor(root).Transform(new Point());bool cut=System.Windows.Controls.Primitives.LayoutInformation.GetLayoutClip(t)!=null || at.X<-1 || at.X+t.ActualWidth>root.ActualWidth+1;
            layout.Add($"{(cut?"CUT ":"")}{at.X:0},{at.Y:0} {t.ActualWidth:0}x{t.ActualHeight:0} {text}");
        }
    }
    void Picture(Window window,string file){
        Dispatcher.Invoke(()=>{},DispatcherPriority.ApplicationIdle);
        window.UpdateLayout();Dispatcher.Invoke(()=>{},DispatcherPriority.ApplicationIdle);
        var root=(FrameworkElement)window.Content;double w=window.ActualWidth,h=window.ActualHeight;
        if(window==main){w=root.ActualWidth;h=root.ActualHeight;}
        string picture=Path.GetFileNameWithoutExtension(file);
        if(picture.StartsWith("Bar-") || picture is "Light-Settings-General" or "Light-Settings-Speech" or "Light-Settings-Shortcuts" or "Light-Home" or "Light-Start" or "Light-Models" or "Light-Languages" or "Light-Languages-ready" or "Light-Models-ready")Layout(root,picture);
        var shot=new DrawingVisual();
        using(var draw=shot.RenderOpen()){
            draw.DrawRectangle(window==main?window.Background:Paint("#DDE3EC"),null,new Rect(0,0,w,h));
            draw.DrawRectangle(new VisualBrush(root){Stretch=Stretch.None,AlignmentX=AlignmentX.Left,AlignmentY=AlignmentY.Top,ViewboxUnits=BrushMappingMode.Absolute,Viewbox=new Rect(0,0,w,h)},null,new Rect(0,0,w,h));
        }
        var bitmap=new RenderTargetBitmap((int)(w*1.5),(int)(h*1.5),144,144,PixelFormats.Pbgra32);bitmap.Render(shot);
        var png=new PngBitmapEncoder();png.Frames.Add(BitmapFrame.Create(bitmap));
        using var to=File.Create(file);png.Save(to);
    }
}
