using System;
using System.Diagnostics;
using System.IO;
using System.Net;
using System.Net.Http;
using System.Net.Http.Json;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;

namespace FlowVoice;
sealed partial class Program {
    const string Cloud="https://oarhlbcioaaqxbndrfff.supabase.co";
    const string PublicKey="sb_publishable_O69IfE9whv4Nn0lsd8oHNA_0fzKXvZ6";
    const string Redirect="http://127.0.0.1:49537/flowvoice";
    string? token, account;
    string syncMessage="";
    bool syncing,hooksReady;
    sealed record SavedLogin(string Owner,string Email,string Access,string Refresh,long Until,string Name="",string Picture="");
    SavedLogin? saved;
    const string LoginKey="supabase-session-v1";
    void SaveLogin(JsonElement data){
        var user=data.GetProperty("user");
        string uid=user.GetProperty("id").GetGuid().ToString();
        if(store.Get("workspace-owner",uid)!=uid)throw new UnauthorizedAccessException();
        var (name,picture)=Person(user);
        if(name=="" && picture=="" && saved?.Owner==uid)(name,picture)=(saved.Name,saved.Picture);
        var next=new SavedLogin(uid,user.GetProperty("email").GetString()!,
            data.GetProperty("access_token").GetString()!,data.GetProperty("refresh_token").GetString()!,
            DateTimeOffset.UtcNow.ToUnixTimeSeconds()+data.GetProperty("expires_in").GetInt64(),name,picture);
        if(string.IsNullOrWhiteSpace(next.Email)||string.IsNullOrWhiteSpace(next.Access)||string.IsNullOrWhiteSpace(next.Refresh))throw new IOException();
        store.Put("workspace-owner",uid);
        store.Put(LoginKey,JsonSerializer.Serialize(next));
        saved=next;token=next.Access;account=next.Email;
    }
    bool RestoreLogin(){
        try {
            var s=JsonSerializer.Deserialize<SavedLogin>(store.Get(LoginKey,"null"));
            if(s==null || !Guid.TryParse(s.Owner,out _) || store.Get("workspace-owner")!=s.Owner ||
                string.IsNullOrWhiteSpace(s.Refresh)||string.IsNullOrWhiteSpace(s.Access)||string.IsNullOrWhiteSpace(s.Email))return false;
            saved=s;token=s.Access;account=s.Email;return true;
        }catch{return false;}
    }
    static async Task Revoke(string access){
        try{
            using var http=new HttpClient(new HttpClientHandler{AllowAutoRedirect=false}){Timeout=TimeSpan.FromSeconds(8)};
            http.DefaultRequestHeaders.Add("apikey",PublicKey);
            http.DefaultRequestHeaders.Authorization=new("Bearer",access);
            using var res=await http.PostAsync(Cloud+"/auth/v1/logout?scope=local",null);
        }catch{}
    }
    void TestLogin(){
        var id=Guid.NewGuid().ToString();
        using var doc=JsonDocument.Parse(JsonSerializer.Serialize(new{user=new{id,email="test@example.invalid"},access_token="fixture",refresh_token="test-refresh",expires_in=0}));
        SaveLogin(doc.RootElement);
        token=account=null;saved=null;
        if(!RestoreLogin() || !SignedIn || saved?.Owner!=id)throw new Exception("Restore failed");
        store.Put("workspace-owner",Guid.NewGuid().ToString());
        if(RestoreLogin())throw new Exception("Wrong owner");
        store.Put("workspace-owner",id);store.Put(LoginKey,"");
        saved=null;token=account=null;
        if(RestoreLogin())throw new Exception("Logout failed");
    }
    bool SignedIn=>!string.IsNullOrWhiteSpace(token) && !string.IsNullOrWhiteSpace(account);
    // Signing out ends account features only. Local data and any recording in progress stay available.
    void SignOut(){
        try{store.Put(LoginKey,"");store.Put("face","");}catch{syncMessage="Could not sign out. Check disk space and retry.";return;}
        if(token!=null)_=Revoke(token);
        saved=null;token=account=null;face=null;
        syncMessage="Signed out. Your data stays on this PC.";
    }
    void CloudPanel(){
        var box=new StackPanel();
        if(SignedIn){
            var who=Row();who.Margin=new Thickness(6,6,6,8);who.Children.Add(Avatar(64));
            var lines=new StackPanel{Margin=new Thickness(10,0,0,0),VerticalAlignment=VerticalAlignment.Center};
            var name=Text(saved?.Name is {Length:>0} full?full:"Your account",19,ink,true);name.Margin=new Thickness(6,0,6,0);lines.Children.Add(name);
            var mail=Text(account!,14,muted);mail.Margin=new Thickness(6,2,6,0);lines.Children.Add(mail);
            who.Children.Add(lines);box.Children.Add(who);
        }else box.Children.Add(Text("Google account",17,ink,true));
        if(!SignedIn)box.Children.Add(Text("Optional. FlowVoice works on this PC without an account. Sign in with the same Google account on each device to keep them the same. The first account you use is linked to this PC.",14,muted));
        if(syncMessage!="")box.Children.Add(Text(syncMessage,13,muted));
        if(SignedIn)SyncPanel(box);
        else{
            var buttons=Row();buttons.IsEnabled=!syncing;
            buttons.Children.Add(Btn("Sign in with Google",Login,true));box.Children.Add(buttons);
        }
        content.Children.Add(Card(box));
    }
    static string Url64(byte[] bytes)=>Convert.ToBase64String(bytes).TrimEnd('=').Replace('+','-').Replace('/','_');
    static async Task<string> Callback(string challenge,CancellationToken ct){
        using var listener=new TcpListener(IPAddress.Loopback,49537);
        listener.ExclusiveAddressUse=true;listener.Start();
        string url=Cloud+"/auth/v1/authorize?provider=google&redirect_to="+Uri.EscapeDataString(Redirect)+"&code_challenge_method=s256&code_challenge="+challenge;
        Process.Start(new ProcessStartInfo(url){UseShellExecute=true});
        using var client=await listener.AcceptTcpClientAsync(ct);
        using var stream=client.GetStream();
        var data=new byte[8192];int length=0;
        while(length<data.Length){
            int count=await stream.ReadAsync(data.AsMemory(length),ct);
            if(count==0)break;
            length+=count;
            if(Encoding.ASCII.GetString(data,0,length).Contains("\r\n\r\n"))break;
        }
        var lines=Encoding.ASCII.GetString(data,0,length).Split("\r\n");
        var first=lines[0].Split(' ');
        if(first.Length!=3 || first[0]!="GET" || !first[1].StartsWith("/flowvoice?",StringComparison.Ordinal) ||
           !Array.Exists(lines,l=>l.Equals("Host: 127.0.0.1:49537",StringComparison.OrdinalIgnoreCase)))throw new IOException();
        var code=System.Web.HttpUtility.ParseQueryString(new Uri("http://127.0.0.1"+first[1]).Query)["code"];
        await stream.WriteAsync(Encoding.ASCII.GetBytes("HTTP/1.1 200 OK\r\nCache-Control: no-store\r\nConnection: close\r\nContent-Type: text/plain\r\n\r\nReturn to FlowVoice to check sign-in."),ct);
        return code??throw new IOException();
    }
    static HttpClient Client(){
        var http=new HttpClient(new HttpClientHandler{AllowAutoRedirect=false}){BaseAddress=new Uri(Cloud)};
        http.DefaultRequestHeaders.Add("apikey",PublicKey);return http;
    }
    async void Login(){
        if(syncing)return;
        syncing=true;syncMessage="Finish sign-in in your browser…";Render();
        bool done=false;
        try {
            using var timeout=new CancellationTokenSource(TimeSpan.FromMinutes(3));
            var ct=timeout.Token;
            using var http=Client();
            var verifier=Url64(RandomNumberGenerator.GetBytes(32));
            var code=await Callback(Url64(SHA256.HashData(Encoding.ASCII.GetBytes(verifier))),ct);
            using var res=await http.PostAsJsonAsync("/auth/v1/token?grant_type=pkce",new{auth_code=code,code_verifier=verifier},ct);
            res.EnsureSuccessStatusCode();
            using var doc=JsonDocument.Parse(await res.Content.ReadAsStringAsync(ct));
            if(exiting)return;
            SaveLogin(doc.RootElement);syncMessage="";done=true;LoadProfile();
        }catch(UnauthorizedAccessException){syncMessage="Use the Google account linked to this PC.";}
        catch{token=account=null;syncMessage="Sign-in failed or cancelled. Try again.";}
        finally{syncing=false;if(!exiting && page=="Settings")Render();}
        if(done){if(Linked)SyncNow();else Connect(false);}
    }
    // A client signed in for the current account. Renews the session when it is about to end.
    async Task<HttpClient> Authorized(CancellationToken ct){
        if(saved==null)throw new UnauthorizedAccessException();
        var http=Client();
        try{
            if(saved.Until<=DateTimeOffset.UtcNow.ToUnixTimeSeconds()+90){
                using var renewed=await http.PostAsJsonAsync("/auth/v1/token?grant_type=refresh_token",new{refresh_token=saved.Refresh},ct);
                if(exiting || saved==null)throw new OperationCanceledException();
                if((int)renewed.StatusCode is 400 or 401 or 403){SignOut();throw new UnauthorizedAccessException();}
                renewed.EnsureSuccessStatusCode();
                using var fresh=JsonDocument.Parse(await renewed.Content.ReadAsStringAsync(ct));
                if(exiting)throw new OperationCanceledException();
                SaveLogin(fresh.RootElement);
            }
            http.DefaultRequestHeaders.Authorization=new("Bearer",token);
            return http;
        }catch{http.Dispose();throw;}
    }
}
