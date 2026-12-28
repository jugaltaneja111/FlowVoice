using System;
using System.Collections.Generic;
using System.Linq;
using System.Text.RegularExpressions;

namespace FlowVoice;

// A language model sometimes answers a dictation, or refuses it, instead of tidying it.
// Such a reply must never take the place of what the person said.
static class CleanReply {
    internal static string Message(string dictation)=>"<transcript>\n"+dictation+"\n</transcript>\n\nOutput only the edited transcript.";
    internal static string Unwrap(string reply)=>Regex.Replace(reply.Trim(),@"^<transcript>\s*|\s*</transcript>$","",RegexOptions.IgnoreCase).Trim();
    // What a model says about itself or the task, which people rarely dictate.
    static readonly Regex talk=new(@"\bsorry,? (?:but )?i (?:cant|cannot|am unable)|\bi (?:cant|cannot|am unable to|wont) (?:help|assist|comply|fulfill)|\bno (?:\w+ )?(?:text|dictation|transcript|content) (?:text )?(?:was|is|has been) (?:provided|supplied|given|included)"+
        @"|\b(?:provide|supply|share|paste) (?:me )?(?:with )?the (?:\w+ )?(?:text|dictation|transcript)|\bas an ai\b|\byoud like me to (?:edit|revise|clean|tidy|rewrite)|\bi dont have (?:access to|the ability)");
    static string Plain(string text)=>Regex.Replace(text.ToLowerInvariant().Replace("’","").Replace("'",""),@"\s+"," ").Replace("im sorry","sorry").Replace("im unable","i am unable");
    static string[] Words(string text)=>Regex.Matches(Plain(Roman.Convert(text)),@"[\p{L}\p{M}\p{N}]+").Select(x=>x.Value).ToArray();
    static string Start(string word)=>word.Length>3?word[..3]:word;
    // The part of the reply that comes from the dictation, from 0 to 1. Other endings of a word count too.
    static double Shared(string[] said,string[] reply){
        var known=new HashSet<string>(said.Select(Start));
        return reply.Length==0?0:reply.Count(x=>known.Contains(Start(x)))/(double)reply.Length;
    }
    // sameWords is false for a translation, which shares few words with what was said.
    internal static bool IsEdit(string dictation,string reply,bool sameWords=true){
        string[] said=Words(dictation),got=Words(reply);
        if(got.Length==0)return said.Length==0;
        double shared=Shared(said,got);
        if(talk.IsMatch(Plain(reply)) && !talk.IsMatch(Plain(dictation)) && shared<0.75)return false;
        return !sameWords || got.Length<=said.Length*1.6+12 && (got.Length<4 || shared>=0.3);
    }
    // Writing preferences may ask for another language.
    internal static bool SameWords(string preferences)=>!Regex.IsMatch(preferences,"translat|english|hindi|hinglish|language",RegexOptions.IgnoreCase);
    internal static void Check(){
        (string Said,string Reply)[] edits=[
            ("um can you please check why the windows version keeps giving me this error","Can you please check why the Windows version keeps giving me this error?"),
            ("bhai file jaldi bhejo kal last date hai","Please file jaldi bhejo, kal last date hai."),
            ("कल मीटिंग है और फाइल भेज दो","Kal meeting hai, aur file bhej do."),
            ("sorry i can't help with that today","I'm sorry, but I can't help with that today."),
            ("please provide the text of the agreement","Please provide the text of the agreement."),
            ("send file","Please send the file."),("yes","Yes."),
            ("we need bank statement sales register purchase register by friday","We need the following by Friday:\n- Bank statement\n- Sales register\n- Purchase register")];
        foreach(var (said,reply) in edits)if(!IsEdit(said,reply))throw new Exception("Edit refused: "+reply);
        string request="can you please check why the windows version keeps giving me this error and help me with that";
        string[] answers=["I’m sorry, but I can’t help with that.","No dictation text was provided to edit. Please supply the text you’d like me to revise.",
            "To resolve it, restart your computer, update drivers, then reinstall the application from its original source.","I cannot assist with this request."];
        foreach(string reply in answers)if(IsEdit(request,reply))throw new Exception("Answer accepted: "+reply);
        if(IsEdit("कल आना","I’m sorry, but I can’t help with that.",false) || !IsEdit("कल मीटिंग है और फाइल भेज दो","There is a meeting tomorrow, send the file.",false))throw new Exception("Translation reply");
        if(Unwrap("<transcript>\nHello.\n</transcript>")!="Hello." || !Message("a").Contains("\na\n"))throw new Exception("Transcript marks");
        if(SameWords("Always write in English") || !SameWords("Short sentences"))throw new Exception("Preferences");
    }
}
