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
    readonly Border surface=new(){CornerRadius=new CornerRadius(18),BorderThickness=new Thickness(1),Margin=new Thickness(0,6,10,10)},actions=new(){CornerRadius=new CornerRadius(0,0,17,17)},
        subnav=new(){Width=172,BorderThickness=new Thickness(0,0,1,0)};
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
        main.Background=pageFill;surface.Background=panelFill;surface.BorderBrush=divider;
        actions.Background=panelFill;actions.BorderBrush=divider;actions.BorderThickness=new Thickness(0,1,0,0);
        main.Foreground=ink;TitleBar(main);
    }
    void Title(string title,string note="",FrameworkElement? side=null,string accent=""){
        var row=new DockPanel{Margin=new Thickness(0,0,0,6)};
        if(side!=null){side.VerticalAlignment=VerticalAlignment.Center;DockPanel.SetDock(side,Dock.Right);row.Children.Add(side);}
        var words=new StackPanel();
        var head=Text(title,30,ink,true);head.Margin=new Thickness(4,0,4,2);head.FontFamily=new FontFamily("Segoe UI Variable Display, Segoe UI");words.Children.Add(head);
        if(accent!="")head.Inlines.Add(new System.Windows.Documents.Run(accent){FontFamily=new FontFamily("Georgia"),FontStyle=FontStyles.Italic,FontWeight=FontWeights.Normal,Foreground=purple});
        if(note!=""){var more=Text(note,14,muted);more.Margin=new Thickness(5,0,12,4);words.Children.Add(more);}
        row.Children.Add(words);content.Children.Add(row);
    }
    void Actions(params Button[] buttons){
        var row=new StackPanel{Orientation=Orientation.Horizontal,HorizontalAlignment=HorizontalAlignment.Right};
        foreach(var b in buttons)row.Children.Add(b);
        actions.Child=row;actions.Padding=new Thickness(36,9,36,9);actions.Visibility=Visibility.Visible;
    }
    string settingsTab="Speech";
    static readonly (string Name,string Icon)[] sections=[("General","\uE713"),("Speech","\uE720"),("Shortcuts","\uE765"),("Privacy","\uE72E"),("Account","\uE77B")];
    // The list of settings pages, beside the page itself.
    void SettingsMenu(){
        var list=new StackPanel{Margin=new Thickness(12,24,12,12)};
        var head=Text("Settings",17,ink,true);head.Margin=new Thickness(11,0,0,12);list.Children.Add(head);
        foreach(var (name,icon) in sections){
            bool on=name==settingsTab;
            var b=Btn("",()=>{if(on)return;settingsTab=name;view.ScrollToTop();Render();});
            var row=Row();var mark=Glyph(icon,on?purple:muted,15);mark.Width=20;row.Children.Add(mark);
            row.Children.Add(new TextBlock{Text=name,FontSize=14,Foreground=on?purple:ink,FontWeight=on?FontWeights.SemiBold:FontWeights.Normal,Margin=new Thickness(10,0,0,1)});
            b.Content=row;b.HorizontalAlignment=HorizontalAlignment.Stretch;b.HorizontalContentAlignment=HorizontalAlignment.Left;b.Padding=new Thickness(11,8,11,8);
            b.Background=on?tint:Brushes.Transparent;b.Margin=new Thickness(0,1,0,1);AutomationProperties.SetName(b,on?name+", selected":name);list.Children.Add(b);
        }
        var version=Text("Version "+typeof(Program).Assembly.GetName().Version!.ToString(3),12,muted);version.Margin=new Thickness(11,14,0,0);list.Children.Add(version);
        subnav.Child=list;subnav.BorderBrush=divider;subnav.Visibility=Visibility.Visible;
    }
    void Preferences(){
        if(settingsTab=="General"){General();return;}
        if(settingsTab=="Account"){
            CloudPanel();
            CalendarSettings();
            content.Children.Add(Text("Without sync, your history and notes stay on this PC only. Recordings are never uploaded to your account.",13,muted));return;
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
    // The banner uses the colours of the FlowVoice website, in light and dark mode.
    void Hero(bool notes,bool scratch){
        string title=Waiting?"Transcribe recording":busy?phase:mic!=null?"Listening…":notes?"Record a meeting":scratch?"Record a voice note":holdMode?"Hold to dictate":"Press to dictate";
        string glyph=Waiting?"\uE768":busy?"\uE895":mic!=null?"\uE71A":"\uE720";
        var button=Btn("",()=>{if(Waiting)SubmitClip();else Toggle(notes,scratch:scratch);},true);
        button.Content=Glyph(glyph,Paint("#2A1E6B"),29);button.Width=button.Height=78;button.Tag=new CornerRadius(39);button.Padding=new Thickness(0);button.Margin=new Thickness(0);
        button.HorizontalAlignment=HorizontalAlignment.Center;button.VerticalAlignment=VerticalAlignment.Center;button.IsEnabled=!busy;button.Background=Brushes.White;
        AutomationProperties.SetName(button,title);button.ToolTip=title;
        var ring=new Border{Width=106,Height=106,CornerRadius=new CornerRadius(53),Background=Paint("#30FFFFFF"),Child=button,Margin=new Thickness(20,0,34,0),VerticalAlignment=VerticalAlignment.Center};

        var soft=Paint("#D5CFF5");
        var stack=new StackPanel{Margin=new Thickness(30,26,10,26),VerticalAlignment=VerticalAlignment.Center};
        var name=Text(title,30,Brushes.White,true);name.FontFamily=new FontFamily("Segoe UI Variable Display, Segoe UI");name.Margin=new Thickness(0);stack.Children.Add(name);
        if(!Waiting && !busy && mic==null && !notes && !scratch && activeId!=0){
            var caps=Row();caps.Margin=new Thickness(0,12,0,0);
            foreach(var key in hotkey.Split('+'))caps.Children.Add(new Border{Background=Paint("#26FFFFFF"),CornerRadius=new CornerRadius(7),BorderBrush=Paint("#4DFFFFFF"),BorderThickness=new Thickness(1,1,1,2),
                Margin=new Thickness(0,0,6,0),Padding=new Thickness(10,3,10,4),Child=new TextBlock{Text=key.Trim(),FontSize=13,FontWeight=FontWeights.SemiBold,Foreground=Brushes.White}});
            stack.Children.Add(caps);
        }else{
            var hint=Text(Waiting?notice:busy?"Processing your recording…":mic!=null?"Click to finish":notes?Sources+". Get everyone's consent first.":scratch?"Saves straight to Scratchpad":"Choose a shortcut in Settings",14.5,soft);
            hint.Margin=new Thickness(0,7,0,0);stack.Children.Add(hint);
        }
        if(Waiting){var discard=Btn("Discard",Discard);discard.Background=Paint("#26FFFFFF");discard.Foreground=Brushes.White;discard.HorizontalAlignment=HorizontalAlignment.Left;discard.Margin=new Thickness(0,12,0,0);stack.Children.Add(discard);}
        else{
            var limit=Text((notes?"Up to 2 hours":"Up to 10 minutes")+" at a time",12.5,soft);limit.Margin=new Thickness(0,12,0,0);stack.Children.Add(limit);
        }
        wave=new Canvas{Width=696,Height=120};
        var line=new LinearGradientBrush(new GradientStopCollection{new(Color.FromRgb(0x56,0xAA,0xFF),0),new(Color.FromRgb(0xDE,0xD4,0xFF),.5),new(Color.FromRgb(0xC9,0x7B,0xFF),1)},0);
        for(int i=0;i<9;i++)wave.Children.Add(new System.Windows.Shapes.Polyline{Stroke=line,Opacity=.2+.07*i,StrokeThickness=1.3});
        TraceWave(0,40);
        // The lines fade out behind the words.
        var graph=new Viewbox{Child=wave,Stretch=Stretch.Fill,IsHitTestVisible=false,OpacityMask=new LinearGradientBrush(new GradientStopCollection{new(Colors.Transparent,.18),new(Colors.Black,.62)},0)};
        var words=new DockPanel();DockPanel.SetDock(ring,Dock.Right);words.Children.Add(ring);words.Children.Add(stack);
        var layers=new Grid{MinHeight=186};
        layers.Children.Add(new Border{CornerRadius=new CornerRadius(22),Background=new LinearGradientBrush(new GradientStopCollection{new(Color.FromRgb(0x1A,0x16,0x3F),0),new(Color.FromRgb(0x2E,0x23,0x78),.55),new(Color.FromRgb(0x6A,0x46,0xD8),1)},new Point(0,0),new Point(1,1))});
        layers.Children.Add(new Border{CornerRadius=new CornerRadius(22),Background=new RadialGradientBrush(Color.FromArgb(150,0xB9,0x8A,0xFF),Color.FromArgb(0,0xB9,0x8A,0xFF)){Center=new Point(.88,1),GradientOrigin=new Point(.88,1),RadiusX=.42,RadiusY=1.1}});
        layers.Children.Add(graph);layers.Children.Add(words);
        content.Children.Add(new Border{Margin=new Thickness(0,8,0,14),Child=layers});
    }
}
