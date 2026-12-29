using System;
using System.Collections.Generic;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading.Tasks;
using System.Windows.Interop;

namespace FlowVoice;
// An exact copy of the clipboard, such as a picture or web text, held in memory only while a dictation is pasted.
sealed class ClipboardCopy {
    [DllImport("user32.dll")] static extern bool OpenClipboard(nint owner);
    [DllImport("user32.dll")] static extern bool CloseClipboard();
    [DllImport("user32.dll")] static extern bool EmptyClipboard();
    [DllImport("user32.dll")] static extern uint EnumClipboardFormats(uint format);
    [DllImport("user32.dll")] static extern nint GetClipboardData(uint format);
    [DllImport("user32.dll")] static extern nint SetClipboardData(uint format,nint data);
    [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern int GetClipboardFormatName(uint format,StringBuilder name,int count);
    [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern uint RegisterClipboardFormat(string name);
    [DllImport("kernel32.dll")] static extern nuint GlobalSize(nint data);
    [DllImport("kernel32.dll")] static extern nint GlobalLock(nint data);
    [DllImport("kernel32.dll")] static extern bool GlobalUnlock(nint data);
    [DllImport("kernel32.dll")] static extern nint GlobalAlloc(uint flags,nuint size);
    [DllImport("kernel32.dll")] static extern nint GlobalFree(nint data);

    const long Limit=200_000_000;
    static HwndSource? owner;
    internal readonly List<(uint Format,byte[] Data)> parts=[];
    static nint Owner=>(owner??=new HwndSource(0,0,0,0,0,"FlowVoice clipboard",-3)).Handle;
    static async Task<bool> Open(){
        for(int i=0;i<10;i++){if(OpenClipboard(Owner))return true;await Task.Delay(50);}
        return false;
    }
    static string Name(uint format){
        if(format<0xC000)return "";
        var name=new StringBuilder(256);GetClipboardFormatName(format,name,name.Capacity);return name.ToString();
    }
    // Null when the contents belong to a running program and could not be put back whole.
    internal static async Task<ClipboardCopy?> Take(){
        if(!await Open())return null;
        try{
            var formats=new List<uint>();
            for(uint f=EnumClipboardFormats(0);f!=0;f=EnumClipboardFormats(f))formats.Add(f);
            if(formats.Select(Name).Any(n=>n is "Embed Source" or "Link Source" or "Object Descriptor" or "Native" or "FileContents" or "FileGroupDescriptorW"))return null;
            var copy=new ClipboardCopy();long total=0;
            // Windows lists what the program stored first, then what it makes from that. Putting back both forms of a picture
            // shifted it by three pixels, so only the first is kept and Windows makes the other one again.
            uint picture=formats.FirstOrDefault(f=>f is 8 or 17);
            foreach(uint f in formats){
                if(f is 8 or 17 && f!=picture)continue;
                // Windows makes the bitmap and palette from the picture data. The other two only point at the program that copied.
                if(f is 2 or 9 && formats.Any(x=>x is 8 or 17) || Name(f) is "DataObject" or "Ole Private Data")continue;
                // Drawings and private formats are handles, not data.
                if(f is 2 or 3 or 9 or 14 || f is >=0x80 and <0xC000)return null;
                nint data=GetClipboardData(f);
                // Some programs announce formats of their own that hold nothing another program can read.
                if(data==0 && f>=0xC000)continue;
                if(data==0)return null;
                long size=(long)GlobalSize(data);
                if((total+=size)>Limit)return null;
                var bytes=new byte[size];
                if(size>0){
                    nint at=GlobalLock(data);
                    if(at==0)return null;
                    try{Marshal.Copy(at,bytes,0,bytes.Length);}finally{GlobalUnlock(data);}
                }
                copy.parts.Add((f,bytes));
            }
            return copy.parts.Any(p=>p.Data.Length>0 && p.Format is (1 or 8 or 13 or 15 or 17))?copy:null;
        }finally{CloseClipboard();}
    }
    internal async Task<bool> Restore(){
        if(!await Open())return false;
        try{
            if(!EmptyClipboard())return false;
            bool all=true;
            // Clipboard history already has this item, so it is not stored twice.
            foreach(var (format,data) in parts.Append((RegisterClipboardFormat("ExcludeClipboardContentFromMonitorProcessing"),new byte[4]))){
                nint memory=GlobalAlloc(2,(nuint)Math.Max(1,data.Length));
                if(memory==0){all=false;continue;}
                nint at=GlobalLock(memory);Marshal.Copy(data,0,at,data.Length);GlobalUnlock(memory);
                if(SetClipboardData(format,memory)==0){GlobalFree(memory);all=false;}
            }
            return all;
        }finally{CloseClipboard();}
    }
}
