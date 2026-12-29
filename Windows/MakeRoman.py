# Builds Roman.gz, the word list Text/Roman.cs uses to write Hindi in English letters.
# Needs: pip install cmudict wordfreq, and a folder "dk" holding hi/lexicons/*.tsv and
# hi/romanized/hi.romanized.rejoined.aligned.cased_nopunct.tsv from the Dakshina dataset.
import re,collections,unicodedata,glob,itertools,gzip,os
import cmudict,wordfreq
L="कखगघङचछजझञटठडढणतथदधनपफबभमयरलवशषसहळ"
SO=["k","kh","g","gh","n","ch","chh","j","jh","n","t","th","d","dh","n","t","th","d","dh","n","p","f","b","bh","m","y","r","l","v","sh","sh","s","h","l"]
M=dict(zip("ािीुूृेैोौॉॅ",["a","i","i","u","u","ri","e","ai","o","au","o","e"]))
V=dict(zip("अआइईउऊएऐओऔऋऑऍ",["a","aa","i","i","u","u","e","ai","o","au","ri","o","a"]))
def rule(w):
    s=unicodedata.normalize('NFD',w).replace('\u200d','').replace('\u200c','')
    u=[] # [cons, vowel or None(schwa) or '' , nasal]
    i=0
    while i<len(s):
        c=s[i];k=L.find(c)
        if k>=0:
            a=SO[k]
            if i+1<len(s) and s[i+1]=='़':
                i+=1;a={'ज':'z','फ':'f','ड':'d','ढ':'dh','क':'q','ख':'kh','ग':'g'}.get(c,a)
            v=None
            if i+1<len(s) and s[i+1]=='्':v='';i+=1
            elif i+1<len(s) and s[i+1] in M:v=M[s[i+1]];i+=1
            u.append([a,v,''])
        elif c in V:u.append(['',V[c],''])
        elif c in 'ंँ':
            if u:
                u[-1][2]='n'
        elif c=='ः' and u:u[-1][2]='h'
        elif '०'<=c<='९':u.append([str(ord(c)-0x966),'',''])
        i+=1
    n=len(u)
    # schwa deletion: final, then right to left V C _ C V
    for j in range(n-1,-1,-1):
        a,v,z=u[j]
        if v is not None:continue
        if j==n-1 and n>1 and not z:
            u[j][1]='';continue
        if 0<j<n-1 and not z and u[j-1][1]!='' and not u[j-1][2] and u[j+1][1] not in(None,'') and u[j+1][0]:
            u[j][1]='';continue
        u[j][1]='a'
    o=''
    for j,(a,v,z) in enumerate(u):
        if z=='n' and j+1<n and u[j+1][0][:1] in('p','b','m') and u[j+1][0]:z='m'
        o+=a+(v or '')+z
    return o
W=re.compile(r'[\u0900-\u0963\u0970-\u097f\u200c\u200d]+')
def load(aligned):
    C=collections.defaultdict(collections.Counter)
    for f in glob.glob('dk/hi.translit.sampled.*.tsv'):
        for l in open(f):
            a,b,c=l.rstrip('\n').split('\t')
            if re.fullmatch("[a-z']+",b):C[a][b]+=int(c)*.5
    for a,b in aligned:C[a][b]+=1
    return C
def pairs():
    o=[];s=[]
    for l in open('dk/hi.romanized.rejoined.aligned.cased_nopunct.tsv'):
        l=l.rstrip('\n')
        if not l:
            if s:o.append(s);s=[]
            continue
        p=l.split('\t')
        if len(p)>=2 and W.fullmatch(p[0]) and re.fullmatch("[A-Za-z']+",p[1]):s.append((p[0],p[1].lower()))
    if s:o.append(s)
    f=[x for q in o for x in q];return [f[i:i+20] for i in range(0,len(f),20)]
