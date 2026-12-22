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
            (ram<8?"Start with Nemotron and rule-based cleanup.":"Start with Nemotron. Add Hinglish for English letters or Qwen for translation.");
    }
    static bool VulkanLoader=>File.Exists(Path.Combine(Environment.SystemDirectory,"vulkan-1.dll"));
    void ModelPage(){
        content.Children.Add(Text("Models",29,ink,true));
        content.Children.Add(Text(Hardware(),14,muted));
        content.Children.Add(Text("Downloads come from Hugging Face and are verified before use. Models unload after three idle minutes.",13,muted));
        if(progressMessage!=""){transferLabel=Text(progressMessage,14,purple,true);content.Children.Add(transferLabel);}
        if(transferring!=null){
            meter=new ProgressBar{Minimum=0,Maximum=1,Value=downloaded,Height=5,Foreground=purple};
            content.Children.Add(meter);
        }
        foreach(var model in Model.All.Where(m=>m.Offered)){
            var row=new DockPanel();
            var buttons=new StackPanel{VerticalAlignment=VerticalAlignment.Center};
            DockPanel.SetDock(buttons,Dock.Right);row.Children.Add(buttons);
            bool active=transferring==model;
            if(active)buttons.Children.Add(Btn("Cancel",()=>downloads?.Cancel()));
            else if(!model.Ready){
                var install=Btn("Download",()=>InstallModel(model),true);
                install.IsEnabled=downloads==null;buttons.Children.Add(install);
            }else{
                var bench=Btn("Test locally",()=>Benchmark(model));
                bench.IsEnabled=!busy && !benchmarking && downloads==null;buttons.Children.Add(bench);
                buttons.Children.Add(Btn("Remove",()=>{
                    if(busy || mic!=null || Waiting || editing || benchmarking || downloads!=null)return;
                    if(MessageBox.Show(main,"Remove "+model.Title+" from this computer? Your notes and settings stay here.","FlowVoice",MessageBoxButton.YesNo,MessageBoxImage.Question)!=MessageBoxResult.Yes)return;
                    try{Inference.Stop();model.Remove();progressMessage="Removed "+model.Title+". Review your engine selection.";}
                    catch{progressMessage="Close active model tasks and retry removal.";}
                    Render();
                }));
            }
            var info=new StackPanel();
            info.Children.Add(Small((model.Ready?"INSTALLED":"AVAILABLE")+"    /    "+(model.Size/1000000d).ToString("N0")+" MB"));
            info.Children.Add(Text(model.Title,18,ink,true));info.Children.Add(Text(model.Detail,13,muted));
            var link=Btn("Model details ↗",()=>{try{Process.Start(new ProcessStartInfo("https://huggingface.co/"+model.Repo){UseShellExecute=true});}catch{}});
            link.HorizontalAlignment=HorizontalAlignment.Left;info.Children.Add(link);
            row.Children.Add(info);content.Children.Add(Card(row));
        }
        content.Children.Add(Btn("Compare engines with my voice",()=>Open("Compare")));
        content.Children.Add(Btn("Choose engines in Settings",()=>Open("Settings"),true));
    }
    async void InstallModel(Model m){
        if(downloads!=null || benchmarking)return;
        downloads=new();transferring=m;downloaded=0;progressMessage="Downloading "+m.Title;Render();
        try{
            var progress=new Progress<double>(p=>{
                if(transferring!=m || exiting)return;
                downloaded=p;progressMessage=p>=.999?"Verifying "+m.Title:$"{m.Title}   ·   {p:P0}";
                if(meter!=null)meter.Value=p;if(transferLabel!=null)transferLabel.Text=progressMessage;
            });
            await m.Install(progress,downloads.Token);
            progressMessage=m.Title+" verified. Select it in Settings.";
        }catch(OperationCanceledException){progressMessage="Download cancelled or timed out.";}
        catch{progressMessage="Could not download or verify the model. Check storage and connectivity, then retry.";}
        finally{downloads.Dispose();downloads=null;transferring=null;if(!exiting && page=="Models")Render();}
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
                await Route.Local(m.Id,buffer.ToArray(),new SpeechOptions("Global","","en"),default);
                progressMessage=$"{m.Title} processed 1 s of silence in {watch.Elapsed.TotalSeconds:0.0}s including setup. Try real speech to check accuracy.";
            }
        }catch{progressMessage="Model test failed. Check available memory and try downloading again.";}
        finally{benchmarking=false;if(!exiting && page=="Models")Render();}
    }
}