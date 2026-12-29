using System;
using System.Collections.Generic;
using System.Linq;
using NAudio.CoreAudioApi;
using NAudio.Wave;

namespace FlowVoice;
// The microphone chosen in Settings, found by its name each time, because the numbers Windows gives change when one is plugged in.
static class Microphone {
    internal const string Standard="Windows default";
    // The recording interface cuts names at 31 characters.
    internal static int Find(string name,string[] devices)=>name==""?-1:Array.FindIndex(devices,d=>d!="" && (d==name || d.Length>=31 && name.StartsWith(d,StringComparison.Ordinal)));
    static string[] Devices()=>Enumerable.Range(0,WaveInEvent.DeviceCount).Select(i=>{try{return WaveInEvent.GetCapabilities(i).ProductName.Trim();}catch{return "";}}).ToArray();
    static string Usual(){
        try{using var all=new MMDeviceEnumerator();using var device=all.GetDefaultAudioEndpoint(DataFlow.Capture,Role.Console);return device.FriendlyName;}catch{return "";}
    }
    internal static string[] Names(){
        var names=new List<string>();
        try{
            using var all=new MMDeviceEnumerator();
            foreach(var device in all.EnumerateAudioEndPoints(DataFlow.Capture,DeviceState.Active))using(device)names.Add(device.FriendlyName);
        }catch{try{names=[..Devices()];}catch{}}
        return names.Where(n=>n!="").Distinct().ToArray();
    }
    // Missing means that the chosen microphone is not connected, so the usual one is used.
    internal static (WaveInEvent Device,bool Missing) Open(string chosen){
        string[] devices=Devices();int number=Find(chosen,devices);bool missing=chosen!="" && number<0;
        if(number<0)number=Math.Max(0,Find(Usual(),devices));
        return (new(){DeviceNumber=number,WaveFormat=new WaveFormat(16000,16,1),BufferMilliseconds=100},missing);
    }
    // A muted, blocked or dead microphone gives a flat line. Even a soft voice on a very low setting moves more than this.
    internal static bool Sound(byte[] pcm,int count){
        int low=short.MaxValue,high=short.MinValue;
        for(int i=0;i+1<count;i+=2){int v=BitConverter.ToInt16(pcm,i);low=Math.Min(low,v);high=Math.Max(high,v);}
        return high-low>=10;
    }
    internal const string Silent="No sound from your microphone. Check it in Settings → General";
    internal static void Check(){
        string[] devices=["Microphone Array (Realtek(R) Au","Headset (Buds)",""];
        if(Find("Headset (Buds)",devices)!=1 || Find("Microphone Array (Realtek(R) Audio)",devices)!=0 || Find("Headset",devices)!=-1 || Find("Headset (Buds) 2",devices)!=-1 || Find("",devices)!=-1)throw new Exception("Microphone names");
        var pcm=new byte[3200];if(Sound(pcm,3200))throw new Exception("Silence heard");
        for(int i=0;i<3200;i+=2){pcm[i]=200;pcm[i+1]=1;}if(Sound(pcm,3200))throw new Exception("Flat line heard");
        for(int i=0;i<3200;i+=2)BitConverter.TryWriteBytes(pcm.AsSpan(i),(short)(i/2%40<20?6:-6));if(!Sound(pcm,3200))throw new Exception("Soft voice missed");
        Names();
    }
}