KC=dict(zip(L,["k","K","g","G","n","c","C","j","J","n","T","T","D","D","n","t","t","d","d","n","p","f","b","B","m","y","r","l","v","S","S","s","h","l"]))
KV={'ा':'a','ि':'i','ी':'i','ु':'u','ू':'u','े':'e','ै':'e','ो':'o','ौ':'o','ॉ':'o','ॅ':'e','ृ':'ri','आ':'a','इ':'i','ई':'i','उ':'u','ऊ':'u','ए':'e','ऐ':'e','ओ':'o','औ':'o','ऑ':'o','ऍ':'e','अ':'','ं':'n','ँ':'n','ः':''}
def dkey(w):
    s=unicodedata.normalize('NFD',w);return ''.join(KC.get(c) or KV.get(c,'') for c in s if c not in '़्\u200d\u200c').replace('mp','np').replace('mb','nb')
P={'B':'b','CH':'c','D':'D','DH':'d','F':'f','G':'g','HH':'h','JH':'j','K':'k','L':'l','M':'m','N':'n','NG':'n','P':'p','R':'r','S':'s','SH':'S','T':'T','TH':'t','V':'v','W':'v','Y':'y','Z':'j','ZH':'j',
 'AA':'o|a','AE':'e','AO':'o','AW':'au','AY':'ai','EH':'e','ER':'r','EY':'e','IH':'i|e','IY':'i','OW':'o','OY':'oy|oi','UH':'u','UW':'u|yu','AH':'|a'}
def ekeys(word,ph):
    alts=[]
    for i,p in enumerate(ph):
        b=p.rstrip('012');a=P[b].split('|')
        if b=='AH' and p[-1]=='0':
            a=['','a','i','e'] if i<len(ph)-1 else ['a']
        if b=='NG' and (i==len(ph)-1 or ph[i+1] not in('K','G')):a=['ng']
        if b=='Z':a=['j','s']
        if b=='ER' and i==len(ph)-1:a=['r']
        if b=='R' and i and ph[i-1][:2] in('AA','AO'):a=['r']
        alts.append(a)
    n=1
    for a in alts:n*=len(a)
    if n>256:alts=[a[:2] for a in alts]
    return {''.join(x).replace('mp','np').replace('mb','nb') for x in itertools.islice(itertools.product(*alts),256)}
def build(N=20000):
    D=cmudict.dict();E={}
    for rank,w in enumerate(wordfreq.top_n_list('en',N)):
        if not re.fullmatch('[a-z]+',w) or len(w)<3:continue
        for ph in D.get(w,[])[:2]:
            for k in ekeys(w,ph):
                if len(k)>=4 and k not in E:E[k]=w
    return E
