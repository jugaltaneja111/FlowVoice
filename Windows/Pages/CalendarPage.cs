using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Linq;
using System.Threading;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;

namespace FlowVoice;
// Upcoming meetings in Notetaker, their reminders, and the calendar connection in Settings.
sealed partial class Program {
    const string CalendarKey="calendar-login";
    List<Upcoming> upcoming=[];readonly HashSet<string> reminded=[];
    Upcoming? due;string calendarIssue="";bool calendarBusy,calendarRead;DateTime calendarNext=DateTime.MinValue;
    CancellationTokenSource? calendarStop;
    bool CalendarOffered=>test || GoogleCalendar.Default.Configured;
    bool CalendarConnected=>CalendarOffered && store.Get(CalendarKey)!="";
    static string Clock(DateTime t)=>t.ToString("HH:mm");

    async void ConnectCalendar(){
        if(calendarBusy || test)return;
        calendarBusy=true;calendarIssue="";calendarStop=new(TimeSpan.FromMinutes(4));CalendarChanged();
        try{
            string key=await GoogleCalendar.Default.Connect(account??"",url=>Process.Start(new ProcessStartInfo(url){UseShellExecute=true})?.Dispose(),calendarStop.Token);
            if(exiting)return;
            store.Put(CalendarKey,key);calendarNext=DateTime.MinValue;calendarRead=false;
        }
        catch(GoogleCalendar.Issue e){calendarIssue=e.Message;}
        catch{calendarIssue="Calendar not connected. Try again.";}
        finally{calendarBusy=false;calendarStop?.Dispose();calendarStop=null;}
        if(exiting)return;
        if(CalendarConnected)ReadCalendar();
        CalendarChanged();
    }
    async void ReadCalendar(){
        if(calendarBusy || test || !CalendarConnected)return;
        calendarBusy=true;calendarNext=DateTime.UtcNow.AddMinutes(5);
        string key=store.Get(CalendarKey),before=calendarIssue;var old=upcoming;bool first=!calendarRead;
        try{
            using var stop=new CancellationTokenSource(TimeSpan.FromSeconds(50));
            var found=await GoogleCalendar.Default.Events(key,DateTime.Now,stop.Token);
            if(exiting || store.Get(CalendarKey)!=key)return;
            upcoming=found;calendarIssue="";calendarRead=true;
        }
        catch(GoogleCalendar.Ended){
            if(exiting || store.Get(CalendarKey)!=key)return;
            store.Put(CalendarKey,"");upcoming=[];calendarRead=false;calendarIssue="Google ended the calendar connection. Connect it again.";
        }
        catch(GoogleCalendar.Issue e){calendarIssue=e.Message;}
        catch{calendarIssue="Could not reach Google Calendar. FlowVoice will try again.";calendarNext=DateTime.UtcNow.AddMinutes(1);}
        finally{calendarBusy=false;}
        if(!exiting && (first || before!=calendarIssue || !old.SequenceEqual(upcoming)))CalendarChanged();
    }
    async void DisconnectCalendar(){
        string key=store.Get(CalendarKey);if(key=="" || !Ask("Disconnect Google Calendar?","Upcoming meetings and reminders stop on this PC. Your notes stay.","Disconnect"))return;
        store.Put(CalendarKey,"");upcoming=[];reminded.Clear();due=null;calendarIssue="";calendarRead=false;
        CalendarChanged();Draw();
        if(test || await GoogleCalendar.Default.Forget(key) || exiting || CalendarConnected)return;
        calendarIssue="Disconnected on this PC, but Google could not be told. To end access there too, remove FlowVoice at myaccount.google.com/connections.";
        CalendarChanged();
    }
    void CalendarChanged(){
        if(exiting || !main.IsVisible || editing || mic!=null || System.Windows.Input.Keyboard.FocusedElement is TextBox)return;
        if(page=="Notetaker" || page=="Settings" && settingsTab=="Account")Render();
    }
    // Called a few times a second while nothing is being recorded.
    bool CalendarTick(DateTime utc){
        if(!CalendarConnected)return false;
        if(utc>=calendarNext)ReadCalendar();
        if(notice!="" || prompt!="" || store.Get("calendar-reminders","yes")!="yes" || GoogleCalendar.Due(upcoming,DateTime.Now,reminded) is not {} meeting)return false;
        reminded.Add(meeting.Id);due=meeting;prompt=meeting.Title;until=utc.AddSeconds(45);Draw();return true;
    }
    // The calendar meeting that this call belongs to, if it is on now.
    Upcoming? Planned(Call call)=>upcoming.FirstOrDefault(m=>m.Start<=DateTime.Now.AddMinutes(15) && m.End>DateTime.Now && call.Name!="" &&
        (m.Title.Equals(call.Name,StringComparison.OrdinalIgnoreCase) || m.Link?.Contains("meet.google.com/"+call.Name,StringComparison.OrdinalIgnoreCase)==true));
    void Join(Upcoming m){
        if(m.Link==null)return;
        try{Process.Start(new ProcessStartInfo(m.Link){UseShellExecute=true})?.Dispose();}catch{Tell("Could not open the meeting link.");}
    }
    Upcoming? recordFor;
    void Record(Upcoming m){recordFor=m;try{Toggle(true);}finally{recordFor=null;}}
    // The name a new recording takes from the calendar.
    string CalendarName()=>(recordFor??(CalendarConnected?GoogleCalendar.Current(upcoming,DateTime.Now):null))?.Title??"";

