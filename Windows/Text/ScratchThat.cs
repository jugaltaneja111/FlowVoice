using System;
using System.Text.RegularExpressions;

namespace FlowVoice;
// "Scratch that" as a dictation of its own takes back the one before it. Within one dictation SelfCorrection.cs handles it.
static class ScratchThat {
    // How long after a dictation was typed the next one can start and still mean it.
    internal const long Window=60_000;
    static readonly Regex command=new(@"^[\s\p{P}]*(?:(?:scratch|delete)\s+that|(?:स्क्रैच|स्क्रेच|स्क्रॅच|डिलीट)\s+(?:दैट|देट|थैट|that))[\s\p{P}]*$",RegexOptions.IgnoreCase|RegexOptions.CultureInvariant);
    internal static bool Said(string raw)=>raw.Length<40 && command.IsMatch(raw);
    internal static void Check(){
        foreach(string yes in new[]{"Scratch that.","scratch that","Delete that!","“Scratch that”","स्क्रैच दैट।","Scratch  that..."})if(!Said(yes))throw new Exception("Scratch that: "+yes);
        foreach(string no in new[]{"Scratch that. Buy eggs.","Please scratch that","Scratch that idea","Delete that file","that","","Call Ravi. Scratch that."})if(Said(no))throw new Exception("Scratch that, kept: "+no);
    }
}
