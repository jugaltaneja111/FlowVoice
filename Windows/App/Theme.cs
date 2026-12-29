using System;
using System.Linq;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Markup;
using System.Windows.Media;

namespace FlowVoice;
// The look shared by every page: colours, controls and the small building blocks pages are made of.
sealed partial class Program {
    // Colours follow the iPhone app: a soft grey page, white cards and one indigo accent.
    Brush ink=>Paint(dark?"#F5F5F7":"#1C1C1E");
    Brush muted=>Paint(dark?"#A3A3AD":"#66666F");
    Brush purple=>Paint(dark?"#BDADFF":"#593BC7");
    Brush accentFill=>Paint(dark?"#6E52E0":"#593BC7");
    Brush tint=>Paint(dark?"#2B2640":"#EAE5F9");
    Brush pageFill=>Paint(dark?"#0B0B0E":"#EFEDF6");
    Brush panelFill=>Paint(dark?"#17171B":"#FFFFFF");
    Brush cardFill=>Paint(dark?"#1F1F25":"#FBFAFE");
    Brush hoverFill=>Paint(dark?"#212127":"#F6F4FC");
    Brush fieldFill=>Paint(dark?"#2A2A30":"#F4F4F8");
    Brush divider=>Paint(dark?"#2D2D35":"#E8E5F0");
    Brush danger=>Paint(dark?"#FF8A8A":"#C4314B");

    const string Space="xmlns=\"http://schemas.microsoft.com/winfx/2006/xaml/presentation\" xmlns:x=\"http://schemas.microsoft.com/winfx/2006/xaml\"";
    static readonly Lazy<ControlTemplate> buttonFace=new(()=>(ControlTemplate)XamlReader.Parse($$"""
        <ControlTemplate {{Space}} TargetType="Button">
          <Grid x:Name="all">
            <Border Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}"
                    CornerRadius="{Binding Tag,RelativeSource={RelativeSource TemplatedParent} }" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="{TemplateBinding HorizontalContentAlignment}" VerticalAlignment="Center"/>
            </Border>
            <Border x:Name="shade" Background="#7A6FB0" Opacity="0" IsHitTestVisible="False" CornerRadius="{Binding Tag,RelativeSource={RelativeSource TemplatedParent} }"/>
          </Grid>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="shade" Property="Opacity" Value=".12"/></Trigger>
            <Trigger Property="IsPressed" Value="True"><Setter TargetName="shade" Property="Opacity" Value=".26"/></Trigger>
            <Trigger Property="IsEnabled" Value="False"><Setter TargetName="all" Property="Opacity" Value=".42"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
        """));
    static readonly Lazy<Style> focusRing=new(()=>(Style)XamlReader.Parse($$"""
        <Style {{Space}}><Setter Property="Control.Template"><Setter.Value><ControlTemplate>
          <Rectangle Margin="-3" Stroke="#8C72F0" StrokeThickness="2" RadiusX="12" RadiusY="12"/>
        </ControlTemplate></Setter.Value></Setter></Style>
        """));

