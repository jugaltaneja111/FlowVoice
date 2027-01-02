using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json;
using NAudio.Wave;

namespace FlowVoice;
// Runs TinyASR, a small Rust library built by GetTinyAsr.ps1. It reads one language at a time, so each phrase is first
// given to its language detector, which picks only among the languages the person speaks. The iPhone and Android apps
// do the same (TinySpeechModel.swift, Tiny.kt). Used only in the separate process, from one thread.
sealed partial class TinyAsr : IDisposable {
    const string Library="tinyasr";
    static TinyAsr()=>NativeLibrary.SetDllImportResolver(typeof(TinyAsr).Assembly,(name,_,_)=>
        name==Library?NativeLibrary.Load(Path.Combine(AppContext.BaseDirectory,"Tiny",OperatingSystem.IsWindows()?"tinyasr.dll":"libtinyasr.so")):0);
    [DllImport(Library)] static extern nint tinyasr_load_file([MarshalAs(UnmanagedType.LPUTF8Str)] string asr,[MarshalAs(UnmanagedType.LPUTF8Str)] string vad,byte[] why,nuint size);
    [DllImport(Library)] static extern void tinyasr_free(nint models);
    [DllImport(Library)] static extern void tinyasr_set_threads(nint models,uint threads);
    [DllImport(Library)] static extern nint tinyasr_file_new(nint models,[MarshalAs(UnmanagedType.LPUTF8Str)] string language,uint beam,byte[] why,nuint size);
    [DllImport(Library)] static extern void tinyasr_file_set_context(nint file,nint title,[MarshalAs(UnmanagedType.LPUTF8Str)] string words,nint caption,float score);
    [DllImport(Library)] static extern void tinyasr_file_push(nint file,float[] audio,nuint count);
    [DllImport(Library)] static extern void tinyasr_file_finish(nint file);
    [DllImport(Library)] static extern nint tinyasr_file_next(nint file);
    [DllImport(Library)] static extern void tinyasr_file_free(nint file);
    [DllImport(Library)] static extern nint tinylid_load(byte[] model,nuint size);
    [DllImport(Library)] static extern int tinylid_set_vad(nint detector,byte[] vad,nuint size);
    [DllImport(Library)] static extern int tinylid_detect(nint detector,float[] audio,nuint count,[MarshalAs(UnmanagedType.LPUTF8Str)] string languages,byte[] found,nuint size,out float sure);
    [DllImport(Library)] static extern void tinylid_free(nint detector);
    [DllImport(Library)] static extern nint flowvoice_paragraphs_load(byte[] model,nuint size);
    [DllImport(Library)] static extern int flowvoice_paragraphs(nint model,[MarshalAs(UnmanagedType.LPUTF8Str)] string text,[MarshalAs(UnmanagedType.LPUTF8Str)] string language,byte[] result,nuint size);

    readonly Dictionary<Model,(nint Handle,FileStream Lock)> models=[];
    nint detector,paragraphs;
    // The language of the last phrase that was clearly one language. It carries over to the next dictation.
    string last="";

    static string Words(byte[] bytes)=>Encoding.UTF8.GetString(bytes,0,Math.Max(0,Array.IndexOf(bytes,(byte)0)));
    static string Helper(int part)=>Model.Tiny.PathAt(part);
    nint Loaded(Model pack){
        if(models.TryGetValue(pack,out var ready))return ready.Handle;
        // Each takes about 120 MB. People rarely speak more than a few languages in three minutes.
        if(models.Count>=4)Unload();
        // Checked, and kept as it is while it is in use.
        var file=File.Open(pack.PathAt(0),FileMode.Open,FileAccess.Read,FileShare.Read);
        try{
            Model.Verify(file,pack.Parts[0],default).GetAwaiter().GetResult();
            var why=new byte[512];nint handle=tinyasr_load_file(pack.PathAt(0),Helper(0),why,512);
            if(handle==0)throw new InvalidDataException(Words(why));
            tinyasr_set_threads(handle,(uint)Math.Min(4,Model.Threads));
            models[pack]=(handle,file);return handle;
        }catch{file.Dispose();throw;}
    }
    void Unload(){foreach(var (handle,file) in models.Values){tinyasr_free(handle);file.Dispose();}models.Clear();}

    // The likeliest of these languages, and how sure that is. Null when nobody speaks.
    (string Code,float Sure)? Detect(float[] audio,IEnumerable<string> codes){
        if(detector==0){
            var model=File.ReadAllBytes(Helper(1));var vad=File.ReadAllBytes(Helper(0));
            detector=tinylid_load(model,(nuint)model.Length);
            if(detector==0 || tinylid_set_vad(detector,vad,(nuint)vad.Length)!=0)throw new InvalidDataException("Language detector");
        }
        // It hears a language, not how it is written, and answers with a code of its own for Kurdish.
        var among=codes.ToArray();var found=new byte[64];
        if(tinylid_detect(detector,audio,(nuint)audio.Length,string.Join(',',among.Select(Languages.Base)),found,64,out float sure)!=1)return null;
        string heard=Words(found);
        return (among.FirstOrDefault(c=>c.Equals(heard,StringComparison.OrdinalIgnoreCase))??among.First(c=>Languages.Base(c)==Languages.Base(heard)),sure);
    }
    // Hindi's model also writes English words, while the English one cannot write Hindi. So where both are spoken, English has to be clear.
    internal static string Pick((string Code,float Sure) heard,string before,string[] codes){
        if(heard.Sure>=.7f)return heard.Code;
        if(before!="" && codes.Contains(before))return before;
        string? hindi=codes.FirstOrDefault(c=>Languages.Base(c)=="hi");
        return heard.Sure<.4f || Languages.Base(heard.Code)=="en"?hindi??(heard.Sure<.4f?codes[0]:heard.Code):heard.Code;
    }

