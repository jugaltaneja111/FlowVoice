using System;
using System.Diagnostics;
using System.IO;
using System.Windows;
using System.Windows.Threading;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Automation;
namespace FlowVoice;
class BrowserCheck {
    [System.Runtime.InteropServices.DllImport("user32.dll")] static extern nint GetOpenClipboardWindow();
    [System.Runtime.InteropServices.DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(nint handle,out uint pid);
    [System.Runtime.InteropServices.DllImport("user32.dll")] static extern uint GetClipboardSequenceNumber();
    // Notes which program has the clipboard open, and when, until cancelled.
    static Task<string> Watch(CancellationToken token)=>Task.Factory.StartNew(()=>{
        var clock=Stopwatch.StartNew();var log=new System.Text.StringBuilder();nint last=0;uint number=GetClipboardSequenceNumber();long since=0;
        while(!token.IsCancellationRequested){
            nint now=GetOpenClipboardWindow();uint current=GetClipboardSequenceNumber();
            if(current!=number){log.Append($" [{clock.ElapsedMilliseconds} changed]");number=current;}
            if(now!=last){
                if(last!=0)log.Append($"-{clock.ElapsedMilliseconds-since}ms");
                if(now!=0){GetWindowThreadProcessId(now,out uint pid);string name;try{name=Process.GetProcessById((int)pid).ProcessName;}catch{name="?";}log.Append($" {clock.ElapsedMilliseconds} {name}");since=clock.ElapsedMilliseconds;}
                last=now;
            }
            Thread.SpinWait(2000);
        }
        return log.ToString();
    },TaskCreationOptions.LongRunning);
    [STAThread] static int Main(string[] args) {
        var app=new Application();
        app.Startup+=async (_,_)=>{
            try {int code=args.Length>0?await Mail(args[0]):await Test();if(code!=0)Console.WriteLine("Failed check "+code);app.Shutdown(code);}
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
        let began=0,ready=false;
        // What reached the page, to explain a paste that never shows. Holds no text.
        const seen=[];
        const note=what=>{seen.push(what+'@'+Math.round(performance.now()));if(ready && !document.title.includes('-pasted'))document.title=t+'-ready '+seen.join(' ');};
        for(const name of ['keydown','keyup'])addEventListener(name,e=>note((name==='keydown'?'+':'-')+e.key+(e.ctrlKey?'^':'')),true);
        addEventListener('paste',e=>note('paste'+e.clipboardData.getData('text/plain').length+(e.clipboardData.types.join('/'))),true);
        for(const name of ['blur','focus'])addEventListener(name,()=>note(name));
        box.addEventListener('keydown',e=>{if(e.ctrlKey && e.key==='v'){began=performance.now();const end=performance.now()+1500;while(performance.now()<end);}});
        box.addEventListener('input',()=>{if(box.innerText.includes('Please find'))document.title=t+'-pasted after '+Math.round(performance.now()-began);});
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
            using var watching=new CancellationTokenSource();var watch=Watch(watching.Token);
            string result=await Desktop.Insert(h,field,"Please find attached",true,CancellationToken.None);
            watching.Cancel();Console.WriteLine("Clipboard users:"+await watch);
            Console.WriteLine(result+" · page: "+Desktop.Title(h).Replace(token,"")+" · clipboard restored: "+(Clipboard.GetText()=="Previous"));
            Console.WriteLine("Trace: "+Desktop.Trace);
            if(!Desktop.Title(h).Contains("-pasted"))for(int late=1;late<=12;late++){await Task.Delay(1000);if(late%3==0 || Desktop.Title(h).Contains("-pasted")){Console.WriteLine($"Later {late} s: "+Desktop.Title(h).Replace(token,"")+" · field: "+(Desktop.Read(h,field)?.Replace("\n","|")??"unreadable"));if(Desktop.Title(h).Contains("-pasted"))break;}}
            return result=="Paste sent" && Desktop.Title(h).Contains("-pasted") && Clipboard.GetText()=="Previous"?0:16;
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