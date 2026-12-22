using System;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Automation;
using Microsoft.Win32;

namespace FlowVoice;
sealed partial class Program {
    // Holds the buttons that stay visible under a long form.
    readonly Border surface=new(),actions=new();
    bool dark;
    string theme="";
    void ApplyAppearance(){
        string mode=store.Get("appearance","System");
        bool night=mode=="Dark";
        if(mode=="System")try{night=Registry.GetValue(@"HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize","AppsUseLightTheme",1) is int value && value==0;}catch{}
        if(theme==mode && dark==night)return;
        theme=mode;dark=night;
#pragma warning disable WPF0001
        ThemeMode=dark?System.Windows.ThemeMode.Dark:System.Windows.ThemeMode.Light;
#pragma warning restore WPF0001
        Controls();
        main.Background=pageFill;surface.Background=pageFill;
        actions.Background=panelFill;actions.BorderBrush=divider;actions.BorderThickness=new Thickness(0,1,0,0);
        main.Foreground=ink;TitleBar(main);
    }
    void Title(string title,string note="",FrameworkElement? side=null){
        var row=new DockPanel{Margin=new Thickness(0,0,0,6)};
        if(side!=null){side.VerticalAlignment=VerticalAlignment.Center;DockPanel.SetDock(side,Dock.Right);row.Children.Add(side);}
        var words=new StackPanel();
        var head=Text(title,30,ink,true);head.Margin=new Thickness(4,0,4,2);head.FontFamily=new FontFamily("Segoe UI Variable Display, Segoe UI");words.Children.Add(head);
        if(note!=""){var more=Text(note,14,muted);more.Margin=new Thickness(5,0,12,4);words.Children.Add(more);}
        row.Children.Add(words);content.Children.Add(row);
    }
    void Actions(params Button[] buttons){
        var row=new StackPanel{Orientation=Orientation.Horizontal,HorizontalAlignment=HorizontalAlignment.Right};
        foreach(var b in buttons)row.Children.Add(b);
        actions.Child=row;actions.Padding=new Thickness(36,9,36,9);actions.Visibility=Visibility.Visible;
    }
    string settingsTab="Speech";
    void Preferences(){
        var tabs=Segments(["Speech","Shortcuts","Privacy","Appearance","Account"],settingsTab,name=>{settingsTab=name;Render();});
        tabs.Margin=new Thickness(4,4,0,2);content.Children.Add(tabs);
        if(settingsTab=="Account"){
            CloudPanel();
            content.Children.Add(Text("Without sync, your history and notes stay on this PC only. Recordings are never uploaded to your account.",13,muted));return;
        }
        if(settingsTab=="Appearance"){
            var look=Section("Appearance","System follows your Windows setting.");
            Line(look,"Theme","",Segments(["System","Light","Dark"],theme,name=>{store.Put("appearance",name);Render();}));return;
        }
        if(settingsTab=="Speech"){
            if(busy || mic!=null){content.Children.Add(Text("Finish recording or processing before changing engines.",15,muted));return;}
            var save=Providers();
            var action=Btn("Save speech settings",()=>{
                if(busy || mic!=null)return;
                if(save()){Inference.Stop();Open("Home");}
            },true);
            action.IsEnabled=!benchmarking;Actions(Btn("Discard changes",Render),action);return;
        }
        Settings();
    }
    Canvas? wave;
    void TraceWave(double t,double amplitude){
        if(wave==null)return;
        for(int n=0;n<wave.Children.Count;n++){
            var points=new PointCollection();
            for(int i=0;i<=116;i++){
                double x=i/116d;
                points.Add(new Point(i*6,60+Math.Sin(x*Math.PI)*amplitude*(.5+.09*n)*Math.Sin(x*15+t+n*.3)));
            }
            ((System.Windows.Shapes.Polyline)wave.Children[n]).Points=points;
        }
    }
    void Hero(bool notes,bool scratch){
        string title=Waiting?"Transcribe recording":busy?phase:mic!=null?"Listening…":notes?"Record a meeting":scratch?"Record a voice note":holdMode?"Hold to dictate":"Press to dictate";
        string glyph=Waiting?"\uE768":busy?"\uE895":mic!=null?"\uE71A":"\uE720";
        var button=Btn("",()=>{if(Waiting)SubmitClip();else Toggle(notes,scratch:scratch);},true);
        button.Content=Glyph(glyph,Brushes.White,30);button.Width=button.Height=80;button.Tag=new CornerRadius(40);button.Padding=new Thickness(0);button.Margin=new Thickness(0);
        button.HorizontalAlignment=HorizontalAlignment.Center;button.VerticalAlignment=VerticalAlignment.Center;button.IsEnabled=!busy;button.Background=new LinearGradientBrush(Color.FromRgb(124,92,240),Color.FromRgb(80,50,196),90);
        AutomationProperties.SetName(button,title);button.ToolTip=title;
        var ring=new Border{Width=104,Height=104,CornerRadius=new CornerRadius(52),Background=Paint(dark?"#40BDADFF":"#24593BC7"),Child=button,HorizontalAlignment=HorizontalAlignment.Center};

        var stack=new StackPanel{Margin=new Thickness(16,18,16,16)};
        stack.Children.Add(ring);
        var name=Text(title,20,ink,true);name.HorizontalAlignment=HorizontalAlignment.Center;name.Margin=new Thickness(0,12,0,2);stack.Children.Add(name);
        if(!Waiting && !busy && mic==null && !notes && !scratch && activeId!=0){
            var caps=Row();caps.HorizontalAlignment=HorizontalAlignment.Center;caps.Margin=new Thickness(0,5,0,0);
            foreach(var key in hotkey.Split('+'))caps.Children.Add(new Border{Background=panelFill,CornerRadius=new CornerRadius(7),BorderBrush=divider,BorderThickness=new Thickness(1,1,1,2),
                Margin=new Thickness(3,0,3,0),Padding=new Thickness(9,3,9,4),Child=new TextBlock{Text=key.Trim(),FontSize=12.5,FontWeight=FontWeights.SemiBold,Foreground=ink}});
            stack.Children.Add(caps);
        }else{
            var hint=Text(Waiting?notice:busy?"Processing your recording…":mic!=null?"Click to finish":notes?Sources+". Get everyone's consent first.":scratch?"Saves straight to Scratchpad":"Choose a shortcut in Settings",14,muted);
            hint.HorizontalAlignment=HorizontalAlignment.Center;hint.TextAlignment=TextAlignment.Center;hint.Margin=new Thickness(0,1,0,0);stack.Children.Add(hint);
        }
        if(Waiting){var discard=Btn("Discard",Discard);discard.HorizontalAlignment=HorizontalAlignment.Center;stack.Children.Add(discard);}
        else{
            var limit=Text((notes?"Up to 2 hours":"Up to 10 minutes")+" at a time",12,muted);
            limit.HorizontalAlignment=HorizontalAlignment.Center;limit.Margin=new Thickness(0,9,0,0);stack.Children.Add(limit);
        }
        wave=new Canvas{Width=696,Height=120};
        for(int i=0;i<6;i++)wave.Children.Add(new System.Windows.Shapes.Polyline{Stroke=purple,Opacity=dark?.12+.05*i:.08+.045*i,StrokeThickness=1.4});
        TraceWave(0,40);
        var graph=new Viewbox{Child=wave,Stretch=Stretch.Fill,Height=120,VerticalAlignment=VerticalAlignment.Top,Margin=new Thickness(0,10,0,0),IsHitTestVisible=false};
        var layers=new Grid();layers.Children.Add(graph);layers.Children.Add(stack);
        content.Children.Add(new Border{CornerRadius=new CornerRadius(24),BorderBrush=divider,BorderThickness=new Thickness(1),Margin=new Thickness(0,8,0,12),Child=layers,
            Background=new LinearGradientBrush(dark?Color.FromRgb(45,38,72):Color.FromRgb(231,225,250),dark?Color.FromRgb(29,29,33):Colors.White,90)});
    }
}
