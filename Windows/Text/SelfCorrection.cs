using System;
using System.Collections.Generic;
using System.Linq;
using System.Text;
using System.Text.RegularExpressions;

namespace FlowVoice;
// Settles what a person puts right while speaking, such as "on Thursday, no, Wednesday", in English, Hindi and Hinglish.
// The words that announce it are also ordinary words, so one alone is never enough. Words are taken out only when what
// follows clearly stands in for what came just before: the same kind of day, number, date or name, in the same sentence.
// In any doubt the text stays as it was said. The iPhone app has the same idea in SelfCorrectionResolver.swift.
static class SelfCorrection {
    // After Strong the person has clearly changed their mind. Weak needs the two values side by side.
    // Apart needs a pause on both sides, because the word is so common.
    enum Kind { Strong, Weak, Apart, Scratch }
    static readonly (string Words,Kind Kind)[] markers=[
        ("scratch that",Kind.Scratch),("delete that",Kind.Scratch),
        ("no wait",Kind.Strong),("wait no",Kind.Strong),("no actually",Kind.Strong),("actually no",Kind.Strong),("no sorry",Kind.Strong),("sorry no",Kind.Strong),
        ("no i mean",Kind.Strong),("no i meant",Kind.Strong),("no no",Kind.Strong),("no make that",Kind.Strong),("make that",Kind.Strong),("or rather",Kind.Strong),("i meant",Kind.Strong),("i mean",Kind.Strong),
        ("nahi nahi",Kind.Strong),("nahi sorry",Kind.Strong),("sorry nahi",Kind.Strong),("nahi actually",Kind.Strong),("are nahi",Kind.Strong),("arre nahi",Kind.Strong),("nahi ruko",Kind.Strong),("ruko nahi",Kind.Strong),
        ("nahi mera matlab",Kind.Strong),("mera matlab hai",Kind.Strong),("mera matlab",Kind.Strong),("no matlab",Kind.Strong),("nahi matlab",Kind.Strong),
        ("actually",Kind.Weak),("sorry",Kind.Weak),("i am sorry",Kind.Weak),
        ("no",Kind.Apart),("nahi",Kind.Apart),("wait",Kind.Apart),("rather",Kind.Apart),("correction",Kind.Apart),("balki",Kind.Apart),("ruko",Kind.Apart)];
    // Hindi script and the ways people and speech engines spell these words in English letters.
    static readonly Dictionary<string,string> same=new(){
        ["nahin"]="nahi",["nahee"]="nahi",["nai"]="nahi",["nhi"]="nahi",["नहीं"]="nahi",["नही"]="nahi",["नहि"]="nahi",["नो"]="no",
        ["मतलब"]="matlab",["mtlb"]="matlab",["मेरा"]="mera",["है"]="hai",["सॉरी"]="sorry",["सोरी"]="sorry",["एक्चुअली"]="actually",["एक्चुली"]="actually",["ऐक्चुअली"]="actually",
        ["अरे"]="arre",["arrey"]="arre",["arey"]="arre",["रुको"]="ruko",["रुकिए"]="ruko",["rukiye"]="ruko",["बल्कि"]="balki",["वेट"]="wait"};
    static readonly HashSet<string> weekdays=Set("monday tuesday wednesday thursday friday saturday sunday somvar somwar mangalvar mangalwar budhvar budhwar guruvar guruwar shukravar shukrawar shanivar shaniwar ravivar raviwar itvar itwar "+
        "सोमवार मंगलवार बुधवार गुरुवार गुरूवार बृहस्पतिवार वीरवार शुक्रवार शनिवार रविवार इतवार मंडे ट्यूसडे ट्यूजडे वेडनेसडे वेडनसडे थर्सडे फ्राइडे फ्रायडे सैटरडे सटरडे संडे");
    static readonly HashSet<string> near=Set("today tomorrow tonight yesterday aaj kal parso parson आज कल परसों परसो");
    static readonly HashSet<string> dayParts=Set("morning afternoon evening night subah dopahar shaam sham raat सुबह दोपहर शाम रात");
    static readonly HashSet<string> months=Set("january february march april june july august september october november december जनवरी फरवरी मार्च अप्रैल जून जुलाई अगस्त सितंबर सितम्बर अक्टूबर अक्तूबर नवंबर नवम्बर दिसंबर दिसम्बर");
    static readonly HashSet<string> numbers=Set("two three four five six seven eight nine ten eleven twelve fifteen twenty thirty forty fifty sixty seventy eighty ninety teen chaar char paanch panch chhe saat aath nau das gyarah barah pandrah bees pachas "+
        "एक तीन चार पांच पाँच छह छः सात आठ नौ दस ग्यारह बारह पंद्रह पन्द्रह बीस पच्चीस तीस चालीस पचास साठ सत्तर अस्सी नब्बे");
    // Also "that one", "I do" and "bhej do". They count as numbers only before a unit.
    static readonly HashSet<string> unsure=Set("one do ek दो वन");
    static readonly HashSet<string> units=Set("am pm a.m p.m percent % rupees rupee rs lakh lakhs lac crore crores thousand hundred million billion minutes minute hours hour days day weeks week months month years year o'clock oclock km kg "+
        "baje tarikh तारीख rupaye rupay rupye hazar hazaar sau din ghante ghanta mahine saal pratishat बजे रुपये रुपए रूपये रुपया लाख करोड़ करोड हजार हज़ार सौ दिन घंटे घंटा मिनट महीने साल प्रतिशत परसेंट एएम पीएम");
    static readonly HashSet<string> money=Set("rs inr usd rupees ₹ $ € £ रु");
    // What can follow the new value while it is still the same sentence. Anything else may be the start of another one.
    static readonly HashSet<string> joins=Set("and to for in at on by with from or so but because please instead after before around until till next last this if when as "+
        "ko tak se ke ka ki par pe me mein mai aur ya hi ki को तक से के का की पर पे में और या ही");
    // In Hindi the verb comes straight after. "parso aana" and "मंगलवार को भेजना" carry on, while "parso audit hai" may be new.
    static readonly Regex verb=new(@"^(?:hai|hain|tha|thi|ho|hoga|hogi|hona|rakh\w*|bhej\w*|kar|karo|karna|karenge|karunga|karungi|karte|karke|aana|aao|aaunga|aaungi|aayenge|aayega|aayegi|aaiye|milna|milo|milte|milenge|milunga|jaana|jana|jao|jayenge|jaunga|jaungi|chalna|chalo|chalenge|dena|dedo|dunga|dungi|denge|lena|lenge|lelo|"+
        @"है|हैं|था|थी|हो|होगा|होगी|होना|रख[\p{L}\p{M}]*|भेज[\p{L}\p{M}]*|कर|करो|करना|करेंगे|करूंगा|करूँगा|करूंगी|करूँगी|करते|करके|आना|आओ|आऊंगा|आऊँगा|आऊंगी|आऊँगी|आएंगे|आएँगे|आएगा|आएगी|आइए|मिल[\p{L}\p{M}]*|जाना|जाओ|जाएंगे|जाएँगे|जाऊंगा|जाऊँगा|चल[\p{L}\p{M}]*|देना|दूंगा|दूँगा|देंगे|लेना|लेंगे)$",RegexOptions.CultureInvariant);
    static readonly HashSet<string> also=Set("bhi also too भी");
    // With these before it, "scratch that" is part of what is said.
    static readonly HashSet<string> leads=Set("to please can could will would shall should may might must you we i they he she it who don't do not never just let's lets and then or if when");
    static HashSet<string> Set(string words)=>new(words.Split(' ',StringSplitOptions.RemoveEmptyEntries).Select(Plain));
    // The dot under some Hindi letters is written in two ways, or left out.
    static string Plain(string word)=>word.Normalize(NormalizationForm.FormD).Replace("\u093C","").Normalize(NormalizationForm.FormC).ToLowerInvariant().Replace('’','\'');

