using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Text.RegularExpressions;

namespace FlowVoice;

// Learns spellings from the small fixes made to dictated text. Nothing here reads the screen or stores text.
static class Learner {
    internal sealed record Fix(string From,string To);
    // Previous is the dictionary before the change, for Undo.
    internal sealed record Lesson(string Phrase,string To,bool Forgotten,string? Before);
    const int Everyday=8000;
    static readonly Lazy<(Dictionary<string,int> English,HashSet<string> Hindi)> known=new(()=>{
        using var packed=typeof(Learner).Assembly.GetManifestResourceStream("Words.gz") ?? throw new InvalidOperationException("Word list missing");
        using var reader=new StreamReader(new GZipStream(packed,CompressionMode.Decompress));
        var words=new Dictionary<string,int>();
        while(reader.ReadLine() is {Length:>0} line)words.TryAdd(line,words.Count);
        return (words,reader.ReadToEnd().Split('\n').ToHashSet());
    });
    static bool Common(string word)=>known.Value.English.TryGetValue(word.ToLowerInvariant(),out int rank) && rank<Everyday;
    static bool Hindi(string word)=>word.Any(Devanagari) || known.Value.Hindi.Contains(word.ToLowerInvariant());
    static bool Known(string word)=>known.Value.English.ContainsKey(word.ToLowerInvariant()) || Hindi(word);
    static bool Devanagari(char c)=>c is >='\u0900' and <='\u097F';

    static readonly Regex edges=new(@"^[^\p{L}\p{N}]+|[^\p{L}\p{N}\p{M}]+$",RegexOptions.CultureInvariant);
    static string[] Tokens(string text)=>Regex.Replace(text,"[\u200B\u2060\uFEFF\uFFFC]","").Replace('\u00A0',' ').Replace('’','\'')
        .Split((char[]?)null,StringSplitOptions.RemoveEmptyEntries);
    static string Bare(string token)=>edges.Replace(token,"");

    static int Find(string[] field,string[] text){
        for(int at=field.Length-text.Length;at>=0 && text.Length>0;at--)
            if(field.AsSpan(at,text.Length).SequenceEqual(text))return at;
        return -1;
    }
    internal static bool Contains(string field,string dictated)=>Find(Tokens(field),Tokens(dictated))>=0;

    // Words swapped inside the dictated part of the field. Null means the text was sent, cleared or rewritten.
    internal static Fix[]? Fixes(string dictated,string before,string after){
        var text=Tokens(dictated);var a=Tokens(before);var b=Tokens(after);
        int start=Find(a,text),end=start+text.Length;
        if(start<0)return null;
        int head=0,tail=0;
        while(head<a.Length && head<b.Length && a[head]==b[head])head++;
        while(tail<a.Length-head && tail<b.Length-head && a[^(tail+1)]==b[^(tail+1)])tail++;
        int n=a.Length-head-tail,m=b.Length-head-tail;
        if((long)n*m>4_000_000)return null;
        var x=a.Skip(head).Take(n).Select(Bare).ToArray();var y=b.Skip(head).Take(m).Select(Bare).ToArray();
        var common=new int[n+1,m+1];
        for(int i=n-1;i>=0;i--)for(int j=m-1;j>=0;j--)
            common[i,j]=x[i]==y[j]?common[i+1,j+1]+1:Math.Max(common[i+1,j],common[i,j+1]);
        var fixes=new List<Fix>();int changed=0;
        for(int i=0,j=0;i<n || j<m;){
            if(i<n && j<m && x[i]==y[j]){i++;j++;continue;}
            int left=i,right=j;
            while((i<n || j<m) && !(i<n && j<m && x[i]==y[j])){
                if(j==m || (i<n && common[i+1,j]>=common[i,j+1]))i++;else j++;
            }
            int first=head+left,last=head+i;
            changed+=Math.Max(0,Math.Min(last,end)-Math.Max(first,start));
            var from=x[left..i].Where(w=>w!="").ToArray();var to=y[right..j].Where(w=>w!="").ToArray();
            if(first<start || last>end || from.Length is 0 or >3 || to.Length is 0 or >3)continue;
            if(from.Length==to.Length)fixes.AddRange(from.Zip(to,(f,t)=>new Fix(f,t)).Where(f=>f.From!=f.To));
            else fixes.Add(new Fix(string.Join(' ',from),string.Join(' ',to)));
        }
        return changed>Math.Max(2,text.Length/2)?null:fixes.ToArray();
    }