    sealed record Spoken(string text,double start,double end,bool join=false);
    List<(double Start,double End,string Text)> Write(float[] audio,string code,string terms,double offset){
        var why=new byte[512];nint file=tinyasr_file_new(Loaded(Languages.Pack(code)),code,0,why,512);
        if(file==0)throw new InvalidDataException(Words(why));
        var words=new List<(double Start,double End,string Text)>();
        try{
            if(terms!="")tinyasr_file_set_context(file,0,terms,0,0);
            tinyasr_file_push(file,audio,(nuint)audio.Length);tinyasr_file_finish(file);
            while(tinyasr_file_next(file) is var piece && piece!=0)
                foreach(var w in JsonSerializer.Deserialize<Spoken[]>(Marshal.PtrToStringUTF8(piece)!)!)
                    words.Add((offset+w.start,offset+w.end,(w.join || words.Count==0?"":" ")+w.text));
        }finally{tinyasr_file_free(file);}
        return words;
    }
    // Written without spaces between sentences.
    static bool Unspaced(string code)=>Languages.Base(code) is "zh" or "ja" or "yue";

    internal Heard Read(byte[] audio,string[] codes,string terms){
        using var wav=new WaveFileReader(new MemoryStream(audio));
        if(wav.WaveFormat.SampleRate!=16000 || wav.WaveFormat.Channels!=1 || wav.WaveFormat.BitsPerSample!=16)throw new InvalidDataException("Audio format");
        var pcm=new byte[wav.Length];wav.ReadExactly(pcm,0,pcm.Length);
        var text=new StringBuilder();var all=new List<(double Start,double End,string Text)>();bool missed=false;
        // The last clear language helps with an unclear first phrase, but not where it could be English and the phrase Hindi.
        string before=codes.Any(c=>Languages.Base(c)=="hi")?"":last;
        foreach(var (from,to) in Conversation.Phrases(pcm)){
            var floats=new float[(to-from)/2];
            for(int i=0;i<floats.Length;i++)floats[i]=BitConverter.ToInt16(pcm,from+2*i)/32768f;
            string code=codes[0];
            if(codes.Length>1){
                if(Detect(floats,codes) is not {} heard)continue;
                code=before=Pick(heard,before,codes);
                if(heard.Sure>=.7f)last=code;
            }
            double offset=from/32000d;var words=Write(floats,code,terms,offset);
            if(words.Count==0 && floats.Length>32000 && Detect(floats,codes)!=null){
                // Now and then it skips a phrase that has speech in it. Quiet on both sides usually brings the words back.
                var padded=new float[floats.Length+16000];floats.CopyTo(padded,8000);
                words=Write(padded,code,terms,offset-.5);
                var others=codes.Where(c=>c!=code).ToArray();
                if(words.Count==0 && others.Length>0 && Detect(floats,others) is {} second)words=Write(padded,second.Code,terms,offset-.5);
                missed|=words.Count==0;
            }
            if(words.Count==0)continue;
            double end=to/32000d;
            if(all.Count>0 && !Unspaced(code))words[0]=words[0] with{Text=" "+words[0].Text};
            foreach(var w in words){text.Append(w.Text);all.Add((Math.Clamp(w.Start,offset,end),Math.Clamp(w.End,offset,end),w.Text));}
        }
        return new(text.ToString().Trim(),Core.Group(all),missed && text.Length==0);
    }

    // Puts line breaks between the paragraphs of a long text, and changes nothing else. It also works for text from other engines.
    internal string Split(string text){
        if(paragraphs==0){
            var model=File.ReadAllBytes(Model.Paragraphs.PathAt(0));
            paragraphs=flowvoice_paragraphs_load(model,(nuint)model.Length);
            if(paragraphs==0)throw new InvalidDataException("Paragraph model");
        }
        var result=new byte[3*Encoding.UTF8.GetByteCount(text)+64];
        int n=flowvoice_paragraphs(paragraphs,text,"",result,(nuint)result.Length);
        if(n<0)throw new InvalidDataException("Paragraphs");
        return Encoding.UTF8.GetString(result,0,n);
    }
    public void Dispose(){Unload();if(detector!=0)tinylid_free(detector);detector=0;}

    internal static void Check(){
        if(Pick(("en",.9f),"hi",["hi","en"])!="en" || Pick(("en",.6f),"hi",["hi","en"])!="hi" || Pick(("en",.6f),"",["en","hi-Deva"])!="hi-Deva" ||
           Pick(("fr",.5f),"",["en","fr"])!="fr" || Pick(("fr",.3f),"",["en","fr"])!="en" || Pick(("en",.6f),"en",["hi","en"])!="en" || Pick(("ta",.5f),"",["hi","en","ta"])!="ta" || Pick(("hi",.5f),"",["en","hi"])!="hi" || Pick(("en",.3f),"",["ta","en","hi"])!="hi" || Pick(("fr",.6f),"en",["en","fr"])!="en" || Pick(("fr",.5f),"ta",["en","fr"])!="fr")throw new Exception("Language choice");
    }
}
