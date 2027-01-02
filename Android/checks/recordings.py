#!/usr/bin/env python3
"""Two English and two Hindi sentences read by people, from FLEURS (Google, CC BY 4.0), for emulator.py. Usage: recordings.py <folder>"""
import io, json, os, sys, tarfile, urllib.request
out = sys.argv[1]; os.makedirs(out, exist_ok=True); said = {}
for name, code in (("english", "en_us"), ("hindi", "hi_in")):
    base = f"https://huggingface.co/datasets/google/fleurs/resolve/main/data/{code}/"
    words = {r[1]: r[2] for r in (x.split("\t") for x in urllib.request.urlopen(base + "dev.tsv").read().decode().splitlines())}
    n = 0
    with tarfile.open(fileobj=urllib.request.urlopen(base + "audio/dev.tar.gz"), mode="r|gz") as tar:
        for item in tar:
            file = os.path.basename(item.name)
            if file not in words or any(c.isdigit() for c in words[file]) or len(words[file].split()) < 10: continue
            import numpy, soundfile
            sound, rate = soundfile.read(io.BytesIO(tar.extractfile(item).read()), dtype="float32"); assert rate == 16000
            n += 1; path = f"{name}-{n}.wav"; said[path] = words[file]
            soundfile.write(f"{out}/{path}", sound / max(.01, numpy.abs(sound).max()) * .7, rate, subtype="PCM_16")
            print(path, words[file])
            if n == 2: break
json.dump(said, open(f"{out}/said.json", "w"), ensure_ascii=False)
