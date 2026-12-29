using System;
using System.Threading;
using NAudio.Wave;

namespace FlowVoice;
// A microphone for checks, on machines that have none. It gives silence or a tone.
sealed class PretendMic(bool silent) : IWaveIn {
    Timer? timer;int stopped;
    public WaveFormat WaveFormat{get;set;}=new(16000,16,1);
    public event EventHandler<WaveInEventArgs>? DataAvailable;
    public event EventHandler<StoppedEventArgs>? RecordingStopped;
    public void StartRecording(){
        var sound=new byte[3200];
        if(!silent)for(int i=0;i<1600;i++)BitConverter.TryWriteBytes(sound.AsSpan(i*2),(short)(3000*Math.Sin(i*.1)));
        timer=new(_=>{if(stopped==0)DataAvailable?.Invoke(this,new(sound,sound.Length));},null,100,100);
    }
    public void StopRecording(){timer?.Dispose();if(Interlocked.Exchange(ref stopped,1)==0)RecordingStopped?.Invoke(this,new(null));}
    public void Dispose()=>timer?.Dispose();
}
