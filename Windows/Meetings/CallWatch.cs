using System;
using System.Collections.Generic;
using System.Linq;
using System.Text.RegularExpressions;
using Microsoft.Win32;

namespace FlowVoice;
// A call recognised from the window in front. Wait is how many seconds it has to stay there before it is offered when
// the app is not using the microphone. Below zero the title alone is not enough, and the microphone has to be in use.
sealed record Call(string App,string Name,string Process,int Wait) {
    static readonly Regex Code=new(@"^[a-z]{3}-[a-z]{4}-[a-z]{3}$",RegexOptions.CultureInvariant);
    static string Plain(string text)=>string.Join(' ',Regex.Replace(text,@"[\u200b-\u200f\u202a-\u202e\u2060\ufeff]","").Split((char[]?)null,StringSplitOptions.RemoveEmptyEntries));
    // Planned holds the names of calendar meetings that take place in Google Meet.
    internal static Call? Read(string process,string title,IEnumerable<string>? planned=null){
        process=process.ToLowerInvariant();
        string low=title.ToLowerInvariant();
        if((process is "ms-teams" or "teams") && (low.Contains("meeting join") || low.Contains("join meeting") || low.Contains("pre-join")))return new("Teams","",process,0);
        if(process=="zoom" && low.Contains("join meeting"))return new("Zoom","",process,0);
        if(process is not ("chrome" or "msedge" or "brave" or "firefox"))return null;
        title=Regex.Replace(Plain(title),@"^\(\d+\+?\) | and \d+ more pages?(?= [-–—] )","");
        title=Regex.Replace(title,@" [-–—] (Google Chrome|Chromium|Brave|Mozilla Firefox)\b.*$|( [-–—] (Personal|Work|Guest|Profile \d+|\[?InPrivate\]?))? [-–—] Microsoft Edge$","");
        // Meet writes "Meet – abc-defg-hij" with a long dash, or "Meet: Weekly review" for a meeting with a name.
        // Its other pages are called "Meet" or "Google Meet". An installed Meet app puts its own name in front.
        var match=Regex.Match(title,@"^(?:Google Meet [-–—] )?Meet ?[-–—:] ?(.+)$");
        string name=match.Success?match.Groups[1].Value:title;
        if(Code.IsMatch(name) || name!="" && planned?.Any(x=>Plain(x).Equals(name,StringComparison.OrdinalIgnoreCase))==true)return new("Google Meet",name,process,8);
        return match.Success?new("Google Meet",name,process,-1):null;
    }
    // Windows notes for each app when it last stopped using the microphone. Zero means that it is using it now.
    internal static bool Listening(string process){
        try{
            using var root=Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\microphone");
            return root!=null && Listening(root,process);
        }catch{return false;}
    }
    // A call in any of the usual apps, in front or not. A browser that uses the microphone counts as one.
    internal static bool Ongoing()=>new[]{"ms-teams","teams","zoom","webex","slack","discord","skype","telegram","whatsapp","chrome","msedge","brave","firefox"}.Any(Listening);
    static bool Listening(RegistryKey root,string process){
        static bool On(RegistryKey parent,string name){
            using var app=parent.OpenSubKey(name);
            return app?.GetValue("LastUsedTimeStart") is long start && start>0 && app.GetValue("LastUsedTimeStop") is long stop && stop==0;
        }
        if(process=="ms-teams" && root.GetSubKeyNames().Any(n=>n.StartsWith("MSTeams_",StringComparison.OrdinalIgnoreCase) && On(root,n)))return true;
        if(process=="whatsapp" && root.GetSubKeyNames().Any(n=>n.Contains("WhatsApp",StringComparison.OrdinalIgnoreCase) && On(root,n)))return true;
        using var apps=root.OpenSubKey("NonPackaged");
        return apps!=null && apps.GetSubKeyNames().Any(n=>n.EndsWith("#"+process+".exe",StringComparison.OrdinalIgnoreCase) && On(apps,n));
    }
    internal static void Check(){
        static void Need(bool ok,string what){if(!ok)throw new Exception("Calls: "+what);}
        string[] planned=["Weekly  review"];
        string Seen(string process,string title){var c=Read(process,title,planned);return c==null?"":c.App+"|"+c.Name+"|"+c.Wait;}
        foreach(var (process,title,want) in new[]{
            ("brave","Meet – abc-defg-hij - Brave","Google Meet|abc-defg-hij|8"),
            ("chrome","Meet - abc-defg-hij - Google Chrome","Google Meet|abc-defg-hij|8"),
            ("chrome","abc-defg-hij - Google Chrome – Person 1","Google Meet|abc-defg-hij|8"),
            ("chrome","Google Meet - Meet – abc-defg-hij","Google Meet|abc-defg-hij|8"),
            ("msedge","Meet – abc-defg-hij and 3 more pages - Personal - Microsoft\u200b Edge","Google Meet|abc-defg-hij|8"),
            ("firefox","Meet – abc-defg-hij — Mozilla Firefox","Google Meet|abc-defg-hij|8"),
            ("brave","Meet: Weekly review - Brave","Google Meet|Weekly review|8"),
            ("brave","Weekly review - Brave","Google Meet|Weekly review|8"),
            ("brave","Meet: Budget - Q3 - Brave","Google Meet|Budget - Q3|-1"),
            ("brave","Meet - Brave",""),("chrome","Google Meet - Google Chrome",""),("msedge","Meet - Personal - Microsoft\u200b Edge",""),
            ("chrome","Google Meet - Online Video Calls, Meetings and Conferencing - Google Chrome",""),
            ("brave","Meeting notes - Google Docs - Brave",""),("brave","Inbox (3) - Gmail - Brave",""),("notepad","Meet – abc-defg-hij",""),
            ("ms-teams","Meeting join | Microsoft Teams meeting","Teams||0"),("ms-teams","Chat",""),("Zoom","Join Meeting","Zoom||0")})
            Need(Seen(process,title)==want,title+" gave "+Seen(process,title));
        string path=@"Software\FlowVoice-check-"+Guid.NewGuid().ToString("N");
        try{
            using var root=Registry.CurrentUser.CreateSubKey(path);
            void App(string name,long start,long stop){using var k=root.CreateSubKey(name);k.SetValue("LastUsedTimeStart",start,RegistryValueKind.QWord);k.SetValue("LastUsedTimeStop",stop,RegistryValueKind.QWord);}
            App(@"NonPackaged\C:#Apps#brave.exe",5,0);App(@"NonPackaged\C:#Apps#chrome.exe",5,6);App(@"NonPackaged\C:#Apps#notbrave.exe",5,6);App("MSTeams_8wekyb3d8bbwe",7,0);App("5319275A.WhatsAppDesktop_cv1g1gvanyjgm",7,0);
            Need(Listening(root,"brave") && !Listening(root,"chrome") && !Listening(root,"firefox") && Listening(root,"ms-teams") && !Listening(root,"zoom") && Listening(root,"whatsapp"),"microphone use");
        }finally{Registry.CurrentUser.DeleteSubKeyTree(path,false);}
        CallWatch.Check();
    }
}