    const string Pauses=".,;:!?—–-।…";
    // One word and where it is. Bare has no punctuation around it.
    sealed record Token(int Start,int End,string Raw,string Bare){
        internal bool Stops=>Pauses.Contains(Raw[^1]);
        internal bool Quoted=>Raw.IndexOfAny(['"','“','”','(','[','{','«'])>=0;
    }
    static readonly char[] around=[..Pauses,'"','\'','“','”','‘','’','(',')','[',']','{','}','«','»'];
    static List<Token> Tokens(string text){
        var list=new List<Token>();
        foreach(Match m in Regex.Matches(text,@"[^\s—–]+[—–]*|[—–]+"))list.Add(new(m.Index,m.Index+m.Length,m.Value,Plain(m.Value.Trim(around))));
        return list;
    }
    static readonly HashSet<string> shortened=Set("rs mr mrs ms dr no nos st vs etc approx prof sr jr shri smt");
    // Whether a sentence ends after this word. "Rs." and "..." are not endings.
    static bool Ends(string text,List<Token> all,int i){
        var t=all[i];
        if(i+1<all.Count && text.AsSpan(t.End,all[i+1].Start-t.End).Contains('\n'))return true;
        string raw=t.Raw.TrimEnd('"','\'','”','’',')');
        if(raw=="" || !".!?।".Contains(raw[^1]) || raw.EndsWith("..",StringComparison.Ordinal))return false;
        return raw[^1]!='.' || !shortened.Contains(t.Bare) && !Regex.IsMatch(t.Bare,@"^[ap]\.m$");
    }

