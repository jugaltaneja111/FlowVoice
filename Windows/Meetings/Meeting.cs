using System;
using System.IO;
using System.Collections.Generic;
using System.Diagnostics;
using System.Linq;
using System.Security.Cryptography;
using NAudio.Wave;

namespace FlowVoice;
sealed partial class Store {
    internal bool HasMeeting(){
        using var cmd=db.CreateCommand();
        cmd.CommandText="SELECT EXISTS(SELECT 1 FROM meeting)";
        return Convert.ToInt64(cmd.ExecuteScalar())!=0 && Get(Arriving)=="";
    }
    internal void SaveBlock(byte[] block){
        using var cmd=db.CreateCommand();
        cmd.CommandText="INSERT INTO meeting(pcm) VALUES($p)";
        cmd.Parameters.AddWithValue("$p",ProtectedData.Protect(block,null,DataProtectionScope.CurrentUser));
        cmd.ExecuteNonQuery();
    }
    internal byte[] Block(long id){
        using var cmd=db.CreateCommand();cmd.CommandText="SELECT pcm FROM meeting WHERE id=$i";cmd.Parameters.AddWithValue("$i",id);
        try{if(cmd.ExecuteScalar() is byte[] kept)return ProtectedData.Unprotect(kept,null,DataProtectionScope.CurrentUser);}catch(CryptographicException){}
        throw new InvalidOperationException("Could not open saved audio. Restart to retry.");
    }
    internal Capture ReadMeeting(){
        var blocks=new List<(long Id,int Stored)>();
        using(var cmd=db.CreateCommand()){
            cmd.CommandText="SELECT id,length(pcm) FROM meeting ORDER BY id";
            using var rows=cmd.ExecuteReader();
            while(rows.Read())blocks.Add((rows.GetInt64(0),rows.GetInt32(1)));
        }
        // Every block of a recording holds the same amount of sound, except the last. So it is enough to open one of each
        // stored size, and the length of a two hour meeting is known at once.
        var sound=blocks.DistinctBy(b=>b.Stored).ToDictionary(b=>b.Stored,b=>Block(b.Id).Length);
        return new Capture(new WaveFormat(16000,16,Get("meeting-channels","1")=="2"?2:1),300,blocks.Select(b=>(b.Id,sound[b.Stored])),Blocks);
    }
    // Read away from the screen, so with a connection of its own.
    IEnumerable<byte[]> Blocks(IEnumerable<long> ids){
        using var own=test?null:new Store();
        foreach(long id in ids)yield return (own??this).Block(id);
    }
    // Puts sound from elsewhere where a finished recording would be, one block at a time. Until all of it is there it does not
    // count as a recording, so an import that stops half way is never offered for transcription.
    const string Arriving="meeting-arriving";
    internal void Arrive(IEnumerable<byte[]> blocks,string empty,Action settings){
        DropArriving();
        if(HasMeeting())throw new InvalidOperationException("Finish the last recording first.");
        try{
            Put(Arriving,"yes");int count=0;
            foreach(var block in blocks){SaveBlock(block);count++;}
            if(count==0)throw new InvalidOperationException(empty);
            Together(()=>{settings();Put(Arriving,"");});
        }catch{try{DropArriving();}catch{}throw;}
    }
    // Also run when the app starts, in case it was closed during an import.
    internal void DropArriving(){if(Get(Arriving)!=""){ForgetMeeting();Put(Arriving,"");}}
    internal void ForgetMeeting(){
        using var cmd=db.CreateCommand();
        cmd.CommandText="DELETE FROM meeting";
        cmd.ExecuteNonQuery();
        Put("meeting-title","");Put("meeting-listen","");Put("meeting-again","");Put("meeting-people","");
    }
}