    void UpcomingPanel(){
        if(!CalendarOffered || mic!=null || busy || Waiting)return;
        if(!CalendarConnected){
            var offer=new DockPanel();
            var go=Btn(calendarBusy?"Cancel":"Connect Google Calendar",()=>{if(calendarBusy)calendarStop?.Cancel();else ConnectCalendar();},!calendarBusy);DockPanel.SetDock(go,Dock.Right);go.VerticalAlignment=VerticalAlignment.Center;offer.Children.Add(go);
            var icon=new Border{Width=38,Height=38,CornerRadius=new CornerRadius(11),Background=tint,Child=Glyph("\uE787",purple,16),VerticalAlignment=VerticalAlignment.Center,Margin=new Thickness(0,0,14,0)};offer.Children.Add(icon);
            var words=new StackPanel{VerticalAlignment=VerticalAlignment.Center};
            words.Children.Add(new TextBlock{Text=calendarBusy?"Finish in your browser…":"See your upcoming meetings",FontSize=15.5,FontWeight=FontWeights.SemiBold,Foreground=ink});
            words.Children.Add(new TextBlock{Text=calendarIssue!=""?calendarIssue:"FlowVoice can only read events. They stay on this PC.",FontSize=13.5,Foreground=muted,TextWrapping=TextWrapping.Wrap,Margin=new Thickness(0,3,12,0)});
            offer.Children.Add(words);var card=Card(offer);card.Margin=new Thickness(0,0,0,12);content.Children.Add(card);return;
        }
        var head=Text("Coming up",20,ink,true);head.Margin=new Thickness(6,4,6,6);content.Children.Add(head);
        var now=DateTime.Now;var list=new StackPanel();var next=upcoming.Where(x=>x.End>now).Take(5).ToArray();
        string note=calendarIssue!=""?calendarIssue:next.Length>0?"":calendarRead?"Nothing else today or tomorrow.":"Reading your calendar…";
        if(note!=""){var line=Text(note,14,muted);line.Margin=new Thickness(16,12,16,12);list.Children.Add(line);}
        foreach(var m in next){
            if(list.Children.Count>0)list.Children.Add(Hairline());
            var row=new DockPanel{Margin=new Thickness(16,11,10,11)};
            var buttons=Row();buttons.VerticalAlignment=VerticalAlignment.Center;
            if(m.Link!=null){var join=Btn("Join",()=>Join(m));join.ToolTip=m.Link;System.Windows.Automation.AutomationProperties.SetName(join,"Join "+m.Title);buttons.Children.Add(join);}
            bool on=m.Start<=now.AddMinutes(10);
            var record=Btn("Record",()=>Record(m),on);System.Windows.Automation.AutomationProperties.SetName(record,"Record "+m.Title);buttons.Children.Add(record);
            DockPanel.SetDock(buttons,Dock.Right);row.Children.Add(buttons);
            row.Children.Add(new Border{Width=4,CornerRadius=new CornerRadius(2),Background=on?purple:divider,Margin=new Thickness(0,1,13,1)});
            var words=new StackPanel();
            words.Children.Add(new TextBlock{Text=m.Title,FontSize=15.5,FontWeight=FontWeights.SemiBold,Foreground=ink,TextTrimming=TextTrimming.CharacterEllipsis});
            string day=m.Start<=now?"Now, until "+Clock(m.End):(m.Start.Date==now.Date?"Today":"Tomorrow")+", "+Clock(m.Start)+" – "+Clock(m.End);
            words.Children.Add(new TextBlock{Text=day,FontSize=13,Foreground=m.Start<=now?purple:muted,Margin=new Thickness(0,3,0,0)});
            row.Children.Add(words);list.Children.Add(row);
        }
        var all=Card(list);all.Padding=new Thickness(0,2,0,2);all.Margin=new Thickness(0,0,0,14);content.Children.Add(all);
    }
    void CalendarSettings(){
        if(!CalendarOffered)return;
        var box=Section("Google Calendar","FlowVoice reads your main calendar straight from Google to show today's and tomorrow's meetings. It cannot change events. Events stay on this PC. The name of a meeting you record is saved with its note.");
        var act=Btn(CalendarConnected?"Disconnect":calendarBusy?"Cancel":"Connect",()=>{if(CalendarConnected)DisconnectCalendar();else if(calendarBusy)calendarStop?.Cancel();else ConnectCalendar();},!CalendarConnected && !calendarBusy);
        Line(box,CalendarConnected?"Connected":calendarBusy?"Finish in your browser…":"Not connected",calendarIssue,act);
        if(!CalendarConnected)return;
        var remind=Switch(box,"Remind me when a meeting starts","The floating bar offers to join and take notes.",store.Get("calendar-reminders","yes")=="yes");
        remind.Click+=(_,_)=>store.Put("calendar-reminders",remind.IsChecked==true?"yes":"no");
    }
}
