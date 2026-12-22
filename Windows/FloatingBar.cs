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
    Button Tool(string icon,string name,Action click,bool primary=false) {
        var b=Btn(icon,click);
        b.Width=primary?48:30;b.Height=30;b.Padding=new Thickness(0);b.Margin=new Thickness(1);
        b.FontFamily=new FontFamily("Segoe MDL2 Assets");b.FontSize=16;b.FontWeight=FontWeights.Normal;
        b.ToolTip=name;b.Focusable=false;AutomationProperties.SetName(b,name);
        b.Foreground=Brushes.White;
        var color=primary?Paint("#08080A"):Paint("#333337");
        var face=new Border{CornerRadius=new CornerRadius(15),Background=color,
            Child=new TextBlock{Text=icon,FontFamily=b.FontFamily,FontSize=14,Foreground=Brushes.White,HorizontalAlignment=HorizontalAlignment.Center,VerticalAlignment=VerticalAlignment.Center}};
        b.Content=face;b.Template=new ControlTemplate(typeof(Button)){VisualTree=new FrameworkElementFactory(typeof(ContentPresenter))};
        b.MouseEnter+=(_,_)=>face.Background=Paint("#514C61");
        b.MouseLeave+=(_,_)=>face.Background=color;
        b.Background=color;
        b.MouseEnter+=(_,_)=>{b.Background=Paint(primary?"#866CFF":"#403E54");b.Opacity=1;};
        b.MouseLeave+=(_,_)=>b.Background=color;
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
        counter=null;
        var line=Row();
        bool idle=mic==null && !busy && !Waiting && prompt=="" && notice=="" && !hover;
        void Label(string label){
            var t=Text(label,13,Brushes.White,true);t.MaxWidth=330;line.Children.Add(t);
        }
        void Pill(string label,Action action){
            var b=Btn(label,action,true);b.Background=Paint("#7156EE");b.Padding=new Thickness(11,6,11,6);
            b.FontSize=13;b.Margin=new Thickness(3);b.Focusable=false;line.Children.Add(b);
        }
        if(mic!=null){
            line.Children.Add(Tool("\uE711","Cancel recording",()=>Stop(true)));
            line.Children.Add(new Border{Width=7,Height=7,Background=Paint("#FF7B91"),CornerRadius=new CornerRadius(4),Margin=new Thickness(5,0,0,0)});
            counter=Text("",13,Brushes.White,true);counter.FontFamily=new FontFamily("Consolas");line.Children.Add(counter);
            var wave=Row();wave.Height=23;wave.Margin=new Thickness(2,0,10,0);wave.VerticalAlignment=VerticalAlignment.Center;
            for(int i=0;i<peaks.Length;i++) {
                peaks[i]=new Border{Background=Paint("#C1AEFF"),Height=3,Width=3,CornerRadius=new CornerRadius(2),
                    VerticalAlignment=VerticalAlignment.Center,Margin=new Thickness(1,0,1,0)};
                wave.Children.Add(peaks[i]);
            }
            line.Children.Add(wave);if(editCapture)Label("Say your edit");if(note)Label(meeting?.SystemSound==true?"Mic + PC":"Mic");UpdateMeter(clock.Elapsed);
            line.Children.Add(Tool("\uE73E","Finish and transcribe",()=>Stop(false),true));
        } else if(busy){
            Label(phase);
            if(pending!=null)line.Children.Add(Tool("\uE711","Cancel processing",()=>pending?.Cancel()));
        } else if(Waiting) {
            Label(notice);Pill("Transcribe",SubmitClip);
            line.Children.Add(Tool("\uE74D","Discard recording",Discard));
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
            line.Children.Add(Tool("\uE720","Dictate  ·  "+hotkey,()=>Toggle(false),true));
            var record=Tool("\uEA3A","Start Notetaker  ·  "+Sources,()=>Toggle(true));
            line.Children.Add(record);
            var more=Tool("\uE70E","Open FlowVoice",()=>Open("Home"));
            more.Width=22;line.Children.Add(more);
        } else {
            bar.Content=new Border{Width=66,Height=24,Background=Brushes.Transparent,
                Child=new Border{Width=46,Height=7,Background=Paint("#E444376B"),CornerRadius=new CornerRadius(4)}};
            return;
        }
        var capsule=new Border{Child=line,Padding=hover && mic==null && !Waiting && !busy && notice=="" && prompt==""?new Thickness(0):new Thickness(5,3,5,3),
            CornerRadius=new CornerRadius(24),BorderThickness=new Thickness(0),
            Background=new LinearGradientBrush(Color.FromRgb(47,42,78),Color.FromRgb(23,21,40),90),
            Margin=new Thickness(6,5,6,6),
            Effect=new System.Windows.Media.Effects.DropShadowEffect{BlurRadius=8,ShadowDepth=2,Opacity=.26}};
        bar.Content=new Border{Background=Brushes.Transparent,Child=capsule};
        if(SystemParameters.ClientAreaAnimation && !idle)
            capsule.BeginAnimation(UIElement.OpacityProperty,new DoubleAnimation(.78,1,TimeSpan.FromMilliseconds(115)));
    }
}
