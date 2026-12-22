using System;
using System.IO;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;

namespace FlowVoice;
// Saves a picture of every page, filled with made-up content, for design review.
sealed partial class Program {
    static bool picturing;
    static int Screens(string folder){
        picturing=true;Directory.CreateDirectory(folder);
        try{
            var app=new Program(true);app.Sample();app.Shell();
            app.main.ShowActivated=false;app.main.ShowInTaskbar=false;app.main.WindowStartupLocation=WindowStartupLocation.Manual;
            app.main.Left=app.main.Top=0;
            app.dictation.Id=1;app.voiceEditing.Id=3;
            app.main.Show();
            foreach(string look in new[]{"Light","Dark"}){
                app.store.Put("appearance",look);
                foreach(string view in new[]{"Home","Notetaker","Scratchpad","Dictionary","Snippets","Style","Models","Compare"}){
                    app.Open(view);app.Picture(app.main,Path.Combine(folder,look+"-"+view+".png"));
                }
                foreach(string tab in new[]{"Speech","Shortcuts","Privacy","Appearance","Account"}){
                    app.page="Settings";app.settingsTab=tab;app.Render();app.Picture(app.main,Path.Combine(folder,look+"-Settings-"+tab+".png"));
                }
            }
            app.main.Width=app.main.MinWidth;app.main.Height=app.main.MinHeight;
            app.store.Put("appearance","Light");app.Open("Home");app.Picture(app.main,Path.Combine(folder,"Small-Home.png"));
            app.bar.Show();
            app.hover=true;app.Draw();app.Picture(app.bar,Path.Combine(folder,"Bar-hover.png"));
            app.hover=false;app.Notify("Learned Nemotron");app.offerCopy=true;app.Draw();app.Picture(app.bar,Path.Combine(folder,"Bar-notice.png"));
            app.exiting=true;app.store.Dispose();app.tray.Dispose();
            return 0;
        }catch(Exception e){File.WriteAllText(Path.Combine(folder,"error.txt"),e.ToString());return 1;}
    }
    void Sample(){
        TestLogin();token="local-ui-test";account="you@example.com";
        store.Put("Dictionary","flow voice=FlowVoice\nnemotrun=Nemotron\nUDIN=UDIN");store.Put("learned","nemotrun");
        store.Put("Snippets","sign off=Kind regards,\nmy address=12 Example Street, New Delhi");
        string[] said=["Please send the revised draft to the team before lunch. I'll review the numbers tonight and we can close it tomorrow.",
            "Kal ki meeting 11 baje rakh lete hain, client bhi join karega.","Remind me to call the bank about the pending transfer.",
            "The invoice is ready. Could you check the GST split once before we issue it?","Thanks, that works for me. See you at five."];
        for(int i=0;i<said.Length;i++)store.Put("entry-"+DateTime.UtcNow.AddMinutes(-9-i*47-(i>2?1440:0)).Ticks+"-dict",said[i]);
        store.Put("entry-"+DateTime.UtcNow.AddMinutes(-70).Ticks+"-note","Me: Let's start with the launch plan.\nOthers: The design is ready. We need two more days for testing.\nMe: Then Friday works.");
        store.SaveText("Ideas for the workshop: short demos, one worksheet, questions at the end.",null,"Natural",true);
    }
    void Picture(Window window,string file){
        Dispatcher.Invoke(()=>{},DispatcherPriority.ApplicationIdle);
        window.UpdateLayout();Dispatcher.Invoke(()=>{},DispatcherPriority.ApplicationIdle);
        var root=(FrameworkElement)window.Content;double w=window.ActualWidth,h=window.ActualHeight;
        if(window==main){w=root.ActualWidth;h=root.ActualHeight;}
        var shot=new DrawingVisual();
        using(var draw=shot.RenderOpen()){
            draw.DrawRectangle(window==main?window.Background:Paint("#DDE3EC"),null,new Rect(0,0,w,h));
            draw.DrawRectangle(new VisualBrush(root){Stretch=Stretch.None},null,new Rect(0,0,w,h));
        }
        var bitmap=new RenderTargetBitmap((int)(w*1.5),(int)(h*1.5),144,144,PixelFormats.Pbgra32);bitmap.Render(shot);
        var png=new PngBitmapEncoder();png.Frames.Add(BitmapFrame.Create(bitmap));
        using var to=File.Create(file);png.Save(to);
    }
}
