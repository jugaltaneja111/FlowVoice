using System;
using System.Windows;
using System.Windows.Input;
using System.Windows.Controls;
using System.Windows.Media;

namespace FlowVoice;
readonly record struct Chord(uint Mods,uint KeyCode) {
    internal static readonly Chord Default=new(6,0x44);
    internal bool Held(Func<int,bool> down)=>down((int)KeyCode) &&
        ((Mods&1)==0 || down(18)) && ((Mods&2)==0 || down(17)) && ((Mods&4)==0 || down(16));
    internal bool Valid=>Mods is >=1 and <=7 && (KeyCode is >=65 and <=90 or >=48 and <=57 or >=112 and <=122 or 32);
    internal static Chord Read(string value,Chord? fallback=null) {
        var parts=value.Split(':');
        if(parts.Length==2 && uint.TryParse(parts[0],out var m) && uint.TryParse(parts[1],out var k)){
            var c=new Chord(m,k);
            if(c.Valid) return c;
        }
        return fallback??Default;
    }
    public override string ToString() {
        string key=KeyCode switch {32=>"Space",>=112=>"F"+(KeyCode-111),_=>((char)KeyCode).ToString()};
        return ((Mods&2)>0?"Ctrl + ":"")+((Mods&1)>0?"Alt + ":"")+((Mods&4)>0?"Shift + ":"")+key;
    }
}

sealed partial class Program {
    bool holdMode=true;
    readonly System.Windows.Threading.DispatcherTimer releaseTimer=new(System.Windows.Threading.DispatcherPriority.Input) {
        Interval=TimeSpan.FromMilliseconds(16)
    };
    void ShortcutPressed(){
        if(busy || capturing || exiting || releaseTimer.IsEnabled)return;
        if(mic!=null){Stop(false);return;}
        Toggle(false,holdMode);
    }
    sealed class Hotkey(string name,string label,int id,Chord standard){
        internal readonly string Name=name,Label=label;internal readonly int First=id;internal readonly Chord Standard=standard;
        internal Chord Chord=standard;internal int Id;
        public override string ToString()=>Id!=0?Chord.ToString():"Shortcut unavailable";
    }
    readonly Hotkey dictation=new("shortcut","Dictation",1,Chord.Default),voiceEditing=new("shortcut-edit","Edit by voice",3,new Chord(7,0x44));
    Hotkey held;
    int activeId=>dictation.Id;
    bool capturing;
    string hotkey=>dictation.ToString();
    bool ApplyShortcut(Hotkey slot,Chord next,bool persist) {
        if(!next.Valid) return false;
        if(slot.Id!=0 && next==slot.Chord) return true;
        int newId=slot.Id==slot.First?slot.First+1:slot.First;
        if(!Desktop.RegisterHotKey(handle,newId,next.Mods|0x4000,next.KeyCode)) return false;
        try { if(persist)store.Put(slot.Name,next.Mods+":"+next.KeyCode); }
        catch {Desktop.UnregisterHotKey(handle,newId);return false;}
        if(slot.Id!=0)Desktop.UnregisterHotKey(handle,slot.Id);
        slot.Chord=next;slot.Id=newId;
        return true;
    }
    void ShortcutEditor(StackPanel content,Hotkey slot) {
        var status=Text("",14,ink);
        void Current() {
            status.Text=slot.Id==0?slot.Chord+" is unavailable. Record another combination.":slot.Label+"   ·   "+slot;
            status.Foreground=slot.Id==0?Brushes.Firebrick:ink;
        }
        Current();
        var record=Btn("Record shortcut",()=>{});
        void End() {capturing=false;record.Content="Record shortcut";Current();}
        void Assign(Chord value) {
            End();
            if(ApplyShortcut(slot,value,true)){
                status.Text="Saved   ·   "+slot;status.Foreground=purple;Draw();
            } else {
                status.Text=value+" is unavailable. Try another combination. "+(slot.Id!=0?"Still using "+slot+".":"");
                status.Foreground=Brushes.Firebrick;
            }
        }
        record.Click+=(_,_)=>{
            if(capturing){End();return;}
            if(mic!=null || busy){status.Text="Finish dictation first.";return;}
            record.Focus();capturing=true;record.Content="Cancel";
            status.Text="Press Ctrl, Alt or Shift (or a combination) plus a letter, digit, Space or F1–F11. Esc cancels.";
        };
        record.LostKeyboardFocus+=(_,_)=>{if(capturing)End();};
        record.PreviewKeyDown+=(_,e)=>{
            if(!capturing)return;
            e.Handled=true;
            var k=e.Key==Key.System?e.SystemKey:e.Key;
            if(k==Key.Escape){End();return;}
            if(e.IsRepeat || k is Key.LeftAlt or Key.RightAlt or Key.LeftCtrl or Key.RightCtrl or Key.LeftShift or Key.RightShift)return;
            var next=new Chord((uint)Keyboard.Modifiers,(uint)KeyInterop.VirtualKeyFromKey(k));
            if(!next.Valid){status.Text="Use at least one modifier (Ctrl, Alt, Shift) and a letter, digit, Space or F1–F11.";return;}
            if(next.Mods is 1 or 2 or 4) {
                End();
                if(MessageBox.Show(main,$"Use {next} across Windows? This can override typing or an existing app command while FlowVoice runs.","Confirm global shortcut",MessageBoxButton.YesNo,MessageBoxImage.Question,MessageBoxResult.No)!=MessageBoxResult.Yes)return;
            }
            Assign(next);
        };
        content.Children.Add(status);
        var buttons=Row();buttons.Children.Add(record);
        buttons.Children.Add(Btn("Reset to "+slot.Standard,()=>Assign(slot.Standard)));
        content.Children.Add(buttons);
    }
}