    enum Sort { Number, Day, Month, Date, Code }
    // Value covers words From to To. Units belong to a number, and the part of the day to a day.
    sealed record Value(Sort Sort,int From,int To,string[] Units,string Suffix="",bool Relative=false);
    static readonly Regex figure=new(@"^[₹$€£]?\d[\d,.:/]*(%|st|nd|rd|th|k|am|pm|a\.m|p\.m)?$",RegexOptions.CultureInvariant);
    static readonly Regex code=new(@"^(?=.*\d)(?=.*\p{L})[\p{L}\d]+(?:[-/][\p{L}\d]+)*$",RegexOptions.CultureInvariant);
    static bool Number(List<Token> all,int i)=>numbers.Contains(all[i].Bare) || figure.IsMatch(all[i].Bare) || unsure.Contains(all[i].Bare) && i+1<all.Count && !all[i].Stops && units.Contains(all[i+1].Bare);
    // "may" is far more often another word.
    static bool Month(Token t,bool dated=false)=>months.Contains(t.Bare) || dated && t.Bare is "may" or "मई" && t.Raw[0]!='m';
    // The value that starts here, or null.
    static Value? Read(List<Token> all,int i,int limit){
        if(i>=limit)return null;
        var t=all[i];
        if(money.Contains(t.Bare) && i+1<limit && figure.IsMatch(all[i+1].Bare))return Read(all,i+1,limit) is {Sort:Sort.Number} sum?sum with{From=i}:null;
        if(Month(t,i+1<limit && figure.IsMatch(all[i+1].Bare)))return !t.Stops && i+1<limit && figure.IsMatch(all[i+1].Bare)?new(Sort.Date,i,i+1,[]):new(Sort.Month,i,i,[]);
        if(weekdays.Contains(t.Bare) || near.Contains(t.Bare))
            return !t.Stops && i+1<limit && dayParts.Contains(all[i+1].Bare)?new(Sort.Day,i,i+1,[all[i+1].Bare],Relative:near.Contains(t.Bare)):new(Sort.Day,i,i,[],Relative:near.Contains(t.Bare));
        if(Number(all,i)){
            if(!t.Stops && i+1<limit && Month(all[i+1],true))return new(Sort.Date,i,i+1,[]);
            int to=i;var own=new List<string>();string suffix=figure.Match(t.Bare).Groups[1].Value;
            if(suffix!="")own.Add(suffix.Replace(".",""));
            while(to-i<3 && to+1<limit && !all[to].Stops && units.Contains(all[to+1].Bare))own.Add(all[++to].Bare.Replace(".",""));
            return new(Sort.Number,i,to,[..own],suffix);
        }
        return t.Bare.Length<=12 && code.IsMatch(t.Bare)?new(Sort.Code,i,i,[]):null;
    }
    // The longest value of that kind which ends exactly here.
    static Value? Before(List<Token> all,int first,int end,Sort sort){
        for(int from=Math.Max(first,end-4);from<=end;from++)if(Read(all,from,end+1) is {} v && v.To==end){
            if(v.Sort==sort)return v;
            // "5 January, sorry, February" changes only the month.
            if(v.Sort==Sort.Date && sort is Sort.Month or Sort.Number)continue;
        }
        return null;
    }
    static readonly HashSet<string> ranges=Set("to and or till until se aur ya से और या -");
    static bool Name(Token t)=>t.Bare.Length>1 && char.IsUpper(t.Raw.Trim(around).FirstOrDefault()) && !t.Raw.Contains('\'') && !t.Raw.Contains('’') && !t.Bare.Any(char.IsDigit);
    static readonly HashSet<string> greetings=Set("hi hello hey dear thanks ok okay namaste yes no");
    static readonly HashSet<string> small=Set("on at by to the from for in with until till");
    // "Not Monday, sorry, Tuesday" would come to mean its opposite.
    static readonly HashSet<string> denials=Set("not no never nahi nahin नहीं na मत mat");
    static readonly HashSet<string> cases=Set("ko se ka ki ke ne tak par pe me mein को से का की के ने तक पर में");

