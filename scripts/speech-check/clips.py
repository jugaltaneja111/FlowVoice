import io,json,os,random,re,sys,tarfile
import numpy as np,pyarrow.parquet as pq,soundfile as sf
here,out=os.path.dirname(os.path.abspath(__file__)),sys.argv[1]
os.makedirs(out,exist_ok=True)
clips,total=json.load(open(here+'/clips.json')),{}
for l in('hi_in','en_us'):
    want={v:k for k,v in clips.items() if k.startswith(l)}
    with tarfile.open(l+'.tgz') as t:
        for m in t:
            n=os.path.basename(m.name)
            if m.isfile() and n in want:total[want[n]]=sf.read(io.BytesIO(t.extractfile(m).read()),dtype='float32')[0]
t=pq.read_table('mix.parquet');R=t.to_pylist();random.seed(5)
ref=[x for x in t.schema.names if 'text' in x or 'transc' in x or 'sent' in x][0]
ok=[r for r in R if len(re.findall('[A-Za-z]{3,}',r[ref]))>=2 and re.search('[ऀ-ॿ]',r[ref])]
for i,r in enumerate(random.sample(ok,60)):
    a,sr=sf.read(io.BytesIO(r['audio']['bytes']),dtype='float32')
    if a.ndim>1:a=a.mean(1)
    if sr!=16000:
        n=int(len(a)*16000/sr);a=np.interp(np.arange(n)*sr/16000,np.arange(len(a)),a)
    total[f'big_{i}.wav']=a.astype('float32')
for k,a in total.items():sf.write(f'{out}/{k}',a,16000,'PCM_16')
# Long recordings that change language, with an ordinary pause between speakers.
h,e,m=([k for k in sorted(total) if k.startswith(p)] for p in('hi_in','en_us','big_'))
order={}
for i in range(6):
    names=[h[i*3],e[i*3],m[i*5],h[i*3+1],m[i*5+1],e[i*3+1],m[i*5+2],h[i*3+2]];order[f'long_{i}.wav']=names
    sf.write(f'{out}/long_{i}.wav',np.concatenate([np.concatenate([total[k],np.zeros(12800,'float32')]) for k in names]),16000,'PCM_16')
json.dump(order,open('long.json','w'));print(len(total),'clips')
