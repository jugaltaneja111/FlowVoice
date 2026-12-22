using System;
using System.Linq;
using System.Threading;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Automation;
using System.Windows.Media;

namespace FlowVoice;
sealed partial class Program {
    bool editing;
    // Fields for the edit windows. Settings pages use Line instead.
    TextBox Input(Panel panel,string label,string value,int lines=1){
        panel.Children.Add(Small(label));
        var field=Box(value,lines);field.Margin=new Thickness(4,1,4,10);
        AutomationProperties.SetName(field,label);panel.Children.Add(field);return field;
    }
    static TextBox Box(string value,int lines=1)=>new(){Text=value,AcceptsReturn=lines>1,TextWrapping=lines>1?TextWrapping.Wrap:TextWrapping.NoWrap,
        VerticalScrollBarVisibility=lines>1?ScrollBarVisibility.Auto:ScrollBarVisibility.Hidden,MinHeight=lines>1?lines*20+20:0,MaxHeight=lines*21+52};
    static ComboBox Menu(string[] items,string value)=>new(){ItemsSource=items,SelectedItem=items.Contains(value)?value:items[0],FontSize=14,Padding=new Thickness(11,7,9,8),MinWidth=230};
    ComboBox Choice(Panel panel,string label,string[] items,string value){
        panel.Children.Add(Small(label));
        var field=Menu(items,value);field.Margin=new Thickness(4,1,4,10);
        AutomationProperties.SetName(field,label);panel.Children.Add(field);return field;
    }
    Window Editor(string title,StackPanel body){
        var w=new Window{Owner=main,Title="FlowVoice  ·  "+title,Width=640,Height=660,MinWidth=390,MinHeight=330,Background=pageFill,Foreground=ink,FontFamily=main.FontFamily,
            WindowStartupLocation=WindowStartupLocation.CenterOwner,ShowInTaskbar=false,
            Content=new ScrollViewer{Content=body,VerticalScrollBarVisibility=ScrollBarVisibility.Auto}};
        w.SourceInitialized+=(_,_)=>TitleBar(w);
        body.Margin=new Thickness(24,16,24,24);body.Children.Add(Text(title,24,ink,true));
        return w;
    }
    void Present(Window w){
        if(benchmarking || editing || syncing || busy || mic!=null || Waiting){Tell("Finish the current task first.");return;}
        editing=true;
        try{w.ShowDialog();}finally{editing=false;}
        if(!exiting)Render();
    }
    void EditText(string? id,string body,bool scratch){
        var panel=new StackPanel();
        var w=Editor(scratch?"Scratchpad":"Edit & rewrite",panel);
        string raw=id==null?"":store.Get("raw:"+id);
        if(raw!="")Input(panel,"Original transcript",raw,4).IsReadOnly=true;
        else if(!scratch)panel.Children.Add(Text("This earlier entry contains only the final text.",13,muted));
        var style=Choice(panel,"Writing style",Core.Styles,id==null?store.Get("mode","Natural"):store.Get("style:"+id,"Natural"));
        var output=Input(panel,"Text",body,6);
        var target=Choice(panel,"Translate with Qwen on this PC",["Original","English","Hindi","Hinglish"],store.Get("translation","Original"));
        var status=Text("Rewrite uses the original when available. Processing · "+store.Get("cleanup","Local"),13,muted);
        panel.Children.Add(status);
        var actions=new WrapPanel();panel.Children.Add(actions);
        var cancel=new CancellationTokenSource();bool rewritten=false;Learner.Fix[] fixes=[];
        w.Closed+=(_,_)=>cancel.Cancel();
        actions.Children.Add(Btn("Preview rewrite",async ()=>{
            string input=raw!=""?raw:output.Text;
            if(string.IsNullOrWhiteSpace(input))return;
            actions.IsEnabled=target.IsEnabled=style.IsEnabled=output.IsEnabled=false;status.Text="Rewriting…";
            try{
                if((string)target.SelectedItem!="Original" && (!Model.Qwen.Ready || (string)style.SelectedItem=="Verbatim")){
                    status.Text="Install Qwen and choose a style other than Verbatim to translate.";return;
                }
                var result=await Writing.Clean(store,input,(string)style.SelectedItem,cancel.Token,(string)target.SelectedItem);
                if(cancel.IsCancellationRequested)return;
                rewritten=true;output.Text=result.Text;status.Text=result.Fallback?"AI unavailable. Showing local formatting.":"Preview only. Save to keep changes.";
            }catch{status.Text="Unable to rewrite. Your entry is unchanged.";}
            finally{actions.IsEnabled=target.IsEnabled=style.IsEnabled=output.IsEnabled=true;}
        }));
        actions.Children.Add(Btn("Copy",()=>Copy(output.Text)));
        if(!scratch)actions.Children.Add(Btn("Save a note",()=>{
            if(string.IsNullOrWhiteSpace(output.Text))return;
            store.SaveText(output.Text,null,(string)style.SelectedItem,true);
            status.Text="Saved a separate copy to Scratchpad.";
        }));
        actions.Children.Add(Btn("Save",()=>{
            if(string.IsNullOrWhiteSpace(output.Text)){status.Text="Enter some text first.";return;}
            store.SaveText(output.Text,null,(string)style.SelectedItem,scratch,id);
            if(id!=null && last==body && !scratch)last=output.Text;
            if(id!=null && !rewritten && Learning)fixes=Learner.Fixes(body,body,output.Text)??[];
            w.Close();
        },true));
        Present(w);
        if(fixes.Length>0)Learn(fixes);
    }
    static string Trigger(string row)=>row.Split('=',2)[0].Trim();
    static string Expansion(string row)=>row.Contains('=')?row[(row.IndexOf('=')+1)..].Trim():"";
    static bool Duplicate(string[] lines,int index,string term)=>lines.Where((_,i)=>i!=index).Any(x=>Trigger(x).Equals(term,StringComparison.OrdinalIgnoreCase));
    void Rules(string key){
        bool dict=key=="Dictionary";
        var lines=store.Get(key).Split('\n',StringSplitOptions.RemoveEmptyEntries).Where(x=>!string.IsNullOrWhiteSpace(x)).ToArray();
        var learned=dict?Learned:[];
        void Edit(int index){
            var body=new StackPanel();
            var w=Editor((index<0?"Add ":"Edit ")+(dict?"word":"snippet"),body);
            var current=index<0?"":lines[index];
            var phrase=Input(body,dict?"When FlowVoice hears":"When I say",Trigger(current));
            var value=Input(body,dict?"Write":"Write this",Expansion(current));
            var status=Text("Applied locally during formatting, except in Verbatim mode."+(dict?"":" Use ␤ for a line break."),13,muted);body.Children.Add(status);
            body.Children.Add(Btn("Save",()=>{
                string term=phrase.Text.Trim(),replacement=value.Text.Trim();
                if(term=="" || term.Contains('=') || replacement=="" || (term+replacement).IndexOfAny(['\r','\n'])>=0){
                    status.Text="Enter a single line in each field. Avoid = in the spoken phrase.";return;}
                if(Duplicate(lines,index,term)){status.Text="That phrase already exists. Edit its entry instead.";return;}
                // An entry edited by hand is no longer changed by learning.
                if(index>=0 && dict)store.Put("learned",string.Join("\n",learned.Where(x=>!x.Equals(Trigger(current),StringComparison.OrdinalIgnoreCase))));
                var next=lines.ToList();string line=term+"="+replacement;
                if(index<0)next.Add(line);else next[index]=line;
                store.Put(key,string.Join("\n",next));w.Close();
            },true));
            Present(w);
        }
        Title(key,dict?"Teach FlowVoice your names and terms.":"Say a little. Write a lot.",Btn(dict?"Add word":"Add snippet",()=>Edit(-1),true));
        var search=Box(query);
        if(lines.Length>6 || query!="")content.Children.Add(SearchField(search,"Search "+key.ToLowerInvariant()));
        var rows=new StackPanel();content.Children.Add(rows);
        void Filter(){
            query=search.Text;rows.Children.Clear();
            var list=new StackPanel();
            for(int i=0;i<lines.Length;i++){
                int index=i;var line=lines[i];
                if(!line.Contains(query,StringComparison.OrdinalIgnoreCase))continue;
                if(list.Children.Count>0)list.Children.Add(Hairline());
                var row=new DockPanel{Margin=new Thickness(16,9,9,9)};var tools=Row();tools.VerticalAlignment=VerticalAlignment.Center;
                tools.Children.Add(IconButton("\uE70F","Edit "+Trigger(line),()=>Edit(index)));
                tools.Children.Add(IconButton("\uE74D","Delete "+Trigger(line),()=>{
                    if(!Ask("Remove “"+Trigger(line)+"”?",dict?"FlowVoice stops correcting it.":"Saying it no longer expands to your text.","Remove",risky:true))return;
                    store.Put(key,string.Join("\n",lines.Where((_,j)=>j!=index)));Render();
                }));
                DockPanel.SetDock(tools,Dock.Right);row.Children.Add(tools);
                bool term=dict && Trigger(line)==Expansion(line),auto=dict && learned.Contains(Trigger(line),StringComparer.OrdinalIgnoreCase);
                var pair=new WrapPanel{VerticalAlignment=VerticalAlignment.Center};
                TextBlock Word(string text,Brush color,bool bold)=>new(){Text=text,FontSize=15,Foreground=color,TextWrapping=TextWrapping.Wrap,FontWeight=bold?FontWeights.SemiBold:FontWeights.Normal,VerticalAlignment=VerticalAlignment.Center};
                if(term)pair.Children.Add(Word(Trigger(line),ink,true));
                else{
                    pair.Children.Add(Word(Trigger(line),muted,false));
                    var arrow=Glyph("\uE72A",muted,11);arrow.Margin=new Thickness(10,0,10,0);pair.Children.Add(arrow);
                    pair.Children.Add(Word(Expansion(line).Replace("␤"," ↵ "),ink,true));
                }
                if(term)pair.Children.Add(new Border{Child=Chip("Spelling hint",fieldFill,muted),Margin=new Thickness(8,0,0,0)});
                if(auto)pair.Children.Add(new Border{Child=Chip("Learned",tint,purple),Margin=new Thickness(8,0,0,0)});
                row.Children.Add(pair);list.Children.Add(row);
            }
            if(list.Children.Count>0){var card=Card(list);card.Padding=new Thickness(0,3,0,3);rows.Children.Add(card);}
            else rows.Children.Add(Empty(dict?"\uE736":"\uE8C8",lines.Length==0?(dict?"No words yet":"No snippets yet"):"No matches",lines.Length==0?(dict?"Try flow voice → FlowVoice. Words you correct after dictating are added here too.":"Try “sign off” → Kind regards"):"Try another search."));
        }
        search.TextChanged+=(_,_)=>Filter();Filter();
    }
}