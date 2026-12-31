using System;
using System.IO;
using System.Linq;
using System.Net.Http;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Microsoft.Win32;

namespace FlowVoice;
// The name and picture that Google shares at sign-in, and starting with Windows.
sealed partial class Program {
    ImageSource? face;
    string FirstName=>saved?.Name.Split(' ',StringSplitOptions.RemoveEmptyEntries).FirstOrDefault()??"";
    internal static string Greeting(int hour)=>hour is >=5 and <12?"Good morning":hour is >=12 and <17?"Good afternoon":"Good evening";
    // Only pictures that Google itself hosts are ever loaded.
    static bool GooglePicture(string link)=>Uri.TryCreate(link,UriKind.Absolute,out var url) && url.Scheme=="https" && url.Host.EndsWith(".googleusercontent.com",StringComparison.OrdinalIgnoreCase);
    internal static (string Name,string Picture) Person(JsonElement user){
        if(!user.TryGetProperty("user_metadata",out var data) || data.ValueKind!=JsonValueKind.Object)return("","");
        string Field(params string[] names){
            foreach(string name in names)if(data.TryGetProperty(name,out var v) && v.ValueKind==JsonValueKind.String && v.GetString() is {Length:>0} text)return text;
            return "";
        }
        string full=string.Concat(Field("full_name","name").Where(c=>!char.IsControl(c))).Trim(),picture=Field("avatar_url","picture");
        return(full.Length>80?full[..80]:full,GooglePicture(picture)?picture:"");
    }
    internal static void CheckProfile(){
        static (string,string) Read(string json){using var doc=JsonDocument.Parse(json);return Person(doc.RootElement);}
        const string photo="https://lh3.googleusercontent.com/a/x=s96-c";
        if(Read("""{"user_metadata":{"full_name":" Asha Rao\n","avatar_url":"https://lh3.googleusercontent.com/a/x=s96-c"}}""")!=("Asha Rao",photo) ||
           Read("""{"user_metadata":{"name":"Asha","picture":"https://example.com/googleusercontent.com"}}""")!=("Asha","") ||
           Read("""{"user_metadata":{"avatar_url":"http://lh3.googleusercontent.com/a"}}""")!=("","") || Read("""{"user_metadata":null}""")!=("","") || Read("{}")!=("",""))throw new Exception("Profile");
        if(Greeting(4)!="Good evening" || Greeting(5)!="Good morning" || Greeting(12)!="Good afternoon" || Greeting(17)!="Good evening")throw new Exception("Greeting");
        var day=new DateTime(2026,1,10);
        if(Streak([],day)!=0 || Streak([day,day,day.AddDays(-1),day.AddDays(-3)],day)!=2 || Streak([day.AddDays(-1),day.AddDays(-2)],day)!=2 || Streak([day.AddDays(-2)],day)!=0)throw new Exception("Streak");
    }
    // Days in a row with a dictation. Today still counts as open until it ends.
    internal static int Streak(System.Collections.Generic.IEnumerable<DateTime> dates,DateTime today){
        var days=dates.Select(d=>d.Date).ToHashSet();
        var day=days.Contains(today)?today:today.AddDays(-1);int count=0;
        while(days.Contains(day)){count++;day=day.AddDays(-1);}
        return count;
    }
    static ImageSource Decode(byte[] bytes){
        var image=new BitmapImage();image.BeginInit();image.CacheOption=BitmapCacheOption.OnLoad;image.DecodePixelWidth=160;
        image.StreamSource=new MemoryStream(bytes);image.EndInit();image.Freeze();return image;
    }
    // Accounts that signed in before 0.11 have no saved name yet, so it is asked for once.
    async void LoadProfile(){
        if(test || saved==null)return;
        string owner=saved.Owner;
        try{
            using var stop=new CancellationTokenSource(TimeSpan.FromSeconds(30));
            if(saved.Name=="" && saved.Picture=="" && !syncing){
                syncing=true;
                try{
                    using var http=await Authorized(stop.Token);
                    using var res=await http.GetAsync("/auth/v1/user",stop.Token);res.EnsureSuccessStatusCode();
                    using var doc=JsonDocument.Parse(await res.Content.ReadAsStringAsync(stop.Token));
                    var (name,picture)=Person(doc.RootElement);
                    if(exiting || saved?.Owner!=owner)return;
                    saved=saved with{Name=name,Picture=picture};store.Put(LoginKey,JsonSerializer.Serialize(saved));
                }finally{syncing=false;}
                Refresh();
            }
            string link=saved?.Picture??"";
            if(link=="")return;
            var kept=store.Get("face").Split('\n');byte[] bytes;
            if(kept.Length==2 && kept[0]==link)bytes=Convert.FromBase64String(kept[1]);
            else{
                using var http=new HttpClient(new HttpClientHandler{AllowAutoRedirect=false}){MaxResponseContentBufferSize=1<<20};
                bytes=await http.GetByteArrayAsync(link,stop.Token);
            }
            var image=Decode(bytes);
            if(exiting || saved?.Owner!=owner)return;
            if(kept[0]!=link)store.Put("face",link+"\n"+Convert.ToBase64String(bytes));
            face=image;Refresh();
        }catch{}
        void Refresh(){
            if(exiting)return;
            if(page=="Home" && query=="" || page=="Settings" && settingsTab=="Account")Render();else Footer();
        }
    }
    FrameworkElement Avatar(double size){
        var back=face!=null?new ImageBrush(face){Stretch=Stretch.UniformToFill}:(Brush)new LinearGradientBrush(Color.FromRgb(0x7C,0x5C,0xF0),Color.FromRgb(0x3E,0x31,0x8C),45);
        string letter=FirstName!=""?FirstName:account??"";
        return new Border{Width=size,Height=size,CornerRadius=new CornerRadius(size/2),Background=back,
            Child=face!=null?null:letter==""?Glyph("\uE77B",Brushes.White,size*.42):new TextBlock{Text=letter[..1].ToUpperInvariant(),FontSize=size*.42,FontWeight=FontWeights.SemiBold,Foreground=Brushes.White,HorizontalAlignment=HorizontalAlignment.Center,VerticalAlignment=VerticalAlignment.Center}};
    }