// The microphone provides the timeline. Missing playback callbacks represent silence.
sealed class Meeting : IDisposable {
    readonly Store journal;
    readonly WasapiLoopbackCapture? output;
    readonly Stopwatch clock=new();
    readonly short[] ring=new short[16000*6];
    readonly MemoryStream voice=new();
    readonly object gate=new();
    int start,previousEnd;
    volatile bool closed;
    internal bool SystemSound=>output!=null;
    internal bool Listening=>listen;
    internal string Failure {get;private set;}="";
    readonly bool split,listen;
    // When only listening, the microphone keeps the time but none of its sound is stored.
    internal Meeting(bool sound,bool split,Store journal,Action fault,bool listen=false){
        this.journal=journal;this.listen=sound && listen;this.split=sound && split;
        // Recordings made before 0.6 have no marker and are mono.
        journal.Put("meeting-channels",this.split?"2":"1");journal.Put("meeting-listen",this.listen?"yes":"");
        if(!sound)return;
        output=new WasapiLoopbackCapture();
        var fmt=output.WaveFormat;
        if(fmt.Encoding!=WaveFormatEncoding.IeeeFloat || fmt.BitsPerSample!=32){
            output.Dispose();throw new InvalidOperationException();
        }
        output.DataAvailable+=(_,e)=>{
            if(!closed) Playback(e.Buffer,e.BytesRecorded,fmt,(int)(clock.Elapsed.TotalSeconds*16000));
        };
        output.RecordingStopped+=(_,_)=>{
            if(!closed){Failure="Playback device stopped";fault();}
        };
    }
    internal void Begin(){clock.Start();output?.StartRecording();}
    void Playback(byte[] data,int length,WaveFormat fmt,int end){
        int frames=length/fmt.BlockAlign;
        int count=(int)Math.Round(frames*16000.0/fmt.SampleRate);
        int first=end-count;
        lock(ring){
            if(Math.Abs(first-previousEnd)<480)first=previousEnd;
            previousEnd=first+count;
            for(int i=0;i<count;i++){
                int a=(int)((long)i*frames/count),b=Math.Max(a+1,(int)((long)(i+1)*frames/count));
                double sum=0;
                for(int j=a;j<b;j++)for(int c=0;c<fmt.Channels;c++)
                    sum+=BitConverter.ToSingle(data,j*fmt.BlockAlign+c*4);
                if(first+i>=0)ring[(first+i)%ring.Length]=(short)Math.Clamp(sum*32767/((b-a)*fmt.Channels),-32767,32767);
            }
        }
    }
    internal bool Append(byte[] bytes,int length){
        lock(gate){
            if(closed || Failure!="")return false;
            voice.Write(bytes,0,length);
            if(voice.Length>=40000)return Commit(32000);
            return true;
        }
    }
    bool Commit(int length){
        var data=voice.GetBuffer();
        if(listen)Array.Clear(data,0,length);
        var mixed=new byte[split?length*2:length];
        lock(ring){
            for(int i=0;i<length;i+=2){
                int slot=(start+i/2)%ring.Length;
                if(split){
                    mixed[2*i]=data[i];mixed[2*i+1]=data[i+1];
                    mixed[2*i+2]=(byte)ring[slot];mixed[2*i+3]=(byte)(ring[slot]>>8);
                    continue;
                }
                int sample=Math.Clamp(BitConverter.ToInt16(data,i)+(int)ring[slot],-32768,32767);
                mixed[i]=(byte)sample;mixed[i+1]=(byte)(sample>>8);
            }
        }
        try {journal.SaveBlock(mixed);}
        catch {Failure="Storage error · Check free space";return false;}
        lock(ring)for(int i=0;i<length/2;i++)ring[(start+i)%ring.Length]=0;
        start+=length/2;
        int rest=(int)voice.Length-length;
        Buffer.BlockCopy(data,length,data,0,rest);voice.SetLength(rest);voice.Position=rest;
        return true;
    }
    public void Dispose(){
        lock(gate){
            if(closed)return;
            closed=true;
            try {output?.StopRecording();output?.Dispose();}catch {Failure="Playback interrupted";}
            if(voice.Length>0)Commit((int)voice.Length);
            voice.Dispose();journal.Dispose();
        }
    }
    static string Fixture(Guid id)=>Path.Combine(Path.GetTempPath(),"FlowVoice-"+id.ToString("N")+".db");
    internal static int SimulateExit(Guid id){
        var path=Fixture(id);
        using(new FileStream(path,FileMode.CreateNew,FileAccess.Write)){}
        var session=new Meeting(false,false,new Store(true,path),()=>{});
        var bytes=new byte[40000];bytes[1]=19;
        if(!session.Append(bytes,bytes.Length))return 1;
        // End without stopping the recording, sealing a WAV or closing the connection.
        Environment.Exit(0);
        return 1;
    }
    static void CheckRestart(){
        var id=Guid.NewGuid();
        var path=Fixture(id);
        try {
            using var worker=Process.Start(new ProcessStartInfo(Environment.ProcessPath!,"--meeting-fixture "+id){UseShellExecute=false})!;
            if(!worker.WaitForExit(20000) || worker.ExitCode!=0)throw new Exception("Checkpoint writer");
            using(var reader=new Store(true,path)){
                using var recovered=reader.ReadMeeting();
                if(recovered.Length!=32000)throw new Exception("Missing committed audio");
                recovered.Finish((wav,ct)=>{
                    using var file=new WaveFileReader(new MemoryStream(wav));
                    var pair=new byte[2];
                    if(file.Read(pair,0,2)!=2 || pair[0]!=0 || pair[1]!=19)throw new Exception("Wrong recovered audio");
                    return System.Threading.Tasks.Task.FromResult("verified");
                },(_,_)=>{},default).GetAwaiter().GetResult();
                reader.ForgetMeeting();
            }
            using var reopened=new Store(true,path);
            if(reopened.HasMeeting())throw new Exception("Recovery not cleared");
        } finally {File.Delete(path);}
    }
    internal static void Check(){
        CheckRestart();
        CheckMix(false);CheckMix(true);
        using var db=new Store(true);
        // An import that stops half way leaves nothing, and a finished one keeps its order.
        IEnumerable<byte[]> Broken(){yield return new byte[10];throw new IOException();}
        try{db.Arrive(Broken(),"",()=>{});throw new Exception("Broken import accepted");}catch(IOException){}
        if(db.HasMeeting())throw new Exception("Part of an import kept");
        byte[] Tone(int length,byte value){var b=new byte[length];Array.Fill(b,value);return b;}
        db.Arrive([Tone(9600000,1),Tone(9600000,2),Tone(6,3)],"",()=>db.Put("meeting-title","t"));
        using(var came=db.ReadMeeting()){
            int part=0;
            came.Finish((wav,_)=>{
                if(++part==1?wav.Length!=9600000+Capture.Head || wav[Capture.Head]!=1 || wav[^1]!=1:part==2?wav[Capture.Head]!=2 || wav[^1]!=2:!wav[Capture.Head..].SequenceEqual(Tone(6,3)))throw new Exception("Import order");
                return System.Threading.Tasks.Task.FromResult("");
            },(_,_)=>{},default).GetAwaiter().GetResult();
            if(part!=3 || came.Length!=19200006 || db.Get("meeting-title")!="t")throw new Exception("Import length");
        }
        db.ForgetMeeting();
        using(var quiet=new Meeting(db,true,true)){var loud=new byte[40000];Array.Fill(loud,(byte)9);quiet.Append(loud,loud.Length);
            using var kept=db.ReadMeeting();
            kept.Finish((wav,_)=>{if(wav.Skip(44).Any(b=>b!=0))throw new Exception("Listening only");return System.Threading.Tasks.Task.FromResult("");},(_,_)=>{},default).GetAwaiter().GetResult();
            if(kept.Length!=64000 || db.Get("meeting-listen")!="yes")throw new Exception("Listening length");
            db.ForgetMeeting();if(db.Get("meeting-listen")!="")throw new Exception("Listening remembered");}
    }
    // The playback device is absent in checks, so set the layout directly.
    Meeting(Store journal,bool split,bool listen=false){this.journal=journal;this.split=split;this.listen=listen;journal.Put("meeting-channels",split?"2":"1");journal.Put("meeting-listen",listen?"yes":"");}
    static void CheckMix(bool split){
        using var db=new Store(true);
        using var test=new Meeting(db,split);
        var stereo=new float[96000];Array.Fill(stereo,.25f);
        var bytes=new byte[stereo.Length*4];Buffer.BlockCopy(stereo,0,bytes,0,bytes.Length);
        test.Playback(bytes,bytes.Length,WaveFormat.CreateIeeeFloatWaveFormat(48000,2),16000);
        var mic=new byte[72000];mic[1]=4;mic[32001]=4;
        test.Append(mic,40000);test.Append(new byte[32000],32000);
        using var clip=db.ReadMeeting();
        if(clip.Length!=(split?128000:64000) || clip.Channels!=(split?2:1))throw new Exception("Recovery length");
        clip.Finish((wav,ct)=>{
            using var file=new WaveFileReader(new MemoryStream(wav));
            var pcm=new byte[file.Length];file.ReadExactly(pcm,0,pcm.Length);
            if(split){
                if(BitConverter.ToInt16(pcm,0)!=1024 || BitConverter.ToInt16(pcm,2)!=8191 ||
                   BitConverter.ToInt16(pcm,64000)!=1024 || BitConverter.ToInt16(pcm,64002)!=0)throw new Exception("Separate channels");
                return System.Threading.Tasks.Task.FromResult("ok");
            }
            if(BitConverter.ToInt16(pcm,0)!=9215 || BitConverter.ToInt16(pcm,32000)!=1024)
                throw new Exception("Mix or silence");
            return System.Threading.Tasks.Task.FromResult("ok");
        },(_,_)=>{},default).GetAwaiter().GetResult();
        db.ForgetMeeting();if(db.HasMeeting())throw new Exception("Discard");
    }
}
