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
        var box=Section("Speech engine","TinyASR is small and reads the languages you pick in Models"+(Model.Tiny.Ready?", now "+Languages.Names(Languages.Spoken(store)):"")+". Nemotron suits Hindi, English and mixed speech. Hinglish writes in English letters. Parakeet has no Hindi.");
        var engine=Line(box,"Engine","",Menu(["ElevenLabs",..Route.Choices(plan.Engine)],plan.Engine));
        var backup=Line(box,"If it fails","A model on this PC to use instead",Menu(["None",..Route.Choices(plan.Backup)],plan.Backup));
        var strict=Switch(box,"Offline only","Never send audio or text to a cloud service",plan.Strict);
        var hints=Switch(box,"Send my dictionary to ElevenLabs","Helps with names and terms. Adds 20% to its price.",store.Get("hints","yes")=="yes");

        box=Section("Writing");
        var roman=Switch(box,"Write Hindi in English letters","कल आना becomes kal aana. Works in every style except Verbatim, and in meeting notes.",store.Get("roman")=="yes");
        var fillers=Switch(box,"Remove um, uh and erm","",store.Get("fillers")=="yes");
        var commands=Switch(box,"Voice commands","Say new line, new paragraph, comma or question mark",store.Get("commands")=="yes");

        var corrections=Switch(box,"Tidy my self-corrections","“Thursday, no, Wednesday” becomes “Wednesday”. History keeps what you said. Off in Verbatim.",Writing.Corrects(store));
        var scratch=Switch(box,"Say “scratch that” to take it back","On its own, within a minute, it removes the dictation before it. Only while that text is right before the cursor. Not in terminals or Verbatim.",store.Get("scratch-that","yes")=="yes");
        var split=Switch(box,"Split long dictations into paragraphs","From about 300 characters, on this PC and with any engine. Not in WhatsApp style or Verbatim, or when pasting is off in Privacy.",store.Get("paragraphs","yes")=="yes");
        var enter=Switch(box,"Say “press enter” to send","At the end of a dictation. Enter is pressed only once your text shows in the same field. Not in terminals or Verbatim.",store.Get("say-enter")=="yes");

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

        box=Section("Dictation cleanup","Local uses rules on this PC. Any other service receives your dictation text, expanded snippets and writing instructions, and may charge you. Verbatim skips this. This service also does your voice edits.");
        var provider=Line(box,"Clean up with","",Menu(["Local","Qwen","OpenAI","Groq","Custom"],store.Get("cleanup","Local")));
        var target=Line(box,"Translate to","Uses Qwen on this PC",Menu(["Original","English","Hindi","Hinglish"],store.Get("translation","Original")));
        var gpu=Switch(box,"Use the graphics card for Qwen",VulkanLoader?"Falls back to the processor":"No Vulkan driver found",plan.Gpu && VulkanLoader);gpu.IsEnabled=VulkanLoader;
        var preferences=Line(box,"Writing instructions","For example, use British spelling",Box(store.Get("instructions"),3),below:true);

        box=Section("Meeting summaries","Separate from dictation cleanup. Qwen works on this PC. Any other service receives the meeting transcript and may charge you.");
        string writes=MeetingSummary.Service(store) is {Length:>0} now?now:"None";
        var notes=Line(box,"Write with","",Menu(["None","Qwen","OpenAI","Groq","Custom"],writes));

        box=Section("OpenAI and Groq","One key for each service, used wherever you chose it above. Keys stay protected on this PC. ");
        ComboBox Pick(string label,string service,string[] known){
            var menu=Line(box,label,"Choose or type",Menu(known,CloudText.Model(store,service)));menu.IsEditable=true;menu.Text=CloudText.Model(store,service);return menu;
        }
        var groq=Line(box,"Groq key","",Secret("GroqKey"));
        var gm=Pick("Groq model","Groq",CloudText.Groq);
        // Steps in when the model above has reached its limit.
        ComboBox Second(string service,string[] known){
            string now=store.Get(service+"Backup") is {Length:>0} set?set:CloudText.Backup(store,service) is {Length:>0} usual?usual:"None";
            var menu=Line(box,service=="Custom"?"Backup model":service+" backup model","Tidies your dictation when the first one reaches its limit",Menu(["None",..known],now));menu.IsEditable=true;menu.Text=now;return menu;
        }
        var gb=Second("Groq",CloudText.Groq);
        var open=Line(box,"OpenAI key","",Secret("OpenAIKey"));
        var om=Pick("OpenAI model","OpenAI",CloudText.OpenAI);
        var ob=Second("OpenAI",CloudText.OpenAI);

        box=Section("Custom service","Any service that works like OpenAI's, such as OpenRouter, or Ollama and LM Studio on this PC. Choose Custom above to use it. Your text goes to this address.");
        var link=Line(box,"Address","For example, https://openrouter.ai/api/v1",Short(store.Get("CustomUrl")));
        var secret=Line(box,"API key","Leave blank if the service needs none",Secret("CustomKey"));
        var cm=Pick("Model","Custom",[]);cm.Width=300;
        var cb=Second("Custom",[]);cb.Width=300;
        var found=Text("",13,muted);
        var fetch=Btn("Fetch models",async ()=>{
            found.Text="Fetching…";
            try{
                using var soon=new System.Threading.CancellationTokenSource(TimeSpan.FromSeconds(30));
                var (url,models)=await CloudText.Models(link.Text,secret.Password,soon.Token);
                string typed=cm.Text,spare=cb.Text;link.Text=url;cm.ItemsSource=models;cm.Text=typed;cb.ItemsSource=new[]{"None"}.Concat(models).ToArray();cb.Text=spare;
                found.Text=models.Length+(models.Length==1?" model":" models")+" found. Choose one under Model.";cm.IsDropDownOpen=main.IsActive;
            }
            catch(CloudProblem e){found.Text=e.Message+".";}
            catch(OperationCanceledException){found.Text="The service took too long to answer.";}
            catch(Exception){found.Text="Could not read the model list.";}
        });
        var ask=Btn("Check keys",async ()=>{
            found.Text="Checking…";
            var answers=await System.Threading.Tasks.Task.WhenAll(CloudText.Try("Groq","",groq.Password,gm.Text),CloudText.Try("OpenAI","",open.Password,om.Text),CloudText.Try("Custom",link.Text,secret.Password,cm.Text));
            found.Text=string.Join("\n",answers.Where(x=>x!="")) is {Length:>0} all?all:"Enter a key first.";
        });
        fetch.Margin=ask.Margin=new Thickness(2,0,6,4);
        var both=new WrapPanel{Children={fetch,ask}};content.Children.Add(both);content.Children.Add(found);
        content.Children.Add(Text("Check keys sends a few words to each service you filled in, never your text.",12.5,muted));
        return ()=>{
            string code=lang.Text.Trim().ToLowerInvariant(),name=(string)provider.SelectedItem,writer=(string)notes.SelectedItem;
            string primary=(string)engine.SelectedItem,second=(string)backup.SelectedItem,language=(string)target.SelectedItem;
            bool offline=strict.IsChecked==true;
            // A summary service that was only shown, not chosen, does not stand in the way.
            bool chose=writer!=writes || store.Get("summary-service")!="";
            if(offline && (primary=="ElevenLabs" || CloudText.Is(name) || (chose && CloudText.Is(writer)))){
                Tell("For offline only, select a speech model on this PC, Local or Qwen for cleanup, and None or Qwen for meeting summaries.");return false;}
            if(primary==second || (primary!="ElevenLabs" && !Model.For(primary).Ready) || (second!="None" && !Model.For(second).Ready)){
                Tell("Download your selected speech models in Models and choose a different backup.");return false;}
            if((language!="Original" || name=="Qwen") && !Model.Qwen.Ready){Tell("Download Qwen in Models first.");return false;}
            if(language!="Original" && name!="Qwen"){Tell("Select Qwen processing to enable local translation.");return false;}
            if(primary=="Parakeet" && (code=="hi" || code=="hin")){Tell("Choose TinyASR or Nemotron for Hindi, or clear the language code.");return false;}
            if((code!="" && !Regex.IsMatch(code,"^[a-z]{2,3}$")) || string.IsNullOrWhiteSpace(model.Text)){
                Tell("Use a two or three letter language code or leave it blank. Enter a Scribe model.");return false;}
            if(chose && writer=="Qwen" && !Model.Qwen.Ready){Tell("Download Qwen in Models to write meeting summaries, or choose another service.");return false;}
            if(((name=="OpenAI" || writer=="OpenAI") && (open.Password.Trim()=="" || om.Text.Trim()=="")) ||
               ((name=="Groq" || writer=="Groq") && (groq.Password.Trim()=="" || gm.Text.Trim()==""))){
                Tell("Add a key and model for each service you chose under OpenAI and Groq.");return false;}
            if(link.Text.Trim()!="" && CloudText.Address(link.Text)==null){Tell(CloudText.BadAddress+".");return false;}
            if((name=="Custom" || writer=="Custom") && (link.Text.Trim()=="" || cm.Text.Trim()=="")){Tell("Add an address and a model under Custom service.");return false;}
            store.Put("CustomUrl",CloudText.Address(link.Text)??"");store.Put("CustomKey",secret.Password.Trim());store.Put("CustomModel",cm.Text.Trim());
            store.Put("engine",primary);store.Put("backup",second);store.Put("translation",language);
            store.Put("hints",hints.IsChecked==true?"yes":"no");store.Put("offline",offline?"yes":"no");store.Put("vulkan",gpu.IsChecked==true?"yes":"no");
            store.Put("key",api.Password.Trim());store.Put("region",(string)region.SelectedItem);
            store.Put("scribe",model.Text.Trim());store.Put("language",code);
            store.Put("OpenAIKey",open.Password.Trim());store.Put("OpenAIModel",om.Text.Trim());
            store.Put("GroqKey",groq.Password.Trim());store.Put("GroqModel",gm.Text.Trim());
            store.Put("instructions",preferences.Text.Trim());store.Put("fillers",fillers.IsChecked==true?"yes":"no");
            store.Put("commands",commands.IsChecked==true?"yes":"no");store.Put("corrections",corrections.IsChecked==true?"yes":"no");store.Put("say-enter",enter.IsChecked==true?"yes":"no");store.Put("scratch-that",scratch.IsChecked==true?"yes":"no");store.Put("paragraphs",split.IsChecked==true?"yes":"no");
            foreach(var (service,menu,main) in new[]{("Groq",gb,gm),("OpenAI",ob,om),("Custom",cb,cm)}){
                string spare=menu.Text.Trim();if(spare=="" || spare==main.Text.Trim())spare="None";
                // Left as it is, the usual one keeps following the model above.
                store.Put(service+"Backup",spare==(CloudText.Usual(service,CloudText.Current(main.Text)) is {Length:>0} usual?usual:"None")?"":spare);
            }
            store.Put("cleanup",name);if(chose)store.Put("summary-service",writer);store.Put("roman",roman.IsChecked==true?"yes":"no");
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