    const string RunKey=@"Software\Microsoft\Windows\CurrentVersion\Run";
    // Opened by Windows at sign-in: stay in the tray.
    internal static bool Quiet;
    static bool StartsWithWindows{
        get{try{using var key=Registry.CurrentUser.OpenSubKey(RunKey);return key?.GetValue("FlowVoice") is string;}catch{return false;}}
        set{
            using var key=Registry.CurrentUser.CreateSubKey(RunKey);
            if(value)key.SetValue("FlowVoice","\""+Environment.ProcessPath+"\" --quiet");else key.DeleteValue("FlowVoice",false);
        }
    }
    void General(){
        var app=Section("App");
        var start=Switch(app,"Start with Windows","FlowVoice waits in the tray, ready for your shortcut.",StartsWithWindows);
        start.Click+=(_,_)=>{try{StartsWithWindows=start.IsChecked==true;}catch{start.IsChecked=StartsWithWindows;Tell("Windows did not allow this change.");}};
        var pill=Switch(app,"Always show the floating bar","When off, it appears only while you dictate or when there is something to tell you.",store.Get("bar","yes")=="yes");
        pill.Click+=(_,_)=>{store.Put("bar",pill.IsChecked==true?"yes":"no");Draw();};
        var sound=Section("Microphone","Used for dictation, meetings and voice comparison on this PC. If it is not connected, FlowVoice uses the Windows default.");
        string chosen=store.Get("mic");var names=Microphone.Names();bool there=chosen=="" || names.Contains(chosen);
        string away=chosen+" (not connected)";
        var pick=Line(sound,"Microphone","",Menu([Microphone.Standard,..names,..there?new string[0]:[away]],chosen==""?Microphone.Standard:there?chosen:away));pick.MaxWidth=330;
        pick.SelectionChanged+=(_,_)=>{if(pick.SelectedItem is string now && now!=away)store.Put("mic",now==Microphone.Standard?"":now);};
        var mute=Switch(sound,"Mute PC sound while I dictate","Music and videos go quiet, then come back. Not during a call or a meeting recording.",store.Get("quiet","yes")=="yes");
        mute.Click+=(_,_)=>store.Put("quiet",mute.IsChecked==true?"yes":"no");
        var look=Section("Appearance","System follows your Windows setting.");
        Line(look,"Theme","",Segments(["System","Light","Dark"],theme,name=>{store.Put("appearance",name);Render();}));
    }
}
