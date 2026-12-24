using System;
using System.Linq;
using System.Diagnostics;
using System.IO;
using System.Windows;
using System.Windows.Threading;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Automation;
namespace FlowVoice;
class BrowserCheck {
    [STAThread] static int Main(string[] args) {
        var app=new Application();
        app.Startup+=async (_,_)=>{
            try {int code=args.Length>1?await Chat(args[0]):args.Length>0?await Mail(args[0]):await Test();if(code!=0)Console.WriteLine("Failed check "+code);app.Shutdown(code);}
            catch(Exception ex){Console.WriteLine(ex);app.Shutdown(1);}
        };
        return app.Run();
    }
    // A mail reply in a normally started browser. Accessibility is off until the first request, and the page is large.
    static async Task<int> Mail(string browser){
        if(Environment.GetEnvironmentVariable("GITHUB_ACTIONS")!="true")return 2;
        var folder=Directory.CreateTempSubdirectory();
        var token=Guid.NewGuid().ToString("N");
        var path=Path.Combine(folder.FullName,"index.html");
        File.WriteAllText(path,"<meta charset=utf-8><title>"+token+"</title>"+"""
        <div id="list"></div>
        <div class="Am aiL Al editable LW-avf tS-tW" id=":1ab" role="textbox" aria-multiline="true" aria-label="Message Body" contenteditable="true" g_editable="true"><div><br></div><div class="gmail_signature"><table><tr><td><b>Name</b></td></tr><tr><td>Company</td></tr></table></div></div>
        <script>
        const t=document.title,list=document.querySelector('#list'),box=document.querySelector('[contenteditable]');
        list.style='height:300px;overflow:auto';
        list.innerHTML=Array.from({length:6000},(_,i)=>`<div role="row"><span role="gridcell"><a href="#${i}">Sender ${i}</a></span><span role="gridcell"><b>Subject ${i}</b> <span>text of the message</span></span></div>`).join('');
        box.focus();getSelection().collapse(box.firstChild,0);
        // A busy page that reads the clipboard late.
        let began=0,ready=false,busy=1500;
        // What reached the page, to explain a paste that never shows. Holds no text.
        let seen=[];
        const note=what=>{seen.push(what+'@'+Math.round(performance.now()));if(ready && !document.title.includes('-pasted'))document.title=t+'-ready '+seen.join(' ');};
        for(const name of ['keydown','keyup'])addEventListener(name,e=>note((name==='keydown'?'+':'-')+e.key+' late '+Math.round(performance.now()-e.timeStamp)),true);
        addEventListener('paste',e=>note('paste'+e.clipboardData.getData('text/plain').length+(e.clipboardData.types.join('/'))),true);
        for(const name of ['blur','focus'])addEventListener(name,()=>note(name));
        box.addEventListener('keydown',e=>{if(e.ctrlKey && e.key==='v'){began=performance.now();const end=performance.now()+busy;while(performance.now()<end);}});
        box.addEventListener('input',()=>{if(box.innerText.includes('Please find'))document.title=t+'-pasted after '+Math.round(performance.now()-began)+' '+seen.join(' ');
          // Then an empty reply again, for a second paste. The page is now busy for longer than the browser lets a paste wait.
          setTimeout(()=>{seen=[];busy=6000;box.innerHTML='<div><br></div>';getSelection().collapse(box.firstChild,0);document.title=t+'-again';},9000);});
        setTimeout(()=>{ready=true;document.title=t+'-ready';},1500);
        </script>
        """);
        using var proc=Process.Start(browser,$"--no-first-run --disable-sync --no-default-browser-check --user-data-dir=\"{folder.FullName}\\profile\" --app=\"{new Uri(path).AbsoluteUri}\"")!;
        try{
            nint h=0;
            for(int i=0;i<160 && !Desktop.Title(h=Desktop.GetForegroundWindow()).Contains(token+"-ready");i++)await Task.Delay(250);
            if(!Desktop.Title(h).Contains(token+"-ready")){Console.WriteLine("Page did not open: "+Desktop.Title(h));return 6;}
            await Task.Delay(1500);
            var clock=Stopwatch.StartNew();
            var field=await Desktop.InitialTarget(h);
            Console.WriteLine($"{(field==null?"No field":"Field found")} after {clock.ElapsedMilliseconds} ms");
            if(field==null)return 15;
            Clipboard.SetText("Previous");
            string result=await Desktop.Insert(h,field,"Please find attached",true,CancellationToken.None);
            Console.WriteLine(result+" · page: "+Desktop.Title(h).Replace(token,"")+" · clipboard restored: "+(Clipboard.GetText()=="Previous"));
            Console.WriteLine("Trace: "+Desktop.Trace);
            if(!Desktop.Title(h).Contains("-pasted"))for(int late=1;late<=12;late++){await Task.Delay(1000);if(late%3==0 || Desktop.Title(h).Contains("-pasted")){Console.WriteLine($"Later {late} s: "+Desktop.Title(h).Replace(token,"")+" · field: "+(Desktop.Read(h,field)?.Replace("\n","|")??"unreadable"));if(Desktop.Title(h).Contains("-pasted"))break;}}
            if(result!="Paste sent" || !Desktop.Title(h).Contains("-pasted") || Clipboard.GetText()!="Previous")return 16;
            for(int i=0;i<75 && !Desktop.Title(h).Contains("-again");i++)await Task.Delay(200);
            await Task.Delay(1000);
            // As if the page had been in use for a while.
            Desktop.Woke=default;clock.Restart();
            result=await Desktop.Insert(h,field,"Please find attached",true,CancellationToken.None);
            long took=clock.ElapsedMilliseconds;
            // The title can change a moment after the text.
            for(int i=0;i<30 && !Desktop.Title(h).Contains("-pasted");i++)await Task.Delay(100);
            Console.WriteLine($"Second: {result} after {took} ms, title after {clock.ElapsedMilliseconds} · page: {Desktop.Title(h).Replace(token,"")} · {Desktop.Trace}");
            return result=="Paste sent" && Desktop.Title(h).Contains("-pasted") && Clipboard.GetText()=="Previous"?0:17;
        }finally{if(!proc.HasExited)proc.Kill(true);}
    }
    // A chat like Claude's: its editor library, a long conversation, and a reply that is still being written.
    static async Task<int> Chat(string browser){
        if(Environment.GetEnvironmentVariable("GITHUB_ACTIONS")!="true")return 2;
        var folder=Directory.CreateTempSubdirectory();
        var token=Guid.NewGuid().ToString("N");
        var path=Path.Combine(folder.FullName,"index.html");
        File.WriteAllText(path,"<meta charset=utf-8><title>"+token+"</title>"+"""
        <div id="list" role="log" aria-live="polite" style="height:300px;overflow:auto"></div><div id="place"></div><input aria-label="Search chats">
        <script type="module">
        import {Editor} from 'https://esm.sh/@tiptap/core@2.11.5';
        import StarterKit from 'https://esm.sh/@tiptap/starter-kit@2.11.5';
        const t=document.title,list=document.querySelector('#list');let editor,still=0,drawn=0;
        list.innerHTML=Array.from({length:1500},(_,i)=>`<div><h3>Reply ${i}</h3><p>Some <b>text</b> with <a href="#${i}">a link</a> and <code>code</code>.</p><ul><li>One</li><li>Two</li></ul><button>Copy</button></div>`).join('')+'<p id="now"></p>';
        const show=()=>document.title=t+'|'+drawn+','+editor.getText({blockSeparator:'/'}).length+'|'+editor.getText({blockSeparator:'/'}).replace(/\n/g,'/');
        const draw=()=>{editor?.destroy();editor=new Editor({element:document.querySelector('#place'),extensions:[StarterKit],autofocus:true,
            editorProps:{attributes:{role:'textbox','aria-label':'Write your prompt','aria-multiline':'true'}},
            onUpdate:()=>{show();clearTimeout(still);still=setTimeout(()=>{editor.commands.clearContent();show();},4000);}});drawn++;show();};
        draw();
        setInterval(()=>document.querySelector('#now').append('word '),100);
        addEventListener('keydown',e=>{if(e.key==='F9')setTimeout(draw,1500);if(e.key==='F10'){e.preventDefault();setTimeout(()=>{draw();setTimeout(()=>document.querySelector('input').focus(),300);},1000);}});
        addEventListener('input',e=>{if(e.target.tagName==='INPUT')document.title=t+'|WRONG BOX';});
        </script>
        """);
        using var proc=Process.Start(browser,$"--no-first-run --disable-sync --no-default-browser-check --user-data-dir=\"{folder.FullName}\\profile\" --app=\"{new Uri(path).AbsoluteUri}\"")!;
        try{
            nint h=0;
            for(int i=0;i<160 && !Desktop.Title(h=Desktop.GetForegroundWindow()).Contains(token+"|1,");i++)await Task.Delay(250);
            if(!Desktop.Title(h).Contains(token+"|1,")){Console.WriteLine("Page did not open: "+Desktop.Title(h));return 6;}
            await Task.Delay(1500);
            var html=new DataObject();html.SetData(DataFormats.UnicodeText,"Previous");html.SetData(DataFormats.Html,"Version:0.9\r\nStartHTML:0000000000\r\n<b>Previous</b>");
            var picture=System.Windows.Media.Imaging.BitmapSource.Create(40,40,96,96,System.Windows.Media.PixelFormats.Bgr32,null,Enumerable.Range(0,6400).Select(i=>(byte)(i*7)).ToArray(),160);
            var shot=new DataObject();shot.SetImage(picture);
            var png=new MemoryStream();var encoder=new System.Windows.Media.Imaging.PngBitmapEncoder();encoder.Frames.Add(System.Windows.Media.Imaging.BitmapFrame.Create(picture));encoder.Save(png);shot.SetData("PNG",png);
            // The newer picture form, which browsers store.
            static void Version5(System.Windows.Media.Imaging.BitmapSource image){
                var raw=new byte[6400];image.CopyPixels(raw,160,0);for(int i=3;i<raw.Length;i+=4)raw[i]=255;
                var file=new MemoryStream();var w=new BinaryWriter(file);
                w.Write(124);w.Write(40);w.Write(-40);w.Write((short)1);w.Write((short)32);w.Write(3);w.Write(6400);w.Write(0);w.Write(0);w.Write(0);w.Write(0);
                w.Write(0xFF0000);w.Write(0xFF00);w.Write(0xFF);w.Write(0xFF000000);w.Write(0x73524742);w.Write(new byte[36]);w.Write(new byte[12]);w.Write(4);w.Write(0);w.Write(0);w.Write(0);
                w.Write(raw);
                var data=new ClipboardCopy();data.parts.Add((17,file.ToArray()));if(!data.Restore().GetAwaiter().GetResult())throw new Exception("Picture not stored");
            }
            // What another program would now paste.
            static string Held(){
                for(int i=0;i<20;i++)try{
                    var image=Clipboard.GetImage();string pixels="";
                    if(image!=null){// The fourth byte of a pixel is unused in a plain picture, so compare the three colours.
                    int line=(image.PixelWidth*3+3)/4*4;var raw=new byte[line*image.PixelHeight];new System.Windows.Media.Imaging.FormatConvertedBitmap(image,System.Windows.Media.PixelFormats.Bgr24,null,0).CopyPixels(raw,line,0);pixels=image.PixelWidth+"x"+image.PixelHeight+" "+image.Format+" "+Convert.ToHexString(raw[..12])+" "+Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(raw))[..12];}
                    return Clipboard.GetText()+"|"+Clipboard.GetData(DataFormats.Html)+"|"+(Clipboard.GetData("PNG") as MemoryStream)?.Length+"|"+pixels;
                }catch(System.Runtime.InteropServices.ExternalException){Thread.Sleep(50);}
                return "unreadable";
            }
            int failed=0;
            foreach(var (name,text,before,redraw) in new (string,string,Action,bool)[]{
                ("plain","First sample line",()=>Clipboard.SetText("Previous"),false),
                ("plain, two lines","First sample\nsecond line",()=>Clipboard.SetText("Previous"),false),
                ("web text copied","First sample line",()=>Clipboard.SetDataObject(html,true),false),
                ("web text copied, two lines","First sample\nsecond line",()=>Clipboard.SetDataObject(html,true),false),
                ("picture copied","First sample line",()=>Clipboard.SetImage(picture),false),
                ("picture copied, two lines","First sample\nsecond line",()=>Clipboard.SetImage(picture),false),
                ("picture copied, long text",string.Join("\n",Enumerable.Range(0,120).Select(i=>"Line "+i+" with some ordinary words in it.")),()=>Clipboard.SetImage(picture),false),
                ("screenshot copied, long text",string.Join("\n",Enumerable.Range(0,120).Select(i=>"Part "+i+" with some ordinary words in it.")),()=>Clipboard.SetDataObject(shot,true),false),
                ("browser picture copied, long text",string.Join("\n",Enumerable.Range(0,120).Select(i=>"Item "+i+" with some ordinary words in it.")),()=>Version5(picture),false),
                ("web text copied, long text",string.Join("\n",Enumerable.Range(0,120).Select(i=>"Row "+i+" with some ordinary words in it.")),()=>Clipboard.SetDataObject(html,true),false),
                ("editor redrawn, picture copied","First sample\nsecond line",()=>Clipboard.SetImage(picture),true),
                ("editor redrawn","First sample line",()=>Clipboard.SetText("Previous"),true)}){
                before();string held=Held();
                // As the app does: find the field when speech starts, insert when it ends.
                var clock=Stopwatch.StartNew();var start=Desktop.InitialTarget(h);
                if(redraw)System.Windows.Automation.AutomationElement.FocusedElement?.ToString();
                if(redraw)Desktop.Tap(0x78);
                await Task.Delay(3000);
                var field=await start;long found=clock.ElapsedMilliseconds;string source=field==null?"later":"at start";field??=Desktop.Target(h);
                string result=await Desktop.Insert(h,field,text,true,CancellationToken.None);long took=clock.ElapsedMilliseconds;
                bool arrived=false;string wanted=text.Replace("\n","/");
                bool Whole()=>int.TryParse(Desktop.Title(h).Split('|')[1].Split(',')[^1],out int n) && n>=wanted.Length;
                for(int i=0;i<40 && !(arrived=Whole() && Desktop.Title(h).Split('|')[^1].Replace("//","/").StartsWith(wanted[..Math.Min(400,wanted.Length)]));i++)await Task.Delay(100);
                Console.WriteLine($"{(arrived?"OK    ":"FAILED")} {name}: {result} · field {source}, {found} ms, done {took} ms · page {(Desktop.Title(h).Replace(token,"") is var p && p.Length>70?p[..70]:p)} · clipboard kept: {Held()==held}");
                if(Held()!=held || name.StartsWith("browser"))Console.WriteLine("Before: "+held.Replace("\n"," ")+"\nAfter:  "+Held().Replace("\n"," ")+" · "+string.Join(",",Clipboard.GetDataObject()?.GetFormats(false)??[]));
                if(!arrived || Held()!=held)failed++;
                await Task.Delay(5000);
            }
            // The box was redrawn and then the person moved to another one. Nothing may be typed there.
            var first=Desktop.Target(h);Desktop.Tap(0x79);await Task.Delay(3000);
            string moved=await Desktop.Insert(h,first,"Wrong box",true,CancellationToken.None);await Task.Delay(500);
            bool safe=first!=null && moved=="Focus changed" && !Desktop.Title(h).Contains("WRONG");
            Console.WriteLine($"{(safe?"OK    ":"FAILED")} moved to another box: {moved}");
            return failed==0 && safe?0:18;
        }finally{if(!proc.HasExited)proc.Kill(true);}
    }
    static async Task<int> Test(){
        if(Environment.GetEnvironmentVariable("GITHUB_ACTIONS")!="true")return 2;
        var folder=Directory.CreateTempSubdirectory();
        var token=Guid.NewGuid().ToString("N");
        var path=Path.Combine(folder.FullName,"index.html");
        File.WriteAllText(path,"<title>"+token+"</title>"+"""
        <div contenteditable="true" id="prompt-textarea" role="textbox"> </div>
        <dialog><label>Description<textarea id="description"></textarea></label><button>Save</button></dialog><input id="next"><input type="password" id="secret">
        <script>
        const t=document.title; let box=document.querySelector('div');
        box.focus();
        setTimeout(()=>{
          const fresh=box.cloneNode(true); box.replaceWith(fresh); box=fresh; box.focus();
          document.title=t+'-redrawn';
        },1500);
        document.addEventListener('keydown',e=>{if(e.key==='Enter')document.title='SUBMITTED'});
        document.addEventListener('input',()=>{
          if(document.querySelector('textarea').value==='Local sample description'){document.title=t+'-verified';
            setTimeout(()=>{document.querySelector('textarea').value='Local Nemotron description';document.title=t+'-edited';},2500);
            setTimeout(()=>{document.querySelector('dialog').close();box.innerText='Meet Nemotron today';box.focus();getSelection().selectAllChildren(box);document.title=t+'-rich';},6000);
            return;}
          if(box.innerText.includes('FlowTest') && box.innerText.includes('second')){
            document.title=t+'-pasted';
            setTimeout(()=>document.querySelector('#next').focus(),150);
            setTimeout(()=>document.querySelector('#secret').focus(),2300);
            setTimeout(()=>{document.querySelector('dialog').showModal();document.querySelector('textarea').focus();document.title=t+'-dialog';},5000);
          }
        });
        </script>
        """);
        string edge=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFilesX86),"Microsoft/Edge/Application/msedge.exe");
        using var proc=Process.Start(edge,$"--no-first-run --disable-sync --no-default-browser-check --force-renderer-accessibility --user-data-dir=\"{folder.FullName}\\profile\" --app=\"{new Uri(path).AbsoluteUri}\"")!;
        try {
            for(int i=0;i<50;i++){
                await Task.Delay(250);
                var h=Desktop.GetForegroundWindow();
                if(h==0 || Desktop.App(h).ToLowerInvariant()!="msedge")continue;
                var window=AutomationElement.FromHandle(h);
                if(!window.Current.Name.Contains(token))continue;
                var field=Desktop.Target(h);
                if(field==null)continue;
                for(int wait=0;wait<40 && !window.Current.Name.Contains(token+"-redrawn");wait++)await Task.Delay(100);
                var refreshed=Desktop.Target(h);
                if(refreshed==null || refreshed.FieldId!="prompt-textarea" || refreshed.Document==null)return 7;
                Console.WriteLine("Redrawn prompt in same document. Runtime identity changed: "+!System.Linq.Enumerable.SequenceEqual(field.Id,refreshed.Id));
                Clipboard.SetText("Previous");
                string result=await Desktop.Insert(h,field,"FlowTest\nsecond",true,CancellationToken.None);
                Console.WriteLine(result);
                Console.WriteLine("Page: "+window.Current.Name.Replace(token,"")+" · clipboard restored: "+(Clipboard.GetText()=="Previous"));
                if(!window.Current.Name.Contains(token+"-pasted") || Clipboard.GetText()!="Previous"){
                    // Say what happened, so an occasional failure can be explained.
                    string held=Clipboard.GetText();var seen=AutomationElement.FocusedElement?.Current;
                    Console.WriteLine($"Clipboard: {held.Replace("\n","|")} · focus: {seen?.AutomationId}/{seen?.ClassName} in {Desktop.App(Desktop.GetForegroundWindow())}");
                    await Task.Delay(2000);
                    Console.WriteLine("Two seconds later: "+window.Current.Name.Replace(token,"")+" · field: "+Desktop.Read(h,field)?.Replace("\n","|"));
                }
                if(result!="Paste sent" || !window.Current.Name.Contains(token+"-pasted") || Clipboard.GetText()!="Previous")return 3;
                string wrong=await Desktop.Insert(h,field,"Wrong field",true,CancellationToken.None);
                Console.WriteLine("Insert after focus moved: "+wrong);
                if(wrong!="Focus changed")return 4;
                await Task.Delay(2400);
                if(!AutomationElement.FocusedElement.Current.IsPassword || Desktop.Target(h)!=null)return 5;
                for(int i2=0;i2<60 && !window.Current.Name.Contains(token+"-dialog");i2++)await Task.Delay(100);
                var description=await Desktop.InitialTarget(h);
                if(description==null || description.FieldId!="description")return 8;
                if(await Desktop.Insert(h,description,"Local sample description",true,CancellationToken.None)!="Paste sent" ||
                   !window.Current.Name.Contains(token+"-verified") || Clipboard.GetText()!="Previous")return 9;
                Console.WriteLine("Verified dialog textarea insertion");
                // Learning from corrections depends on reading a field again after it was edited.
                if(Desktop.Read(h,description)?.Trim()!="Local sample description")return 10;
                for(int i3=0;i3<60 && !window.Current.Name.Contains(token+"-edited");i3++)await Task.Delay(100);
                await Task.Delay(200);
                if(Desktop.Read(h,description)?.Trim()!="Local Nemotron description")return 11;
                for(int i4=0;i4<60 && !window.Current.Name.Contains(token+"-rich");i4++)await Task.Delay(100);
                await Task.Delay(300);
                var rich=Desktop.Target(h);
                if(Desktop.Read(h,description)!=null || rich==null || Desktop.Read(h,rich)?.Contains("Meet Nemotron today")!=true)return 12;
                Console.WriteLine("Read edited text in a form field and a rich editor");
                string? chosen=await Desktop.Selection(h,rich,CancellationToken.None);
                Console.WriteLine("Selection: "+chosen);
                if(chosen?.Trim()!="Meet Nemotron today" || await Desktop.Insert(h,rich,"Shorter",true,CancellationToken.None)!="Paste sent")return 13;
                await Task.Delay(300);
                if(Desktop.Read(h,rich)?.Trim()!="Shorter" || await Desktop.Selection(h,rich,CancellationToken.None)!=null || Clipboard.GetText()!="Previous")return 14;
                Console.WriteLine("Replaced selected text");
                Console.WriteLine("Passed multiline paste, clipboard restoration, changed focus and password checks");
                return 0;
            }
            Console.WriteLine("No focused editor in the runner desktop");return 6;
        } finally {if(!proc.HasExited)proc.Kill(true);}
    }
}