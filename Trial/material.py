# Trial only. Real recordings for choosing a language: FLEURS by Google, CC BY 4.0. material.py <language> <count> <folder>
import io, json, os, sys, tarfile, urllib.request
import numpy as np, soundfile
codes = {"en": "en_us", "hi": "hi_in", "mr": "mr_in", "gu": "gu_in", "ta": "ta_in", "te": "te_in", "bn": "bn_in", "ur": "ur_pk", "pa": "pa_in", "kn": "kn_in", "ml": "ml_in", "fr": "fr_fr"}
language, count, folder = sys.argv[1], int(sys.argv[2]), sys.argv[3]; os.makedirs(folder, exist_ok=True); said = []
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
        soundfile.write(f"{folder}/{done:03d}.wav", audio, rate, subtype="PCM_16"); said.append(words[file])
        done += 1
        if done == count: break
json.dump(said, open(f"{folder}/said.json", "w"))