    void Controls(){
        string Hex(Brush b)=>((SolidColorBrush)b).Color.ToString();
        string xaml=$$"""
        <ResourceDictionary {{Space}}>
          <Style TargetType="CheckBox">
            <Setter Property="Foreground" Value="{{Hex(ink)}}"/><Setter Property="FontSize" Value="14"/><Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CheckBox">
              <StackPanel x:Name="all" Orientation="Horizontal" Background="Transparent">
                <Border x:Name="track" Width="44" Height="26" CornerRadius="13" Background="{{(dark?"#45454E":"#D5D5DD")}}">
                  <Border x:Name="knob" Width="20" Height="20" Margin="3" CornerRadius="10" Background="White" HorizontalAlignment="Left"/>
                </Border>
                <ContentPresenter x:Name="label" Margin="11,0,0,0" VerticalAlignment="Center"/>
              </StackPanel>
              <ControlTemplate.Triggers>
                <Trigger Property="HasContent" Value="False"><Setter TargetName="label" Property="Visibility" Value="Collapsed"/></Trigger>
                <Trigger Property="IsChecked" Value="True"><Setter TargetName="track" Property="Background" Value="{{Hex(accentFill)}}"/><Setter TargetName="knob" Property="HorizontalAlignment" Value="Right"/></Trigger>
                <Trigger Property="IsEnabled" Value="False"><Setter TargetName="all" Property="Opacity" Value=".45"/></Trigger>
              </ControlTemplate.Triggers>
            </ControlTemplate></Setter.Value></Setter>
          </Style>
          {{Field("TextBox")}}
          {{Field("PasswordBox")}}
        </ResourceDictionary>
        """;
        string Field(string type)=>$$"""
          <Style TargetType="{{type}}">
            <Setter Property="Foreground" Value="{{Hex(ink)}}"/><Setter Property="CaretBrush" Value="{{Hex(ink)}}"/><Setter Property="SelectionBrush" Value="#8C72F0"/>
            <Setter Property="Background" Value="{{Hex(fieldFill)}}"/><Setter Property="BorderBrush" Value="{{Hex(divider)}}"/><Setter Property="BorderThickness" Value="1"/>
            <Setter Property="FontSize" Value="14"/><Setter Property="Padding" Value="9,8"/>
            <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="{{type}}">
              <Border x:Name="edge" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="9">
                <ScrollViewer x:Name="PART_ContentHost" Focusable="False"/>
              </Border>
              <ControlTemplate.Triggers>
                <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="edge" Property="BorderBrush" Value="{{Hex(purple)}}"/></Trigger>
                <Trigger Property="IsEnabled" Value="False"><Setter TargetName="edge" Property="Opacity" Value=".55"/></Trigger>
              </ControlTemplate.Triggers>
            </ControlTemplate></Setter.Value></Setter>
          </Style>
        """;
        var styles=(ResourceDictionary)XamlReader.Parse(xaml);
        foreach(var key in styles.Keys)Resources[key]=styles[key];
        // The built-in menus and lists use the same accent instead of the Windows one.
        foreach(string key in new[]{"AccentFillColorDefaultBrush","AccentFillColorSecondaryBrush","AccentFillColorTertiaryBrush"})Resources[key]=accentFill;
        foreach(string key in new[]{"AccentTextFillColorPrimaryBrush","AccentTextFillColorSecondaryBrush"})Resources[key]=purple;
        foreach(string key in new[]{"SliderThumbBackground","SliderThumbBackgroundPointerOver","SliderThumbBackgroundPressed","SliderTrackValueFill","SliderTrackValueFillPointerOver","SliderTrackValueFillPressed"})Resources[key]=accentFill;
        Resources["ControlCornerRadius"]=new CornerRadius(9);
    }

    // A scroll area with a thin bar over the page edge. Set directly, because a style for scroll areas is not picked up here.
    static readonly Lazy<ControlTemplate> slimFace=new(()=>(ControlTemplate)XamlReader.Parse($$"""
        <ControlTemplate {{Space}} TargetType="ScrollViewer">
          <Grid Background="{TemplateBinding Background}">
            <ScrollContentPresenter x:Name="PART_ScrollContentPresenter" Margin="{TemplateBinding Padding}" CanContentScroll="{TemplateBinding CanContentScroll}"/>
            <ScrollBar x:Name="PART_VerticalScrollBar" HorizontalAlignment="Right" Width="10" MinWidth="10" Cursor="Arrow" Visibility="{TemplateBinding ComputedVerticalScrollBarVisibility}"
                Maximum="{TemplateBinding ScrollableHeight}" ViewportSize="{TemplateBinding ViewportHeight}" Value="{Binding VerticalOffset,Mode=OneWay,RelativeSource={RelativeSource TemplatedParent} }">
              <ScrollBar.Template><ControlTemplate TargetType="ScrollBar">
                <Grid Background="Transparent"><Track x:Name="PART_Track" IsDirectionReversed="True">
                  <Track.DecreaseRepeatButton><RepeatButton Command="ScrollBar.PageUpCommand" Opacity="0" Focusable="False" IsTabStop="False"/></Track.DecreaseRepeatButton>
                  <Track.IncreaseRepeatButton><RepeatButton Command="ScrollBar.PageDownCommand" Opacity="0" Focusable="False" IsTabStop="False"/></Track.IncreaseRepeatButton>
                  <Track.Thumb><Thumb MinHeight="36"><Thumb.Template><ControlTemplate TargetType="Thumb">
                    <Border Background="Transparent"><Border x:Name="grip" Background="#8C8C9A" Opacity=".5" CornerRadius="3" Margin="2,2"/></Border>
                    <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="grip" Property="Opacity" Value=".9"/></Trigger></ControlTemplate.Triggers>
                  </ControlTemplate></Thumb.Template></Thumb></Track.Thumb>
                </Track></Grid>
              </ControlTemplate></ScrollBar.Template>
            </ScrollBar>
          </Grid>
        </ControlTemplate>
        """));
    static ScrollViewer Slim(ScrollViewer area){
        area.Template=slimFace.Value;
        area.VerticalScrollBarVisibility=ScrollBarVisibility.Auto;area.HorizontalScrollBarVisibility=ScrollBarVisibility.Disabled;return area;
    }

