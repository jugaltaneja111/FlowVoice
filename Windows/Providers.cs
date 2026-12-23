using System;
using System.Linq;
using System.Text.RegularExpressions;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Automation;

namespace FlowVoice;
sealed partial class Program {
    Func<bool> Providers(){
        var plan=Route.Read(store);
        var box=Section("Speech engine","Nemotron suits Hindi, English and mixed speech. Hinglish writes in English letters. Parakeet has no Hindi. Download models in Models.");
        var engine=Line(box,"Engine","",Menu(["ElevenLabs",..Route.Choices(plan.Engine)],plan.Engine));
        var backup=Line(box,"If it fails","A model on this PC to use instead",Menu(["None",..Route.Choices(plan.Backup)],plan.Backup));
        var strict=Switch(box,"Offline only","Never send audio or text to a cloud service",plan.Strict);
        var hints=Switch(box,"Send my dictionary to ElevenLabs","Helps with names and terms. Adds 20% to its price.",store.Get("hints","yes")=="yes");

        box=Section("Writing");
        var roman=Switch(box,"Write Hindi in English letters","कल आना becomes kal aana. Works in every style except Verbatim, and in meeting notes.",store.Get("roman")=="yes");
        var fillers=Switch(box,"Remove um, uh and erm","",store.Get("fillers")=="yes");
        var commands=Switch(box,"Voice commands","Say new line, new paragraph, comma or question mark",store.Get("commands")=="yes");

        PasswordBox Secret(string name)=>new(){Password=store.Get(name),Width=300};
        TextBox Short(string value){var b=Box(value);b.Width=300;return b;}
        var speech=SpeechOptions.Read(store);
        box=Section("ElevenLabs","Audio goes only to the region you choose, and only when ElevenLabs is the engine. Use the region your key belongs to.");
        var api=Line(box,"API key","",Secret("key"));
        var region=Line(box,"Region","",Menu(SpeechOptions.Regions,speech.Region));
        var model=Line(box,"Model","Choose or type",Menu(["scribe_v3","scribe_v2"],speech.Model));
        model.IsEditable=true;model.Text=speech.Model;
        var lang=Line(box,"Language","Blank detects it. Or a code such as en or hi.",Short(speech.Language));lang.Width=110;
        var status=Text("",13,muted);
        var test=Btn("Test connection",async ()=>{
            status.Text="Checking…";
            status.Text=await Writing.Test(new((string)region.SelectedItem,model.Text,lang.Text),api.Password.Trim());
        });
        test.HorizontalAlignment=HorizontalAlignment.Left;test.Margin=new Thickness(2,0,0,4);content.Children.Add(test);content.Children.Add(status);

        box=Section("Dictation cleanup","Local uses rules on this PC. OpenAI and Groq receive your dictation text, expanded snippets and writing instructions, and may charge you. Verbatim skips this. The service you choose here also writes meeting summaries. Keys stay protected on this PC.");
        var provider=Line(box,"Clean up with","",Menu(["Local","Qwen","OpenAI","Groq"],store.Get("cleanup","Local")));
        var target=Line(box,"Translate to","Uses Qwen on this PC",Menu(["Original","English","Hindi","Hinglish"],store.Get("translation","Original")));
        var gpu=Switch(box,"Use the graphics card for Qwen",VulkanLoader?"Falls back to the processor":"No Vulkan driver found",plan.Gpu && VulkanLoader);gpu.IsEnabled=VulkanLoader;
        var open=Line(box,"OpenAI key","",Secret("OpenAIKey"));
        var om=Line(box,"OpenAI model","",Short(store.Get("OpenAIModel","gpt-5-mini")));
        var groq=Line(box,"Groq key","",Secret("GroqKey"));
        var gm=Line(box,"Groq model","",Short(store.Get("GroqModel","llama-3.3-70b-versatile")));
        var preferences=Line(box,"Writing instructions","For example, use British spelling",Box(store.Get("instructions"),3),below:true);
        return ()=>{
            string code=lang.Text.Trim().ToLowerInvariant(),name=(string)provider.SelectedItem;
            string primary=(string)engine.SelectedItem,second=(string)backup.SelectedItem,language=(string)target.SelectedItem;
            bool offline=strict.IsChecked==true;
            if(offline && (primary=="ElevenLabs" || name=="OpenAI" || name=="Groq")){
                Tell("Select a local speech model and Local or Qwen for offline processing.");return false;}
            if(primary==second || (primary!="ElevenLabs" && !Model.For(primary).Ready) || (second!="None" && !Model.For(second).Ready)){
                Tell("Download your selected speech models in Models and choose a different backup.");return false;}
            if((language!="Original" || name=="Qwen") && !Model.Qwen.Ready){Tell("Download Qwen in Models first.");return false;}
            if(language!="Original" && name!="Qwen"){Tell("Select Qwen processing to enable local translation.");return false;}
            if(primary=="Parakeet" && (code=="hi" || code=="hin")){Tell("Choose Nemotron for Hindi or clear the language code.");return false;}
            if((code!="" && !Regex.IsMatch(code,"^[a-z]{2,3}$")) || string.IsNullOrWhiteSpace(model.Text)){
                Tell("Use a two or three letter language code or leave it blank. Enter a Scribe model.");return false;}
            if((name=="OpenAI" && (open.Password.Trim()=="" || om.Text.Trim()=="")) ||
               (name=="Groq" && (groq.Password.Trim()=="" || gm.Text.Trim()==""))){
                Tell("Supply a key and model for the selected provider or choose Local.");return false;}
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
        string id=db.SaveText("edited","first","Natural",false,seconds:3);
        db.SaveText("second",null,"Email",false,id);
        string note=db.SaveText("note",null,"Natural",true);
        if(db.Get("raw:"+id)!="first" || db.Get(id)!="second" || db.Get("entry-1-dict")!="legacy" ||
           db.Entries().Length!=2 || db.Entries(true).Single()!=note)throw new Exception("History isolation failed");
        db.Remove(id);db.Remove(note);db.Remove("entry-1-dict");
        if(db.Get("raw:"+id)!="" || db.Get("style:"+id)!="" || db.Get("seconds:"+id)!="" || db.Entries(true).Length!=0 ||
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