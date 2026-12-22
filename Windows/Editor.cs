using System;
using System.Linq;
using System.Threading;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Automation;

namespace FlowVoice;
sealed partial class Program {
    bool editing;
    TextBox Input(Panel panel,string label,string value,int lines=1){
        panel.Children.Add(Small(label));
        var field=new TextBox{Text=value,FontSize=15,Margin=new Thickness(4,3,4,10),Padding=new Thickness(9),
            AcceptsReturn=lines>1,TextWrapping=TextWrapping.Wrap,VerticalScrollBarVisibility=ScrollBarVisibility.Auto,
            MinHeight=lines*21+22,MaxHeight=lines*21+52,BorderBrush=Paint("#DEDDEC")};
        AutomationProperties.SetName(field,label);panel.Children.Add(field);return field;
    }
    ComboBox Choice(Panel panel,string label,string[] items,string value){
        panel.Children.Add(Small(label));
        var field=new ComboBox{ItemsSource=items,SelectedItem=items.Contains(value)?value:items[0],Padding=new Thickness(9),Margin=new Thickness(4,3,4,10)};
        AutomationProperties.SetName(field,label);panel.Children.Add(field);return field;
    }
    Window Editor(string title,StackPanel body){
        var w=new Window{Owner=main,Title="FlowVoice  ·  "+title,Width=620,Height=640,MinWidth=390,MinHeight=330,
            WindowStartupLocation=WindowStartupLocation.CenterOwner,ShowInTaskbar=false,
            Content=new ScrollViewer{Content=body,VerticalScrollBarVisibility=ScrollBarVisibility.Auto}};
        body.Margin=new Thickness(22);body.Children.Add(Text(title,24,ink,true));
        return w;
    }
    void Present(Window w){
        if(benchmarking || editing || syncing || busy || mic!=null || Waiting){MessageBox.Show("Finish the current task first.");return;}
        editing=true;
        try{w.ShowDialog();}finally{editing=false;}
        if(!exiting)Render();
    }
    void EditText(string? id,string body,bool scratch){
        var panel=new StackPanel();
        var w=Editor(scratch?"Scratchpad":"Edit & rewrite",panel);
        string raw=id==null?"":store.Get("raw:"+id);
        if(raw!="")Input(panel,"ORIGINAL TRANSCRIPT",raw,4).IsReadOnly=true;
        else if(!scratch)panel.Children.Add(Text("This earlier entry contains only the final text.",13,muted));
        var style=Choice(panel,"WRITING STYLE",Core.Styles,id==null?store.Get("mode","Natural"):store.Get("style:"+id,"Natural"));
        var output=Input(panel,"EDITABLE TEXT",body,6);
        var target=Choice(panel,"TRANSLATION · LOCAL QWEN",["Original","English","Hindi","Hinglish"],store.Get("translation","Original"));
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
            var w=Editor((index<0?"Add ":"Edit ")+(dict?"correction":"snippet"),body);
            var current=index<0?"":lines[index];
            var phrase=Input(body,"SPOKEN PHRASE",Trigger(current));
            var value=Input(body,dict?"CORRECT SPELLING":"EXPANSION",Expansion(current));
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
        var header=new DockPanel();
        var add=Btn(dict?"Add correction":"Add snippet",()=>Edit(-1),true);
        DockPanel.SetDock(add,Dock.Right);header.Children.Add(add);
        header.Children.Add(Text(dict?"Correct names and terms":"Expand a spoken phrase",15,muted));
        content.Children.Add(header);
        var search=Input(content,"SEARCH",query);
        var rows=new StackPanel();content.Children.Add(rows);
        void Filter(){
            query=search.Text;rows.Children.Clear();
            for(int i=0;i<lines.Length;i++){
                int index=i;var line=lines[i];
                if(!line.Contains(query,StringComparison.OrdinalIgnoreCase))continue;
                var row=new DockPanel();var actions=Row();
                actions.Children.Add(Btn("Edit",()=>Edit(index)));
                actions.Children.Add(Btn("Delete",()=>{
                    if(MessageBox.Show("Remove this phrase?","FlowVoice",MessageBoxButton.YesNo)!=MessageBoxResult.Yes)return;
                    store.Put(key,string.Join("\n",lines.Where((_,j)=>j!=index)));Render();
                }));
                DockPanel.SetDock(actions,Dock.Right);row.Children.Add(actions);
                var pair=new StackPanel();
                bool term=dict && Trigger(line)==Expansion(line);
                pair.Children.Add(Text(Trigger(line),16,ink,true));
                string note=term?"Spelling hint for ElevenLabs":Expansion(line);
                if(dict && learned.Contains(Trigger(line),StringComparer.OrdinalIgnoreCase))note+="   ·   Learned from a correction";
                pair.Children.Add(Text(note,14,muted));
                row.Children.Add(pair);rows.Children.Add(Card(row));
            }
            if(rows.Children.Count==0)rows.Children.Add(Text(lines.Length==0?(dict?"Try flow voice → FlowVoice":"Try sign off → Kind regards"):"No matches.",14,muted));
        }
        search.TextChanged+=(_,_)=>Filter();Filter();
    }
}