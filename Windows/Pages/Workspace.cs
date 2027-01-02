using System;
using System.Collections.Generic;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Automation;

namespace FlowVoice;
sealed partial class Program {
    string query="";
    void Nav(string title,string code,Action click) {
        var active=page==title || (page is "Compare" or "Languages" && title=="Models") || (page=="Meeting" && title=="Notetaker");if(title=="Home")title="Dictation";
        var b=Btn(title,click);
        var row=Row();
        var icon=Glyph(code,active?purple:muted,16);icon.Width=22;icon.TextAlignment=TextAlignment.Center;row.Children.Add(icon);
        row.Children.Add(new TextBlock{Text=title,FontSize=14,Foreground=active?purple:ink,FontWeight=active?FontWeights.SemiBold:FontWeights.Normal,Margin=new Thickness(12,0,0,1),VerticalAlignment=VerticalAlignment.Center});
        b.Content=row;b.HorizontalAlignment=HorizontalAlignment.Stretch;b.HorizontalContentAlignment=HorizontalAlignment.Left;b.Padding=new Thickness(11,9,11,9);
        b.Background=active?tint:Brushes.Transparent;b.Margin=new Thickness(0,1,0,1);
        AutomationProperties.SetName(b,title);nav.Children.Add(b);
    }
    void Footer(){
        foot.Children.Clear();
        var row=new DockPanel();
        var quit=IconButton("\uE7E8","Quit FlowVoice",Quit);quit.VerticalAlignment=VerticalAlignment.Center;DockPanel.SetDock(quit,Dock.Right);row.Children.Add(quit);
        var words=new StackPanel{Margin=new Thickness(10,0,0,0),VerticalAlignment=VerticalAlignment.Center};
        words.Children.Add(new TextBlock{Text=saved?.Name is {Length:>0} full?full:account??"Not signed in",FontSize=13,FontWeight=FontWeights.SemiBold,Foreground=ink,TextTrimming=TextTrimming.CharacterEllipsis,MaxWidth=104});
        words.Children.Add(new TextBlock{Text=saved?.Name is {Length:>0}?account:account==null?"Sign in to sync":"Your account",FontSize=11.5,Foreground=muted,TextTrimming=TextTrimming.CharacterEllipsis,MaxWidth=104});
        var line=Row();line.Children.Add(Avatar(34));line.Children.Add(words);
        var profile=Btn("",()=>{page="Settings";settingsTab="Account";Render();});
        profile.Content=line;profile.Background=Brushes.Transparent;profile.Padding=new Thickness(6,6,8,6);profile.Margin=new Thickness(0);profile.HorizontalContentAlignment=HorizontalAlignment.Left;
        profile.ToolTip=account??"Sign in to sync your devices";AutomationProperties.SetName(profile,"Account");
        row.Children.Add(profile);foot.Children.Add(row);
    }
    Border SearchField(TextBox box,string hint){
        box.Background=Brushes.Transparent;box.BorderThickness=new Thickness(0);box.Padding=new Thickness(0,7,8,8);AutomationProperties.SetName(box,hint);
        var note=new TextBlock{Text=hint,FontSize=14,Foreground=muted,IsHitTestVisible=false,VerticalAlignment=VerticalAlignment.Center,Margin=new Thickness(2,0,0,1)};
        void Show()=>note.Visibility=box.Text==""?Visibility.Visible:Visibility.Collapsed;
        box.TextChanged+=(_,_)=>Show();Show();
        var layers=new Grid();layers.Children.Add(box);layers.Children.Add(note);
        var row=new DockPanel();var icon=Glyph("\uE721",muted,13);icon.Margin=new Thickness(12,0,9,0);row.Children.Add(icon);row.Children.Add(layers);
        return new Border{Background=panelFill,BorderBrush=divider,BorderThickness=new Thickness(1),CornerRadius=new CornerRadius(10),Child=row,Margin=new Thickness(0,2,0,8)};
    }
    FrameworkElement Empty(string icon,string title,string note){
        var stack=new StackPanel{Margin=new Thickness(20,26,20,28)};
        stack.Children.Add(new Border{Width=52,Height=52,CornerRadius=new CornerRadius(16),Background=tint,HorizontalAlignment=HorizontalAlignment.Center,Child=Glyph(icon,purple,22)});
        var head=Text(title,16,ink,true);head.HorizontalAlignment=HorizontalAlignment.Center;head.Margin=new Thickness(0,12,0,2);stack.Children.Add(head);
        var more=Text(note,13.5,muted);more.HorizontalAlignment=HorizontalAlignment.Center;more.TextAlignment=TextAlignment.Center;stack.Children.Add(more);
        return Card(stack);
    }
    void Render() {
        if(page!="Meeting")ClosePlayer();
        ApplyAppearance();wave=null;meter=null;transferLabel=null;
        actions.Child=null;actions.Visibility=Visibility.Collapsed;
        subnav.Child=null;subnav.Visibility=Visibility.Collapsed;
        content.MaxWidth=page is "Settings" or "Style"?760:940;capturing=false;nav.Children.Clear();content.Children.Clear();
        var brand=Row();brand.Margin=new Thickness(8,0,0,20);
        brand.Children.Add(new Border{Width=34,Height=34,CornerRadius=new CornerRadius(9),Background=new ImageBrush(main.Icon)});
        brand.Children.Add(new TextBlock{Text="FlowVoice",FontSize=19,FontWeight=FontWeights.SemiBold,Foreground=ink,Margin=new Thickness(11,0,0,2),VerticalAlignment=VerticalAlignment.Center});nav.Children.Add(brand);
        void Group(string name)=>nav.Children.Add(new TextBlock{Text=name,FontSize=12.5,Foreground=muted,FontWeight=FontWeights.SemiBold,Margin=new Thickness(11,16,0,5)});

        Nav("Home","\uE720",()=>Open("Home"));
        Nav("Scratchpad","\uE70F",()=>Open("Scratchpad"));
        Nav("Notetaker","\uE70B",()=>Open("Notetaker"));
        Group("My voice");
        Nav("Dictionary","\uE736",()=>Open("Dictionary"));
        Nav("Snippets","\uE8C8",()=>Open("Snippets"));
        Nav("Style","\uE8D2",()=>Open("Style"));
        Group("App");
        Nav("Models","\uE896",()=>Open("Models"));
        Nav("Settings","\uE713",()=>Open("Settings"));
        Footer();
        if(page=="Models"){ModelPage();return;}
        if(page=="Compare"){ComparePage();return;}
        if(page=="Languages"){LanguagePage();return;}
        if(page=="Meeting"){MeetingPage();return;}
        if(page is "Home" or "Notetaker" or "Scratchpad"){History(page=="Notetaker");return;}
        if(page is "Dictionary" or "Snippets"){Rules(page);return;}
        if(page=="Settings"){SettingsMenu();Title(settingsTab);Preferences();return;}
        Title("Style","How your dictations are written.");
        var general=Section("Everywhere","Hinglish writes Hindi in English letters. To do that in every style, use Settings → Speech.");
        var modes=Line(general,"Default style","",Menu(Core.Modes,store.Get("mode","Natural")));
        modes.SelectionChanged+=(_,_)=>store.Put("mode",(string)modes.SelectedItem);
        var saved=store.Get(page).Split('\n');
        const string same="Default style";
        var kinds=Section("By type of app","Works in the apps and in a browser. Casual drops the final full stop. Very casual also starts sentences in lower case.");
        var groups=Core.Groups.Select(g=>(g.Key,Pick:Line(kinds,g.Label,g.Apps,Menu([same,..Core.Styles],Core.Style(g.Key,store.Get("Style"),same))))).ToArray();
        var own=Section("For one app","These win over the choices above.");
        var box=Line(own,"One rule per line","For example, OUTLOOK=Email",Box(string.Join("\n",saved.Where(x=>!x.StartsWith('@'))),4),below:true);
        void Keep(){
            var rules=groups.Where(g=>(string)g.Pick.SelectedItem!=same).Select(g=>g.Key+"="+g.Pick.SelectedItem);
            store.Put("Style",string.Join("\n",rules.Append(box.Text.Replace("\r","").Trim('\n')).Where(x=>x!="")));
        }
        foreach(var g in groups)g.Pick.SelectionChanged+=(_,_)=>Keep();
        box.TextChanged+=(_,_)=>Keep();
    }
    void Settings() {
        if(settingsTab=="Shortcuts"){
            var keys=Section("Dictation","Saved automatically. You can also click the floating mic to start and finish. Press Esc while dictating to cancel. In a meeting, Esc stays with your other apps.");
            ShortcutEditor(keys,dictation);
            var way=Segments(["Hold to talk","Press to toggle"],holdMode?"Hold to talk":"Press to toggle",name=>{
                holdMode=name=="Hold to talk";store.Put("hotkey-mode",holdMode?"hold":"toggle");Render();});
            way.IsEnabled=mic==null && !busy;Line(keys,"How it works","",way);
            var twice=Switch(keys,"Double tap to keep recording","In Hold to talk, press the shortcut twice quickly and let go. Press it once to finish. Works for the mouse button too.",DoubleTap);
            twice.Click+=(_,_)=>store.Put("double-tap",twice.IsChecked==true?"yes":"no");
            var side=Segments(["Off","Back","Forward"],SideButton switch{1=>"Back",2=>"Forward",_=>"Off"},name=>{store.Put("mouse-button",name=="Off"?"":name);input.Side(SideButton);Render();});
            side.IsEnabled=mic==null && !busy;Line(keys,"Mouse side button","Hold it to talk. While this is on, that button no longer goes back or forward in your apps.",side);
            ShortcutEditor(Section("Paste last dictation","Types your latest dictation again, where the cursor is."),pasting);
            string provider=VoiceEdit.Provider(store);
            var edits=Section("Edit selected text by voice",provider==""?"Not ready. Install Qwen in Models, or choose a service with a key under Settings → Speech → Dictation cleanup.":
                provider=="Qwen"?"Uses Qwen on this PC, for passages of up to about 350 English words.":"Sends the selected text and your instruction to "+CloudText.Name(store,provider)+", your cleanup service. Provider charges may apply.");
            ShortcutEditor(edits,voiceEditing);
            Line(edits,"Try saying","“Make this shorter”, “turn this into bullet points” or “translate this to English”",new Border());
            return;
        }
        // Every switch is saved as soon as it changes.
        CheckBox Option(Panel panel,string name,string label,string hint,string fallback,Action? then=null){
            var item=Switch(panel,label,hint,store.Get(name,fallback)=="yes");
            item.Click+=(_,_)=>{store.Put(name,item.IsChecked==true?"yes":"no");then?.Invoke();};return item;
        }
        var typing=Section("Typing");
        Option(typing,"paste","Paste into web editors and terminals","Uses the clipboard for a moment, then restores its text. Turn off to type only.","yes");
        Option(typing,"learn","Learn from my corrections","After a dictation, FlowVoice reads that text field on this PC for up to a minute and adds words you fix to your Dictionary. The text is not saved or sent. Password fields and terminals are skipped.","yes",()=>{if(!Learning)StopWatching();});
        var notes=Section("Meeting notes","Records everything that plays on your default output. Without headphones, sound your microphone picks up from the speakers is removed. Dictation uses only the microphone.");
        Option(notes,"system-audio","Record what plays on this PC","","yes");
        Option(notes,"speakers","Label who is speaking","Calls show you as Me and the others as Speaker 1, Speaker 2 and so on. Voices are told apart on this PC. Both sides are transcribed, so local models take longer and ElevenLabs charges for each side that has sound.","yes");
        Option(notes,"keep-audio","Keep recordings","Stored on this PC to play back later, about 29 MB an hour. They never sync. Turning this off keeps earlier ones.","yes");
        Option(notes,"auto-summary","Write a summary automatically",MeetingSummary.Service(store) switch{"Qwen"=>"Uses Qwen on this PC. Change it in Speech.",""=>"Choose a service under Meeting summaries in Speech first.",var name=>"Sends the transcript to "+CloudText.Name(store,name)+". Charges may apply. Change it in Speech."},"yes");
        var tongue=Line(notes,"Summary language","",Menu(["English","Same as the meeting"],store.Get("summary-language","English")));
        tongue.SelectionChanged+=(_,_)=>store.Put("summary-language",(string)tongue.SelectedItem);
        Option(notes,"detect","Suggest Notetaker in calls","For Teams, Zoom and Google Meet","no",()=>{prompt="";Draw();});
        var history=Section("History");
        Option(history,"save","Keep history on this PC","Turning this off keeps earlier entries.","yes");
    }
    // Each figure has its own colour, so the row is easy to scan.
    FrameworkElement Stat(string value,string label,string code,int hue=0){
        var (back,fore)=(dark?new[]{("#2E2752","#BDADFF"),("#17324F","#8CC4FF"),("#47243F","#FFA6DA"),("#453018","#FFC683")}:
            new[]{("#E9E2FF","#5B3BD0"),("#DDEEFF","#1465B4"),("#FFE3F4","#B02A7E"),("#FFEBCF","#9A5700")})[hue%4];
        var row=Row();
        row.Children.Add(new Border{Width=38,Height=38,CornerRadius=new CornerRadius(11),Background=Paint(back),Child=Glyph(code,Paint(fore),16),VerticalAlignment=VerticalAlignment.Center});
        var words=new StackPanel{Margin=new Thickness(12,0,0,0),VerticalAlignment=VerticalAlignment.Center};
        words.Children.Add(new TextBlock{Text=value,FontSize=23,FontWeight=FontWeights.SemiBold,Foreground=ink,FontFamily=new FontFamily("Segoe UI Variable Display, Segoe UI")});
        words.Children.Add(new TextBlock{Text=label,FontSize=12.5,Foreground=muted,TextTrimming=TextTrimming.CharacterEllipsis});
        row.Children.Add(words);var card=Card(row);card.Margin=new Thickness(0);return card;
    }
    static int Words(string text)=>text.Split((char[]?)null,StringSplitOptions.RemoveEmptyEntries).Length;
    double Length(string id)=>double.TryParse(store.Get("seconds:"+id),System.Globalization.NumberStyles.Float,System.Globalization.CultureInfo.InvariantCulture,out double s)?s:0;
    // Words per minute, or null when no dictation has a length.
    internal static int? Pace(IEnumerable<(int Words,double Seconds)> entries){
        int words=0;double seconds=0;
        foreach(var e in entries)if(double.IsFinite(e.Seconds) && e.Seconds>0){words+=e.Words;seconds+=e.Seconds;}
        return seconds>0?(int)Math.Round(words/(seconds/60),MidpointRounding.AwayFromZero):null;
    }
    void History(bool notes) {
        bool scratch=page=="Scratchpad";
        var ids=store.Entries(scratch).Where(id=>id.EndsWith("-note")==notes).ToArray();
        var entries=ids.Select(id=>(id,date:new DateTime(long.Parse(id.Split('-')[1]),DateTimeKind.Utc).ToLocalTime(),body:store.Get(id))).ToArray();
        var today=entries.Where(x=>x.date.Date==DateTime.Today).ToArray();
        var route=Route.Read(store);
        var side=Row();
        if(scratch)side.Children.Add(Btn("New note",()=>EditText(null,"",true),true));
        else{
            if(!notes){
                string style=store.Get("mode","Natural");
                var pick=Btn(style+"  ▾",()=>{});var modes=new ContextMenu{PlacementTarget=pick,Placement=System.Windows.Controls.Primitives.PlacementMode.Bottom};
                foreach(string mode in Core.Modes){
                    var item=new MenuItem{Header=mode,IsCheckable=true,IsChecked=mode==style};
                    item.Click+=(_,_)=>{store.Put("mode",mode);Render();};modes.Items.Add(item);
                }
                pick.Click+=(_,_)=>modes.IsOpen=true;pick.ToolTip="Writing style";AutomationProperties.SetName(pick,"Writing style, "+style);side.Children.Add(pick);
            }
            if(notes){var import=Btn("Import recording",ImportRecording);import.IsEnabled=!busy && mic==null && !Waiting;side.Children.Add(import);}
            var status=Btn((route.Strict?"Offline · ":"")+route.Engine,()=>Open("Settings"));status.ToolTip="Speech engine";side.Children.Add(status);
        }
        bool home=!notes && !scratch;string first=FirstName;
        Title(scratch?"Scratchpad":notes?"Notetaker":Greeting(DateTime.Now.Hour)+(first==""?"":", "),"",side,home?first:"");
        Hero(notes,scratch);
        if(notes)UpcomingPanel();
        // Same sum as on iPhone: all words over all speaking time. Dictations without a saved length are left out.
        FrameworkElement PaceTile(){
            var tile=Stat(Pace(entries.Select(x=>(Words(x.body),Length(x.id))))?.ToString("N0")??"–","Avg WPM","\uEC4A",2);
            tile.ToolTip="Average words per minute, including pauses. Dictations saved without a length are left out.";return tile;
        }
        var stats=new System.Windows.Controls.Primitives.UniformGrid{Rows=1,Margin=new Thickness(-5,0,-5,0)};
        FrameworkElement[] tiles=home?[Stat(today.Sum(x=>Words(x.body)).ToString("N0"),"Words today","\uE8D2"),Stat(entries.Sum(x=>Words(x.body)).ToString("N0"),"Total words","\uE8F1",1),PaceTile(),
                Stat(Streak(entries.Select(x=>x.date),DateTime.Today).ToString("N0"),"Day streak","\uE945",3)]:
            [Stat(today.Sum(x=>Words(x.body)).ToString("N0"),"Words today","\uE8D2"),Stat(today.Length.ToString("N0"),"Notes today",notes?"\uE70B":"\uE70F",1),
                Stat(entries.Where(x=>x.date.Date>DateTime.Today.AddDays(-7)).Sum(x=>Words(x.body)).ToString("N0"),"Words in 7 days","\uE787",2)];
        foreach(var tile in tiles){tile.Margin=new Thickness(5,0,5,0);stats.Children.Add(tile);}
        content.Children.Add(stats);
        if(!scratch && last!="" && lastWasNote==notes && !entries.Any(x=>x.body==last)){
            var recent=new DockPanel();var copy=IconButton("\uE8C8","Copy",()=>Copy(last));DockPanel.SetDock(copy,Dock.Right);recent.Children.Add(copy);
            var words=new StackPanel();words.Children.Add(Small("Latest, not saved"));words.Children.Add(Text(last,15,ink));recent.Children.Add(words);
            var card=Card(recent);card.Margin=new Thickness(0,12,0,0);content.Children.Add(card);
        }
        var tools=new DockPanel{Margin=new Thickness(0,18,0,0)};
        var search=Box(query);
        var field=SearchField(search,scratch?"Search notes":"Search history");field.Width=250;
        DockPanel.SetDock(field,Dock.Right);tools.Children.Add(field);
        tools.Children.Add(Text(scratch?"Notes":"History",20,ink,true));content.Children.Add(tools);
        var rows=new StackPanel();content.Children.Add(rows);
        void Filter(int count) {
            rows.Children.Clear();query=search.Text;
            var found=entries.Where(x=>x.body.Contains(query,StringComparison.OrdinalIgnoreCase)).ToArray();
            foreach(var day in found.Take(count).GroupBy(x=>x.date.Date)){
                var name=Small(day.Key==DateTime.Today?"Today":day.Key==DateTime.Today.AddDays(-1)?"Yesterday":day.Key.ToString("dddd, d MMMM yyyy"));
                name.Margin=new Thickness(6,6,6,3);rows.Children.Add(name);
                var list=new StackPanel{Margin=new Thickness(0,1,0,12)};
                if(notes){var card=Card(list);card.Padding=new Thickness(0,2,0,2);card.Margin=new Thickness(0,1,0,10);list.Margin=new Thickness(0);rows.Children.Add(card);}else rows.Children.Add(list);
                foreach(var item in day){
                    if(list.Children.Count>0 && notes)list.Children.Add(Hairline());
                    if(notes){if(store.Detail(item.id) is {} meeting)list.Children.Add(MeetingRow(item.id,meeting));continue;}
                    var row=new DockPanel();
                    var controls=Row();controls.VerticalAlignment=VerticalAlignment.Top;controls.Opacity=0;controls.Margin=new Thickness(8,-6,0,-6);
                    controls.Children.Add(IconButton("\uE8C8","Copy",()=>Copy(item.body)));
                    var menu=new ContextMenu();
                    void Item(string label,Action action){
                        var option=new MenuItem{Header=label};option.Click+=(_,_)=>action();menu.Items.Add(option);
                    }
                    Item(scratch?"Edit note":"Edit & rewrite",()=>EditText(item.id,item.body,scratch));
                    Item("Delete",()=>{
                        if(!Ask(scratch?"Delete this note?":"Delete this dictation?","This can't be undone.","Delete",risky:true))return;
                        store.Remove(item.id);if(last==item.body)last="";Render();
                    });
                    var more=IconButton("\uE712","More actions",()=>menu.IsOpen=true);controls.Children.Add(more);
                    menu.PlacementTarget=more;menu.Placement=System.Windows.Controls.Primitives.PlacementMode.Bottom;
                    DockPanel.SetDock(controls,Dock.Right);row.Children.Add(controls);
                    int size=Words(item.body);var pace=scratch?null:Pace([(size,Length(item.id))]);
                    var when=new StackPanel{Width=78,Margin=new Thickness(0,1,14,0)};DockPanel.SetDock(when,Dock.Left);
                    when.Children.Add(new TextBlock{Text=item.date.ToString("HH:mm"),FontSize=13.5,Foreground=muted});
                    when.Children.Add(new TextBlock{Text=pace is {} rate?rate.ToString("N0")+" WPM":size.ToString("N0")+(size==1?" word":" words"),FontSize=12,Foreground=muted,Margin=new Thickness(0,2,0,0)});
                    when.ToolTip=size.ToString("N0")+(size==1?" word":" words");row.Children.Add(when);
                    var body=Text(item.body,15,ink);body.LineHeight=22;body.Margin=new Thickness(0);body.VerticalAlignment=VerticalAlignment.Top;
                    body.Cursor=System.Windows.Input.Cursors.Hand;body.ToolTip="Edit & rewrite";body.MouseLeftButtonUp+=(_,_)=>EditText(item.id,item.body,scratch);
                    row.Children.Add(body);
                    // Copy and more appear on the row the pointer or the keyboard is on.
                    var line=new Border{Child=row,Background=Brushes.Transparent,CornerRadius=new CornerRadius(12),Padding=new Thickness(12,11,8,11),Margin=new Thickness(-6,0,-6,0)};
                    void Show(){bool on=line.IsMouseOver || line.IsKeyboardFocusWithin || menu.IsOpen;controls.Opacity=on?1:0;line.Background=on?hoverFill:Brushes.Transparent;}
                    line.MouseEnter+=(_,_)=>Show();line.MouseLeave+=(_,_)=>Show();line.IsKeyboardFocusWithinChanged+=(_,_)=>Show();menu.Closed+=(_,_)=>Show();
                    list.Children.Add(line);
                }
            }
            if(found.Length==0)rows.Children.Add(query!=""?Empty("\uE721","No matches","Try another search."):
                scratch?Empty("\uE70F","No notes yet","Record or type your first note. Notes are saved even when history is off."):
                store.Get("save","yes")=="yes"?Empty(notes?"\uE70B":"\uE720",notes?"No meetings yet":"No dictations yet","Your text will appear here."):Empty("\uE81C","History is off","Turn it on in Settings → Privacy."));
            if(found.Length>count)rows.Children.Add(Btn("Show more",()=>Filter(count+30)));
        }
        search.TextChanged+=(_,_)=>Filter(30);Filter(30);
    }
}
