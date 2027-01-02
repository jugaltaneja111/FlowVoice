using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Threading;

namespace FlowVoice;
// Opens a page titled like a Meet call in a real browser, with FlowVoice open behind it, and presses Start note on the bar.
// Then uses the side button, Esc, double taps and the paste shortcut over a second page that counts what reaches it,
// and says "press enter" in a third one that sends on Enter.
sealed partial class Program {
    [StructLayout(LayoutKind.Sequential)] struct Spot {public int X,Y;}
    [DllImport("user32.dll")] static extern bool SetCursorPos(int x,int y);
    [DllImport("user32.dll")] static extern void mouse_event(uint flags,int x,int y,int data,nint extra);
    [DllImport("user32.dll")] static extern nint WindowFromPoint(Spot at);
    [DllImport("user32.dll")] static extern nint GetAncestor(nint window,uint type);
    static IEnumerable<T> Find<T>(DependencyObject root) where T:DependencyObject{
        for(int i=0;i<VisualTreeHelper.GetChildrenCount(root);i++){
            var child=VisualTreeHelper.GetChild(root,i);if(child is T hit)yield return hit;
            foreach(var more in Find<T>(child))yield return more;
        }
    }
    static void Press(FrameworkElement on){
        var at=on.PointToScreen(new Point(on.ActualWidth/2,on.ActualHeight/2));
        SetCursorPos((int)at.X,(int)at.Y);mouse_event(2,0,0,0,0);mouse_event(4,0,0,0,0);
    }
    [DllImport("user32.dll")] static extern void keybd_event(byte key,byte scan,uint flags,nint extra);
    static void KeyDown(params byte[] keys){foreach(byte k in keys)keybd_event(k,0,0,0);}
    static void KeyUp(params byte[] keys){foreach(byte k in keys)keybd_event(k,0,2,0);}
    // The bar is kept up to date while waiting, as when the app runs.
    void Wait(int ms){for(var clock=Stopwatch.StartNew();clock.ElapsedMilliseconds<ms;){Tick();Settle(100);}}
    void Inputs(string browser,string home,Action<string> say,Action<bool,string> need,Action<string> shot){
        string path=Path.Combine(home,"inputs.html");
        File.WriteAllText(path,"""
            <meta charset=utf-8><title>inputs</title><textarea autofocus style="width:90%;height:90vh;font-size:24px"></textarea><script>
            let esc=0,back=0;const box=document.querySelector('textarea');
            const show=()=>document.title='inputs|'+esc+'|'+back+'|'+box.value;
            for(let i=0;i<9;i++)history.pushState(i,'');
            addEventListener('popstate',()=>{back++;show();});addEventListener('keydown',e=>{if(e.key==='Escape'){esc++;show();}});box.addEventListener('input',show);show();
            </script>
            """);
        using var opened=Process.Start(browser,$"--no-first-run --user-data-dir=\"{home}\\profile\" --app=\"{new Uri(path).AbsoluteUri}\"");
        nint page=0;for(int i=0;i<80 && !Desktop.Title(page=Desktop.GetForegroundWindow()).StartsWith("inputs|");i++)Settle(250);
        need(Desktop.Title(page).StartsWith("inputs|"),"the second page is in front");
        string Seen(){var parts=Desktop.Title(page).Split('|');return parts.Length>2?parts[1]+"|"+parts[2]:Desktop.Title(page);}
        var spot=System.Windows.Forms.Screen.PrimaryScreen!.WorkingArea;SetCursorPos(spot.Left+spot.Width/2,spot.Top+spot.Height/2);
        mouse_event(2,0,0,0,0);mouse_event(4,0,0,0,0);Wait(500);
        void Side(bool down)=>mouse_event(down?0x80u:0x100u,0,0,1,0);
        Side(true);Side(false);Wait(1200);need(Seen()=="0|1","switched off, the side button goes back in the browser: "+Seen());

        pretend=()=>new PretendMic(true);store.Put("mouse-button","Back");input.Side(SideButton);Wait(300);
        Side(true);Wait(1500);need(mic!=null && !quiet,"holding the side button records");
        Wait(2500);need(quiet,"three seconds without sound bring the warning");shot("4-silent");
        Side(false);Wait(900);need(mic==null && notice==Microphone.Silent,"letting go ends it, and silence is not transcribed: "+notice);
        need(Seen()=="0|1","the browser did not go back: "+Seen());
        store.Put("mouse-button","");input.Side(SideButton);Wait(300);
        Side(true);Side(false);Wait(1200);need(Seen()=="0|2","switched off again, it goes back: "+Seen());

        pretend=()=>new PretendMic(false);Toggle(false);Wait(3600);need(mic!=null && !quiet,"with sound there is no warning");
        KeyDown(27);KeyUp(27);Wait(900);need(mic==null && notice=="Cancelled","Esc cancels a dictation: "+notice);
        need(Seen()=="0|2","the page did not get that Esc: "+Seen());
        KeyDown(27);KeyUp(27);Wait(700);need(Seen()=="1|2","the next Esc goes to the page: "+Seen());

        need(ApplyShortcut(dictation,dictation.Chord,false) && ApplyShortcut(pasting,pasting.Chord,false),"the shortcuts are free");
        KeyDown(17,16,68);Wait(900);need(mic!=null,"holding the shortcut records");
        KeyDown(27);KeyUp(27);Wait(700);need(mic==null && notice=="Cancelled","Esc cancels while the shortcut is held");KeyUp(68,16,17);Wait(900);
        need(Desktop.GetForegroundWindow()==page && Seen()=="1|2","nothing else opened, such as Task Manager: "+Desktop.Title(Desktop.GetForegroundWindow()));

        Spoken("कल meeting at 5","");
        KeyDown(17,18,16,86);Settle(80);KeyUp(86,16,18,17);
        string told="";for(int i=0;i<60 && (busy || !Desktop.Title(page).EndsWith("at 5"));i++){Wait(200);if(notice!="")told=notice;}
        need(Desktop.Title(page).EndsWith("|कल meeting at 5"),"the last dictation is pasted again: "+Desktop.Title(page)+" · "+told);shot("5-pasted");
        // One short press only gives a hint. Two keep the recording going until the next press.
        void Tap(){KeyDown(17,16,68);Settle(90);KeyUp(68,16,17);}
        Wait(500);Tap();Wait(1300);need(mic==null && notice.StartsWith("Hold ") && notice.Contains("twice"),"one short press is not a dictation: "+notice);
        Tap();Settle(120);Tap();Wait(1500);need(mic!=null && locked,"a double tap keeps recording with the keys up");shot("6-locked");
        KeyDown(27);KeyUp(27);Wait(700);need(mic==null && notice=="Cancelled","Esc cancels it as well: "+notice);
        Tap();Settle(120);KeyDown(17,16);KeyDown(68);Wait(1200);KeyUp(68,16,17);Wait(900);need(mic!=null && locked,"the second press may be held a while");
        pretendSaid="";KeyDown(17,16,68);Wait(300);KeyUp(68,16,17);for(int i=0;i<30 && (mic!=null || busy);i++)Wait(200);need(mic==null && notice.StartsWith("No speech"),"one more press finishes it: "+notice);
        store.Put("double-tap","no");Tap();Wait(900);need(mic==null && !locked,"switched off, a short press ends at once: "+notice);store.Put("double-tap","yes");
        store.Put("mouse-button","Back");input.Side(SideButton);Wait(300);
        Side(true);Settle(90);Side(false);Settle(120);Side(true);Settle(90);Side(false);Wait(900);need(mic!=null && locked,"the mouse button can be tapped twice too");
        Side(true);Side(false);for(int i=0;i<30 && (mic!=null || busy);i++)Wait(200);need(mic==null,"and pressed once to finish");
        store.Put("mouse-button","");input.Side(SideButton);Wait(300);
        Enters(browser,home,say,need,shot);
        foreach(var slot in Hotkeys)if(slot.Id!=0)Desktop.UnregisterHotKey(handle,slot.Id);
    }
    // Whole dictations into a chat that sends on Enter, with made-up speech.
    void Enters(string browser,string home,Action<string> say,Action<bool,string> need,Action<string> shot){
        string path=Path.Combine(home,"chat.html");
        File.WriteAllText(path,"""
            <meta charset=utf-8><title>chat</title><div id=log style="height:40vh"></div>
            <div id=box contenteditable role=textbox aria-label="Message" aria-multiline=true style="font-size:24px;min-height:60px;border:1px solid"></div><input id=other aria-label="Search"><script>
            let sent=0,last='',mode='';const box=document.querySelector('#box'),other=document.querySelector('#other');
            const show=()=>document.title='chat|'+mode+'|'+sent+'|'+last+'|'+box.innerText.trim();
            box.addEventListener('keydown',e=>{if(e.key==='Enter' && !e.shiftKey){e.preventDefault();sent++;last=box.innerText.trim();box.innerHTML='';show();}});
            other.addEventListener('keydown',e=>{if(e.key==='Enter'){sent+=100;show();}});
            // F8 refuses new text, F9 moves to another field as soon as text arrives, F7 is normal again.
            addEventListener('keydown',e=>{const next={F7:'normal',F8:'refuse',F9:'move'}[e.key];if(next){e.preventDefault();mode=next;box.innerHTML='';box.focus();show();}});
            box.addEventListener('beforeinput',e=>{if(mode==='refuse')e.preventDefault();});
            box.addEventListener('input',()=>{show();if(mode==='move')other.focus();});
            box.focus();mode='normal';show();
            </script>
            """);
        using var opened=Process.Start(browser,$"--no-first-run --user-data-dir=\"{home}\\profile\" --app=\"{new Uri(path).AbsoluteUri}\"");
        nint page=0;for(int i=0;i<80 && !Desktop.Title(page=Desktop.GetForegroundWindow()).StartsWith("chat|");i++)Settle(250);
        need(Desktop.Title(page).StartsWith("chat|"),"the chat is in front");Wait(1500);
        string Page(){string t=Desktop.Title(page);return t[(t.IndexOf('|')+1)..];}
        pretend=()=>new PretendMic(false);store.Put("save","no");store.Put("cleanup","Local");
        void Say(string words){
            pretendSaid=words;KeyDown(17,16,68);Wait(900);KeyUp(68,16,17);
            for(int i=0;i<100 && (mic!=null || busy || i<3);i++)Wait(200);
            Wait(700);say("Said: "+words+" · bar: "+notice+" · page: "+Page());
        }
        void Mode(byte key){KeyDown(key);KeyUp(key);Wait(500);}
        Say("Off by default press enter");need(Page()=="normal|0||Off by default press enter" && notice=="Paste sent","switched off, the words are typed");
        Mode(0x76);store.Put("say-enter","yes");
        Say("Meet on Thursday, no, Wednesday. Press enter.");need(Page()=="normal|1|Meet on Wednesday.|" && notice.EndsWith("Enter pressed"),"the correction is tidied and the message is sent once");shot("7-sent");
        Say("Meet on Wednesday. Press enter.");need(Page()=="normal|2|Meet on Wednesday.|","the same words again are sent again");
        Say("Then press enter");need(Page()=="normal|2|Meet on Wednesday.|Then press enter","an instruction is only typed");
        Mode(0x77);Say("Not taken press enter");need(Page().StartsWith("refuse|2|") && !notice.Contains("Enter pressed"),"nothing is sent when the text does not arrive");
        Mode(0x78);Say("Moved away press enter");need(Page()=="move|2|Meet on Wednesday.|Moved away" && notice.Contains("Enter not pressed"),"nothing is sent when another field has the focus");
        Mode(0x76);Say("Press enter");need(Page()=="normal|2|Meet on Wednesday.|" && notice.StartsWith("Say your text first"),"the words alone press nothing");
        store.Put("say-enter","no");
        // "Scratch that" on its own takes back the dictation before it, and nothing else.
        Mode(0x76);Say("First line stays.");Say("Second line goes.");need(Page().EndsWith("|First line stays.Second line goes."),"two dictations");
        Say("Scratch that.");need(Page().EndsWith("|First line stays.") && notice.StartsWith("Removed"),"only the last one is taken back");shot("8-scratched");
        Say("कल शाम को ऑफ़िस में मीटिंग है।");Say("स्क्रैच दैट");need(Page().EndsWith("|First line stays.") && notice.StartsWith("Removed"),"Hindi too");
        KeyDown(17,16,18,86);Settle(80);KeyUp(86,18,16,17);for(int i=0;i<30 && (busy || !Page().EndsWith("है।"));i++)Wait(200);need(Page().EndsWith("|First line stays.कल शाम को ऑफ़िस में मीटिंग है।"),"the paste shortcut brings it back");
        Say("Scratch that.");need(Page().EndsWith("|First line stays."),"and it can be taken back again");
        Say("Typed after it");KeyDown(88);KeyUp(88);Wait(400);Say("Scratch that.");need(Page().EndsWith("|First line stays.Typed after itx") && notice.Contains("has changed"),"text the person added is safe: "+notice);
        KeyDown(8);KeyUp(8);Wait(400);Say("Scratch that.");need(Page().EndsWith("|First line stays."),"once it is as it was, it works");
        string talk=string.Join(" ",Enumerable.Repeat("We checked the sales invoices and the purchase invoices for the whole quarter. Two of them had no papers, so we asked for those.",2))+" Now let me talk about the office move. The new place is ready and the movers will come on Sunday morning. Please label each box with your name.";
        Say(talk);bool split=last.Contains('\n');say("Paragraphs: "+last.Replace("\n","/"));need(split,"a long dictation has paragraphs");
        Say("Scratch that.");need(Page().EndsWith("|First line stays."),"paragraphs are taken back as well");
        Say("Left alone.");typed=typed!.Value with{At=typed.Value.At-ScratchThat.Window-5000};Say("Scratch that.");need(Page().EndsWith("Left alone.Scratch that."),"after a minute the words are typed");
        store.Put("scratch-that","no");Mode(0x76);Say("One.");Say("Scratch that.");need(Page().EndsWith("|One.Scratch that."),"switched off, the words are typed");store.Put("scratch-that","yes");
        Say("Two.");KeyDown(9);KeyUp(9);Wait(400);Say("Scratch that.");need(Page().EndsWith("Two.") && !notice.StartsWith("Removed"),"nothing is taken from another field: "+notice);
        try{opened!.Kill(true);}catch{}
        // A plain Windows app.
        using var pad=Process.Start("notepad.exe");nint paper=0;for(int i=0;i<60 && Desktop.App(paper=Desktop.GetForegroundWindow()).ToLowerInvariant()!="notepad";i++)Settle(250);
        need(Desktop.App(paper).ToLowerInvariant()=="notepad","Notepad is in front");Wait(800);
        string Paper()=>Desktop.Target(paper) is {} sheet?Desktop.Read(paper,sheet)??"unreadable":"no field";
        Say("Keep this line.");Say("Take this one back.");say("Notepad: "+Paper());Say("Scratch that.");need(Paper()=="Keep this line." && notice.StartsWith("Removed"),"it works in Notepad: "+Paper()+" · "+notice);
        Say(talk);Say("Scratch that.");need(Paper()=="Keep this line.","and with paragraphs: "+Paper());
        try{pad!.Kill(true);}catch{}
        pretendSaid=null;
    }
    // The newest dictation follows edits and deletions in History.
    void CheckLast(){
        void Need(bool ok){if(!ok)throw new Exception("Last dictation");}
        Spoken("unsaved","");Need(LastDictation=="unsaved");
        string id=store.SaveText("first",null,"Natural",false);Spoken("first",id);store.Put(id,"edited");Need(LastDictation=="edited");
        store.Remove(id);Need(LastDictation=="");Spoken("","");
    }
    static int Front(string folder,string browser){
        picturing=true;Directory.CreateDirectory(folder);var log=new List<string>();Process? page=null;
        var home=Directory.CreateTempSubdirectory();
        void Say(string what){log.Add(what);File.WriteAllLines(Path.Combine(folder,"result.txt"),log);}
        void Need(bool ok,string what){Say((ok?"Yes: ":"NO: ")+what);if(!ok)throw new Exception(what);}
        void Shot(string name){
            var area=System.Windows.Forms.Screen.PrimaryScreen!.Bounds;
            using var picture=new System.Drawing.Bitmap(area.Width,area.Height);
            using(var g=System.Drawing.Graphics.FromImage(picture))g.CopyFromScreen(area.Location,System.Drawing.Point.Empty,area.Size);
            picture.Save(Path.Combine(folder,name+".png"));
        }
        try{
            var app=new Program(true);app.Sample();app.Shell();app.store.Put("detect","yes");app.store.Put("key","x");
            app.Open("Home");app.main.Show();
            app.bar.SizeChanged+=(_,_)=>{var r=SystemParameters.WorkArea;app.bar.Left=r.Left+(r.Width-app.bar.ActualWidth)/2;app.bar.Top=r.Bottom-app.bar.ActualHeight-5;};
            app.Draw();app.bar.Show();app.handle=new WindowInteropHelper(app.bar).Handle;Desktop.KeepInactive(app.handle);HwndSource.FromHwnd(app.handle)!.AddHook(app.Hook);
            string file=Path.Combine(home.FullName,"call.html");
            File.WriteAllText(file,"<meta charset=utf-8><title>Meet \u2013 abc-defg-hij</title><body style='background:#202124;color:white;font:32px sans-serif'><p>A page titled like a call");
            page=Process.Start(browser,$"--no-first-run --disable-sync --no-default-browser-check --start-maximized --user-data-dir=\"{home.FullName}\\profile\" \"{new Uri(file).AbsoluteUri}\"");
            nint call=0;
            for(int i=0;i<120 && !Desktop.Title(call=Desktop.GetForegroundWindow()).StartsWith("Meet ");i++)app.Settle(250);
            Say("In front: "+Desktop.App(call)+" · "+Desktop.Title(call));
            Need(Desktop.Title(call).StartsWith("Meet "),"the browser is in front");
            Need(app.main.IsVisible && !app.main.IsActive,"FlowVoice is open behind it");
            var clock=Stopwatch.StartNew();
            while(app.prompt=="" && clock.ElapsedMilliseconds<15000){app.Tick();app.Settle(400);}
            Need(app.prompt=="Google Meet","the bar offers to take notes, after "+clock.ElapsedMilliseconds/1000+" s without a microphone");
            app.Settle(400);Shot("1-offer");
            Window? ask=null;Exception? wrong=null;
            var look=new DispatcherTimer{Interval=TimeSpan.FromSeconds(2)};
            look.Tick+=(_,_)=>{
                // Still open after Cancel was pressed. Close it, so that the check ends.
                if(ask!=null){look.Stop();if(ask.IsVisible){wrong??=new Exception("Cancel did not close the question");ask.Close();}return;}
                ask=app.Windows.Cast<Window>().FirstOrDefault(w=>w.IsVisible && w!=app.main && w!=app.bar);
                try{
                    Shot("2-question");
                    Need(ask!=null,"Start note opens the question");
                    nint id=new WindowInteropHelper(ask!).Handle;var middle=ask!.PointToScreen(new Point(ask.ActualWidth/2,ask.ActualHeight/2));
                    Need(GetAncestor(WindowFromPoint(new(){X=(int)middle.X,Y=(int)middle.Y}),2)==id,"the question is in front of the browser");
                    Need(Desktop.GetForegroundWindow()==id,"the question has the keyboard");
                    Need(Find<CheckBox>(ask).Single().IsChecked==false,"only listening is not ticked");
                    Need(app.prompt=="","the bar no longer offers");
                    Press(Find<Button>(ask).First(b=>b.IsCancel));
                }catch(Exception e){wrong=e;ask?.Close();}
                if(ask==null)look.Stop();
            };
            look.Start();Press(Find<Button>(app.bar).First(b=>b.Content as string=="Start note"));app.Settle(4500);
            if(wrong!=null)throw wrong;
            Need(ask!=null && !ask.IsVisible,"Cancel closes it");
            Need(Desktop.GetForegroundWindow()==call,"the browser is in front again");
            clock.Restart();while(app.prompt=="" && clock.ElapsedMilliseconds<10000){app.Tick();app.Settle(400);}
            Need(app.prompt=="","the same call is not offered twice");
            Shot("3-after");
            app.store.Put("detect","no");app.Inputs(browser,home.FullName,Say,Need,Shot);
            app.exiting=true;app.input.Dispose();app.store.Dispose();app.tray.Dispose();return 0;
        }catch(Exception e){Say(e.ToString());try{Shot("failed");}catch{}return 1;}
        finally{try{page?.Kill(true);}catch{}}
    }
}
