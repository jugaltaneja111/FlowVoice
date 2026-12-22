# Builds Sources/FlowVoiceCore/Resources/Words.tsv from the word lists of the Windows app, so both apps spell the same way.
# Lines are sorted by their bytes. Swift searches the file in place, because a keyboard has little memory.
# The first letter of a line names its table: h Hindi word, l the same without nukta marks, s sound of an English word,
# e English word (1 marks an everyday one), r Hindi word in English letters.
import gzip,pathlib
here=pathlib.Path(__file__).parent;windows=here.parent.parent/"Windows"
def loosen(s):return s.replace("़","").replace("ँ","ं")
exact,english={},{}
into=exact
for line in gzip.open(windows/"Roman.gz","rt",encoding="utf-8").read().splitlines():
    if not line:into=english;continue
    key,value=line.split("\t",1);into[key]=value
loose={}
for key,value in exact.items():loose.setdefault(loosen(key),value)
first,second=gzip.open(windows/"Words.gz","rt",encoding="utf-8").read().split("\n\n",1)
ranks={}
for word in first.split("\n"):ranks.setdefault(word,len(ranks))
rows={"h"+k:v for k,v in exact.items()}
rows|={"l"+k:v for k,v in loose.items() if exact.get(k)!=v}
rows|={"s"+k:v for k,v in english.items()}
rows|={"e"+w:"1" if n<8000 else "" for w,n in ranks.items()}
rows|={"r"+w:"" for w in second.split("\n") if w}
lines=sorted((k.encode()+b"\t"+v.encode()) for k,v in rows.items())
out=here/"Sources/FlowVoiceCore/Resources/Words.tsv";out.parent.mkdir(exist_ok=True)
out.write_bytes(b"\n".join(lines)+b"\n");print(len(lines),out.stat().st_size)
