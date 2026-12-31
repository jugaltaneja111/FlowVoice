using System;
using System.Linq;
using System.Text.RegularExpressions;

namespace FlowVoice;
// "press enter" at the very end of a dictation is a command when it is switched on.
// "and then press enter" is something the person is telling someone, so it stays in the text.
static class SpokenEnter {
    const string Command=@"(?:press(?:ed)?[ \t]+(?:the[ \t]+)?enter|enter[ \t]+(?:dabao|dabaao|daba[ \t]+do|press[ \t]+karo)|(?:प्रेस|प्रैस)[ \t]+(?:एंटर|एन्टर|एण्टर|enter)|(?:एंटर|एन्टर|एण्टर)[ \t]+(?:दबाओ|दबा[ \t]+दो|प्रेस[ \t]+करो))";
    static readonly Regex end=new(@"^(?<text>.*?)(?<gap>[\s\p{P}]*)(?<![\p{L}\p{M}\p{N}'’-])"+Command+@"[\s\p{P}]*$",RegexOptions.IgnoreCase|RegexOptions.Singleline|RegexOptions.CultureInvariant);
    static readonly Regex told=new(@"(?:^|[^\p{L}\p{M}])(?:to|then|next|finally|(?:after|before|once|when)[ \t]+(?:that|this|done)|and|or|not|don['’]?t|never|you|we|i|they|he|she|please|just|must|should|can|could|will|would|shall|may|might|when|after|before|if|by|let['’]?s|always|now|say|says|said|called|word|words|phrase|phir|fir|aur|ya|mat|baad|ke|ko|bas|toh?|फिर|और|या|मत|बाद|के|को|बस|तो)$",RegexOptions.IgnoreCase|RegexOptions.CultureInvariant);
    internal static (string Text,bool Enter) Read(string raw){
        var m=end.Match(raw);
        if(!m.Success)return(raw,false);
        string text=m.Groups["text"].Value,gap=m.Groups["gap"].Value;
        // A word that leads up to it makes it part of the sentence, also across a comma, as in "after that, press enter".
        if(told.IsMatch(text) || gap!="" && "\"“‘(".Contains(gap[^1]))return(raw,false);
        // The full stop or question mark before the command belongs to the text. A comma was only the pause.
        string kept=Regex.Match(gap,@"^(?:[.!?।…]+|[)\]”’""])+").Value;
        return((text+kept).Trim(),true);
    }
    internal static void Check(){
        foreach(var (said,text) in new[]{("I'll be there at five press enter","I'll be there at five"),("Please send the file, press enter.","Please send the file"),("Are you free? Press Enter.","Are you free?"),
            ("Kal milte hain, enter dabao","Kal milte hain"),("कल मिलते हैं। प्रेस एंटर।","कल मिलते हैं।"),("Press enter.",""),("Line one\nline two. press enter","Line one\nline two."),("He said \"yes\". Press enter","He said \"yes\".")})
            if(Read(said)!=(text,true))throw new Exception("Press enter: "+said+" gave "+Read(said));
        foreach(string said in new[]{"Type your name and press enter","To continue, please press enter.","Then press enter","Do not press enter","Press enter to continue","Fill it in, then press enter","You have to press enter","The button says press enter","Say “press enter”.",
            "Naam likho aur enter dabao","Uske baad enter dabao","Express enter","The press entered","I am at the centre","फिर एंटर दबाओ","He pressed the button","Open the page, after that, press enter"})
            if(Read(said)!=(said,false))throw new Exception("Press enter taken as a command: "+said);
    }
}
