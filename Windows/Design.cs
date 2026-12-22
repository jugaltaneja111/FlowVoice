using System;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Automation;
using Microsoft.Win32;

namespace FlowVoice;
sealed partial class Program {
    readonly Border surface=new();
    bool dark;
    Brush ink=>Paint(dark?"#F5F4FD":"#19192D");
    Brush muted=>Paint(dark?"#B7B8CE":"#606279");
    Brush purple=>Paint(dark?"#C4B9FF":"#513CC9");
    Brush panelFill=>Paint(dark?"#222231":"#F7F8FC");
    Brush divider=>Paint(dark?"#363648":"#E8E9F1");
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
        main.Background=Paint(dark?"#191924":"#F0F2FA");
        surface.Background=Paint(dark?"#15151F":"#FFFFFF");
        surface.BorderBrush=divider;surface.BorderThickness=new Thickness(1,0,0,0);
        main.Foreground=ink;
    }
    string settingsTab="Speech";
    void Preferences(){
        var tabs=new WrapPanel{Margin=new Thickness(0,8,0,12)};
        foreach(string name in new[]{"Speech","Shortcuts","Privacy","Appearance","Account"}){
            var button=Btn(name,()=>{settingsTab=name;Render();},name==settingsTab);
            button.Padding=new Thickness(12,9,12,9);tabs.Children.Add(button);
        }
        content.Children.Add(tabs);
        if(settingsTab=="Account"){
            CloudPanel();
            content.Children.Add(Text("Without sync, your history and notes stay on this PC only. Recordings are never uploaded to your account.",14,muted));return;
        }
        if(settingsTab=="Appearance"){
            var themes=new StackPanel();
            themes.Children.Add(Text("Appearance",19,ink,true));
            var row=Row();
            foreach(var name in new[]{"System","Light","Dark"})row.Children.Add(Btn(name,()=>{store.Put("appearance",name);Render();},theme==name));
            themes.Children.Add(row);content.Children.Add(Card(themes));return;
        }
        if(settingsTab=="Speech"){
            if(busy || mic!=null){content.Children.Add(Text("Finish recording or processing before changing engines.",15,muted));return;}
            content.Children.Add(Text("Save changes before leaving this section.",13,muted));
            var save=Providers();
            var action=Btn("Save speech settings",()=>{
                if(busy || mic!=null)return;
                if(save()){Inference.Stop();Open("Home");}
            },true);
            action.IsEnabled=!benchmarking;content.Children.Add(action);return;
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
                points.Add(new Point(i*2,40+Math.Sin(x*Math.PI)*amplitude*(.45+.065*n)*Math.Sin(x*14+t+n*.28)));
            }
            ((System.Windows.Shapes.Polyline)wave.Children[n]).Points=points;
        }
    }
    void Hero(bool notes,bool scratch){
        var hero=new DockPanel{LastChildFill=true,Margin=new Thickness(4,10,4,10)};
        var icon=Btn(Waiting?"\uE768":busy?"\uE895":mic!=null?"\uE71A":"\uE720",()=>{if(Waiting)SubmitClip();else Toggle(notes,scratch:scratch);},true);
        icon.FontFamily=new FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets");
        icon.FontSize=26;icon.Width=icon.Height=66;icon.Padding=new Thickness(0);
        icon.IsEnabled=!busy;icon.VerticalAlignment=VerticalAlignment.Center;
        icon.Background=new LinearGradientBrush(Color.FromRgb(130,97,252),Color.FromRgb(71,44,201),65);
        string title=Waiting?"Transcribe recording":busy?phase:mic!=null?"Finish recording":notes?"Record meeting":scratch?"Record voice note":holdMode?"Hold to dictate":"Press to dictate";
        AutomationProperties.SetName(icon,title);icon.ToolTip=title;
        hero.Children.Add(icon);
        if(Waiting){
            var discard=Btn("Discard",Discard);discard.VerticalAlignment=VerticalAlignment.Center;
            DockPanel.SetDock(discard,Dock.Right);hero.Children.Add(discard);
        }else{
            wave=new Canvas{Width=232,Height=80};
            for(int i=0;i<7;i++)wave.Children.Add(new System.Windows.Shapes.Polyline{Stroke=purple,Opacity=.26+.09*i,StrokeThickness=1.25});
            TraceWave(0,24);
            var graph=new Viewbox{Child=wave,Stretch=Stretch.Uniform,Width=200,MaxHeight=84};
            graph.IsHitTestVisible=false;DockPanel.SetDock(graph,Dock.Right);hero.Children.Add(graph);
        }
        var detail=new StackPanel{VerticalAlignment=VerticalAlignment.Center,Margin=new Thickness(12,0,0,0)};
        detail.Children.Add(Text(title,21,ink,true));
        if(!Waiting && !busy && mic==null && !notes && !scratch && activeId!=0){
            var caps=new WrapPanel();
            foreach(var key in hotkey.Split('+'))caps.Children.Add(new Border{Background=panelFill,CornerRadius=new CornerRadius(6),
                BorderBrush=divider,BorderThickness=new Thickness(1),Margin=new Thickness(4,2,0,0),Child=Text(key.Trim(),13,ink,true)});
            detail.Children.Add(caps);
        }else detail.Children.Add(Text(Waiting?notice:busy?"Processing your recording…":mic!=null?"Listening · click to finish":notes?Sources+" · get consent first":scratch?"Saves directly to Scratchpad":"Choose a shortcut in Settings",14,muted));
        hero.Children.Add(detail);
        var card=Card(hero);card.Margin=new Thickness(0,18,0,8);
        card.Background=new LinearGradientBrush(dark?Color.FromRgb(47,40,83):Color.FromRgb(231,229,255),dark?Color.FromRgb(34,35,57):Color.FromRgb(246,247,255),15);
        content.Children.Add(card);
        content.Children.Add(Text(((mic!=null || busy || Waiting?note:notes)?"2 hours":"10 minutes")+" max  ·  Stops for review at the limit",12,muted));
    }
}