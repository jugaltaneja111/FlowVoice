# Builds Sources/FlowVoiceCore/Resources/Swipe.tsv, the words swipe typing can produce, with how common each one is
# (100 times the base-10 logarithm of its uses per billion words). Needs what Windows/MakeRoman.py needs, run from the folder that holds "dk".
import sys,re,collections,math,pathlib
here=pathlib.Path(__file__).resolve().parent;sys.path.insert(0,str(here.parent.parent/"Windows"))
import wordfreq,MakeRoman as M
RUDE=set("fuck fucking fucked fucker fuckin motherfucker shit shitty bullshit bitch bitches cunt nigger nigga niggas faggot whore slut dick cock pussy".split())
spelled=collections.defaultdict(collections.Counter)
for a,c in M.load([x for s in M.pairs() for x in s]).items():
    for b,n in c.items():spelled[M.nf(a)][b]+=n
ours={M.nf(a):b.lower() for a,b in M.O.items()}
rate=collections.Counter()
for w in wordfreq.top_n_list("en",30000):
    if re.fullmatch("[a-z']{2,}",w) and re.search("[aeiouy]",w):rate[w]=10**wordfreq.zipf_frequency(w,"en")
hindi=collections.Counter()
for w in wordfreq.top_n_list("hi",30000):
    n=M.nf(w);c=collections.Counter(spelled.get(n,{}))
    if n in ours:c[ours[n]]+=max(sum(c.values()),1)
    total=sum(c.values())
    for b,k in c.items():
        # Every usual spelling counts, because people write Hindi in English letters in different ways.
        if re.fullmatch("[a-z']{2,}",b) and k/total>=.12:hindi[b]+=10**wordfreq.zipf_frequency(w,"hi")*k/total
hindi["acha"]=max(hindi["acha"],hindi["accha"])
for w,n in hindi.items():
    if n>=10**2.6:rate[w]=max(rate[w],n)
for w in "gst tds udin itr upi otp pan pdf whatsapp".split():rate[w]=max(rate[w],10**4)
# A word needs two different letters to be a swipe.
rows=sorted((w,round(100*math.log10(n))) for w,n in rate.items() if w not in RUDE and len(re.sub(r"(.)\1+",r"\1",w.replace("'","")))>1)
out=here/"Sources/FlowVoiceCore/Resources/Swipe.tsv"
out.write_text("".join(f"{w}\t{z}\n" for w,z in rows));print(len(rows),out.stat().st_size)