    [DllImport("dwmapi.dll")] static extern int DwmSetWindowAttribute(nint window,int name,ref int value,int size);
    // Windows 11 can colour the title bar. Older versions ignore this.
    void TitleBar(Window window){
        nint id=new WindowInteropHelper(window).Handle;
        if(id==0)return;
        var c=((SolidColorBrush)pageFill).Color;int fill=c.R|c.G<<8|c.B<<16;
        try{_=DwmSetWindowAttribute(id,35,ref fill,4);_=DwmSetWindowAttribute(id,34,ref fill,4);}catch{}
    }

    static readonly FontFamily icons=new("Segoe Fluent Icons, Segoe MDL2 Assets");
    TextBlock Glyph(string code,Brush color,double size=16)=>new(){Text=code,FontFamily=icons,FontSize=size,Foreground=color,
        VerticalAlignment=VerticalAlignment.Center,HorizontalAlignment=HorizontalAlignment.Center};
    Border Card(UIElement child)=>new(){Background=cardFill,BorderBrush=divider,BorderThickness=new Thickness(1),CornerRadius=new CornerRadius(16),
        Child=child,Padding=new Thickness(14),Margin=new Thickness(0,4,0,12)};
    TextBlock Small(string text)=>Text(text,13,muted,true);
    Border Hairline()=>new(){Height=1,Background=divider,Margin=new Thickness(14,0,14,0),SnapsToDevicePixels=true};
    Border Chip(string text,Brush back,Brush fore)=>new(){Background=back,CornerRadius=new CornerRadius(8),Padding=new Thickness(8,2,8,3),
        Margin=new Thickness(4,0,2,0),VerticalAlignment=VerticalAlignment.Center,
        Child=new TextBlock{Text=text,FontSize=12,FontWeight=FontWeights.SemiBold,Foreground=fore}};
    Button IconButton(string code,string label,Action action,Brush? color=null){
        var b=Btn("",action);b.Content=Glyph(code,color??muted,15);b.Background=Brushes.Transparent;
        b.Width=b.Height=34;b.Padding=new Thickness(0);b.Margin=new Thickness(1);b.ToolTip=label;b.VerticalAlignment=VerticalAlignment.Top;
        AutomationProperties.SetName(b,label);return b;
    }
    // One choice out of a few, shown side by side.
    FrameworkElement Segments(string[] names,string value,Action<string> pick){
        var row=Row();
        foreach(string name in names){
            bool on=name==value;
            var b=Btn(name,()=>{if(!on)pick(name);});
            b.Background=on?dark?Paint("#45454F"):Brushes.White:Brushes.Transparent;b.Foreground=on?ink:muted;b.Tag=new CornerRadius(8);
            b.Margin=new Thickness(0);b.Padding=new Thickness(14,6,14,7);b.FontSize=13.5;
            AutomationProperties.SetName(b,on?name+", selected":name);row.Children.Add(b);
        }
        return new Border{Background=Paint(dark?"#232329":"#E5E5EC"),CornerRadius=new CornerRadius(10),Padding=new Thickness(3),Child=row,
            HorizontalAlignment=HorizontalAlignment.Left,VerticalAlignment=VerticalAlignment.Center};
    }
    // A titled group of settings. Rows are added with Line.
    StackPanel Section(string title,string note=""){
        var head=Small(title);head.Margin=new Thickness(6,16,6,4);content.Children.Add(head);
        var panel=new StackPanel();var card=Card(panel);card.Padding=new Thickness(0,3,0,3);card.Margin=new Thickness(0,2,0,4);content.Children.Add(card);
        if(note!=""){var foot=Text(note,12.5,muted);foot.Margin=new Thickness(6,3,6,4);content.Children.Add(foot);}
        return panel;
    }
    T Line<T>(Panel panel,string label,string hint,T control,bool below=false) where T:FrameworkElement{
        if(panel.Children.Count>0)panel.Children.Add(Hairline());
        var words=new StackPanel{VerticalAlignment=VerticalAlignment.Center};
        var name=Text(label,14.5,ink);name.Margin=new Thickness(0);words.Children.Add(name);
        if(hint!=""){var more=Text(hint,12.5,muted);more.Margin=new Thickness(0,3,0,0);words.Children.Add(more);}
        control.VerticalAlignment=VerticalAlignment.Center;control.Margin=below?new Thickness(0,8,0,2):new Thickness(18,0,0,0);
        if(control is Control)AutomationProperties.SetName(control,label);
        var row=new DockPanel{Margin=new Thickness(16,11,16,11)};
        DockPanel.SetDock(control,below?Dock.Bottom:Dock.Right);row.Children.Add(control);row.Children.Add(words);
        panel.Children.Add(row);return control;
    }
    CheckBox Switch(Panel panel,string label,string hint,bool value)=>Line(panel,label,hint,new CheckBox{IsChecked=value});

