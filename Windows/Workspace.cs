using System;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Automation;

namespace FlowVoice;
sealed partial class Program {
    string query="";
    Border Card(UIElement child,string fill="#F7F7FB")=>new(){
        BorderBrush=Paint("#E9E8F2"),BorderThickness=new Thickness(1),Background=Paint(fill),CornerRadius=new CornerRadius(16),Child=child,Padding=new Thickness(14),
        Margin=new Thickness(0,6,0,10)};
    TextBlock Small(string text)=>Text(text,11,muted,true);
    TextBlock Glyph(string code,Brush color,int size=16) {
        var icon=Text(code,size,color);icon.FontFamily=new FontFamily("Segoe MDL2 Assets");return icon;
    }
    void Nav(string title,string code,Action click) {
        var active=page==title;
        var b=Btn(title,click);
        var row=Row();
        row.Children.Add(Glyph(code,active?purple:muted));
        row.Children.Add(Text(title,14,active?purple:ink,active));
        row.Width=147;b.Content=row;b.Padding=new Thickness(6);
        b.Background=active?Paint("#E7E3FF"):Brushes.Transparent;
        b.Margin=new Thickness(0,1,14,1);
        AutomationProperties.SetName(b,title);nav.Children.Add(b);
    }
    void Render() {
        content.MaxWidth=page=="Settings"?780:1060;capturing=false;nav.Children.Clear();content.Children.Clear();
        if(!SignedIn){
            content.MaxWidth=510;content.Children.Add(new Border{Height=86});
            content.Children.Add(Text("FlowVoice",34,ink,true));
            content.Children.Add(Text("Sign in to open your workspace",20,ink,true));
            content.Children.Add(Text("The first account you use on this PC will be linked to its existing local data. Use the same account each time.",14,muted));
            CloudPanel();
            content.Children.Add(Btn("Quit",Quit));return;
        }
        var brand=Row();brand.Margin=new Thickness(5,10,0,27);
        brand.Children.Add(new Border{Width=37,Height=37,CornerRadius=new CornerRadius(10),Background=new ImageBrush(main.Icon)});
        brand.Children.Add(Text("FlowVoice",21,ink,true));nav.Children.Add(brand);
        nav.Children.Add(Small("WORKSPACE"));
        Nav("Home","\uE80F",()=>Open("Home"));
        Nav("Scratchpad","\uE70F",()=>Open("Scratchpad"));
        Nav("Notetaker","\uE70B",()=>Open("Notetaker"));
        nav.Children.Add(new Border{Height=22});
        nav.Children.Add(Small("PERSONALISE"));
        Nav("Dictionary","\uE736",()=>Open("Dictionary"));
        Nav("Snippets","\uE8C8",()=>Open("Snippets"));
        Nav("Style","\uE8D2",()=>Open("Style"));
        nav.Children.Add(new Border{Height=22});
        Nav("Settings","\uE713",()=>Open("Settings"));
        Nav("Quit","\uE7E8",Quit);
        nav.Children.Add(Text("Windows   /   0.4.0",12,muted));
        if(page is "Home" or "Notetaker" or "Scratchpad"){History(page=="Notetaker");return;}
        content.Children.Add(Text(page,29,ink,true));
        if(page=="Settings"){Settings();return;}
        if(page is "Dictionary" or "Snippets"){Rules(page);return;}
        var options=new StackPanel();
        var modes=new ComboBox{ItemsSource=Core.Modes,SelectedItem=store.Get("mode","Natural"),Margin=new Thickness(6),Padding=new Thickness(8)};
        if(page=="Style") {options.Children.Add(Small("DEFAULT WRITING STYLE"));options.Children.Add(modes);}
        var help=page switch {
            "Dictionary"=>("Correct names and terms","flow voice=FlowVoice"),
            "Snippets"=>("Expand a spoken phrase","sign off=Kind regards"),
            _=>("Override by application","OUTLOOK=Email")
        };
        options.Children.Add(Text(help.Item1,18,ink,true));
        options.Children.Add(Text("One rule per line. For example, "+help.Item2,14,muted));
        var box=new TextBox{Text=store.Get(page),AcceptsReturn=true,Height=235,FontSize=15,
            Padding=new Thickness(12),Margin=new Thickness(6),TextWrapping=TextWrapping.Wrap,BorderBrush=Paint("#DBDAE8"),
            VerticalScrollBarVisibility=ScrollBarVisibility.Auto};
        options.Children.Add(box);
        var save=Btn("Save changes",()=>{store.Put(page,box.Text);if(page=="Style")store.Put("mode",(string)modes.SelectedItem);Open("Home");},true);
        save.HorizontalAlignment=HorizontalAlignment.Left;options.Children.Add(save);
        content.Children.Add(Card(options));
    }
    void Settings() {
        CloudPanel();
        var keys=new StackPanel();keys.Children.Add(Text("Dictation shortcut",17,ink,true));
        ShortcutEditor(keys);
        var hold=new RadioButton{Content="Hold to talk",IsChecked=holdMode,Margin=new Thickness(8),FontSize=14};
        var toggle=new RadioButton{Content="Press to toggle",IsChecked=!holdMode,Margin=new Thickness(8),FontSize=14};
        var choices=Row();choices.Children.Add(hold);choices.Children.Add(toggle);
        choices.IsEnabled=mic==null && !busy;
        hold.Checked+=(_,_)=>{store.Put("hotkey-mode","hold");holdMode=true;};
        toggle.Checked+=(_,_)=>{store.Put("hotkey-mode","toggle");holdMode=false;};
        keys.Children.Add(choices);
        keys.Children.Add(Text("Saved automatically. Click the floating mic to start or finish.",13,muted));
        content.Children.Add(Card(keys,"#F6F5FF"));
        var saveProviders=Providers();
        var options=new StackPanel();
        options.Children.Add(Text("Typing and privacy",17,ink,true));
        CheckBox Option(string name,string label,string fallback) {
            var item=new CheckBox{Content=label,IsChecked=store.Get(name,fallback)=="yes",Margin=new Thickness(7),Foreground=ink,FontSize=14};
            options.Children.Add(item);return item;
        }
        var paste=Option("paste","Use paste for web editors, terminals and multiline text","yes");
        options.Children.Add(Text("Temporarily uses the clipboard. Restores plain text unless you copy something else. Switch off for direct typing only.",13,muted));
        var system=Option("system-audio","Include Windows playback in meeting notes","yes");
        options.Children.Add(Text("Records all audio on the default output. Use headphones to avoid echo. Dictation uses only the microphone.",13,muted));
        var detect=Option("detect","Suggest Notetaker for Teams, Zoom and Meet","no");
        var save=Option("save","Keep history on this PC","yes");
        content.Children.Add(Card(options));
        var button=Btn("Save settings",()=>{
            if(!saveProviders())return;
            store.Put("system-audio",system.IsChecked==true?"yes":"no");store.Put("save",save.IsChecked==true?"yes":"no");
            store.Put("paste",paste.IsChecked==true?"yes":"no");store.Put("detect",detect.IsChecked==true?"yes":"no");
            prompt="";Draw();Open("Home");},true);
        button.HorizontalAlignment=HorizontalAlignment.Left;content.Children.Add(button);
    }
    void History(bool notes) {
        bool scratch=page=="Scratchpad";
        var ids=store.Entries(scratch).Where(id=>id.EndsWith("-note")==notes).ToArray();
        var entries=ids.Select(id=>(id,date:new DateTime(long.Parse(id.Split('-')[1]),DateTimeKind.Utc).ToLocalTime(),body:store.Get(id))).ToArray();
        var today=entries.Where(x=>x.date.Date==DateTime.Today).ToArray();
        int words=today.Sum(x=>x.body.Split((char[]?)null,StringSplitOptions.RemoveEmptyEntries).Length);
        var header=new DockPanel();
        var status=Text(store.Get("key")==""?"Set up ElevenLabs":store.Get("scribe","scribe_v3")+"  ·  "+store.Get("cleanup","Local"),13,muted);
        DockPanel.SetDock(status,Dock.Right);header.Children.Add(status);
        header.Children.Add(Text(scratch?"Scratchpad":notes?"Notetaker":"Dictation",28,ink,true));
        content.Children.Add(header);
        if(scratch){
            var choices=Row();choices.Children.Add(Btn("New note",()=>EditText(null,"",true),true));
            choices.Children.Add(Text("Notes save on this PC even when history is off.",13,muted));content.Children.Add(choices);
        }
        var hero=new DockPanel{Margin=new Thickness(6)};
        if(Waiting){
            var discard=Btn("Discard",Discard);discard.VerticalAlignment=VerticalAlignment.Center;
            DockPanel.SetDock(discard,Dock.Right);hero.Children.Add(discard);
        }
        var action=Btn(Waiting?"Transcribe":busy?"Working…":mic!=null?"Finish":scratch?"Voice note":notes?"Record note":"Dictate here",()=>{if(Waiting)SubmitClip();else Toggle(notes,scratch:scratch);},true);
        action.IsEnabled=!busy;action.VerticalAlignment=VerticalAlignment.Center;
        action.Padding=new Thickness(18,13,18,13);DockPanel.SetDock(action,Dock.Right);hero.Children.Add(action);
        var copy=new StackPanel();
        copy.Children.Add(Text(Waiting?(note?"Meeting ready for review":"Unsaved recording"):mic!=null?"Listening…":busy?phase:scratch?"Quick capture":notes?Sources:activeId==0?"Choose a shortcut":hotkey,22,Brushes.White,true));
        copy.Children.Add(Text(Waiting?(note?"Protected recovery audio is on this PC.":"Transcribe before quitting to keep the text."):scratch?"Use Voice note to save here. The global shortcut still dictates.":notes?"Get consent first. Recovery audio stays on this PC until transcription or discard.":activeId==0?"Open Settings to record a new shortcut.":holdMode?"Hold while speaking. Release to insert.":"Press to start. Press again to insert.",14,Paint("#D9D5FF")));
        copy.Children.Add(Text(((mic!=null || Waiting || busy?note:notes)?"2 hours":"10 minutes")+" max  ·  Stops for review at the limit",12,Paint("#CBC8EF")));
        hero.Children.Add(copy);
        var heroCard=Card(hero);
        heroCard.Background=new LinearGradientBrush(Color.FromRgb(29,26,62),notes?Color.FromRgb(20,103,111):Color.FromRgb(68,54,142),18);
        content.Children.Add(heroCard);
        var stats=new System.Windows.Controls.Primitives.UniformGrid{Columns=3};
        void Stat(string label,string value){
            var stack=new StackPanel();
            stack.Children.Add(Small(label));stack.Children.Add(Text(value,19,ink,true));
            stats.Children.Add(stack);
        }
        Stat("WORDS TODAY",words.ToString("N0"));Stat(notes || scratch?"NOTES TODAY":"DICTATIONS TODAY",today.Length.ToString());
        Stat("DEFAULT STYLE",store.Get("mode","Natural"));content.Children.Add(Card(stats));
        if(!scratch && last!="" && lastWasNote==notes && !entries.Any(x=>x.body==last)){
            var recent=new StackPanel();recent.Children.Add(Small("LATEST   /   NOT SAVED"));
            recent.Children.Add(Text(last,15,ink));recent.Children.Add(Btn("Copy",()=>Copy(last)));
            content.Children.Add(Card(recent));
        }
        var tools=new DockPanel{Margin=new Thickness(0,8,0,5)};
        var search=new TextBox{Width=190,Text=query,Padding=new Thickness(6),BorderThickness=new Thickness(0),
            Background=Brushes.Transparent,FontSize=14,ToolTip="Search history"};
        AutomationProperties.SetName(search,"Search history");
        var searchRow=Row();searchRow.Children.Add(Glyph("\uE721",muted,14));searchRow.Children.Add(search);
        var field=new Border{Background=Paint("#F3F3F8"),CornerRadius=new CornerRadius(10),Child=searchRow};
        DockPanel.SetDock(field,Dock.Right);tools.Children.Add(field);
        tools.Children.Add(Text(scratch?"Notes":"History",19,ink,true));content.Children.Add(tools);
        var rows=new StackPanel();content.Children.Add(rows);
        void Filter(int count) {
            rows.Children.Clear();query=search.Text;
            var found=entries.Where(x=>x.body.Contains(query,StringComparison.OrdinalIgnoreCase)).ToArray();
            foreach(var day in found.Take(count).GroupBy(x=>x.date.Date)){
                rows.Children.Add(Small(day.Key==DateTime.Today?"TODAY":day.Key.ToString("ddd, d MMM yyyy").ToUpperInvariant()));
                foreach(var item in day){
                    var row=new DockPanel{Margin=new Thickness(0,8,0,8)};
                    var controls=Row();controls.VerticalAlignment=VerticalAlignment.Top;
                    if(!notes)controls.Children.Add(Btn(scratch?"Edit":"Rewrite",()=>EditText(item.id,item.body,scratch)));
                    controls.Children.Add(Btn("Copy",()=>Copy(item.body)));
                    var delete=Btn("\uE74D",()=>{
                        if(MessageBox.Show("Delete this entry?","FlowVoice",MessageBoxButton.YesNo)!=MessageBoxResult.Yes)return;
                        store.Remove(item.id);if(last==item.body)last="";Render();
                    });
                    delete.FontFamily=new FontFamily("Segoe MDL2 Assets");delete.ToolTip="Delete entry";
                    AutomationProperties.SetName(delete,"Delete entry");controls.Children.Add(delete);
                    DockPanel.SetDock(controls,Dock.Right);row.Children.Add(controls);
                    var stamp=Text(item.date.ToString("HH:mm"),13,muted);stamp.VerticalAlignment=VerticalAlignment.Top;stamp.Width=55;
                    row.Children.Add(stamp);
                    var body=Text(item.body,15,ink);body.LineHeight=23;row.Children.Add(body);
                    rows.Children.Add(row);rows.Children.Add(new Border{Height=1,Background=Paint("#ECECF3")});
                }
            }
            if(found.Length==0)rows.Children.Add(Text(query!=""?"No matching entries.":scratch?"Save your first quick note above.":store.Get("save","yes")=="yes"?"Your saved text will appear here.":"History is off in Settings.",14,muted));
            if(found.Length>count)rows.Children.Add(Btn("Show more",()=>Filter(count+30)));
        }
        search.TextChanged+=(_,_)=>Filter(30);Filter(30);
    }
}