// Offers Notetaker once each time the person joins a call. Leaving is noticed when the app lets go of the microphone,
// because the title often stays the same on the page that follows. Looking at another tab is not leaving.
sealed class CallWatch {
    Call? current;DateTime seen,told;DateTime? front,quiet;bool offered,heard;
    void Forget(){current=null;quiet=null;offered=heard=false;}
    internal Call? See(DateTime now,Call? call,Func<string,bool> listening){
        if(current!=null){
            if(!listening(current.Process)){
                if(heard)quiet??=now;
                if(now-seen>=TimeSpan.FromMinutes(10))Forget();
            }
            // A short gap is only a change of microphone.
            else if(quiet is {} since && now-since>=TimeSpan.FromSeconds(3))Forget();
            else{heard=true;quiet=null;}
        }
        if(call==null){front=null;return null;}
        // The title may gain the meeting's name while joining. Much later, another name is another call.
        if(current!=null && (current.App!=call.App || current.Name!=call.Name && offered && now-told>=TimeSpan.FromMinutes(5)))Forget();
        current=call;seen=now;front??=now;
        bool on=listening(call.Process);heard|=on;
        return !offered && (on || call.Wait>=0 && now-front>=TimeSpan.FromSeconds(call.Wait))?call:null;
    }
    // The call on screen was offered, or is already being recorded.
    internal void Told(DateTime now){if(current!=null){offered=true;told=now;}}

    internal static void Check(){
        var start=new DateTime(2026,1,1,9,0,0,DateTimeKind.Utc);
        Call code=new("Google Meet","abc-defg-hij","brave",8),named=code with{Name="Budget",Wait=-1},teams=new("Teams","","ms-teams",0);
        // Each step: seconds from the start, what is in front, whether the app uses the microphone. Returns when it was offered.
        string Run(params (int At,Call? Front,bool Mic)[] steps){
            var watch=new CallWatch();var offers=new List<int>();
            foreach(var s in steps){var now=start.AddSeconds(s.At);if(watch.See(now,s.Front,_=>s.Mic)!=null){offers.Add(s.At);watch.Told(now);}}
            return string.Join(",",offers);
        }
        void Need(string got,string want,string what){if(got!=want)throw new Exception("Call offers, "+what+": "+got);}
        Need(Run((0,code,false),(1,code,true),(2,named,true),(60,null,true),(1800,named,true)),"1","joining");
        Need(Run((0,code,true),(30,code,false),(31,code,false),(60,code,false)),"0","left page");
        Need(Run((0,code,true),(30,code,false),(40,code,true),(41,code,true)),"0,40","rejoining");
        Need(Run((0,code,true),(30,null,false),(40,null,true),(50,code,true)),"0,50","rejoining out of sight");
        Need(Run((0,code,true),(30,code,false),(31,code,true),(32,code,true)),"0","changing microphone");
        Need(Run((0,code,false),(4,code,false),(8,code,false),(9,code,true),(20,code,true)),"8","joining without a microphone");
        Need(Run((0,code,false),(4,null,false),(8,code,false),(12,code,false)),"","passing by");
        Need(Run((0,named,false),(30,named,false)),"","an ordinary page");
        Need(Run((0,code,true),(400,named,true)),"0,400","another call");
        Need(Run((0,teams,false),(5,teams,true),(1800,null,false),(1900,teams,true)),"0,1900","two Teams meetings");
        Need(Run((0,teams,false),(700,null,false),(705,teams,false)),"0,705","Teams without a microphone");
        var later=new CallWatch();
        if(later.See(start,code,_=>true)==null || later.See(start.AddSeconds(5),code,_=>true)==null)throw new Exception("Call offers, waiting to be shown");
    }
}
