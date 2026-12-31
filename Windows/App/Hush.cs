using System;
using System.Collections.Generic;
using System.Linq;
using NAudio.CoreAudioApi;

namespace FlowVoice;
// Mutes what the PC plays during a dictation, and puts back exactly what it found.
// Sound that was off already stays off, and if the person changes it meanwhile, their choice stands.
interface ISpeaker : IDisposable {
    string Id{get;}
    bool Muted{get;set;}
    // Told whenever the mute switch changes, by anyone.
    event Action<bool>? Changed;
}
sealed class Hush(Func<string?,ISpeaker?> open,Func<string> saved,Action<string> save) : IDisposable {
    ISpeaker? speaker;
    // Set when the person turned the sound on while FlowVoice held it off. From then on it is theirs.
    volatile bool theirs;
    internal bool On=>speaker!=null;
    internal void Begin(){
        End();
        try{
            var found=open(null);if(found==null)return;
            if(found.Muted || found.Id==""){found.Dispose();return;}
            // Noted first, so that the sound comes back at the next start if FlowVoice or the PC stops before then.
            var notes=Notes();if(!notes.Contains(found.Id))save(string.Join("\n",notes.Append(found.Id)));
            theirs=false;speaker=found;
            found.Muted=true;
            found.Changed+=muted=>{if(!muted)theirs=true;};
        }catch{End();}
    }
    // Safe to call at any time, also when nothing was muted.
    internal void End(){
        var held=speaker;speaker=null;
        if(held==null)return;
        try{if(!theirs && held.Muted)held.Muted=false;Forget(held.Id);}
        // For example headphones that were unplugged. Windows remembers that they are muted, so the note stays for later.
        catch{}
        try{held.Dispose();}catch{}
    }
    // At start, for sound left off by an earlier run, or on a device that was not there then.
    internal void Recover(){
        foreach(string id in Notes())
            try{using var left=open(id);if(left==null)continue;if(left.Muted)left.Muted=false;Forget(id);}catch{}
    }
    List<string> Notes()=>[..saved().Split('\n',StringSplitOptions.RemoveEmptyEntries)];
    void Forget(string id)=>save(string.Join("\n",Notes().Where(x=>x!=id)));
    public void Dispose()=>End();

    // The device Windows plays music and video on, or the one with this id when it is connected.
    internal static ISpeaker? Windows(string? id){
        using var all=new MMDeviceEnumerator();
        var device=id==null?all.GetDefaultAudioEndpoint(DataFlow.Render,Role.Multimedia):all.GetDevice(id);
        if(device.State==DeviceState.Active)return new Endpoint(device);
        device.Dispose();return null;
    }
    sealed class Endpoint : ISpeaker {
        readonly MMDevice device;readonly AudioEndpointVolume volume;
        public event Action<bool>? Changed;
        internal Endpoint(MMDevice device){this.device=device;volume=device.AudioEndpointVolume;volume.OnVolumeNotification+=Told;}
        void Told(AudioVolumeNotificationData data)=>Changed?.Invoke(data.Muted);
        public string Id=>device.ID;
        public bool Muted{get=>volume.Mute;set=>volume.Mute=value;}
        public void Dispose(){volume.OnVolumeNotification-=Told;device.Dispose();}
    }

    sealed class Pretend(string id,bool muted) : ISpeaker {
        internal bool Gone,Now=muted;
        public event Action<bool>? Changed;
        public string Id=>id;
        public bool Muted{get=>Gone?throw new InvalidOperationException():Now;set{if(Gone)throw new InvalidOperationException();Now=value;Changed?.Invoke(value);}}
        public void Dispose(){}
    }
    internal static void Check(){
        static void Need(bool ok,string what){if(!ok)throw new Exception("PC sound: "+what);}
        string note="";Pretend music=new("speakers",false),other=new("headphones",false);var usual=music;
        ISpeaker? Open(string? id)=>id==null?usual:new[]{music,other}.FirstOrDefault(s=>s.Id==id && !s.Gone);
        Hush Fresh()=>new(Open,()=>note,x=>note=x);
        var hush=Fresh();
        hush.Begin();Need(music.Now && note=="speakers","off while dictating");hush.End();Need(!music.Now && note=="","back on");hush.End();Need(!music.Now,"ended twice");
        music.Now=true;hush.Begin();hush.End();Need(music.Now && note=="","sound that was off stays off");
        music.Now=false;hush.Begin();music.Muted=false;hush.End();Need(!music.Now,"turned on meanwhile");
        hush.Begin();music.Muted=false;music.Muted=true;hush.End();Need(music.Now && note=="","turned on and off again by the person");music.Now=false;
        hush.Begin();usual=other;hush.End();Need(!music.Now && !other.Now,"another device meanwhile");usual=music;
        // Closed without a chance to tidy up, then started again.
        hush.Begin();hush=Fresh();Need(music.Now,"left off");hush.Recover();Need(!music.Now && note=="","back on at the next start");
        // Unplugged during the dictation, and back later.
        hush.Begin();music.Gone=true;hush.End();Need(note=="speakers","still to do");hush.Recover();Need(note=="speakers","not connected yet");
        music.Gone=false;hush.Recover();Need(!music.Now && note=="","back when connected");
        usual=null!;hush.Begin();hush.End();Need(note=="","no speakers");
        // On a PC with speakers, the real switch.
        try{using var real=Windows(null);if(real!=null){bool before=real.Muted;var own=new Hush(Windows,()=>note,x=>note=x);own.Begin();own.End();Need(real.Muted==before && note=="","the real device");}}
        catch(System.Runtime.InteropServices.COMException){}
    }
}