    internal static string Resolve(string text){
        // A person rarely puts right more than a few things at once.
        for(int i=0;i<8;i++){
            string? next=Once(text);
            if(next==null || next==text || string.IsNullOrWhiteSpace(next))break;
            text=next;
        }
        return text;
    }
    static string? Once(string text){
        if(text.Length>20000)return null;
        var all=Tokens(text);
        string Key(int i)=>same.GetValueOrDefault(all[i].Bare,all[i].Bare);
        for(int i=0;i<all.Count;i++){
            foreach(var (words,kind) in markers.OrderByDescending(m=>m.Words.Length)){
                string[] parts=words.Split(' ');
                if(i+parts.Length>all.Count || !parts.Select((p,n)=>Key(i+n)==p).All(x=>x) || Enumerable.Range(i,parts.Length-1).Any(n=>Ends(text,all,n)))continue;
                string? done=kind==Kind.Scratch?Scratch(text,all,i,i+parts.Length):Replace(text,all,i,i+parts.Length,words,kind);
                if(done!=null)return done;
                break;
            }
        }
        return null;
    }
    static string Cut(string text,int from,int to,string add="",int at=0){
        string rest=text[to..];
        if(add!=""){int where=at-to;rest=rest[..where]+add+rest[where..];}
        string start=text[..from];
        // The sentence still starts with a capital letter if it did.
        if(rest!="" && char.IsUpper(text[from]) && char.IsLower(rest[0]) && (start.TrimEnd()=="" || ".!?।\n".Contains(start.TrimEnd(' ')[^1])))rest=char.ToUpperInvariant(rest[0])+rest[1..];
        return start+rest;
    }
    static string? Scratch(string text,List<Token> all,int marker,int next){
        bool after=next==all.Count || all[next-1].Stops || Ends(text,all,next-1);
        if(!after || marker==0 || all[marker].Quoted || leads.Contains(all[marker-1].Bare))return null;
        bool own=Ends(text,all,marker-1);
        if(!own && !all[marker-1].Stops)return null;
        int first=marker-1;
        // Never past an empty line or a line break, which start something else.
        if(own && text.AsSpan(all[marker-1].End,all[marker].Start-all[marker-1].End).Contains('\n'))return null;
        while(first>0 && !Ends(text,all,first-1))first--;
        if(all.Skip(first).Take(marker-first).Any(t=>t.Quoted))return null;
        return next==all.Count?text[..all[first].Start].TrimEnd():Cut(text,all[first].Start,all[next].Start);
    }
    static string? Replace(string text,List<Token> all,int marker,int next,string words,Kind kind){
        // Dashes can stand on their own.
        int last=marker-1;bool pause=last>=0 && all[last].Stops;
        while(last>=0 && all[last].Bare=="")last--;
        bool after=all[next-1].Stops;
        while(next<all.Count && all[next].Bare==""){after=true;next++;}
        if(last<0 || next>=all.Count || Ends(text,all,last) || Ends(text,all,next-1))return null;
        if(kind==Kind.Apart && !(pause && after))return null;
        int first=last;while(first>0 && !Ends(text,all,first-1))first--;
        int stop=next;while(stop<all.Count && !Ends(text,all,stop))stop++;
        int limit=Math.Min(all.Count,stop+1);
        // "on Tuesday, no, on Thursday" repeats a small word, which is read once.
        string lead="";
        if(small.Contains(all[next].Bare) && !all[next].Stops && next+1<limit)lead=all[next++].Bare;
        if(all[last].Quoted || all[next].Quoted)return null;
        bool Fits(int from)=>(lead=="" || from>first && all[from-1].Bare==lead) && !(from>first && denials.Contains(all[from-1].Bare));
        // The new value ends the sentence or part of it, or goes on in a way that the old one could.
        bool Carries(int to){
            if(to+1>=limit || all[to].Stops)return true;
            string word=all[to+1].Bare;
            return joins.Contains(word) || verb.IsMatch(word) || Number(all,to) && (near.Contains(word) || weekdays.Contains(word)) || units.Contains(all[to].Bare) && near.Contains(word);
        }
        if(Read(all,next,limit) is {} now){
            if(Before(all,first,last,now.Sort) is {} old && Fits(old.From) && Carries(now.To)){
                if(all.Skip(old.From).Take(old.To-old.From+1).Any(t=>t.Quoted))return null;
                // "tomorrow, I mean Tuesday" says which day it is.
                if(now.Sort==Sort.Day && old.Relative!=now.Relative && (words.Contains("mean") || words.Contains("matlab")))return null;
                if(now.Sort==Sort.Number || now.Sort==Sort.Code){
                    // "between 4 and 5, sorry, 5 and 6" changes both ends, which is left to the person.
                    bool Range(int between,int other)=>between>first && between+1<limit && ranges.Contains(all[between].Bare) && other>=first && other<limit && (Number(all,other) || units.Contains(all[other].Bare));
                    if(Range(old.From-1,old.From-2) && Range(now.To+1,now.To+2))return null;
                    // The end of a longer number, such as "twenty five" or "2 lakh 50 thousand".
                    if(old.From>first && !all[old.From-1].Stops && (Number(all,old.From-1) || units.Contains(all[old.From-1].Bare) && !money.Contains(all[old.From-1].Bare)))return null;
                    if(now.To+1<limit && !all[now.To].Stops && Number(all,now.To+1))return null;
                }
                // "5 pm, sorry, 6" keeps the pm.
                string add="";
                if(old.Units.Length>now.Units.Length){
                    if(!old.Units.Take(now.Units.Length).SequenceEqual(now.Units))return null;
                    int carry=old.To-(old.Units.Length-now.Units.Length)+1;
                    add=old.Suffix!="" && now.Units.Length==0?old.Suffix:"";
                    if(carry<=old.To && carry>old.From)add+=" "+string.Join(' ',Enumerable.Range(carry,old.To-carry+1).Select(n=>all[n].Raw.Trim(around)));
                }
                int from=all[old.From].Start,at=all[now.To].Start+all[now.To].Raw.TrimEnd(around).Length;
                return Cut(text,from,all[next].Start,add,at);
            }
        }
        // One name for another: "send it to John, sorry, Jane". A full name on either side is left alone.
        else if(pause && words!="actually" && last>first && Name(all[last]) && !Name(all[last-1]) && Fits(last) && !greetings.Contains(all[last-1].Bare) && Read(all,last,last+1)==null &&
            Name(all[next]) && (all[next].Stops || next+1>=limit || !Name(all[next+1])) && Carries(next))return Cut(text,all[last].Start,all[next].Start);
        if(lead!="")return null;
        // The same ending on both sides: "Rahul ko, nahi, Amit ko bhejo".
        if(pause && last>first && next+1<limit && cases.Contains(all[last].Bare) && all[next+1].Bare==all[last].Bare && !all[next].Stops && !(next+2<limit && also.Contains(all[next+2].Bare))){
            int word=last-1;bool alone=word==first || all[word-1].Stops;
            bool alike=Read(all,next,next+1) is {} b && Before(all,first,word,b.Sort)!=null && word==Before(all,first,word,b.Sort)!.From;
            if(alike || alone && Read(all,next,next+1)==null && Read(all,word,word+1)==null || !alone && Name(all[word]) && !Name(all[word-1]) && Name(all[next]))
                return Cut(text,all[word].Start,all[next].Start);
        }
        // The sentence starts again: "send it to John, no wait, send it to Jane".
        if(kind==Kind.Strong && pause && limit-next>=4)
            for(int start=last-1;start>=first;start--)
                if(all[start].Bare==all[next].Bare && all[start+1].Bare==all[next+1].Bare && !all[start].Quoted)
                    return Cut(text,all[start].Start,all[next].Start);
        return null;
    }