    enum Kind{None,Term,Rule}
    static string Sound(string s){
        s=string.Join("",s.Split(' ').Select(w=>w.Any(Devanagari)?Roman.Word(w):w)).ToLowerInvariant();
        return new string(s.Where(char.IsLetterOrDigit).ToArray());
    }
    static bool Alike(string a,string b){
        if(a=="" || b=="")return false;
        var row=Enumerable.Range(0,b.Length+1).ToArray();
        for(int i=1;i<=a.Length;i++){
            int diagonal=row[0];row[0]=i;
            for(int j=1;j<=b.Length;j++){
                int next=Math.Min(Math.Min(row[j],row[j-1])+1,diagonal+(a[i-1]==b[j-1]?0:1));
                diagonal=row[j];row[j]=next;
            }
        }
        return row[b.Length]<=.6*Math.Max(a.Length,b.Length);
    }
    static Kind Judge(Fix f){
        string from=f.From,to=f.To;
        if((from+to).IndexOfAny(['=','\n','\r','␤'])>=0 || (from+to).Contains("://") || (from+to).Contains('@') || from.Length>50 || to.Length>50 || to.Length<2 || from.Length<2)return Kind.None;
        // A changed number is a changed fact.
        if(!from.Where(char.IsDigit).SequenceEqual(to.Where(char.IsDigit)))return Kind.None;
        if(!to.Any(char.IsLetter) || !from.Any(char.IsLetter))return Kind.None;
        string heard=Sound(from),wanted=Sound(to);
        var said=from.Split(' ');var words=to.Split(' ');
        if(from.Equals(to,StringComparison.OrdinalIgnoreCase)){
            bool capitals=to.Skip(1).Any(char.IsUpper);
            return !said.All(Known) || (capitals && !said.Any(Common))?Kind.Rule:Kind.None;
        }
        if(heard+"s"==wanted || wanted+"s"==heard || !Alike(heard,wanted))return Kind.None;
        // The same word in English letters.
        if(!to.Any(Devanagari) && from.Any(Devanagari))return Kind.Rule;
        // Everyday words swapped for each other are edits, not misheard terms. So are two Hindi forms, like karna and karni.
        if(words.All(Common) && said.All(Known))return Kind.None;
        if(said.All(Hindi) && words.All(Hindi))return Kind.None;
        if(said.All(Known) && words.All(Known) && !to.Any(char.IsUpper))return Kind.None;
        // "flow voice" for FlowVoice is safe to replace. A single real word, like "juggle" for Jugal, may be meant next time.
        if(said.Length>1)return heard==wanted || !said.All(Common) || (words.Length<said.Length && !words.Any(Known))?Kind.Rule:Kind.Term;
        return Known(from)?Kind.Term:Kind.Rule;
    }

    static (string Left,string Right)[] Rules(string dictionary)=>dictionary.Split('\n').Select(x=>x.Split('=',2,StringSplitOptions.TrimEntries))
        .Where(x=>x.Length==2 && x[0]!="" && x[1]!="").Select(x=>(x[0],x[1])).ToArray();
    static bool Is(string a,string b)=>a.Equals(b,StringComparison.OrdinalIgnoreCase);
    internal static string Without(string dictionary,string phrase)=>string.Join("\n",dictionary.Split('\n').Where(x=>!(x.Contains('=') && Is(x.Split('=',2)[0].Trim(),phrase))));

    // Returns the updated dictionary, or the same one when there is nothing to learn. Entries added by hand are never changed.
    internal static (string Dictionary,Lesson? Lesson) Apply(string dictionary,Func<string,bool> learned,Fix fix){
        var rules=Rules(dictionary);
        string? Line(string left)=>rules.Where(r=>Is(r.Left,left)).Select(r=>r.Left+"="+r.Right).FirstOrDefault();
        // Changing a learned word back means it was learned wrongly.
        foreach(var (left,right) in rules)
            if(right==fix.From && Is(left,fix.To) && !(left==right) && learned(left))
                return (Without(dictionary,left),new(left,right,true,left+"="+right));
        var kind=Judge(fix);
        if(kind==Kind.None)return (dictionary,null);
        if(kind==Kind.Term){
            bool again=rules.Any(r=>r.Right==fix.To);
            if(!again){
                if(Line(fix.To)!=null)return (dictionary,null);
                return (Join(dictionary,fix.To+"="+fix.To),new(fix.To,fix.To,false,null));
            }
            // The same term corrected again: replace the word, unless it is an everyday one.
            if(fix.From.Split(' ').All(Common))return (dictionary,null);
        }
        var old=Line(fix.From);
        if(old!=null && (!learned(fix.From) || old==fix.From+"="+fix.To))return (dictionary,null);
        return (Join(Without(dictionary,fix.From),fix.From+"="+fix.To),new(fix.From,fix.To,false,old));
    }
    internal static string Undo(string dictionary,Lesson l){
        dictionary=Without(dictionary,l.Phrase);
        return l.Before==null?dictionary:Join(dictionary,l.Before);
    }
    static string Join(string dictionary,string line)=>dictionary.TrimEnd('\n')==""?line:dictionary.TrimEnd('\n')+"\n"+line;

