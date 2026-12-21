using System;
using System.Diagnostics;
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
    internal static AutomationElement? Target(nint window) {
        try {
            GetWindowThreadProcessId(window,out uint pid);
            if(pid==Environment.ProcessId || window==0) return null;
            var element=AutomationElement.FocusedElement;
            var data=element.Current;
            if(data.ProcessId!=pid || data.IsPassword || !data.IsEnabled || !data.HasKeyboardFocus ||
               (data.ControlType!=ControlType.Edit && data.ControlType!=ControlType.Document)) return null;
            return element;
        } catch { return null; }
    }
    internal static bool Insert(nint h,AutomationElement? original,string text) {
        try {
            if(original==null || GetForegroundWindow()!=h || text.Length>5000) return false;
            var target=Target(h);
            if(target==null || !Automation.Compare(original,target)) return false;
            foreach(var key in new[]{16,17,18,91,92}) if(GetAsyncKeyState(key)<0) return false;
            var input=new Input[text.Length*2]; int i=0;
            foreach(char c in text) {
                input[i++]=new(){type=1,ch=c,flags=4};
                input[i++]=new(){type=1,ch=c,flags=6};
            }
            return GetForegroundWindow()==h && SendInput((uint)i,input,40)==i;
        } catch { return false; }
    }
}