    internal static void Check(){
        // Ordinary uses of the same words. Losing any of this would lose what the person said.
        string[] ordinary=[
            "The invoice total is 45,000 rupees and it is due on Friday. I am sorry for the delay in sending the documents","Please file the return by Monday and wait for my confirmation before you pay",
            "I reviewed the balance sheet and it actually looks fine to me overall","I would rather file it on Monday than wait until Friday","The correction is already in the revised return we sent yesterday",
            "You know what I mean","That is what I meant","What I meant was the second invoice","There is no wait time today","Please make that change today","I am sorry","Sorry I missed your call on Friday",
            "I paid 500 and actually 300 was due","Take bus 5 wait 10 minutes and call me","Come on Monday, actually Tuesday works better for the client","Can you scratch that idea","Can you scratch that.",
            "The meeting is on Friday. Actually, I will send the agenda tomorrow","Is it on Monday? No, Tuesday.","No, Wednesday is fine","There are no two ways about it","We have 5 people, no 6 seats left",
            "I have no Tuesday slots","Yes to Monday, no to Tuesday","The answer is no, Monday is a holiday","Hi John, no, Jane is not here","Hello John, sorry, Jane and I are late","I met John, sorry, I was late",
            "I'm free Monday, no, Tuesday we have the audit","It is due tomorrow, I mean Tuesday","We need between 4 and 5, sorry, 5 and 6 people","Book it from 5 to 6, sorry, 6 to 7","Send it to John Smith, sorry, Jane",
            "Pay twenty five, sorry, six","The rate is 18 percent, actually 12 lakh was paid","Send the report, no wait, call me first","I told them I would come, no wait, I need to check the calendar",
            "He said \"Monday, sorry, Tuesday\" on the call","Scratch that. Buy eggs.","First point\n\nScratch that.","Take this one, actually 5 by Friday","Invoice 12, actually 3 days late",
            "कल मीटिंग है actually मुझे देर होगी तो आप शुरू कर देना","मुझे सोमवार नहीं मंगलवार को आना है","कल नहीं आऊंगा, परसों आऊंगा","फाइल भेज दो, सॉरी, पांच बजे मीटिंग है","कल मीटिंग है, नहीं, परसों ऑडिट है",
            "अमित शर्मा को, नहीं, राहुल को भेजो","Monday nahi, Tuesday ko aana","Kal nahi aaunga, parso aaunga","Kal, matlab Tuesday ko, aa jao","Mera matlab hai ki kal aana","Rahul ko, sorry, Amit ko bhi bhejo",
            "Amit Sharma ko, nahi, Rahul ko bhejo","Meeting kal, nahi, parso audit hai","File bhej do, sorry, 5 baje meeting hai","Sorry kal nahi aa paya","GST 18 percent hai, nahi to 12 percent lagao","Nahi, kal nahi","Kal aana hai ya nahi, parso batana","Not Monday, sorry, Tuesday.","Send it to Ravi, no, for Rahul","I was there on Friday, sorry about that."];
        foreach(string text in ordinary)if(Resolve(text)!=text)throw new Exception("Words lost: "+text+" gave "+Resolve(text));
        (string Said,string Want)[] fixes=[
            ("Let's meet Thursday, no, Wednesday after lunch.","Let's meet Wednesday after lunch."),("Let's meet Thursday no actually Wednesday after lunch","Let's meet Wednesday after lunch"),("Thursday, no, Wednesday","Wednesday"),
            ("let's meet at 5... actually 6pm","let's meet at 6pm"),("let's meet at 5 pm actually 6 pm","let's meet at 6 pm"),("meet at 5 sorry 6 and bring the file","meet at 6 and bring the file"),
            ("Meet at 5 pm, sorry, 6 and bring the file","Meet at 6 pm and bring the file"),("Call me at 5pm, sorry, 6.","Call me at 6pm."),("Pay 45,000 rupees, sorry, 50,000 by Friday","Pay 50,000 rupees by Friday"),
            ("Pay Rs. 500, sorry, Rs. 600 today","Pay Rs. 600 today"),("Pay Rs. 4.5 lakh. Meet at 5, actually 6","Pay Rs. 4.5 lakh. Meet at 6"),("The fee is 5 lakh rupees, sorry, 6 lakh","The fee is 6 lakh rupees"),
            ("send it on Monday, sorry, Tuesday","send it on Tuesday"),("Come Monday morning, sorry, Tuesday","Come Tuesday morning"),("File it by 5th January, sorry, 6th January","File it by 6th January"),
            ("File it by 15 January, sorry, February","File it by 15 February"),("It is due on 5 May, no wait, 6 May","It is due on 6 May"),("Use section 44AD, sorry, 44ADA for this","Use section 44ADA for this"),("File GSTR-1, sorry, GSTR-3B today","File GSTR-1, sorry, GSTR-3B today"),
            ("send it to John I mean Jane","send it to John I mean Jane"),("send it to John, I mean Jane","send it to Jane"),("send it to John, sorry, Jane, by Friday","send it to Jane, by Friday"),("order two, make that three","order three"),("Let's meet on Tuesday, wait, no, on Thursday.","Let's meet on Thursday."),("It is on the 5th, sorry, the 6th.","It is on the 6th."),("Send it to Ravi, sorry, to Rahul.","Send it to Rahul."),
            ("The rate is 12%, sorry, 18%.","The rate is 18%."),("Transfer ₹5,000, no, ₹50,000 to him","Transfer ₹50,000 to him"),("रिटर्न शुक्रवार तक, नहीं, सोमवार तक भरना है","रिटर्न सोमवार तक भरना है"),
            ("send the file to John, no wait, send the draft to Jane today","send the draft to Jane today"),("Meet at 5 – no, 6","Meet at 6"),("Meet at 5—no, wait, 6 or 7","Meet at 6 or 7"),
            ("The total is 500. Meet at 5, actually 6. Bring the file.","The total is 500. Meet at 6. Bring the file."),("Monday, sorry, tomorrow at 5, no, 6","Tomorrow at 6"),
            ("Call Ravi. Buy milk. Scratch that. Buy eggs.","Call Ravi. Buy eggs."),("Call Ravi. Buy milk, scratch that.","Call Ravi."),("Dear sir,\nMeet on Monday, sorry, Tuesday.\nThanks","Dear sir,\nMeet on Tuesday.\nThanks"),
            ("मीटिंग सोमवार, नहीं, मंगलवार को है","मीटिंग मंगलवार को है"),("कल, नहीं नहीं, परसों आना","परसों आना"),("5 बजे, सॉरी, 6 बजे मिलते हैं","6 बजे मिलते हैं"),("पांच लाख, सॉरी, छह लाख का बिल","छह लाख का बिल"),
            ("राहुल को, नहीं, अमित को भेजो","अमित को भेजो"),("दो बजे, सॉरी, तीन बजे आना","तीन बजे आना"),("कल, मेरा मतलब, परसों भेजना","परसों भेजना"),
            ("Meeting kal, nahi, parso rakho","Meeting parso rakho"),("Kal 5 baje, sorry, 6 baje milte hain","Kal 6 baje milte hain"),("Yeh file Rahul ko, nahi, Amit ko bhejo","Yeh file Amit ko bhejo"),
            ("Monday ko, nahi, Tuesday ko aana","Tuesday ko aana"),("5 baje nahi nahi 6 baje aana","6 baje aana"),("Bill Friday, arre nahi, Saturday tak bhej do","Bill Saturday tak bhej do")];
        foreach(var (said,want) in fixes)if(Resolve(said)!=want)throw new Exception("Correction: "+said+" gave "+Resolve(said));
    }
}