    // Questions and messages in the app's own style. Escape always means no.
    bool Ask(string title,string message,string yes,bool risky=false,string no="Cancel",UIElement? extra=null){
        bool answer=false;
        var body=new StackPanel{Margin=new Thickness(24,20,20,18)};
        var head=Text(title,18,ink,true);head.Margin=new Thickness(0,0,4,6);body.Children.Add(head);
        var words=Text(message,14,muted);words.Margin=new Thickness(0,0,4,18);words.LineHeight=20;body.Children.Add(words);
        if(extra!=null)body.Children.Add(extra);
        // The floating bar can ask while another app is in front. Then the question opens in front of that app.
        var owner=Windows.Cast<Window>().FirstOrDefault(x=>x.IsActive && x.IsVisible && x!=bar);bool owned=owner!=null;nint before=Desktop.GetForegroundWindow();
        var w=new Window{Title="FlowVoice",WindowStyle=WindowStyle.None,AllowsTransparency=true,Background=Brushes.Transparent,ResizeMode=ResizeMode.NoResize,
            SizeToContent=SizeToContent.Height,Width=470,ShowInTaskbar=!owned,Topmost=!owned,FontFamily=main.FontFamily,
            WindowStartupLocation=owned?WindowStartupLocation.CenterOwner:WindowStartupLocation.CenterScreen};
        if(owned)w.Owner=owner;else w.ContentRendered+=(_,_)=>w.Activate();
        var buttons=new StackPanel{Orientation=Orientation.Horizontal,HorizontalAlignment=HorizontalAlignment.Right};
        if(no!=""){var back=Btn(no,()=>w.Close());back.IsCancel=true;buttons.Children.Add(back);}
        var go=Btn(yes,()=>{answer=true;w.Close();},true);go.IsDefault=!risky;go.IsCancel=no=="";
        if(risky)go.Background=Paint("#C4314B");
        buttons.Children.Add(go);body.Children.Add(buttons);
        w.Content=new Border{Background=panelFill,BorderBrush=divider,BorderThickness=new Thickness(1),CornerRadius=new CornerRadius(18),Margin=new Thickness(20),Child=body,
            Effect=new System.Windows.Media.Effects.DropShadowEffect{BlurRadius=24,ShadowDepth=5,Opacity=.28}};
        w.ShowDialog();
        if(!owned)Desktop.Return(before);
        return answer;
    }
    void Tell(string message)=>Ask("FlowVoice",message,"OK",no:"");
}
