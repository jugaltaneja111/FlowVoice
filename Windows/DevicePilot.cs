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
using System.Windows.Controls;

namespace FlowVoice;
sealed partial class Program {
    const string Cloud="https://oarhlbcioaaqxbndrfff.supabase.co";
    const string PublicKey="sb_publishable_O69IfE9whv4Nn0lsd8oHNA_0fzKXvZ6";
    const string Redirect="http://127.0.0.1:49537/flowvoice";
    string? token, account;
    string syncMessage="Only a random test ID is shared. Personal data stays local.";
    bool syncing,hooksReady;
    bool SignedIn=>!string.IsNullOrWhiteSpace(token) && !string.IsNullOrWhiteSpace(account);
    void LockWorkspace(){
        token=account=null;timer.Stop();releaseTimer.Stop();
        if(activeId!=0)Desktop.UnregisterHotKey(handle,activeId);
        activeId=0;bar.Hide();query=last=notice=prompt="";offerCopy=false;
        syncMessage="Signed out on this device.";Render();
    }
    void CloudPanel(){
        var box=new StackPanel();
        box.Children.Add(Text(SignedIn?"Device sync preview":"Google account",17,ink,true));
        box.Children.Add(Text(account??"Sign in with the same Google account on both devices.",14,muted));
        box.Children.Add(Text(syncMessage,13,muted));
        if(string.IsNullOrEmpty(PublicKey)){box.Children.Add(Text("Awaiting Supabase setup",13,muted));content.Children.Add(Card(box));return;}
        var buttons=Row();buttons.IsEnabled=!syncing;
        if(token==null)buttons.Children.Add(Btn("Sign in with Google",()=>SyncPilot(true),true));
        else {
            buttons.Children.Add(Btn("Send and check test ID",()=>SyncPilot(false),true));
            buttons.Children.Add(Btn("Sign out",()=>{if(mic!=null || busy || Waiting){syncMessage="Finish or discard the recording before signing out.";Render();return;}LockWorkspace();}));
        }
        box.Children.Add(buttons);content.Children.Add(Card(box));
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
    async void SyncPilot(bool login){
        if(syncing)return;
        syncing=true;syncMessage=login?"Finish sign-in in your browser…":"Checking devices…";Render();
        try {
            using var timeout=new CancellationTokenSource(TimeSpan.FromMinutes(3));
            var ct=timeout.Token;
            using var http=new HttpClient(new HttpClientHandler{AllowAutoRedirect=false}){BaseAddress=new Uri(Cloud)};
            http.DefaultRequestHeaders.Add("apikey",PublicKey);
            if(login){
                var verifier=Url64(RandomNumberGenerator.GetBytes(32));
                var code=await Callback(Url64(SHA256.HashData(Encoding.ASCII.GetBytes(verifier))),ct);
                using var res=await http.PostAsJsonAsync("/auth/v1/token?grant_type=pkce",new{auth_code=code,code_verifier=verifier},ct);
                res.EnsureSuccessStatusCode();
                using var doc=JsonDocument.Parse(await res.Content.ReadAsStringAsync(ct));
                var uid=doc.RootElement.GetProperty("user").GetProperty("id").GetGuid().ToString();
                if(store.Get("workspace-owner",uid)!=uid){syncMessage="Use the Google account linked to this PC.";return;}
                account=doc.RootElement.GetProperty("user").GetProperty("email").GetString();
                token=doc.RootElement.GetProperty("access_token").GetString();
                if(!SignedIn)throw new IOException();
                store.Put("workspace-owner",uid);
                UnlockWorkspace();
                syncMessage="Signed in for this session. Only test IDs are shared.";
                return;
            }
            http.DefaultRequestHeaders.Authorization=new("Bearer",token);
            http.DefaultRequestHeaders.Add("Prefer","resolution=merge-duplicates,missing=default");
            const string path="/rest/v1/flowvoice_probe";
            string sample=Guid.NewGuid().ToString();
            using var write=await http.PostAsJsonAsync(path,new{platform="windows",sample},ct);
            if(write.StatusCode==HttpStatusCode.Unauthorized && mic==null && !busy && !Waiting)LockWorkspace();
            write.EnsureSuccessStatusCode();
            using var read=await http.GetAsync(path+"?select=sample&platform=eq.ios",ct);
            read.EnsureSuccessStatusCode();
            using var rows=JsonDocument.Parse(await read.Content.ReadAsStringAsync(ct));
            var peer=rows.RootElement.GetArrayLength()==0?"Waiting for iPhone":rows.RootElement[0].GetProperty("sample").GetGuid().ToString()[..8];
            syncMessage="Windows  "+sample[..8]+"     iPhone  "+peer;
        } catch {if(login){token=account=null;}syncMessage=login?"Sign-in failed or cancelled. Try again.":"Check your connection or sign in again.";}
        finally {syncing=false;if(!exiting && (!SignedIn || page=="Settings"))Render();}
    }
}
