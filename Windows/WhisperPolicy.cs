using System;
using System.IO;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using NAudio.Wave;

namespace FlowVoice;

sealed class UnclearSpeech(string message):InvalidOperationException(message){}

static class WhisperPolicy {
    internal const string Smart="English up to 4 seconds · auto for longer speech";
    internal const string Auto="Auto-detect every recording";
    internal const string Custom="Use language code below";
    internal static readonly string[] Choices=[Smart,"English","Hindi",Auto,Custom];

    internal static string Read(Store s)=>s.Get("whisper-language",s.Get("language") switch{
        ""=>Smart,"en" or "eng"=>"English","hi" or "hin"=>"Hindi",_=>Custom
    });
    internal static string Label(string mode)=>mode switch{
        Smart=>"EN / Auto","English"=>"EN","Hindi"=>"HI",Auto=>"Auto",_=>"Custom"
    };
    internal static string Language(string mode,string code,bool shortClip)=>mode switch{
        Smart=>shortClip?"en":"auto","English"=>"en","Hindi"=>"hi",Auto=>"auto",
        _=>code switch{"eng"=>"en","hin"=>"hi",""=>"auto",_=>code}
    };

    // Only screen brief clips. Do not filter multilingual meetings or infer language from text.
    internal static bool Suspect(string text,string language){
        string value=text.Trim();
        if(value.Length==0 || (value.StartsWith('[') && value.EndsWith(']')))return true;
        if(language!="en")return false;
        return value.Any(char.IsLetter) && !value.Any(c=>c is >= 'A' and <= 'Z' or >= 'a' and <= 'z');
    }
    internal static async Task<string> Decode(byte[] audio,string mode,string code,Func<string,Task<string>> transcribe){
        using var wav=new WaveFileReader(new MemoryStream(audio));
        bool brief=wav.TotalTime<=TimeSpan.FromSeconds(4);
        if(brief && wav.WaveFormat.BitsPerSample==16){
            var samples=new byte[checked((int)wav.Length)];
            wav.ReadExactly(samples);
            int audible=0;
            // Reject only digital silence / isolated clicks. A low threshold keeps quiet voices.
            for(int i=0;i+1<samples.Length;i+=2){
                if(Math.Abs((int)BitConverter.ToInt16(samples,i))>16 && ++audible>=80)break;
            }
            if(audible<80)throw new UnclearSpeech("No clear audio. Check your microphone or discard and try again.");
        }
        string lang=Language(mode,code,brief);
        string result=await transcribe(lang);
        if(brief && Suspect(result,lang))
            throw new UnclearSpeech("Unclear speech. Check the Whisper language and retry, or discard.");
        return result;
    }

    internal static void Check(){
        static byte[] Fixture(int seconds,bool silent=false){
            using var data=new MemoryStream();
            using(var writer=new WaveFileWriter(data,new WaveFormat(16000,16,1))){
                var bytes=new byte[32000*seconds];
                if(!silent)for(int i=0;i<3200;i+=2)bytes[i]=(byte)(i%200);
                writer.Write(bytes,0,bytes.Length);
            }
            return data.ToArray();
        }
        string Run(int seconds,string mode,string expected,string value,bool silent=false)=>
            Decode(Fixture(seconds,silent),mode,"",lang=>{
                if(silent || lang!=expected)throw new Exception("Incorrect Whisper route");
                return Task.FromResult(value);
            }).GetAwaiter().GetResult();
        if(Run(1,Smart,"en","Hello.")!="Hello." || Run(4,Smart,"en","Yes")!="Yes" ||
           Run(5,Smart,"auto","Mixed speech")!="Mixed speech" || Run(1,"Hindi","hi","नमस्ते")!="नमस्ते" ||
           Run(1,Auto,"auto","안녕하세요")!="안녕하세요" || Language(Custom,"de",true)!="de")
            throw new Exception("Language policy");
        foreach(string result in new[]{"[두 번째 영상은 여기까지!]","안녕하세요","[Music]",""}){
            try{Run(1,Smart,"en",result,result=="");throw new Exception("Unclear result accepted");}
            catch(UnclearSpeech){}
        }
    }
}