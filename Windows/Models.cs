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
    internal static readonly Model Whisper=new("Whisper","Whisper Small","Multilingual · Hindi, English and mixed speech","ggerganov/whisper.cpp","5359861c739e955e79d9a303bcbc70fb988958b1",
        new Asset("ggml-small.bin",487601967,"1be3a9b2063867b937e64e2ec7483364a79917e157fa98c5d94b5c1fffea987b"));
    internal static readonly Model Turbo=new("Whisper-Turbo","Whisper Large v3 Turbo","Multilingual · larger model, slower without a fast CPU · Q5","ggerganov/whisper.cpp","5359861c739e955e79d9a303bcbc70fb988958b1",
        new Asset("ggml-large-v3-turbo-q5_0.bin",574041195,"394221709cd5ad1f40c46e6031ca61bce88931e6e088c188294c6d5a55ffa7e2"));
    internal static readonly Model Parakeet=new("Parakeet","Parakeet TDT v3","Fast English and European speech · no Hindi · NVIDIA / CC BY 4.0 · sherpa-onnx INT8","csukuangfj/sherpa-onnx-nemo-parakeet-tdt-0.6b-v3-int8","47ae16ffe8296c615b38407145d645adf5f9e8c0",
        new("encoder.int8.onnx",653312901,"269c3819b33395c9a85b68afa6378d76cb52ccb2f38cb9e657285c23e0a1ebe8"),
        new("decoder.int8.onnx",11845274,"0222a86147299d4dee90edf95b6d13827edb42ad8b7c9cf0b2582f030937c0b5"),
        new("joiner.int8.onnx",6355277,"cbd02f3696e9944970111fb439d9c3fd365a80374565f13f2b9c7007d253fc98"),
        new("tokens.txt",93939,"d58544679ea4bc6ac563d1f545eb7d474bd6cfa467f0a6e2c1dc1c7d37e3c35d"));
    internal static readonly Model Qwen=new("Qwen","Qwen 3.5 · 4B","Optional editing and translation · Q4_K_M · allow 6 GB free RAM","bartowski/Qwen_Qwen3.5-4B-GGUF","4168f45a16a1290d65a4ec0fa312ae917a4c15d6",
        new Asset("Qwen_Qwen3.5-4B-Q4_K_M.gguf",3013027808,"13c16f426047e2de38cd075bdade4a7bcbc8c774384876f677740cda65f8a983"));
    internal static readonly Model[] All=[Whisper,Turbo,Parakeet,Qwen];
    internal static Model For(string id)=>All.Single(x=>x.Id==id);
    internal static readonly string Root=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"FlowVoice","Models");
    internal string Folder=>Path.Combine(Root,Id);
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