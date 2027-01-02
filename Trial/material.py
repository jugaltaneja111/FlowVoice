# Trial only. Real recordings for choosing a language: FLEURS by Google, CC BY 4.0. Writes short clips into the log as Opus.
import base64, io, json, os, sys, tarfile, urllib.request
import numpy as np, soundfile
codes = {"en": "en_us", "hi": "hi_in", "mr": "mr_in", "gu": "gu_in", "ta": "ta_in", "te": "te_in", "bn": "bn_in", "ur": "ur_pk", "pa": "pa_in", "kn": "kn_in", "ml": "ml_in", "fr": "fr_fr"}
language, count = sys.argv[1], int(sys.argv[2])
base = f"https://huggingface.co/datasets/google/fleurs/resolve/main/data/{codes[language]}/"
rows = [x.split("\t") for x in urllib.request.urlopen(base + "test.tsv").read().decode().splitlines()]
words = {c[1]: c[2] for c in rows}
done = 0
with tarfile.open(fileobj=urllib.request.urlopen(base + "audio/test.tar.gz"), mode="r|gz") as tar:
    for item in tar:
        file = os.path.basename(item.name)
        if file not in words: continue
        audio, rate = soundfile.read(io.BytesIO(tar.extractfile(item).read()), dtype="float32"); assert rate == 16000
        if len(audio) > 20 * rate: continue
        out = io.BytesIO(); soundfile.write(out, audio, rate, format="OGG", subtype="OPUS")
        print("CLIP", language, done, json.dumps(words[file]), base64.b64encode(out.getvalue()).decode(), flush=True)
        done += 1
        if done == count: break
