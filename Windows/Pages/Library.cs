using System;
using System.IO;
using System.Linq;
using System.Diagnostics;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using Microsoft.Win32;

namespace FlowVoice;
sealed partial class Program {
    CancellationTokenSource? downloads;
    Model? transferring;
    string progressMessage="";
    double downloaded;
    ProgressBar? meter;
    TextBlock? transferLabel;
    bool benchmarking;
    string hardware="";
    string Hardware(){
        if(hardware!="")return hardware;
        string cpu="Windows x64";
        try{cpu=Registry.GetValue(@"HKEY_LOCAL_MACHINE\HARDWARE\DESCRIPTION\System\CentralProcessor\0","ProcessorNameString",cpu)?.ToString()?.Trim()??cpu;}catch{}
        var ram=GC.GetGCMemoryInfo().TotalAvailableMemoryBytes/1073741824d;
        return hardware=$"{cpu}   ·   {Environment.ProcessorCount} logical cores   ·   {ram:0.#} GB available to runtime\n"+
            (Model.Vector?"AVX2 supported":"AVX2 unavailable · some models may not load")+"   ·   "+
            (VulkanLoader?"Vulkan loader detected":"CPU processing")+"\n"+
            (ram<8?"Start with TinyASR and rule-based cleanup.":"Start with TinyASR. Add Qwen for translation.");
    }
    static bool VulkanLoader=>File.Exists(Path.Combine(Environment.SystemDirectory,"vulkan-1.dll"));
    void ModelPage(){
        Title("Models","Speech and writing models that run on this PC, without the internet.",Btn("Compare with my voice",()=>Open("Compare")));
        DownloadState();
        foreach(var model in Model.All.Where(m=>m.Offered)){
            bool tiny=model==Model.Tiny;
            var row=new DockPanel{Margin=new Thickness(4)};
            var buttons=new StackPanel{Orientation=Orientation.Horizontal,VerticalAlignment=VerticalAlignment.Center,Margin=new Thickness(14,0,0,0)};
            DockPanel.SetDock(buttons,Dock.Right);row.Children.Add(buttons);
            bool active=transferring==model;
            if(tiny){
                if(model.Ready){
                    var bench=Btn("Test",()=>Benchmark(model));
                    bench.IsEnabled=!busy && !benchmarking && downloads==null;buttons.Children.Add(bench);
                }
                buttons.Children.Add(Btn(model.Ready?"Languages":"Choose languages",()=>Open("Languages"),!model.Ready));
            }else if(active)buttons.Children.Add(Btn("Cancel",()=>downloads?.Cancel()));
            else if(!model.Ready){
                var install=Btn("Download",()=>InstallModel(model),true);
                install.IsEnabled=downloads==null;buttons.Children.Add(install);
            }else{
                var bench=Btn("Test",()=>Benchmark(model));
                bench.IsEnabled=!busy && !benchmarking && downloads==null;buttons.Children.Add(bench);
                buttons.Children.Add(Btn("Remove",()=>{
                    if(ModelsInUse)return;
                    if(!Ask("Remove "+model.Title+"?","The model is deleted from this PC. Your notes and settings stay.","Remove",risky:true))return;
                    try{Inference.Stop();model.Remove();progressMessage="Removed "+model.Title+". Review your engine selection.";}
                    catch{progressMessage="Close active model tasks and retry removal.";}
                    Render();
                }));
            }
            var info=new StackPanel{VerticalAlignment=VerticalAlignment.Center};
            var head=new WrapPanel();
            head.Children.Add(new TextBlock{Text=model.Title,FontSize=17,FontWeight=FontWeights.SemiBold,Foreground=ink,Margin=new Thickness(0,0,6,0),VerticalAlignment=VerticalAlignment.Center});
            if(model.Ready)head.Children.Add(Chip("Installed",Paint(dark?"#1F3A2B":"#DDF3E4"),Paint(dark?"#8FE0AE":"#1B6B3A")));
            var parts=model.Detail.Split(" · ").ToList();
            if(parts.Remove("Recommended"))head.Children.Add(Chip("Recommended",tint,purple));
            info.Children.Add(head);
            var detail=Text(string.Join(" · ",parts),13,muted);detail.Margin=new Thickness(0,5,0,4);info.Children.Add(detail);
            var link=new System.Windows.Documents.Hyperlink(new System.Windows.Documents.Run("Model page")){Foreground=purple,TextDecorations=null};
            link.Click+=(_,_)=>{try{Process.Start(new ProcessStartInfo("https://huggingface.co/"+model.Repo){UseShellExecute=true});}catch{}};
            var size=new TextBlock{FontSize=13,Foreground=muted};var mine=Languages.Packs.Where(p=>p.Ready).ToArray();
            size.Inlines.Add((!tiny?Megabytes(model.Size):mine.Length==0?"30 to 40 MB for each language":"Listens for "+Languages.Names(Languages.Spoken(store))+"   ·   "+Megabytes(mine.Sum(p=>p.Size)))+"   ·   ");size.Inlines.Add(link);info.Children.Add(size);
            row.Children.Add(info);content.Children.Add(Card(row));
        }
        content.Children.Add(Text("Downloads come from Hugging Face and are checked before use. Models unload after three idle minutes. Choose which one to use in Settings → Speech.",12.5,muted));
        content.Children.Add(Text(Hardware(),12.5,muted));
    }
    // The message about the latest download, with its progress.
    void DownloadState(){
        if(progressMessage!=""){
            var state=new StackPanel();transferLabel=Text(progressMessage,14,purple,true);state.Children.Add(transferLabel);
            if(transferring!=null){meter=new ProgressBar{Minimum=0,Maximum=1,Value=downloaded,Height=5,Foreground=purple,Margin=new Thickness(6,4,6,6)};state.Children.Add(meter);}
            content.Children.Add(Card(state));
        }
    }
    async void InstallModel(Model m){
        if(downloads!=null || benchmarking)return;
        bool done=false;downloads=new();transferring=m;downloaded=0;progressMessage="Downloading "+m.Title;if(page is "Models" or "Languages")Render();
        try{
            var progress=new Progress<double>(p=>{
                if(transferring!=m || exiting)return;
                downloaded=p;progressMessage=p>=.999?"Verifying "+m.Title:$"{m.Title}   ·   {p:P0}";
                if(meter!=null)meter.Value=p;if(transferLabel!=null)transferLabel.Text=progressMessage;
            });
            await m.Install(progress,downloads.Token);
            progressMessage=m.Title+" verified. Select it in Settings.";done=true;
        }catch(OperationCanceledException){progressMessage="Download cancelled or timed out.";}
        catch{progressMessage="Could not download or verify the model. Check storage and connectivity, then retry.";}
        finally{downloads.Dispose();downloads=null;transferring=null;if(!exiting){Downloaded(m,done);if(page is "Models" or "Languages")Render();}}
    }
    async void Benchmark(Model m){
        if(busy || mic!=null || Waiting || benchmarking || editing)return;
        benchmarking=true;progressMessage="Testing "+m.Title+" on this PC…";Render();
        var watch=Stopwatch.StartNew();
        try{
            if(m==Model.Qwen){
                var result=await Route.Rewrite("आज मीटिंग है।","Natural","English","",Route.Read(store).Gpu,default);
                progressMessage=$"Hindi → English in {watch.Elapsed.TotalSeconds:0.0}s   ·   "+result;
            }else{
                using var buffer=new MemoryStream();
                using(var writer=new NAudio.Wave.WaveFileWriter(buffer,new NAudio.Wave.WaveFormat(16000,16,1)))writer.Write(new byte[32000],0,32000);
                await Route.Read(store).Local(m.Id,buffer.ToArray(),new SpeechOptions("Global","","en"),default);
                progressMessage=$"{m.Title} processed 1 s of silence in {watch.Elapsed.TotalSeconds:0.0}s including setup. Try real speech to check accuracy.";
            }
        }catch{progressMessage="Model test failed. Check available memory and try downloading again.";}
        finally{benchmarking=false;if(!exiting && page=="Models")Render();}
    }
}