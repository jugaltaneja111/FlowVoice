using System;
using System.Runtime.InteropServices;
using System.Threading;

namespace FlowVoice;
// Follows one side button of the mouse, and Esc during a dictation, and keeps both from the app in front.
// Nothing is installed until it is needed, every other key and button passes untouched, and nothing is kept.
sealed class InputWatch(Action pressed,Action escape) : IDisposable {
    delegate nint Proc(int code,nint what,nint data);
    [StructLayout(LayoutKind.Sequential)] struct Message {public nint Window;public uint What;public nint W,L;public uint Time;public int X,Y;public uint Extra;}
    [DllImport("user32.dll",EntryPoint="SetWindowsHookExW")] static extern nint SetHook(int kind,Proc proc,nint module,uint thread);
    [DllImport("user32.dll")] static extern bool UnhookWindowsHookEx(nint hook);
    [DllImport("user32.dll")] static extern nint CallNextHookEx(nint hook,int code,nint what,nint data);
    [DllImport("user32.dll",EntryPoint="GetMessageW")] static extern int GetMessage(out Message m,nint window,uint first,uint last);
    [DllImport("user32.dll",EntryPoint="PeekMessageW")] static extern bool PeekMessage(out Message m,nint window,uint first,uint last,uint remove);
    [DllImport("user32.dll",EntryPoint="PostThreadMessageW")] static extern bool PostThreadMessage(uint thread,uint what,nint w,nint l);
    [DllImport("kernel32.dll")] static extern uint GetCurrentThreadId();
    [DllImport("kernel32.dll",EntryPoint="GetModuleHandleW")] static extern nint GetModuleHandle(nint name);
    const uint Refresh=0x8001,Quit=0x12;
    // The mouse waits for this code, so it has a thread of its own that does nothing else.
    Thread? thread;uint id;
    volatile int side,down;volatile bool wanted,taken;long takenAt;
    Proc? mouse,keys;nint mouseHook,keyHook;
    // 1 is the back button, 2 is the forward button, 0 is off.
    internal void Side(int button){side=button;Update();}
    internal void Escape(bool on){wanted=on;Update();}
    internal bool Held=>down!=0;
    // For checks. Whether what is wanted is in place.
    internal bool Ready=>(side!=0)==(mouseHook!=0) && wanted==(keyHook!=0);
    void Update(){
        if(thread==null){
            if(side==0 && !wanted)return;
            using var ready=new ManualResetEventSlim();
            thread=new Thread(()=>Run(ready)){IsBackground=true,Name="FlowVoice input"};thread.Start();ready.Wait();
        }
        PostThreadMessage(id,Refresh,0,0);
    }
    void Run(ManualResetEventSlim ready){
        id=GetCurrentThreadId();PeekMessage(out _,0,0,0,0);
        // Held in fields, because Windows calls them for as long as they are installed.
        mouse=Mouse;keys=Keys;ready.Set();
        while(GetMessage(out var m,0,0,0)>0)if(m.What==Refresh)Install();
        side=0;wanted=taken=false;down=0;Install();
    }
    void Install(){
        Set(ref mouseHook,side!=0 || down!=0,14,mouse!);Set(ref keyHook,wanted || taken,13,keys!);
        static void Set(ref nint hook,bool on,int kind,Proc proc){
            if(on && hook==0)hook=SetHook(kind,proc,GetModuleHandle(0),0);
            else if(!on && hook!=0){UnhookWindowsHookEx(hook);hook=0;}
        }
    }
    nint Mouse(int code,nint what,nint data){
        if(code>=0 && what is 0x20B or 0x20C){
            int button=Marshal.ReadInt32(data,8)>>16;
            if(what==0x20B && button==side){down=button;pressed();return 1;}
            if(what==0x20C && button==down){down=0;if(side==0)PostThreadMessage(id,Refresh,0,0);return 1;}
        }
        return CallNextHookEx(0,code,what,data);
    }
    nint Keys(int code,nint what,nint data){
        if(code>=0 && Marshal.ReadInt32(data)==27){
            bool press=what is 0x100 or 0x104;
            // The press, its repeats and the release are taken together, so the app in front never sees half of it.
            // A release can be missed, for example on the lock screen. Repeats come quickly, so a later press is a new one.
            if(taken && Environment.TickCount64-takenAt>1500)taken=false;
            if(press && (wanted || taken)){takenAt=Environment.TickCount64;if(!taken){taken=true;escape();}return 1;}
            if(!press && taken){taken=false;if(!wanted)PostThreadMessage(id,Refresh,0,0);return 1;}
        }
        return CallNextHookEx(0,code,what,data);
    }
    public void Dispose(){if(thread!=null)PostThreadMessage(id,Quit,0,0);thread=null;}
}
