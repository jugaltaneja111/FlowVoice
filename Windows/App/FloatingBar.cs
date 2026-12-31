using System;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Automation;
using System.Windows.Media.Animation;

namespace FlowVoice;
sealed partial class Program {
    readonly Border[] peaks=new Border[11];
    TextBlock? counter;
    // Hints sit above the buttons, inside the bar, so they appear at once and never cover them.
    Border? tip;
    void Hint(string name,string keys){
        if(tip==null)return;
        var words=new TextBlock{FontSize=13,Foreground=Brushes.White};
        words.Inlines.Add(name);if(keys!="")words.Inlines.Add(new System.Windows.Documents.Run("   "+keys){FontWeight=FontWeights.Bold});
        tip.Child=words;tip.Visibility=Visibility.Visible;
    }
    static readonly Brush barFill=Paint("#111114"),barEdge=Paint("#3D3D46"),barHover=Paint("#2C2C33");
    static readonly Brush glow=new LinearGradientBrush(Color.FromRgb(0x8A,0x6B,0xFF),Color.FromRgb(0x5A,0x3A,0xDB),90),glowHover=new LinearGradientBrush(Color.FromRgb(0xA0,0x86,0xFF),Color.FromRgb(0x6E,0x4E,0xEE),90);
    Button Tool(string icon,string name,Action click,bool primary=false,double width=0,string keys="",bool alone=false){
        var b=Btn("",click);double height=alone?36:30;
        b.Width=width>0?width:primary?48:30;b.Height=height;b.Padding=new Thickness(0);b.Margin=new Thickness(alone?3:1);b.Focusable=false;AutomationProperties.SetName(b,name);
        Brush rest=primary?glow:alone?barFill:Paint("#2C2C33"),over=primary?glowHover:alone?barHover:Paint("#44444E");
        var face=new Border{CornerRadius=new CornerRadius(height/2),Background=rest,BorderBrush=barEdge,BorderThickness=new Thickness(alone && !primary?1:0),Child=Glyph(icon,Brushes.White,alone?15:13)};
        b.Content=face;b.Template=new ControlTemplate(typeof(Button)){VisualTree=new FrameworkElementFactory(typeof(ContentPresenter))};
        b.MouseEnter+=(_,_)=>{face.Background=over;Hint(name,keys);};
        b.MouseLeave+=(_,_)=>{face.Background=rest;if(tip!=null)tip.Visibility=Visibility.Hidden;};
        if(!alone)b.ToolTip=name;
        return b;
    }
    void UpdateMeter(TimeSpan time) {
        if(SystemParameters.ClientAreaAnimation)TraceWave(time.TotalSeconds*5,Math.Clamp(8+level*2,8,35));
        if(counter==null)return;
        counter.Text=time.ToString(time.TotalHours>=1?@"h\:mm\:ss":@"mm\:ss");
        counter.Foreground=Capture.Limit(note)-time<TimeSpan.FromMinutes(1)?Paint("#FFCF89"):Brushes.White;
        for(int i=peaks.Length-1;i>=0;i--) {
            double height=i==0?Math.Clamp(3+level*1.7,3,21):peaks[i-1].Height;
            peaks[i].Height=height;
        }
    }
    void Draw() {
        if(exiting)return;
        counter=null;tip=null;
        var line=Row();
        bool idle=mic==null && !busy && !Waiting && prompt=="" && notice=="" && !hover;
        void Label(string label,string color="#FFFFFF"){
            var t=Text(label,13,Paint(color),true);t.MaxWidth=330;line.Children.Add(t);
        }
        void Pill(string label,Action action){
            var b=Btn(label,action,true);b.Background=glow;b.Padding=new Thickness(11,6,11,6);
            b.FontSize=13;b.Margin=new Thickness(3);b.Focusable=false;line.Children.Add(b);
        }
        if(mic!=null){
            line.Children.Add(Tool("\uE711",note?"Cancel recording":"Cancel recording (Esc)",()=>Stop(true)));
            line.Children.Add(new Border{Width=7,Height=7,Background=Paint("#FF7B91"),CornerRadius=new CornerRadius(4),Margin=new Thickness(5,0,0,0)});
            counter=Text("",13,Brushes.White,true);counter.FontFamily=new FontFamily("Consolas");line.Children.Add(counter);
            var wave=Row();wave.Height=23;wave.Margin=new Thickness(2,0,10,0);wave.VerticalAlignment=VerticalAlignment.Center;
            for(int i=0;i<peaks.Length;i++) {
                peaks[i]=new Border{Background=Paint("#C1AEFF"),Height=3,Width=3,CornerRadius=new CornerRadius(2),
                    VerticalAlignment=VerticalAlignment.Center,Margin=new Thickness(1,0,1,0)};
                wave.Children.Add(peaks[i]);
            }
            line.Children.Add(wave);if(editCapture)Label("Say your edit");if(locked)Label("Press "+(heldBy?.ToString()??"the button")+" to finish");if(note)Label(meeting?.Listening==true?"PC only":meeting?.SystemSound==true?"Mic + PC":"Mic");
            if(quiet)Label("No sound from your microphone yet","#FFCF89");else if(micMissing && meeting?.Listening!=true)Label("Using the Windows default microphone","#FFCF89");
            UpdateMeter(clock.Elapsed);
            line.Children.Add(Tool("\uE73E","Finish and transcribe",()=>Stop(false),true));
        } else if(busy){
            Label(phase);
            if(pending!=null)line.Children.Add(Tool("\uE711","Cancel processing",()=>pending?.Cancel()));
        } else if(Waiting) {
            Label(notice);Pill("Transcribe",SubmitClip);
            line.Children.Add(Tool("\uE74D","Discard recording",Discard));
        } else if(prompt!="" && due!=null){
            var meeting=due;Label(prompt+(meeting.Start>DateTime.Now?" starts at ":" started at ")+Clock(meeting.Start));
            if(meeting.Link!=null)Pill("Join",()=>{Join(meeting);until=DateTime.UtcNow.AddMinutes(2);});
            Pill("Start note",()=>Record(meeting));line.Children.Add(Tool("\uE711","Dismiss",()=>{prompt="";due=null;Draw();}));
        } else if(prompt!=""){
            Label(prompt+" meeting?   ·   "+Sources);
            Pill("Start note",()=>Toggle(true));line.Children.Add(Tool("\uE711","Dismiss",()=>{prompt="";Draw();}));
        } else if(notice!=""){
            Label(notice);
            if(lessons.Length>0)Pill("Undo",UndoLearning);
            else if(offerCopy && !lastWasNote && notice is ("Click the field, then Insert" or "Focus changed" or "Window changed" or "Selection changed" or "Return to the original window"))Pill("Insert",InsertAgain);
            if(offerCopy && lessons.Length==0)Pill("Copy",()=>Copy(last));
            line.Children.Add(Tool("\uE8A7","Open FlowVoice",()=>Open(note?"Notetaker":"Home")));
        } else if(hover){
            line.HorizontalAlignment=HorizontalAlignment.Center;
            line.Children.Add(Tool("\uE720","Dictate",()=>Toggle(false),true,58,activeId!=0?hotkey:"",true));
            line.Children.Add(Tool("\uE70B","Start Notetaker",()=>Toggle(true),false,36,"",true));
            line.Children.Add(Tool("\uE8A7","Open FlowVoice",()=>Open("Home"),false,36,"",true));
            tip=new Border{Background=barFill,BorderBrush=barEdge,BorderThickness=new Thickness(1),CornerRadius=new CornerRadius(10),Padding=new Thickness(12,6,12,7),
                HorizontalAlignment=HorizontalAlignment.Center,VerticalAlignment=VerticalAlignment.Bottom,Visibility=Visibility.Hidden,IsHitTestVisible=false};
            // A fixed size keeps the buttons still while the hint changes.
            var stack=new StackPanel{Width=300};stack.Children.Add(new Grid{Height=36,Margin=new Thickness(0,0,0,4),Children={tip}});stack.Children.Add(line);
            line.Margin=new Thickness(0,0,0,6);bar.Content=stack;
            if(SystemParameters.ClientAreaAnimation){
                var grow=new ScaleTransform(1,1);line.RenderTransform=grow;line.RenderTransformOrigin=new Point(.5,1);
                var step=new DoubleAnimation(.7,1,TimeSpan.FromMilliseconds(130)){EasingFunction=new CubicEase{EasingMode=EasingMode.EaseOut}};
                grow.BeginAnimation(ScaleTransform.ScaleXProperty,step);grow.BeginAnimation(ScaleTransform.ScaleYProperty,step);
            }
            return;
        } else {
            // The nearly clear area makes the small pill easier to reach.
            bar.Content=store.Get("bar","yes")!="yes"?null:new Border{Width=74,Height=24,Background=Paint("#01000000"),
                Child=new Border{Width=48,Height=10,Background=barFill,BorderBrush=Paint("#8CFFFFFF"),BorderThickness=new Thickness(1),CornerRadius=new CornerRadius(5)}};
            return;
        }
        var capsule=new Border{Child=line,Padding=new Thickness(6,4,6,4),CornerRadius=new CornerRadius(22),BorderThickness=new Thickness(1),BorderBrush=barEdge,Background=barFill,Margin=new Thickness(8,6,8,8),
            Effect=new System.Windows.Media.Effects.DropShadowEffect{BlurRadius=10,ShadowDepth=2,Opacity=.3}};
        bar.Content=new Border{Background=Brushes.Transparent,Child=capsule};
        if(SystemParameters.ClientAreaAnimation && !idle)
            capsule.BeginAnimation(UIElement.OpacityProperty,new DoubleAnimation(.78,1,TimeSpan.FromMilliseconds(115)));
    }
}
