using System;
using System.Diagnostics;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Runtime.InteropServices;
using System.Text;
using System.Windows.Automation;
using System.Windows.Automation.Text;

namespace FlowVoice;
static class Desktop {
    [DllImport("user32.dll")] internal static extern nint GetForegroundWindow();
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(nint handle,out uint pid);
    [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern int GetWindowText(nint h,StringBuilder title,int count);
    [DllImport("user32.dll")] internal static extern bool RegisterHotKey(nint h,int id,uint modifiers,uint key);
    [DllImport("user32.dll")] internal static extern bool UnregisterHotKey(nint h,int id);
    [DllImport("user32.dll")] static extern short GetAsyncKeyState(int key);
    [DllImport("user32.dll")] static extern uint SendInput(uint count,Input[] inputs,int size);
    [StructLayout(LayoutKind.Explicit,Size=40)]
    struct Input {
        [FieldOffset(0)] public uint type;
        [FieldOffset(8)] public ushort vk;
        [FieldOffset(10)] public ushort ch;
        [FieldOffset(12)] public uint flags;
    }
    internal static string App(nint h) {
        try { GetWindowThreadProcessId(h,out uint id); using var p=Process.GetProcessById((int)id); return p.ProcessName; }
        catch { return ""; }
    }
    [DllImport("user32.dll")] static extern bool SetForegroundWindow(nint h);
    // Goes back to the window of another app that was in front.
    internal static void Return(nint window){
        if(window==0 || window==GetForegroundWindow())return;
        GetWindowThreadProcessId(window,out uint pid);
        if(pid!=0 && pid!=Environment.ProcessId)SetForegroundWindow(window);
    }

    [DllImport("user32.dll")] static extern nint GetAncestor(nint h,uint type);
    [DllImport("user32.dll")] static extern uint GetClipboardSequenceNumber();
    internal static bool Browser(string name)=>name.ToLowerInvariant() is "chrome" or "msedge" or "brave" or "firefox" or "vivaldi" or "opera" or "chatgpt" or "msedgewebview2";
    internal static bool SafeText(string text)=>text.Length is >0 and <=20000 &&
        !text.Any(c=>char.IsControl(c) && c!='\n' && c!='\r' && c!='\t');
    static bool BelongsTo(AutomationElement element,nint window) {
        // A web renderer can be hosted by a different process. Check its window ancestry.
        for(AutomationElement? node=element;node!=null;) {
            nint native=node.Current.NativeWindowHandle;
            if(native!=0 && (native==window || GetAncestor(native,2)==window)) return true;
            node=TreeWalker.RawViewWalker.GetParent(node);
        }
        return false;
    }
    [DllImport("user32.dll",EntryPoint="GetWindowLongPtrW")] static extern nint GetStyle(nint window,int index);
    [DllImport("user32.dll",EntryPoint="SetWindowLongPtrW")] static extern nint SetStyle(nint window,int index,nint style);
    internal static void KeepInactive(nint window)=>SetStyle(window,-20,GetStyle(window,-20)|0x08000000);
    internal static bool Down(int key)=>GetAsyncKeyState(key)<0;

    [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern int GetClassName(nint h,StringBuilder name,int count);
    internal enum Host { Editor, WindowsTerminal, Console }
    internal sealed record Editor(int[] Id,int[]? Document,string FieldId,int Pid,Host Kind=Host.Editor,AutomationElement? Node=null,string Label="");
    static Host Identify(string process,string windowClass,string elementClass,string field,ControlType type){
        if((process.ToLowerInvariant() is "windowsterminal" or "windowsterminalpreview" or "wt" ||
            windowClass=="CASCADIA_HOSTING_WINDOW_CLASS") && elementClass=="TermControl")
            return Host.WindowsTerminal;
        if(windowClass=="ConsoleWindowClass" && (type==ControlType.Document || field=="Text Area" || type==ControlType.Window))
            return Host.Console;
        return Host.Editor;
    }
    static string SingleLine(string text)=>System.Text.RegularExpressions.Regex.Replace(text,@"[\r\n\t\u2028\u2029]+"," ").Trim();
    internal static void Tap(ushort key)=>SendInput(2,[new(){type=1,vk=key},new(){type=1,vk=key,flags=2}],40);
    static Input[] PasteKeys(Host host){
        Input[] normal=[new(){type=1,vk=17},new(){type=1,vk=86},new(){type=1,vk=86,flags=2},new(){type=1,vk=17,flags=2}];
        if(host!=Host.WindowsTerminal)return normal;
        return [normal[0],new(){type=1,vk=16},normal[1],normal[2],new(){type=1,vk=16,flags=2},normal[3]];
    }
    internal static void CheckTargets(){
        var terminal=Identify("WindowsTerminal","CASCADIA_HOSTING_WINDOW_CLASS","TermControl","",ControlType.Text);
        if(terminal!=Host.WindowsTerminal ||
           Identify("conhost","ConsoleWindowClass","","Text Area",ControlType.Document)!=Host.Console ||
           Identify("WindowsTerminal","CASCADIA_HOSTING_WINDOW_CLASS","Button","",ControlType.Button)!=Host.Editor ||
           Identify("brave","","Text","",ControlType.Text)!=Host.Editor ||
           !Keys("a\nb").Select(k=>(int)k.vk).SequenceEqual(new[]{0,0,16,13,13,16,0,0}) || !Keys("\n").Select(k=>(int)k.flags).SequenceEqual(new[]{0,0,2,2}) ||
           SingleLine("one\r\ntwo\tthree\u2028four\n")!="one two three four" ||
           !PasteKeys(terminal).Select(k=>(int)k.vk).SequenceEqual(new[]{17,16,86,86,16,17}) ||
           !PasteKeys(Host.Console).Select(k=>(int)k.vk).SequenceEqual(new[]{17,86,86,17}))
            throw new Exception("Terminal routing");
    }
    static bool WritableText(AutomationElement node){
        try {
            if(!node.Current.HasKeyboardFocus || !node.TryGetCurrentPattern(TextPattern.Pattern,out var p))return false;
            var range=((TextPattern)p).GetSelection();
            return range.Length==1 && range[0].GetAttributeValue(TextPattern.IsReadOnlyAttribute) is false;
        } catch {return false;}
    }
    static Editor Snapshot(AutomationElement node) {
        var data=node.Current;
        int[]? document=null;
        var parent=node;
        for(int depth=0;depth<40 && parent!=null;depth++) {
            if(parent.Current.ControlType==ControlType.Document) {
                document=parent.GetRuntimeId();
                break;
            }
            if(parent.Current.ControlType==ControlType.Window)break;
            parent=TreeWalker.RawViewWalker.GetParent(parent);
        }
        return new Editor(node.GetRuntimeId(),document,data.AutomationId??"",data.ProcessId,Host.Editor,node,data.ControlType.Id+"|"+data.Name);
    }
    internal static Editor? Target(nint window) {
        try {
            if(window==0 || window!=GetForegroundWindow())return null;
            GetWindowThreadProcessId(window,out uint pid);
            if(pid==Environment.ProcessId) return null;
            var element=AutomationElement.FocusedElement;
            if(element==null || !BelongsTo(element,window)) return null;
            var name=new StringBuilder(128);
            GetClassName(window,name,name.Capacity);
            var app=App(window);
            var node=element;
            for(int depth=0;depth<5 && node!=null;depth++,node=TreeWalker.RawViewWalker.GetParent(node)) {
                var data=node.Current;
                if(data.IsPassword || !data.IsEnabled) return null;
                var host=Identify(app,name.ToString(),data.ClassName??"",data.AutomationId??"",data.ControlType);
                if(host!=Host.Editor && (depth==0 || (host==Host.WindowsTerminal && element.Current.ControlType==ControlType.Text)))
                    return new Editor(node.GetRuntimeId(),null,data.AutomationId??"",data.ProcessId,host);
                bool writable=node.TryGetCurrentPattern(ValuePattern.Pattern,out var pattern) &&
                              !((ValuePattern)pattern).Current.IsReadOnly;
                bool editor=data.ControlType==ControlType.Edit ||
                    (depth==0 && (data.ControlType==ControlType.Custom || data.ControlType==ControlType.Pane || data.ControlType==ControlType.Text) && WritableText(node)) ||
                    data.AutomationId=="prompt-textarea" ||
                    (data.ControlType==ControlType.Document && (writable || !Browser(App(window)))) ||
                    ((data.ControlType==ControlType.Custom || data.ControlType==ControlType.Pane ||
                      data.ControlType==ControlType.Group) && writable);
                if(editor && (data.AutomationId=="prompt-textarea" || !(pattern is ValuePattern vp && vp.Current.IsReadOnly)))
                    return Snapshot(node);
                if(data.ControlType==ControlType.Edit)break;
                if(data.ControlType==ControlType.Document || data.ControlType==ControlType.Window) break;
            }
        } catch { }
        return null;
    }
    // The page that last started accessibility, when, and how long that took. A large page then stays slow for about as long again.
    internal static (nint Window,long At,long Took) Woke;
    static long Unsettled(nint window)=>Woke.Window==window?Woke.At+Math.Min(6000,Woke.Took*3/2)-Environment.TickCount64:-100000;
    internal static async Task<Editor?> InitialTarget(nint window){
        var field=Target(window);
        if(field!=null || !Browser(App(window)))return field;
        // Chromium starts accessibility on the first request, and turns it off again when unused.
        // Until a large page such as Gmail is ready, which can take seconds, only an empty pane has the focus.
        var clock=System.Diagnostics.Stopwatch.StartNew();
        for(int ready=0,delay=60;ready<3 && clock.ElapsedMilliseconds<12000;delay=Math.Min(300,delay*2)){
            await Task.Delay(delay);
            if(GetForegroundWindow()!=window)return null;
            field=Target(window);
            if(field!=null){Woke=(window,Environment.TickCount64,clock.ElapsedMilliseconds);return field;}
            if(PageReady())ready++;
        }
        return null;
    }
    static bool PageReady(){
        try{return AutomationElement.FocusedElement is {} e && e.Current.ControlType!=ControlType.Pane;}catch{return false;}
    }
    // Text of the same field while it still has the focus. Null when it is gone, protected or too long.
    internal static string? Read(nint window,Editor original){
        try{
            if(window!=GetForegroundWindow())return null;
            for(var (node,depth)=(AutomationElement.FocusedElement,0);node!=null && depth<5;node=TreeWalker.RawViewWalker.GetParent(node),depth++){
                var data=node.Current;
                if(data.IsPassword || data.ProcessId!=original.Pid)return null;
                if(!node.GetRuntimeId().SequenceEqual(original.Id) &&
                   !(original.Document!=null && original.FieldId=="prompt-textarea" && data.AutomationId==original.FieldId))continue;
                string? text=node.TryGetCurrentPattern(TextPattern.Pattern,out var p)?((TextPattern)p).DocumentRange.GetText(20001):
                    node.TryGetCurrentPattern(ValuePattern.Pattern,out var v)?((ValuePattern)v).Current.Value:null;
                return text?.Length>20000?null:text;
            }
        }catch{}
        return null;
    }
    internal static string Title(nint h){var title=new StringBuilder(512);GetWindowText(h,title,title.Capacity);return title.ToString();}
    // The selected text of the field, or null. Fields that do not expose it are asked for a copy.
    internal static async Task<string?> Selection(nint window,Editor original,CancellationToken token){
        if(original.Kind!=Host.Editor)return null;
        for(int i=0;i<40 && KeysDown();i++)await Task.Delay(40,token);
        if(!Same(window,original))return null;
        try{
            var node=AutomationElement.FocusedElement;
            for(int depth=0;node!=null && depth<5;node=TreeWalker.RawViewWalker.GetParent(node),depth++){
                if(!node.TryGetCurrentPattern(TextPattern.Pattern,out var p))continue;
                var ranges=((TextPattern)p).GetSelection();
                if(ranges.Length!=1)break;
                string found=ranges[0].GetText(20001);
                return found.Length>20000 || string.IsNullOrWhiteSpace(found)?null:found.Replace("\r\n","\n").Replace('\r','\n');
            }
        }catch{}
        uint before=GetClipboardSequenceNumber();
        IDataObject? previous;string? old=null;
        try{
            previous=Clipboard.GetDataObject();
            var formats=previous?.GetFormats(false)??Array.Empty<string>();
            if(!formats.All(f=>f is "UnicodeText" or "Text" or "System.String" or "Locale" or "OEMText"))return null;
            old=previous?.GetData(DataFormats.UnicodeText) as string;
            if(formats.Length>0 && old==null)return null;
        }catch{return null;}
        if(!Same(window,original) || before!=GetClipboardSequenceNumber())return null;
        Input[] copy=[new(){type=1,vk=17},new(){type=1,vk=67},new(){type=1,vk=67,flags=2},new(){type=1,vk=17,flags=2}];
        if(SendInput((uint)copy.Length,copy,40)!=copy.Length)return null;
        for(int i=0;i<20 && GetClipboardSequenceNumber()==before;i++)await Task.Delay(30);
        if(GetClipboardSequenceNumber()==before)return null;
        await Task.Delay(60);
        string? text=null;uint ours=GetClipboardSequenceNumber();
        for(int attempt=0;attempt<4;attempt++)
            try{
                // Code editors copy the whole line when nothing is selected, and say so.
                var data=Clipboard.GetDataObject();
                text=data?.GetData(DataFormats.UnicodeText) as string;
                if(data?.GetData("Chromium Web Custom MIME Data Format") is System.IO.MemoryStream extra &&
                   Encoding.Unicode.GetString(extra.ToArray()).Contains("\"isFromEmptySelection\":true"))text=null;
                break;
            }catch{await Task.Delay(60);}
        for(int attempt=0;attempt<4 && GetClipboardSequenceNumber()==ours;attempt++)
            try{if(old==null)Clipboard.Clear();else Clipboard.SetText(old);break;}catch{await Task.Delay(60);}
        return string.IsNullOrWhiteSpace(text) || text.Length>20000?null:text.Replace("\r\n","\n").Replace('\r','\n');
    }
    [DllImport("user32.dll",EntryPoint="GetMessageTime")] static extern int MessageTime();
    // When the message being handled was sent, which is before a busy window gets to it.
    internal static uint GetMessageTime()=>(uint)MessageTime();
    static bool KeysDown()=>new[]{16,17,18,91,92}.Any(key=>GetAsyncKeyState(key)<0);
    static bool Same(nint window,Editor original) {
        var current=Target(window);
        if(current==null || current.Kind!=original.Kind || current.Pid!=original.Pid || GetForegroundWindow()!=window || KeysDown())return false;
        if(original.Document!=null && (current.Document==null || !original.Document.SequenceEqual(current.Document)))return false;
        if(original.Id.SequenceEqual(current.Id))return true;
        if(original.Document==null || !Browser(App(window)))return false;
        // Re-rendered web composer, same document and same specific DOM identity.
        if(original.FieldId=="prompt-textarea" && current.FieldId==original.FieldId)return true;
        // Chat pages replace their text box, for example when a reply ends. Accept the new one only when the old one no longer
        // exists and both carry the same name, so that another box the person has moved to is never taken for it.
        return original.FieldId==current.FieldId && original.Label==current.Label &&
               (original.FieldId!="" || !original.Label.EndsWith('|')) && Gone(original.Node);
    }
    static bool Gone(AutomationElement? node){
        if(node==null)return false;
        try{_=node.Current.ControlType;return node.Current.BoundingRectangle.IsEmpty && !node.Current.HasKeyboardFocus && TreeWalker.RawViewWalker.GetParent(node)==null;}
        catch(ElementNotAvailableException){return true;}
        catch{return false;}
    }
    // Shift+Enter starts a new line on web pages, where Enter alone could send a message.
    static Input[] Keys(string text)=>text.SelectMany(c=>c=='\n'?
        new Input[]{new(){type=1,vk=16},new(){type=1,vk=13},new(){type=1,vk=13,flags=2},new(){type=1,vk=16,flags=2}}:
        new Input[]{new(){type=1,ch=c,flags=4},new(){type=1,ch=c,flags=6}}).ToArray();
    // Only short text. A page can take many seconds to work through long typed text, and a click meanwhile would send the rest elsewhere.
    static string Type(nint window,Editor original,string text) {
        if(text.Length>1000)return "Clipboard in use";
        var input=Keys(text);
        return Same(window,original) && SendInput((uint)input.Length,input,40)==input.Length?"Typing sent":"Typing blocked";
    }
    // How the last paste was followed, for the browser check. Holds no text.
    internal static string Trace="";
    // Fields that never showed a paste. They are not waited for again.
    static readonly System.Collections.Generic.HashSet<string> silent=[];
    // Identifies the other field that clearly has the focus now, or null when that is not certain.
    static string? Elsewhere(nint window,Editor original){
        if(GetForegroundWindow()!=window)return "window";
        try{
            var node=AutomationElement.FocusedElement;var data=node.Current;var kind=data.ControlType;
            if(data.ProcessId!=original.Pid || !data.HasKeyboardFocus || kind==ControlType.Pane || kind==ControlType.Document || kind==ControlType.Window)return null;
            var id=node.GetRuntimeId();
            return id.SequenceEqual(original.Id)?null:string.Join('.',id);
        }catch{return null;}
    }
    // A busy page can read the clipboard late, and would then paste the restored text. Wait until the field shows ours.
    // False when the field could be read all along and the text never appeared.
    static async Task<bool> Pasted(nint window,Editor original,string text,string? earlier){
        static string Bare(string s)=>string.Concat(s.Where(c=>!char.IsWhiteSpace(c) && c!='\u200b' && c!='\ufeff'));
        var clock=System.Diagnostics.Stopwatch.StartNew();string wanted=Bare(text);string? last=null;
        string seen="";Trace="start "+(earlier==null?"unreadable":"readable");
        void Note(string what){if(what==seen)return;seen=what;Trace+=" · "+clock.ElapsedMilliseconds+" "+what;}
        // Looking at a page that has just started accessibility held the keys back for over three seconds in tests.
        await Task.Delay(Unsettled(window)>-6000 && Woke.Took>1000?2500:300);
        long changed=0;string field=App(window)+"|"+original.FieldId;bool browser=Browser(App(window));bool quick=silent.Contains(field);
        // A large page took almost five seconds in tests.
        while(clock.ElapsedMilliseconds<8000){
            string? now=earlier==null?null:Read(window,original);
            if(now!=null && now!=earlier && Bare(now).Contains(wanted)){Note("shown");await Task.Delay(100);return true;}
            // Nothing more to wait for if the field was never readable, or the person or the page has moved on.
            // A busy page can also be unreadable for a moment. That is not the same, so keep waiting then.
            string? other=now==null?Elsewhere(window,original):null;
            Note(now!=null?now==earlier?"same":"changed":other==null?"unsure":"elsewhere");
            if(clock.ElapsedMilliseconds>=1000 && (earlier==null || other!=null && other==last || quick))return true;
            last=other;
            // A browser gives a page an empty clipboard once five seconds have passed since the last key. While a busy page has
            // yet to paste, an unassigned key, which does nothing, keeps that time from running out.
            if(browser && clock.ElapsedMilliseconds>=1000 && other==null && (now==null || now==earlier) && GetForegroundWindow()==window){
                Tap(0xE8);
            }
            // The app took the text but shows it differently, for example with its own formatting.
            if(now!=null && now!=earlier && changed==0)changed=clock.ElapsedMilliseconds;
            if(changed>0 && clock.ElapsedMilliseconds>=changed+1000)return true;
            // Looking often slows a large page down.
            await Task.Delay(clock.ElapsedMilliseconds<1000?100:1000);
        }
        if(seen!="same")return true;
        silent.Add(field);return false;
    }
    // Presses Enter once, which may send a message. So only when the field was readable before and now shows the new text,
    // and still has the focus. Never in a terminal, where Enter runs a command. False when it was not pressed.
    internal static async Task<bool> PressEnter(nint window,Editor original,string text,string? before,CancellationToken token){
        try{
            if(before==null || original.Kind!=Host.Editor)return false;
            static string Bare(string s)=>string.Concat(s.Where(c=>!char.IsWhiteSpace(c) && c!='\u200b' && c!='\ufeff'));
            string wanted=Bare(text),old=Bare(before);
            if(wanted=="")return false;
            bool Shown(){
                if(!Same(window,original) || Target(window) is not {Kind:Host.Editor} here || Read(window,here) is not {} now)return false;
                string bare=Bare(now);
                // The same words may have been there already, so they have to be there once more than before.
                return Count(bare,wanted)>Count(old,wanted);
            }
            var clock=Stopwatch.StartNew();
            while(!Shown()){
                if(clock.ElapsedMilliseconds>2000)return false;
                await Task.Delay(100,token);
            }
            // Some pages take a moment to accept what they already show.
            await Task.Delay(150,token);token.ThrowIfCancellationRequested();
            if(!Shown())return false;
            return SendInput(2,[new(){type=1,vk=13},new(){type=1,vk=13,flags=2}],40)==2;
        }catch(OperationCanceledException){return false;}
        catch{return false;}
        static int Count(string all,string part){int n=0;for(int at=0;(at=all.IndexOf(part,at,StringComparison.Ordinal))>=0;at+=part.Length)n++;return n;}
    }
    internal enum Scratched { Done, Changed, Unreadable, Away }
    // Takes back text that FlowVoice typed: selects it, makes sure that exactly this text is selected, and presses Backspace.
    // Only while it still stands right before the cursor in the same field. Anything else is left alone.
    internal static async Task<Scratched> Scratch(nint window,Editor original,string text,CancellationToken token){
        static string Bare(string s)=>string.Concat(s.Where(c=>!char.IsWhiteSpace(c) && c!='\u200b' && c!='\ufeff'));
        try{
            string wanted=Bare(text);
            if(original.Kind!=Host.Editor || wanted=="")return Scratched.Unreadable;
            for(int i=0;i<40 && KeysDown();i++)await Task.Delay(40,token);
            if(!Same(window,original))return Scratched.Away;
            // Follow the box that is on the page now.
            if(Target(window) is {} now)original=now;
            TextPattern? Words(){
                for(var (node,depth)=(AutomationElement.FocusedElement,0);node!=null && depth<5;node=TreeWalker.RawViewWalker.GetParent(node),depth++)
                    if(!node.Current.IsPassword && node.GetRuntimeId().SequenceEqual(original.Id))return node.TryGetCurrentPattern(TextPattern.Pattern,out var p)?(TextPattern)p:null;
                return null;
            }
            if(Words() is not {} field)return Scratched.Unreadable;
            var at=field.GetSelection();
            if(at.Length!=1)return Scratched.Unreadable;
            // Something else is selected, so the cursor is no longer behind the text.
            if(at[0].GetText(1)!="")return Scratched.Changed;
            var caret=at[0];var range=caret.Clone();
            range.MoveEndpointByUnit(TextPatternRangeEndpoint.Start,TextUnit.Character,-text.Length);
            // Apps count line breaks and joined letters differently, so the start is moved until the text fits.
            string found=Bare(range.GetText(-1));
            for(int i=0;found!=wanted;i++){
                int off=found.Length-wanted.Length;
                if(i==80 || off==0 || !(off>0?found.EndsWith(wanted,StringComparison.Ordinal):wanted.EndsWith(found,StringComparison.Ordinal)))return Scratched.Changed;
                if(range.MoveEndpointByUnit(TextPatternRangeEndpoint.Start,TextUnit.Character,Math.Sign(off)*Math.Max(1,Math.Abs(off)/2))==0)return Scratched.Changed;
                found=Bare(range.GetText(-1));
            }
            // A space before it belongs to what was there already.
            while(range.GetText(1) is {Length:1} first && char.IsWhiteSpace(first[0]) && !char.IsWhiteSpace(text[0]))
                if(range.MoveEndpointByUnit(TextPatternRangeEndpoint.Start,TextUnit.Character,1)==0)break;
            if(Bare(range.GetText(-1))!=wanted)return Scratched.Changed;
            string? before=Read(window,original);
            range.Select();
            bool ours=false;
            for(int i=0;i<10 && !ours;i++){
                await Task.Delay(40,token);
                if(!Same(window,original))return Scratched.Away;
                ours=Words()?.GetSelection() is [var held] && Bare(held.GetText(-1))==wanted;
            }
            if(!ours){caret.Select();return Scratched.Unreadable;}
            token.ThrowIfCancellationRequested();
            Tap(8);
            for(int i=0;i<30;i++){
                await Task.Delay(50);
                if(Read(window,original) is not {} left || left!=before)return Scratched.Done;
            }
            return Scratched.Unreadable;
        }catch(OperationCanceledException){throw;}
        catch{return Scratched.Unreadable;}
    }
    internal static async Task<string> Insert(nint window,Editor? original,string text,bool allowPaste,CancellationToken token) {
        try {
            if(!SafeText(text))return "Use Copy for this text";
            if(original==null)return "Click the field, then Insert";
            if(original.Kind!=Host.Editor){
                text=SingleLine(text);
                if(text.Length==0)return "No text to insert";
            }
            for(int i=0;i<40 && KeysDown();i++)await Task.Delay(40,token);
            token.ThrowIfCancellationRequested();
            if(KeysDown())return "Release shortcut keys";
            if(window!=GetForegroundWindow())return "Window changed";
            if(!Same(window,original)){
                // Some editors briefly lose their accessibility peer when a shortcut is released.
                await Task.Delay(100,token);
                if(!Same(window,original))return "Focus changed";
            }
            // From here on follow the box that is on the page now.
            if(Target(window) is {} now)original=now;
            if(allowPaste && (original.Kind!=Host.Editor || Browser(App(window)) || original.Document!=null || text.Any(char.IsControl))) {
                long settle=Unsettled(window);
                if(settle>0){
                    await Task.Delay((int)settle,token);
                    if(!Same(window,original))return "Focus changed";
                }
                // Other contents, such as a picture, are left alone for short text and copied and put back for long text.
                // Never retry a dispatched paste.
                uint before=GetClipboardSequenceNumber();
                var previous=Clipboard.GetDataObject();
                var formats=previous?.GetFormats(false)??Array.Empty<string>();
                bool plain=formats.All(f=>f is "UnicodeText" or "Text" or "System.String" or "Locale" or "OEMText");
                var kept=!plain && text.Length>300?await ClipboardCopy.Take():null;
                if(plain || kept!=null) {
                    string? old=plain?previous?.GetData(DataFormats.UnicodeText) as string:null;
                    if((kept!=null || formats.Length==0 || old!=null) && Same(window,original) && before==GetClipboardSequenceNumber()) {
                        var payload=new DataObject();
                        payload.SetData(DataFormats.UnicodeText,text);
                        payload.SetData("ExcludeClipboardContentFromMonitorProcessing",new System.IO.MemoryStream(new byte[4]));
                        Clipboard.SetDataObject(payload,true);
                        uint ours=GetClipboardSequenceNumber();
                        try {
                            token.ThrowIfCancellationRequested();
                            if(!Same(window,original) || GetClipboardSequenceNumber()!=ours || Clipboard.GetText()!=text)return "Paste cancelled";
                            var keys=PasteKeys(original.Kind);string? earlier=original.Kind==Host.Editor?Read(window,original):null;
                            if(GetForegroundWindow()!=window || KeysDown() || GetClipboardSequenceNumber()!=ours)return "Focus changed";
                            if(SendInput((uint)keys.Length,keys,40)!=keys.Length)return "Paste blocked";
                            return await Pasted(window,original,text,earlier)?"Paste sent":"Check that the text arrived";
                        } finally {
                            // Another program, such as a clipboard manager, may have stored our text again. It is still ours to replace.
                            // While a slow page is still reading it, the clipboard is locked and looks empty.
                            for(int attempt=0;attempt<20;attempt++) {
                                try {
                                    string held=Clipboard.GetText();
                                    if(held!="" && held.Replace("\r","")!=text.Replace("\r","")) break;
                                    if(held!="" || GetClipboardSequenceNumber()==ours){
                                        if(kept!=null){if(await kept.Restore())break;}
                                        else {if(old==null)Clipboard.Clear();else Clipboard.SetText(old);break;}
                                    }
                                } catch { }
                                await Task.Delay(100);
                            }
                        }
                    }
                }
            }
            // The clipboard holds something that can't be put back, such as a picture, so type instead.
            text=text.Replace("\r\n","\n").Replace('\r','\n').Replace('\t',' ');
            if(text.Contains('\n') && (original.Document==null || !Browser(App(window))))return allowPaste?"Clipboard in use":"Paste is off";
            return Type(window,original,text);
        } catch(OperationCanceledException){throw;}
          catch {return "Editor unavailable";}
    }
}
