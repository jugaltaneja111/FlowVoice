using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Threading;

namespace FlowVoice;
// Opens a page titled like a Meet call in a real browser, with FlowVoice open behind it, and presses Start note on the bar.
sealed partial class Program {
    [StructLayout(LayoutKind.Sequential)] struct Spot {public int X,Y;}
    [DllImport("user32.dll")] static extern bool SetCursorPos(int x,int y);
    [DllImport("user32.dll")] static extern void mouse_event(uint flags,int x,int y,int data,nint extra);
    [DllImport("user32.dll")] static extern nint WindowFromPoint(Spot at);
    [DllImport("user32.dll")] static extern nint GetAncestor(nint window,uint type);
    static IEnumerable<T> Find<T>(DependencyObject root) where T:DependencyObject{
        for(int i=0;i<VisualTreeHelper.GetChildrenCount(root);i++){
            var child=VisualTreeHelper.GetChild(root,i);if(child is T hit)yield return hit;
            foreach(var more in Find<T>(child))yield return more;
        }
    }
    static void Press(FrameworkElement on){
        var at=on.PointToScreen(new Point(on.ActualWidth/2,on.ActualHeight/2));
        SetCursorPos((int)at.X,(int)at.Y);mouse_event(2,0,0,0,0);mouse_event(4,0,0,0,0);
    }
    static int Front(string folder,string browser){
        picturing=true;Directory.CreateDirectory(folder);var log=new List<string>();Process? page=null;
        var home=Directory.CreateTempSubdirectory();
        void Say(string what){log.Add(what);File.WriteAllLines(Path.Combine(folder,"result.txt"),log);}
        void Need(bool ok,string what){Say((ok?"Yes: ":"NO: ")+what);if(!ok)throw new Exception(what);}
        void Shot(string name){
            var area=System.Windows.Forms.Screen.PrimaryScreen!.Bounds;
            using var picture=new System.Drawing.Bitmap(area.Width,area.Height);
            using(var g=System.Drawing.Graphics.FromImage(picture))g.CopyFromScreen(area.Location,System.Drawing.Point.Empty,area.Size);
            picture.Save(Path.Combine(folder,name+".png"));
        }
        try{
            var app=new Program(true);app.Sample();app.Shell();app.store.Put("detect","yes");app.store.Put("key","x");
            app.Open("Home");app.main.Show();
            app.bar.SizeChanged+=(_,_)=>{var r=SystemParameters.WorkArea;app.bar.Left=r.Left+(r.Width-app.bar.ActualWidth)/2;app.bar.Top=r.Bottom-app.bar.ActualHeight-5;};
            app.Draw();app.bar.Show();app.handle=new WindowInteropHelper(app.bar).Handle;Desktop.KeepInactive(app.handle);HwndSource.FromHwnd(app.handle)!.AddHook(app.Hook);
            string file=Path.Combine(home.FullName,"call.html");
            File.WriteAllText(file,"<meta charset=utf-8><title>Meet \u2013 abc-defg-hij</title><body style='background:#202124;color:white;font:32px sans-serif'><p>A page titled like a call");
            page=Process.Start(browser,$"--no-first-run --disable-sync --no-default-browser-check --start-maximized --user-data-dir=\"{home.FullName}\\profile\" \"{new Uri(file).AbsoluteUri}\"");
            nint call=0;
            for(int i=0;i<120 && !Desktop.Title(call=Desktop.GetForegroundWindow()).StartsWith("Meet ");i++)app.Settle(250);
            Say("In front: "+Desktop.App(call)+" · "+Desktop.Title(call));
            Need(Desktop.Title(call).StartsWith("Meet "),"the browser is in front");
            Need(app.main.IsVisible && !app.main.IsActive,"FlowVoice is open behind it");
            var clock=Stopwatch.StartNew();
            while(app.prompt=="" && clock.ElapsedMilliseconds<15000){app.Tick();app.Settle(400);}
            Need(app.prompt=="Google Meet","the bar offers to take notes, after "+clock.ElapsedMilliseconds/1000+" s without a microphone");
            app.Settle(400);Shot("1-offer");
            Window? ask=null;Exception? wrong=null;
            var look=new DispatcherTimer{Interval=TimeSpan.FromSeconds(2)};
            look.Tick+=(_,_)=>{
                // Still open after Cancel was pressed. Close it, so that the check ends.
                if(ask!=null){look.Stop();if(ask.IsVisible){wrong??=new Exception("Cancel did not close the question");ask.Close();}return;}
                ask=app.Windows.Cast<Window>().FirstOrDefault(w=>w.IsVisible && w!=app.main && w!=app.bar);
                try{
                    Shot("2-question");
                    Need(ask!=null,"Start note opens the question");
                    nint id=new WindowInteropHelper(ask!).Handle;var middle=ask!.PointToScreen(new Point(ask.ActualWidth/2,ask.ActualHeight/2));
                    Need(GetAncestor(WindowFromPoint(new(){X=(int)middle.X,Y=(int)middle.Y}),2)==id,"the question is in front of the browser");
                    Need(Desktop.GetForegroundWindow()==id,"the question has the keyboard");
                    Need(Find<CheckBox>(ask).Single().IsChecked==false,"only listening is not ticked");
                    Need(app.prompt=="","the bar no longer offers");
                    Press(Find<Button>(ask).First(b=>b.IsCancel));
                }catch(Exception e){wrong=e;ask?.Close();}
                if(ask==null)look.Stop();
            };
            look.Start();Press(Find<Button>(app.bar).First(b=>b.Content as string=="Start note"));app.Settle(4500);
            if(wrong!=null)throw wrong;
            Need(ask!=null && !ask.IsVisible,"Cancel closes it");
            Need(Desktop.GetForegroundWindow()==call,"the browser is in front again");
            clock.Restart();while(app.prompt=="" && clock.ElapsedMilliseconds<10000){app.Tick();app.Settle(400);}
            Need(app.prompt=="","the same call is not offered twice");
            Shot("3-after");
            app.exiting=true;app.store.Dispose();app.tray.Dispose();return 0;
        }catch(Exception e){Say(e.ToString());try{Shot("failed");}catch{}return 1;}
        finally{try{page?.Kill(true);}catch{}}
    }
}
