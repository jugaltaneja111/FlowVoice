using System;
using System.Diagnostics;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Runtime.InteropServices;
using System.Text;
using System.Windows.Automation;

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
    internal static string Meeting(nint h) {
        var app=App(h);
        if(app.ToLowerInvariant() is not ("ms-teams" or "teams" or "zoom" or "chrome" or "msedge" or "brave" or "firefox")) return "";
        var title=new StringBuilder(256);
        GetWindowText(h,title,title.Capacity);
        return Core.Meeting(app,title.ToString());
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
    internal static AutomationElement? Target(nint window) {
        try {
            if(window==0 || window!=GetForegroundWindow())return null;
            GetWindowThreadProcessId(window,out uint pid);
            if(pid==Environment.ProcessId) return null;
            var element=AutomationElement.FocusedElement;
            if(element==null || !BelongsTo(element,window)) return null;
            var node=element;
            for(int depth=0;depth<5 && node!=null;depth++,node=TreeWalker.RawViewWalker.GetParent(node)) {
                var data=node.Current;
                if(data.IsPassword || !data.IsEnabled) return null;
                bool writable=node.TryGetCurrentPattern(ValuePattern.Pattern,out var pattern) &&
                              !((ValuePattern)pattern).Current.IsReadOnly;
                bool editor=data.ControlType==ControlType.Edit ||
                    data.AutomationId=="prompt-textarea" ||
                    (data.ControlType==ControlType.Document && (writable || !Browser(App(window)))) ||
                    ((data.ControlType==ControlType.Custom || data.ControlType==ControlType.Pane ||
                      data.ControlType==ControlType.Group) && writable);
                if(editor && !(pattern is ValuePattern vp && vp.Current.IsReadOnly)) return node;
                if(data.ControlType==ControlType.Edit)break;
                if(data.ControlType==ControlType.Document || data.ControlType==ControlType.Window) break;
            }
        } catch { }
        return null;
    }
    static bool KeysDown()=>new[]{16,17,18,91,92}.Any(key=>GetAsyncKeyState(key)<0);
    static bool Same(nint window,AutomationElement original) {
        var current=Target(window);
        return current!=null && Automation.Compare(original,current) && GetForegroundWindow()==window && !KeysDown();
    }
    static bool Type(nint window,AutomationElement original,string text) {
        if(text.Any(char.IsControl) || text.Length>5000)return false;
        var input=new Input[text.Length*2]; int i=0;
        foreach(char c in text) {
            input[i++]=new(){type=1,ch=c,flags=4};
            input[i++]=new(){type=1,ch=c,flags=6};
        }
        return Same(window,original) && SendInput((uint)i,input,40)==i;
    }
    internal static async Task<string> Insert(nint window,AutomationElement? original,string text,bool allowPaste,CancellationToken token) {
        try {
            if(!SafeText(text))return "Use Copy for this text";
            if(original==null)return "No editor detected";
            for(int i=0;i<40 && KeysDown();i++)await Task.Delay(40,token);
            token.ThrowIfCancellationRequested();
            if(KeysDown())return "Release shortcut keys";
            if(!Same(window,original))return "Focus changed";
            if(allowPaste && (Browser(App(window)) || text.Any(char.IsControl))) {
                // Avoid replacing non-text clipboard formats. Never retry a dispatched paste.
                uint before=GetClipboardSequenceNumber();
                var previous=Clipboard.GetDataObject();
                var formats=previous?.GetFormats(false)??Array.Empty<string>();
                if(formats.All(f=>f is "UnicodeText" or "Text" or "System.String" or "Locale" or "OEMText")) {
                    string? old=previous?.GetData(DataFormats.UnicodeText) as string;
                    if((formats.Length==0 || old!=null) && Same(window,original) && before==GetClipboardSequenceNumber()) {
                        var payload=new DataObject();
                        payload.SetData(DataFormats.UnicodeText,text);
                        payload.SetData("ExcludeClipboardContentFromMonitorProcessing",new System.IO.MemoryStream(new byte[4]));
                        Clipboard.SetDataObject(payload,true);
                        uint ours=GetClipboardSequenceNumber();
                        try {
                            token.ThrowIfCancellationRequested();
                            if(!Same(window,original) || GetClipboardSequenceNumber()!=ours || Clipboard.GetText()!=text)return "Paste cancelled";
                            Input[] keys=[new(){type=1,vk=17},new(){type=1,vk=86},new(){type=1,vk=86,flags=2},new(){type=1,vk=17,flags=2}];
                            if(GetForegroundWindow()!=window || KeysDown() || GetClipboardSequenceNumber()!=ours)return "Focus changed";
                            if(SendInput(4,keys,40)!=4)return "Paste blocked";
                            await Task.Delay(650);
                            return "Paste sent";
                        } finally {
                            for(int attempt=0;attempt<4 && GetClipboardSequenceNumber()==ours;attempt++) {
                                try {
                                    if(Clipboard.GetText()!=text || GetClipboardSequenceNumber()!=ours) break;
                                    if(old==null)Clipboard.Clear();else Clipboard.SetText(old);
                                    break;
                                } catch {await Task.Delay(60);}
                            }
                        }
                    }
                }
            }
            return Type(window,original,text)?"Typing sent":"Use Copy";
        } catch(OperationCanceledException){throw;}
          catch {return "Editor unavailable";}
    }
}
