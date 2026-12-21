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
        b.Width=b.Height=32;b.Padding=new Thickness(0,7,0,0);b.Margin=new Thickness(2);
        b.FontFamily=new FontFamily("Segoe MDL2 Assets");b.FontSize=16;b.FontWeight=FontWeights.Normal;
        b.ToolTip=name;b.Focusable=false;AutomationProperties.SetName(b,name);
        b.Foreground=Brushes.White;
        var color=primary?Paint("#7156EE"):Brushes.Transparent;
        b.Background=color;
        b.MouseEnter+=(_,_)=>{b.Background=Paint(primary?"#866CFF":"#403E54");b.Opacity=1;};
        b.MouseLeave+=(_,_)=>b.Background=color;
        return b;
    }
    void UpdateMeter(TimeSpan time) {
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
            line.Children.Add(wave);UpdateMeter(clock.Elapsed);
            line.Children.Add(Tool("\uE73E","Finish and transcribe",()=>Stop(false),true));
        } else if(busy){
            Label(phase);
            if(phase.StartsWith("Transcribing"))line.Children.Add(Tool("\uE711","Pause upload",()=>pending?.Cancel()));
        } else if(Waiting) {
            Label(notice);Pill("Transcribe",SubmitClip);
            line.Children.Add(Tool("\uE74D","Discard recording",Discard));
        } else if(prompt!=""){
            Label(prompt+" meeting?   ·   Mic only");
            Pill("Start note",()=>Toggle(true));line.Children.Add(Tool("\uE711","Dismiss",()=>{prompt="";Draw();}));
        } else if(notice!=""){
            Label(notice);
            if(offerCopy)Pill("Copy",()=>Copy(last));
            line.Children.Add(Tool("\uE8A7","Open FlowVoice",()=>Open(note?"Notetaker":"Home")));
        } else if(hover){
            line.Children.Add(Tool("\uE720","Dictate  ·  "+hotkey,()=>Toggle(false),true));
            line.Children.Add(Tool("\uE70B","Notetaker  ·  Microphone only",()=>Toggle(true)));
            line.Children.Add(new Border{Width=1,Height=15,Margin=new Thickness(2,0,2,0),Background=Paint("#57556B")});
            line.Children.Add(Tool("\uE712","Open FlowVoice",()=>Open("Home")));
        } else {
            line.Children.Add(new Border{Height=3,Width=23,Background=Paint("#B5A9FF"),CornerRadius=new CornerRadius(2)});
        }
        var capsule=new Border{Child=line,Padding=idle?new Thickness(11,3,11,3):new Thickness(5,3,5,3),
            CornerRadius=new CornerRadius(24),BorderThickness=new Thickness(1),BorderBrush=Paint("#606073"),
            Background=new LinearGradientBrush(Color.FromRgb(43,42,61),Color.FromRgb(22,22,34),90),
            Margin=new Thickness(6,5,6,6),
            Effect=new System.Windows.Media.Effects.DropShadowEffect{BlurRadius=8,ShadowDepth=2,Opacity=.26}};
        bar.Content=new Border{Background=Brushes.Transparent,Child=capsule};
        if(SystemParameters.ClientAreaAnimation && !idle)
            capsule.BeginAnimation(UIElement.OpacityProperty,new DoubleAnimation(.78,1,TimeSpan.FromMilliseconds(115)));
    }
}