OVER="""में mein|हैं hain|हों hon|पे pe|चाहिए chahiye|चाहिये chahiye|नहीं nahi|वे ve|आई aayi|पास paas|हूँ hoon|हूं hoon|मैं main|वो wo|फिर phir|और aur|जाना jaana|लिए liye|लिये liye|क्योंकि kyunki|हुए hue|कुछ kuch|अच्छा accha|अच्छी acchi|अच्छे acche|ज़्यादा zyada|ज्यादा zyada|इससे isse|वाले wale|वाला wala|वाली wali|वह woh|यह yeh|ये ye|एवं evam|द्वारा dwara|हम hum|साथ saath|बात baat|बाद baad|काम kaam|नाम naam|आज aaj|कल kal|क्या kya|क्यों kyun|कैसे kaise|कहाँ kahan|कहां kahan|वहाँ wahan|वहां wahan|यहाँ yahan|यहां yahan|ठीक theek|चीज़ cheez|चीज cheez|चीजें cheezein|रूप roop|मील meel|थे the|था tha|थी thi|उन्हें unhe|सारे saare|सारी saari|पहले pehle|रहना rehna|कहना kehna|हजारों hazaron|हज़ारों hazaron|हजार hazaar|बहुत bahut|बार baar|पूरा poora|पूरी poori|दूसरे doosre|देखो dekho|शुक्रिया shukriya|जी ji|भाई bhai|मम्मी mummy|व va|काफी kaafi|काफ़ी kaafi|पानी paani|खाना khaana|भेजना bhejna|न na|ना na|मुझे mujhe
दिस this|दैट that|दैट्स that's|इट्स it's|यू you|यू आर|डू do|डोंट don't|डोन्ट don't|वी we|दे de|देम them|वाई why|माय my|माई my|मी me|द the|ऑफ of|इज is|इज़ is|इट it|ईट eat|एंड and|एण्ड and|ऑर or|बट but|फॉर for|विद with|फ्रॉम from|नॉट not|नो no|यस yes|ओके okay|लव love|लव्स loves|लवर lover|फील feel|लो lo|वेल well|वैल well|ऑलवेज always|ऑल all|ओल्ड old|हाउ how|व्हाट what|वॉट what|वेन when|व्हेन when|हैव have|वांट want|वॉन्ट want|विल will|कैन can|कुड could|वुड would|शुड should|प्लीज please|प्लीज़ please|थैंक्यू thank you|थैंक thank|सॉरी sorry|हैलो hello|हेलो hello|हाय hi|मीटिंग meeting|ईमेल email|मेल mail|फाइल file|कॉल call|इनवॉइस invoice|इन्वॉइस invoice|टैक्स tax|ऑडिट audit|जीएसटी GST|टीडीएस TDS|पैन PAN|आईटीआर ITR|सीए CA|यूडीआईएन UDIN|पीडीएफ PDF|एनआरआई NRI|आरबीआई RBI|ओटीपी OTP|यूपीआई UPI|टीवी TV|एआई AI|स्नोफॉल snowfall|मोस्टली mostly|फेवरेट favourite|फेवरिट favourite|रिलेटिव्स relatives|क्यूरियोसिटी curiosity|क्यूरोसिटी curiosity|क्वार्टर quarter|क्लाइंट client|क्लाइंट्स clients|एग्रीमेंट agreement|डॉक्यूमेंट document|डॉक्यूमेंट्स documents"""
O={}
for x in OVER.replace('\n','|').split('|'):
    a,b=x.split(' ',1)
    if re.fullmatch("[A-Za-z' ]+",b):O[a]=b
nf=lambda w:unicodedata.normalize('NFC',w).replace('\u200d','').replace('\u200c','')
def table(words):
    C=collections.defaultdict(collections.Counter)
    for a,c in load(words).items():
        for b,n in c.items():C[nf(a)][b]+=n
    return {a:c.most_common(1)[0][0] for a,c in C.items()}
# Words.gz lists English words by frequency, then Hindi words as people type them in English letters. Text/Learner.cs uses it to tell names and terms from everyday words.
def words(hindi,N=50000):
    data='\n'.join(w for w in wordfreq.top_n_list('en',N) if re.fullmatch("[a-z']+",w))+'\n\n'+'\n'.join(sorted(set(hindi)))
    open(os.path.join(os.path.dirname(os.path.abspath(__file__)),'Words.gz'),'wb').write(gzip.compress(data.encode(),9,mtime=0))
if __name__=='__main__':
    B=table([x for s in pairs() for x in s]);B.update({nf(a):b for a,b in O.items()});E=build(12000)
    words(B.values())
    loose=lambda w:unicodedata.normalize('NFC',unicodedata.normalize('NFD',w).replace('़','')).replace('ँ','ं')
    alike=collections.Counter(loose(a) for a in B)
    # Leave out words the spelling rule already gets right, unless a similar word could be used instead.
    keep={a:b for a,b in B.items() if a in O or rule(a)!=b or dkey(a) in E or alike[loose(a)]>1}
    data='\n'.join(f'{a}\t{b}' for a,b in sorted(keep.items()))+'\n\n'+'\n'.join(f'{k}\t{w}' for k,w in sorted(E.items()))
    z=gzip.compress(data.encode(),9,mtime=0);open(os.path.join(os.path.dirname(os.path.abspath(__file__)),'Roman.gz'),'wb').write(z);print(len(B),len(keep),len(E),len(z))
