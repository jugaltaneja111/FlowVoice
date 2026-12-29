using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Text;
using System.Text.RegularExpressions;

namespace FlowVoice;

// Writes Hindi script in English letters. Common words use spellings people type, English words
// heard in Hindi script get their English spelling back, and anything else is spelled by sound.
static class Roman {
    const string Letters="कखगघङचछजझञटठडढणतथदधनपफबभमयरलवशषसहळ";
    static readonly string[] sounds=["k","kh","g","gh","n","ch","chh","j","jh","n","t","th","d","dh","n","t","th","d","dh","n","p","f","b","bh","m","y","r","l","v","sh","sh","s","h","l"];
    const string Marks="ािीुूृेैोौॉॅ";
    static readonly string[] marked=["a","i","i","u","u","ri","e","ai","o","au","o","e"];
    const string Vowels="अआइईउऊएऐओऔऋऑऍ";
    static readonly string[] spoken=["a","aa","i","i","u","u","e","ai","o","au","ri","o","a"];
    // Rough sound of a word, used only to look up English words.
    const string KeyLetters="कखगघङचछजझञटठडढणतथदधनपफबभमयरलवशषसहळ"+"ािीुूेैोौॉॅ"+"आइईउऊएऐओऔऑऍंँ";
    const string KeySounds="kKgGncCjJnTTDDnttddnpfbBmyrlvSSshl"+"aiiuueeoooe"+"aiiuueeoooenn";
    static readonly Regex word=new(@"[\u0900-\u0963\u0970-\u097F\u200C\u200D]+",RegexOptions.CultureInvariant);
    static readonly HashSet<string> afterI=["think","am","have","don't","like","want","will","know","love","was","can","would","could","did","feel","mean","guess","just","really","hope","need","agree","should","had","said"];

    static readonly Lazy<(Dictionary<string,string> Exact,Dictionary<string,string> Loose,Dictionary<string,string> English)> tables=new(()=>{
        var exact=new Dictionary<string,string>();var loose=new Dictionary<string,string>();var english=new Dictionary<string,string>();
        using var packed=typeof(Roman).Assembly.GetManifestResourceStream("Roman.gz") ?? throw new InvalidOperationException("Word list missing");
        using var reader=new StreamReader(new GZipStream(packed,CompressionMode.Decompress),Encoding.UTF8);
        var into=exact;
        while(reader.ReadLine() is {} line){
            if(line==""){into=english;continue;}
            int tab=line.IndexOf('\t');into[line[..tab]]=line[(tab+1)..];
        }
        foreach(var (key,value) in exact)loose.TryAdd(Loosen(key),value);
        return (exact,loose,english);
    });
    static string Loosen(string s)=>s.Replace("़","").Replace('ँ','ं');

    internal static string Convert(string input){
        if(!word.IsMatch(input) && !input.Any(c=>c is >='\u0964' and <='\u096F'))return input;
        var matches=word.Matches(input);
        var result=new StringBuilder();int at=0;
        for(int i=0;i<matches.Count;i++){
            var m=matches[i];
            result.Append(input,at,m.Index-at);at=m.Index+m.Length;
            string latin=Word(m.Value);
            // The same spelling is Hindi for "came" and English "I".
            if(m.Value=="आई" && i+1<matches.Count && input.AsSpan(at,matches[i+1].Index-at).IsWhiteSpace()){
                string next=matches[i+1].Value=="एम"?"am":Word(matches[i+1].Value);
                if(afterI.Contains(next)){
                    latin="I";
                    if(next=="am"){result.Append("I am");at=matches[++i].Index+matches[i].Length;continue;}
                }
            }
            result.Append(latin);
        }
        result.Append(input,at,input.Length-at);
        for(int i=0;i<result.Length;i++){
            char c=result[i];
            if(c is >='०' and <='९')result[i]=(char)('0'+c-'०');
            else if(c is '।' or '॥')result[i]='.';
        }
        string text=Regex.Replace(result.ToString(),@"(?<=[.?!]) {2,}"," ");
        return Regex.Replace(text,@"(?:^|(?<=[.?!]\s+)|(?<=\n))[a-z]",m=>m.Value.ToUpperInvariant());
    }
    internal static string Word(string value){
        string w=value.Replace("\u200C","").Replace("\u200D","").Normalize(NormalizationForm.FormC);
        var (exact,loose,english)=tables.Value;
        if(exact.TryGetValue(w,out var known) || loose.TryGetValue(Loosen(w),out known))return known;
        return english.TryGetValue(Key(w),out known)?known:Spell(w);
    }
    static string Key(string w){
        var key=new StringBuilder();
        foreach(char c in w.Normalize(NormalizationForm.FormD)){
            int k=KeyLetters.IndexOf(c);
            if(k>=0)key.Append(KeySounds[k]);else if(c=='ृ')key.Append("ri");
        }
        return key.ToString().Replace("mp","np").Replace("mb","nb");
    }
    // Hindi leaves out many short "a" sounds in speech: करना is karna, not karana.
    static string Spell(string w){
        var s=w.Normalize(NormalizationForm.FormD);
        var units=new List<(string Sound,string? Vowel,string Tail)>();
        for(int i=0;i<s.Length;i++){
            char c=s[i];int k=Letters.IndexOf(c);
            if(k>=0){
                string sound=sounds[k];string? vowel=null;
                if(i+1<s.Length && s[i+1]=='़'){i++;sound=c switch{'ज'=>"z",'क'=>"q",_=>sound};}
                if(i+1<s.Length && s[i+1]=='्'){vowel="";i++;}
                else if(i+1<s.Length && Marks.IndexOf(s[i+1]) is >=0 and var mark){vowel=marked[mark];i++;}
                units.Add((sound,vowel,""));
            }else if(Vowels.IndexOf(c) is >=0 and var v)units.Add(("",spoken[v],""));
            else if(c is 'ं' or 'ँ' && units.Count>0)units[^1]=units[^1] with{Tail="n"};
            else if(c=='ः' && units.Count>0)units[^1]=units[^1] with{Tail="h"};
        }
        int n=units.Count;
        for(int j=n-1;j>=0;j--){
            var u=units[j];
            if(u.Vowel!=null)continue;
            bool silent=u.Tail=="" && (j==n-1?n>1:j>0 && units[j-1].Vowel!="" && units[j-1].Tail=="" && units[j+1].Vowel is not (null or "") && units[j+1].Sound!="");
            units[j]=u with{Vowel=silent?"":"a"};
        }
        var text=new StringBuilder();
        for(int j=0;j<n;j++){
            string tail=units[j].Tail;
            if(tail=="n" && j+1<n && units[j+1].Sound is {Length:>0} next && next[0] is 'p' or 'b' or 'm')tail="m";
            text.Append(units[j].Sound).Append(units[j].Vowel).Append(tail);
        }
        return text.ToString();
    }
    internal static void Check(){
        (string In,string Out)[] cases=[
            ("भारत १२","Bharat 12"),("GST कल तक भेज देना।  मीटिंग कैंसिल करना है","GST kal tak bhej dena. Meeting cancel karna hai"),
            ("आई थिंक यह बेटर है","I think yeh better hai"),("कल एक चिट्ठी आई","Kal ek chitthi aayi"),
            ("Plain English, v1.5 stays","Plain English, v1.5 stays"),("",""),("क्","K")];
        foreach(var (input,expected) in cases)
            if(Convert(input)!=expected)throw new Exception("English letters: "+Convert(input));
    }
}
