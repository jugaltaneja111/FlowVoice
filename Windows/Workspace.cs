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
        BorderBrush=divider,BorderThickness=new Thickness(1),Background=dark?panelFill:Paint(fill),CornerRadius=new CornerRadius(16),Child=child,Padding=new Thickness(14),
        Margin=new Thickness(0,6,0,10)};
    TextBlock Small(string text)=>Text(text,11,muted,true);
    TextBlock Glyph(string code,Brush color,int size=16) {
        var icon=Text(code,size,color);icon.FontFamily=new FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets");return icon;
    }
    void Nav(string title,string code,Action click) {
        var active=page==title || (page=="Compare" && title=="Models");if(title=="Home")title="Dictation";
        var b=Btn(title,click);
        var row=Row();
        row.Children.Add(Glyph(code,active?purple:muted));
        row.Children.Add(Text(title,14,active?purple:ink,active));
        row.Width=155;b.Content=row;b.Padding=new Thickness(8);
        b.Background=active?Paint(dark?"#352E60":"#E4E1FF"):Brushes.Transparent;
        b.Margin=new Thickness(0,1,14,1);
        AutomationProperties.SetName(b,title);nav.Children.Add(b);
    }
    void Render() {
        ApplyAppearance();wave=null;meter=null;transferLabel=null;
        content.MaxWidth=page=="Settings"?780:1060;capturing=false;nav.Children.Clear();content.Children.Clear();
        var brand=Row();brand.Margin=new Thickness(5,10,0,27);
        brand.Children.Add(new Border{Width=37,Height=37,CornerRadius=new CornerRadius(10),Background=new ImageBrush(main.Icon)});
        brand.Children.Add(Text("FlowVoice",21,ink,true));nav.Children.Add(brand);

        Nav("Home","\uE720",()=>Open("Home"));
        Nav("Scratchpad","\uE70F",()=>Open("Scratchpad"));
        Nav("Notetaker","\uE70B",()=>Open("Notetaker"));
        nav.Children.Add(new Border{Height=22});
        nav.Children.Add(Small("PERSONALISE"));
        Nav("Dictionary","\uE736",()=>Open("Dictionary"));
        Nav("Snippets","\uE8C8",()=>Open("Snippets"));
        Nav("Style","\uE8D2",()=>Open("Style"));
        nav.Children.Add(new Border{Height=22});
        Nav("Models","\uE896",()=>Open("Models"));
        Nav("Settings","\uE713",()=>Open("Settings"));
        Nav("Quit","\uE7E8",Quit);
        var profile=Btn(account??"Not signed in",()=>{page="Settings";settingsTab="Account";Render();});
        profile.Content=Text(account??"Not signed in",12,muted);profile.Padding=new Thickness(3);profile.Margin=new Thickness(0,8,12,0);nav.Children.Add(profile);
        nav.Children.Add(Text("Windows   /   "+typeof(Program).Assembly.GetName().Version!.ToString(3),12,muted));
        if(page=="Models"){ModelPage();return;}
        if(page=="Compare"){ComparePage();return;}
        if(page is "Home" or "Notetaker" or "Scratchpad"){History(page=="Notetaker");return;}
        content.Children.Add(Text(page,29,ink,true));
        if(page=="Settings"){Preferences();return;}
        if(page is "Dictionary" or "Snippets"){Rules(page);return;}
        var options=new StackPanel();
        var modes=new ComboBox{ItemsSource=Core.Modes,SelectedItem=store.Get("mode","Natural"),Margin=new Thickness(6),Padding=new Thickness(8)};
        options.Children.Add(Small("DEFAULT WRITING STYLE"));options.Children.Add(modes);
        var saved=store.Get(page).Split('\n');
        const string same="Default style";
        options.Children.Add(Text("By type of app",18,ink,true));
        options.Children.Add(Text("Casual drops the final full stop. Very casual also starts sentences in lower case.",14,muted));
        var groups=Core.Groups.Select(g=>{
            var pick=Choice(options,g.Label,[same,..Core.Styles],Core.Style(g.Key,store.Get(page),same));
            options.Children.Add(Text(g.Apps+", as apps or in a browser.",13,muted));return (g.Key,Pick:pick);
        }).ToArray();
        options.Children.Add(Text("Override by application",18,ink,true));
        options.Children.Add(Text("These win over the choices above. One rule per line. For example, OUTLOOK=Email. Hinglish writes Hindi in English letters. To do that in every style, use Settings → Speech.",14,muted));
        var box=new TextBox{Text=string.Join("\n",saved.Where(x=>!x.StartsWith('@'))),AcceptsReturn=true,Height=150,FontSize=15,
            Padding=new Thickness(12),Margin=new Thickness(6),TextWrapping=TextWrapping.Wrap,BorderBrush=Paint("#DBDAE8"),
            VerticalScrollBarVisibility=ScrollBarVisibility.Auto};
        options.Children.Add(box);
        var save=Btn("Save changes",()=>{
            var rules=groups.Where(g=>(string)g.Pick.SelectedItem!=same).Select(g=>g.Key+"="+g.Pick.SelectedItem);
            store.Put(page,string.Join("\n",rules.Append(box.Text.Replace("\r","").Trim('\n')).Where(x=>x!="")));store.Put("mode",(string)modes.SelectedItem);Open("Home");},true);
        save.HorizontalAlignment=HorizontalAlignment.Left;options.Children.Add(save);
        content.Children.Add(Card(options));
    }
    void Settings() {
        if(settingsTab=="Shortcuts"){
        var keys=new StackPanel();keys.Children.Add(Text("Dictation shortcut",17,ink,true));
        ShortcutEditor(keys,dictation);
        var hold=new RadioButton{Content="Hold to talk",IsChecked=holdMode,Margin=new Thickness(8),FontSize=14};
        var toggle=new RadioButton{Content="Press to toggle",IsChecked=!holdMode,Margin=new Thickness(8),FontSize=14};
        var choices=Row();choices.Children.Add(hold);choices.Children.Add(toggle);
        choices.IsEnabled=mic==null && !busy;
        hold.Checked+=(_,_)=>{store.Put("hotkey-mode","hold");holdMode=true;};
        toggle.Checked+=(_,_)=>{store.Put("hotkey-mode","toggle");holdMode=false;};
        keys.Children.Add(choices);
        keys.Children.Add(Text("Saved automatically. Click the floating mic to start or finish.",13,muted));
        content.Children.Add(Card(keys,"#F6F5FF"));
        var edits=new StackPanel();edits.Children.Add(Text("Edit selected text by voice",17,ink,true));
        edits.Children.Add(Text("Select text in any editable field, use this shortcut and say what to change, such as “make this shorter”, “turn this into bullet points” or “translate this to English”.",14,muted));
        ShortcutEditor(edits,voiceEditing);
        string provider=VoiceEdit.Provider(store);
        edits.Children.Add(Text(provider==""?"Not ready. Install Qwen in Models, or choose OpenAI or Groq with a key under Settings → Speech → Dictation cleanup.":
            provider=="Qwen"?"Uses Qwen on this PC, for passages of up to about 350 English words.":"Sends the selected text and your instruction to "+provider+", your cleanup service. Provider charges may apply.",13,muted));
        content.Children.Add(Card(edits,"#F6F5FF"));
        return;}
        var options=new StackPanel();
        options.Children.Add(Text("Typing and privacy",17,ink,true));
        CheckBox Option(string name,string label,string fallback) {
            var item=new CheckBox{Content=label,IsChecked=store.Get(name,fallback)=="yes",Margin=new Thickness(7),Foreground=ink,FontSize=14};
            options.Children.Add(item);return item;
        }
        var paste=Option("paste","Use paste for web editors, terminals and multiline text","yes");
        options.Children.Add(Text("Temporarily uses the clipboard. Restores plain text unless you copy something else. Switch off for direct typing only.",13,muted));
        var learn=Option("learn","Learn spellings from my corrections","yes");
        options.Children.Add(Text("After inserting a dictation, FlowVoice reads that text field on this PC for up to a minute and adds words you fix to your Dictionary. The field's text is not saved or sent. Password fields and terminals are skipped.",13,muted));
        var system=Option("system-audio","Include Windows playback in meeting notes","yes");
        var speakers=Option("speakers","Label Me and Others in meeting notes","yes");
        options.Children.Add(Text("Keeps your microphone and PC audio separate. Both sides are transcribed, so local models take longer and ElevenLabs charges for each side that has sound.",13,muted));
        options.Children.Add(Text("Records all audio on the default output. Use headphones to avoid echo. Dictation uses only the microphone.",13,muted));
        var detect=Option("detect","Suggest Notetaker for Teams, Zoom and Meet","no");
        var save=Option("save","Keep history on this PC","yes");
        content.Children.Add(Card(options));
        var button=Btn("Save settings",()=>{

            store.Put("speakers",speakers.IsChecked==true?"yes":"no");store.Put("system-audio",system.IsChecked==true?"yes":"no");store.Put("save",save.IsChecked==true?"yes":"no");
            store.Put("learn",learn.IsChecked==true?"yes":"no");if(!Learning)StopWatching();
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
        var route=Route.Read(store);
        var status=Btn((route.Strict?"Offline · ":"")+route.Engine+"  ⌄",()=>Open("Settings"));
        status.VerticalAlignment=VerticalAlignment.Center;
        DockPanel.SetDock(status,Dock.Right);header.Children.Add(status);
        header.Children.Add(Text(scratch?"Scratchpad":notes?"Notetaker":"Dictation",28,ink,true));
        content.Children.Add(header);
        if(scratch){
            var choices=Row();choices.Children.Add(Btn("New note",()=>EditText(null,"",true),true));
            choices.Children.Add(Text("Notes save on this PC even when history is off.",13,muted));content.Children.Add(choices);
        }
        Hero(notes,scratch);
        content.Children.Add(Text($"{words:N0} words today    ·    {today.Length} {(notes || scratch?"notes":"dictations")}    ·    {store.Get("mode","Natural")} style",14,muted));
        if(!scratch && last!="" && lastWasNote==notes && !entries.Any(x=>x.body==last)){
            var recent=new StackPanel();recent.Children.Add(Small("LATEST   /   NOT SAVED"));
            recent.Children.Add(Text(last,15,ink));recent.Children.Add(Btn("Copy",()=>Copy(last)));
            content.Children.Add(Card(recent));
        }
        var tools=new DockPanel{Margin=new Thickness(0,22,0,10)};
        var search=new TextBox{Width=190,Text=query,Padding=new Thickness(6),BorderThickness=new Thickness(0),
            Foreground=ink,Background=Brushes.Transparent,FontSize=14,ToolTip="Search history"};
        AutomationProperties.SetName(search,"Search history");
        var searchRow=Row();searchRow.Children.Add(Glyph("\uE721",muted,14));searchRow.Children.Add(search);var hint=Text("Search history",13,muted);hint.IsHitTestVisible=false;var layered=new Grid();searchRow.Children.Remove(search);layered.Children.Add(search);layered.Children.Add(hint);searchRow.Children.Add(layered);
        var field=new Border{Background=panelFill,CornerRadius=new CornerRadius(10),Child=searchRow};
        DockPanel.SetDock(field,Dock.Right);tools.Children.Add(field);
        tools.Children.Add(Text(scratch?"Notes":"History",23,ink,true));content.Children.Add(tools);
        var rows=new StackPanel();content.Children.Add(rows);
        void Filter(int count) {
            rows.Children.Clear();query=search.Text;hint.Visibility=query==""?Visibility.Visible:Visibility.Collapsed;
            var found=entries.Where(x=>x.body.Contains(query,StringComparison.OrdinalIgnoreCase)).ToArray();
            foreach(var day in found.Take(count).GroupBy(x=>x.date.Date)){
                rows.Children.Add(Small(day.Key==DateTime.Today?"TODAY":day.Key.ToString("ddd, d MMM yyyy").ToUpperInvariant()));
                foreach(var item in day){
                    var row=new DockPanel{Margin=new Thickness(0,12,0,12)};
                    var controls=Row();controls.VerticalAlignment=VerticalAlignment.Top;
                    Button IconAction(string glyph,string label,Action action){
                        var button=Btn(glyph,action);
                        button.Background=Brushes.Transparent;button.Foreground=muted;
                        button.FontFamily=new FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets");
                        button.Padding=new Thickness(7);button.ToolTip=label;
                        AutomationProperties.SetName(button,label);controls.Children.Add(button);return button;
                    }
                    IconAction("\uE8C8","Copy",()=>Copy(item.body));
                    var menu=new ContextMenu();
                    void Item(string label,Action action){
                        var option=new MenuItem{Header=label};option.Click+=(_,_)=>action();menu.Items.Add(option);
                    }
                    if(!notes)Item(scratch?"Edit note":"Edit & rewrite",()=>EditText(item.id,item.body,scratch));
                    Item("Delete",()=>{
                        if(MessageBox.Show("Delete this entry?","FlowVoice",MessageBoxButton.YesNo)!=MessageBoxResult.Yes)return;
                        store.Remove(item.id);if(last==item.body)last="";Render();
                    });
                    var more=IconAction("\uE712","More actions",()=>menu.IsOpen=true);
                    menu.PlacementTarget=more;menu.Placement=System.Windows.Controls.Primitives.PlacementMode.Bottom;
                    DockPanel.SetDock(controls,Dock.Right);row.Children.Add(controls);
                    var stamp=Text(item.date.ToString("HH:mm"),13,muted);stamp.VerticalAlignment=VerticalAlignment.Top;stamp.Width=55;
                    row.Children.Add(stamp);
                    var body=Text(item.body,16,ink);body.LineHeight=23;
                    if(!notes){body.Cursor=System.Windows.Input.Cursors.Hand;body.ToolTip="Edit & rewrite";body.MouseLeftButtonUp+=(_,_)=>EditText(item.id,item.body,scratch);}
                    row.Children.Add(body);
                    rows.Children.Add(row);rows.Children.Add(new Border{Height=1,Background=divider});
                }
            }
            if(found.Length==0)rows.Children.Add(Text(query!=""?"No matching entries.":scratch?"Save your first quick note above.":store.Get("save","yes")=="yes"?"Your saved text will appear here.":"History is off in Settings.",14,muted));
            if(found.Length>count)rows.Children.Add(Btn("Show more",()=>Filter(count+30)));
        }
        search.TextChanged+=(_,_)=>Filter(30);Filter(30);
    }
}
