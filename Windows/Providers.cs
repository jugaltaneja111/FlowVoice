using System;
using System.Linq;
using System.Text.RegularExpressions;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Automation;

namespace FlowVoice;
sealed partial class Program {
    Func<bool> Providers(){
        var box=new StackPanel();
        box.Children.Add(Text("Speech & privacy",19,ink,true));
        var plan=Route.Read(store);
        var engine=Choice(box,"SPEECH ENGINE",["ElevenLabs",..Route.Choices(plan.Engine)],plan.Engine);
        var backup=Choice(box,"ON FAILURE · LOCAL ONLY",["None",..Route.Choices(plan.Backup)],plan.Backup);
        var strict=new CheckBox{Content="Strict offline processing · block cloud audio and text",IsChecked=plan.Strict,Margin=new Thickness(6)};
        var gpu=new CheckBox{Content="Use Vulkan for Qwen when available · CPU fallback",IsChecked=plan.Gpu && VulkanLoader,IsEnabled=VulkanLoader,Margin=new Thickness(6)};
        var hints=new CheckBox{Content="Send dictionary spellings to the speech engine",IsChecked=store.Get("hints","yes")=="yes",Margin=new Thickness(6)};
        box.Children.Add(strict);box.Children.Add(gpu);box.Children.Add(hints);
        box.Children.Add(Text("Helps ElevenLabs with names and terms, and adds 20% to its transcription price. Local models do not use hints, but your dictionary corrections still apply to their text.",13,muted));
        box.Children.Add(Text("Optional sign-in and model downloads need internet. Nemotron suits Hindi, English and mixed speech. Hinglish writes in English letters. Parakeet has no Hindi. Leave language blank for mixed speech.",13,muted));
        content.Children.Add(Card(box));box=new StackPanel();
        box.Children.Add(Text("Transcription  ·  ElevenLabs",18,ink,true));
        box.Children.Add(Text("Only ElevenLabs mode sends audio to the selected ElevenLabs region. Use the region assigned to your key.",13,muted));
        PasswordBox Secret(string name,string label){
            box.Children.Add(Small(label));
            var key=new PasswordBox{Margin=new Thickness(4),Padding=new Thickness(9),Password=store.Get(name)};
            AutomationProperties.SetName(key,label);box.Children.Add(key);return key;
        }
        var speech=SpeechOptions.Read(store);
        var api=Secret("key","ELEVENLABS KEY");
        var region=Choice(box,"API REGION",SpeechOptions.Regions,speech.Region);
        var model=Choice(box,"SCRIBE MODEL · SELECT OR TYPE",["scribe_v3","scribe_v2"],speech.Model);
        model.IsEditable=true;model.Text=speech.Model;
        var lang=Input(box,"LANGUAGE CODE · BLANK FOR AUTO, EN OR HI FOR EXAMPLE",speech.Language);
        var status=Text("",13,muted);
        box.Children.Add(Btn("Check ElevenLabs account",async ()=>{
            status.Text="Checking…";
            status.Text=await Writing.Test(new((string)region.SelectedItem,model.Text,lang.Text),api.Password.Trim());
        }));
        box.Children.Add(status);content.Children.Add(Card(box));
        box=new StackPanel();
        box.Children.Add(Text("Dictation cleanup",18,ink,true));
        box.Children.Add(Text("Local uses rules on this PC. Selecting OpenAI or Groq sends formatted dictation text, expanded snippets and writing preferences to that provider for cleanup. Meetings and Verbatim skip AI. Provider charges may apply. Keys stay protected on this PC.",14,muted));
        var provider=Choice(box,"PROCESSING",["Local","Qwen","OpenAI","Groq"],store.Get("cleanup","Local"));
        var target=Choice(box,"QWEN TRANSLATION · DICTATION AND REWRITES",["Original","English","Hindi","Hinglish"],store.Get("translation","Original"));
        box.Children.Add(Text("Local means built-in rules. Translation uses Qwen on this PC. Verbatim skips cleanup and translation. Long passages are rewritten in parts.",13,muted));
        var open=Secret("OpenAIKey","OPENAI KEY");
        var om=Input(box,"OPENAI CHAT MODEL",store.Get("OpenAIModel","gpt-5-mini"));
        var groq=Secret("GroqKey","GROQ KEY");
        var gm=Input(box,"GROQ CHAT MODEL",store.Get("GroqModel","llama-3.3-70b-versatile"));
        var preferences=Input(box,"AI WRITING INSTRUCTIONS",store.Get("instructions"),3);
        var fillers=new CheckBox{Content="Remove um, uh and erm",IsChecked=store.Get("fillers")=="yes",Margin=new Thickness(6)};
        var commands=new CheckBox{Content="Voice commands · new line, new paragraph, comma, question mark",IsChecked=store.Get("commands")=="yes",Margin=new Thickness(6)};
        var roman=new CheckBox{Content="Write Hindi in English letters · कल आना becomes kal aana",IsChecked=store.Get("roman")=="yes",Margin=new Thickness(6)};
        box.Children.Add(roman);box.Children.Add(Text("Works with every style except Verbatim, and in meeting notes. The original stays in History. To change a spelling, add it to your Dictionary, such as kal=kall.",13,muted));
        box.Children.Add(fillers);box.Children.Add(commands);content.Children.Add(Card(box));
        return ()=>{
            string code=lang.Text.Trim().ToLowerInvariant(),name=(string)provider.SelectedItem;
            string primary=(string)engine.SelectedItem,second=(string)backup.SelectedItem,language=(string)target.SelectedItem;
            bool offline=strict.IsChecked==true;
            if(offline && (primary=="ElevenLabs" || name=="OpenAI" || name=="Groq")){
                MessageBox.Show("Select a local speech model and Local or Qwen for offline processing.");return false;}
            if(primary==second || (primary!="ElevenLabs" && !Model.For(primary).Ready) || (second!="None" && !Model.For(second).Ready)){
                MessageBox.Show("Download your selected speech models in Models and choose a different backup.");return false;}
            if((language!="Original" || name=="Qwen") && !Model.Qwen.Ready){MessageBox.Show("Download Qwen in Models first.");return false;}
            if(language!="Original" && name!="Qwen"){MessageBox.Show("Select Qwen processing to enable local translation.");return false;}
            if(primary=="Parakeet" && (code=="hi" || code=="hin")){MessageBox.Show("Choose Nemotron for Hindi or clear the language code.");return false;}
            if((code!="" && !Regex.IsMatch(code,"^[a-z]{2,3}$")) || string.IsNullOrWhiteSpace(model.Text)){
                MessageBox.Show("Use a two or three letter language code or leave it blank. Enter a Scribe model.");return false;}
            if((name=="OpenAI" && (open.Password.Trim()=="" || om.Text.Trim()=="")) ||
               (name=="Groq" && (groq.Password.Trim()=="" || gm.Text.Trim()==""))){
                MessageBox.Show("Supply a key and model for the selected provider or choose Local.");return false;}
            store.Put("engine",primary);store.Put("backup",second);store.Put("translation",language);
            store.Put("hints",hints.IsChecked==true?"yes":"no");store.Put("offline",offline?"yes":"no");store.Put("vulkan",gpu.IsChecked==true?"yes":"no");
            store.Put("key",api.Password.Trim());store.Put("region",(string)region.SelectedItem);
            store.Put("scribe",model.Text.Trim());store.Put("language",code);
            store.Put("OpenAIKey",open.Password.Trim());store.Put("OpenAIModel",om.Text.Trim());
            store.Put("GroqKey",groq.Password.Trim());store.Put("GroqModel",gm.Text.Trim());
            store.Put("instructions",preferences.Text.Trim());store.Put("fillers",fillers.IsChecked==true?"yes":"no");
            store.Put("commands",commands.IsChecked==true?"yes":"no");store.Put("cleanup",name);store.Put("roman",roman.IsChecked==true?"yes":"no");
            return true;
        };
    }
    static void CheckWriting(Store db){
        db.Put("entry-1-dict","legacy");
        string id=db.SaveText("edited","first","Natural",false);
        db.SaveText("second",null,"Email",false,id);
        string note=db.SaveText("note",null,"Natural",true);
        if(db.Get("raw:"+id)!="first" || db.Get(id)!="second" || db.Get("entry-1-dict")!="legacy" ||
           db.Entries().Length!=2 || db.Entries(true).Single()!=note)throw new Exception("History isolation failed");
        db.Remove(id);db.Remove(note);db.Remove("entry-1-dict");
        if(db.Get("raw:"+id)!="" || db.Get("style:"+id)!="" || db.Entries(true).Length!=0 ||
           !Duplicate(["br=Regards"],-1,"BR") || Expansion("term=a=b")!="a=b" ||
           SpeechOptions.Read(db).Host!="api.elevenlabs.io")throw new Exception("Writing check failed");
        db.Put("fillers","yes");db.Put("commands","yes");
        if(Writing.Local(db,"Um, hello new line world","Natural")!="hello\nworld" ||
           Writing.Local(db,"Um, hello","Verbatim")!="Um, hello" || Writing.Prepare(db,"Um, dear sir new line please pay")!="dear sir\nplease pay" ||
           Writing.Prepare(db,"They began a new line of business")!="They began a new line of business" ||
           !Core.Terms("you din=UDIN\nudin=UDIN\nbad=<x>\nbroken").SequenceEqual(["UDIN"]))throw new Exception("Commands failed");
        if(Writing.Local(db,"कल आना","Natural")!="कल आना" || Writing.Local(db,"कल आना","Hinglish")!="Kal aana")throw new Exception("Hindi script");
        db.Put("roman","yes");db.Put("Dictionary","शर्मा जी=Sharma ji\nkal=kall");
        if(Writing.Local(db,"शर्मा जी कल आना","Natural")!="Sharma ji kall aana" || Writing.Local(db,"कल आना","Verbatim")!="कल आना" ||
           Writing.Format(db,"Me: कल आना","Natural")!="Me: kall aana")throw new Exception("English letters setting");
        db.Put("roman","no");db.Put("Dictionary","");
        db.Put("cleanup","Groq");
        if(!Writing.Clean(db,"sample","Natural",default).GetAwaiter().GetResult().Fallback)throw new Exception("Fallback failed");
    }
}