    // Decides when an edit is finished, from repeated looks at the field.
    internal sealed class Session(string dictated) {
        string? before,settled,current;double since;readonly HashSet<Fix> told=[];
        internal bool Over{get;private set;}
        internal Fix[] Look(string? field,double seconds){
            if(Over)return [];
            if(before==null){
                if(field!=null && Contains(field,dictated)){before=current=settled=field;since=seconds;}
                else if(seconds>3)Over=true;
                return [];
            }
            if(field==null || Fixes(dictated,before,field)==null)return End();
            if(field!=current){current=field;since=seconds;return [];}
            if(seconds-since>=.4)settled=field;
            return seconds-since>=4?Tell(Fixes(dictated,before,field)!):[];
        }
        // A word counts at the end only if it had stopped changing, so half-typed words are not learned.
        internal Fix[] End(){
            if(Over)return [];
            Over=true;
            if(before==null)return [];
            return Tell(Fixes(dictated,before,settled!)!.Intersect(Fixes(dictated,before,current!)!));
        }
        Fix[] Tell(IEnumerable<Fix> fixes)=>fixes.Where(told.Add).ToArray();
    }

    internal static void Check(){
        void Need(bool ok,string what){if(!ok)throw new Exception("Learning: "+what);}
        // dictated, edited, expected dictionary
        (string Said,string Edited,string Result)[] cases=[
            ("Send it to nemotrun today.","Send it to Nemotron today.","nemotrun=Nemotron"),
            ("Open flow voice now","Open FlowVoice now","flow voice=FlowVoice"),
            ("Ask juggle tomorrow","Ask Jugal tomorrow","Jugal=Jugal"),
            ("Ask cloud to check","Ask Claude to check","Claude=Claude"),
            ("File the udin today","File the UDIN today","udin=UDIN"),
            ("नेचर अच्छा है","nature अच्छा है","नेचर=nature"),
            ("Tell me why now","Tell me what now",""),
            ("Open super base now","Open Supabase now","super base=Supabase"),
            ("We reconcile it","We reconciled it",""),
            ("Give it to us","Give it to US",""),
            ("Pay 1500 by 15 May","Pay 1800 by 16 May",""),
            ("Mujhe karna hai","Mujhe karni hai",""),
            ("The invoice is ready","The invoices is ready",""),
            ("Meet me at noon","Meet me at noon sharp please",""),
            ("Meet me at noon","Totally different words here",""),
            ("Call Ramesh","Call Suresh",""),
        ];
        foreach(var (said,edited,result) in cases){
            string dictionary="";
            foreach(var fix in Fixes(said,"Hi. "+said+" Bye","Hi. "+edited+" Bye")??[])dictionary=Apply(dictionary,_=>true,fix).Dictionary;
            Need(dictionary==result,said+" / "+dictionary);
        }
        Need(Fixes("ask nemotrun","Dear all ask nemotrun","Dear everyone ask nemotrun")!.Length==0,"outside");
        // By-hand entries stay, a second correction replaces, and changing back forgets.
        var swap=new Fix("nemotrun","Nemotron");
        Need(Apply("nemotrun=Mine",_=>false,swap).Dictionary=="nemotrun=Mine","by hand");
        Need(Apply("a=b\nnemotrun=Nemo",_=>true,swap) is ("a=b\nnemotrun=Nemotron",{} step) && Undo("a=b\nnemotrun=Nemotron",step)=="a=b\nnemotrun=Nemo","undo");
        Need(Apply("a=b\nnemotrun=Nemotron",_=>true,new("Nemotron","nemotrun")).Dictionary=="a=b","forget");
        Need(Apply("Jugal=Jugal",_=>true,new("juggle","Jugal")).Dictionary=="Jugal=Jugal\njuggle=Jugal","twice");
        Need(Apply("Claude=Claude",_=>true,new("cloud","Claude")).Dictionary=="Claude=Claude","everyday");
        Fix[] Play(params (double At,string? Field)[] looks){
            var session=new Session("ask nemotrun today");
            return looks.SelectMany(l=>session.Look(l.Field,l.At)).ToArray();
        }
        const string said0="ask nemotrun today",done="ask Nemotron today";
        Need(Play((0,said0),(1,"ask Nemo today"),(1.2,done),(1.7,done),(1.9,"")).SequenceEqual([swap]),"sent");
        Need(Play((0,said0),(1,"ask Nemo today"),(1.5,"ask Nemo today"),(1.7,done),(1.9,null)).Length==0,"half typed");
        Need(Play((0,said0),(1,done),(3,done),(5.1,done),(9,done),(10,"")).SequenceEqual([swap]),"once");
        Need(Play((0,said0),(1,done),(1.5,done),(2,"Type a message here")).SequenceEqual([swap]),"placeholder");
        Need(Play((0,"something else"),(4,"something else"),(5,said0),(6,done),(7,done),(8,"")).Length==0,"not found");
    }
}
