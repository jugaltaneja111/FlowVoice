using System;
using System.IO;
using System.Linq;
using System.Net.Http;
using System.Security.Cryptography;
using System.Threading;
using System.Threading.Tasks;
using System.Runtime.Intrinsics.X86;

namespace FlowVoice;
sealed record Asset(string File,long Size,string Hash);
sealed record Model(string Id,string Title,string Detail,string Repo,string Revision,params Asset[] Parts){
    internal static readonly Model Whisper=new("Whisper","Whisper Small","Replaced by Nemotron, which is faster and far more accurate for Hindi","ggerganov/whisper.cpp","5359861c739e955e79d9a303bcbc70fb988958b1",
        new Asset("ggml-small.bin",487601967,"1be3a9b2063867b937e64e2ec7483364a79917e157fa98c5d94b5c1fffea987b"));
    internal static readonly Model Nemotron=new("Nemotron","Nemotron 3.5","Recommended · Hindi, English and mixed speech · English words often appear in Hindi script · NVIDIA / OpenMDW 1.1 · sherpa-onnx INT8","csukuangfj2/sherpa-onnx-nemotron-3.5-asr-streaming-0.6b-1120ms-int8-2026-06-11","cba1c96ca5ef0e8393b50584ae153a79145dc492",
        new("encoder.int8.onnx",657601521,"2fff2166acaa535bd969fb223c1f0783d71029f143cb298bc54c2afe85abf772"),
        new("decoder.int8.onnx",14978075,"19f9c98fc6d0a2c33a65a43b36fdb2e914c26c0aa9764be3aebc502a1e982fb0"),
        new("joiner.int8.onnx",9504438,"4101c7c679a0bc30483794b27a059e34e79232aa2068d78d51231a22c8b0d7ce"),
        new("tokens.txt",131440,"729cc103155bafa785f9cd45746cd41cabe97eab7182fc04d594129587958f8a"));
    internal static readonly Model Hinglish=new("Hinglish","Hinglish · Whisper Apex","Writes Hindi and mixed speech in English letters · slower · Oriserve / Apache 2.0 · Q5","Marquestra/Whisper-Hindi2Hinglish-Apex-GGML","d1de3ff618856e5675c47d3158ca820506fb4d9e",
        new Asset("ggml-apex-hinglish-q5_0.bin",574041195,"9d877151b15cec1feb9110cfbc0a3162cf377bcc0ab1935174226f461cf60f13"));
    internal static readonly Model Parakeet=new("Parakeet","Parakeet TDT v3","Fast English and European speech · no Hindi · NVIDIA / CC BY 4.0 · sherpa-onnx INT8","csukuangfj/sherpa-onnx-nemo-parakeet-tdt-0.6b-v3-int8","47ae16ffe8296c615b38407145d645adf5f9e8c0",
        new("encoder.int8.onnx",653312901,"269c3819b33395c9a85b68afa6378d76cb52ccb2f38cb9e657285c23e0a1ebe8"),
        new("decoder.int8.onnx",11845274,"0222a86147299d4dee90edf95b6d13827edb42ad8b7c9cf0b2582f030937c0b5"),
        new("joiner.int8.onnx",6355277,"cbd02f3696e9944970111fb439d9c3fd365a80374565f13f2b9c7007d253fc98"),
        new("tokens.txt",93939,"d58544679ea4bc6ac563d1f545eb7d474bd6cfa467f0a6e2c1dc1c7d37e3c35d"));
    internal static readonly Model Qwen=new("Qwen","Qwen 3.5 · 4B","Optional editing and translation · Q4_K_M · allow 6 GB free RAM","bartowski/Qwen_Qwen3.5-4B-GGUF","4168f45a16a1290d65a4ec0fa312ae917a4c15d6",
        new Asset("Qwen_Qwen3.5-4B-Q4_K_M.gguf",3013027808,"13c16f426047e2de38cd075bdade4a7bcbc8c774384876f677740cda65f8a983"));
    // Comes with the app. Marks where the voice changes (pyannote, MIT) and describes voices (3D-Speaker, Apache 2.0).
    internal static readonly Model Voices=new("Voices","Speaker labels","","","",
        new("segmentation.onnx",5992913,"220ad67ca923bef2fa91f2390c786097bf305bceb5e261d4af67b38e938e1079"),
        new("voice.onnx",28281165,"53cab20ba8f2eb2f6e2d89ecc18e88ef3222169b61b4419cbc13666744a4574b"));
    internal static readonly Model[] All=[Nemotron,Hinglish,Parakeet,Whisper,Qwen];
    // Whisper Small is no longer offered. It keeps working where it is already installed.
    internal bool Offered=>this!=Whisper || Ready;
    internal static Model For(string id)=>id=="Voices"?Voices:All.Single(x=>x.Id==id);
    internal static readonly string Root=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"FlowVoice","Models");
    internal string Folder=>Id=="Voices"?Path.Combine(AppContext.BaseDirectory,"Voices"):Path.Combine(Root,Id);
    internal string PathAt(int i)=>Path.Combine(Folder,Parts[i].File);
    internal long Size=>Parts.Sum(x=>x.Size);
    internal bool Ready=>Parts.All(x=>new FileInfo(Path.Combine(Folder,x.File)) is {Exists:true} f && f.Length==x.Size);
    internal static int Threads=>Math.Clamp(Environment.ProcessorCount/2,1,8);
    internal static bool Vector=>Avx2.IsSupported;
    static readonly HttpClient web=new(){Timeout=Timeout.InfiniteTimeSpan};
    internal static async Task Verify(Stream input,Asset part,CancellationToken ct){
        if(input.Length!=part.Size || !Convert.ToHexString(await SHA256.HashDataAsync(input,ct)).Equals(part.Hash,StringComparison.OrdinalIgnoreCase))
            throw new InvalidDataException("Model verification failed. Download again.");
    }
    internal async Task Install(IProgress<double> progress,CancellationToken ct){
        Directory.CreateDirectory(Folder);
        if(new DriveInfo(Path.GetPathRoot(Folder)!).AvailableFreeSpace<Size+100_000_000)throw new IOException("Not enough disk space.");
        long done=0;
        foreach(var part in Parts){
            string path=Path.Combine(Folder,part.File),tmp=path+".partial";
            try{
                using var timeout=CancellationTokenSource.CreateLinkedTokenSource(ct);
                timeout.CancelAfter(TimeSpan.FromMinutes(2));
                var token=timeout.Token;
                using var response=await web.GetAsync($"https://huggingface.co/{Repo}/resolve/{Revision}/{part.File}",HttpCompletionOption.ResponseHeadersRead,token);
                response.EnsureSuccessStatusCode();
                await using var src=await response.Content.ReadAsStreamAsync(token);
                await using(var file=new FileStream(tmp,FileMode.Create,FileAccess.ReadWrite,FileShare.None,131072,true)){
                    byte[] buf=new byte[131072];int n;long last=0;
                    while((n=await src.ReadAsync(buf,token))>0){
                        timeout.CancelAfter(TimeSpan.FromMinutes(2));
                        if(file.Position+n>part.Size)throw new InvalidDataException();
                        await file.WriteAsync(buf.AsMemory(0,n),token);
                        done+=n;
                        if(done-last>1048576){progress.Report((double)done/Size);last=done;}
                    }
                    file.Position=0;await Verify(file,part,token);
                }
                File.Move(tmp,path,true);
            }finally{File.Delete(tmp);}
        }
        progress.Report(1);
    }
    internal void Remove(){
        foreach(var p in Parts){var path=Path.Combine(Folder,p.File);File.Delete(path);File.Delete(path+".partial");}
    }
}