#!/usr/bin/env python3
"""Two English and two Hindi sentences, one Marathi and one Gujarati, read by people, from FLEURS (Google, CC BY 4.0), for emulator.py. With pico2wave on the computer
also "Scratch that." and a long dictation on three subjects, in a made voice. Usage: recordings.py <folder>"""
import io, json, os, shutil, subprocess, sys, tarfile, urllib.request
out = sys.argv[1]; os.makedirs(out, exist_ok=True); said = {}
for name, code in (("english", "en_us"), ("hindi", "hi_in"), ("marathi", "mr_in"), ("gujarati", "gu_in")):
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
            if n == (2 if name in ("english", "hindi") else 1): break
if shutil.which("pico2wave"):
    import numpy, soundfile
    for path, words in (("scratch.wav", "Scratch that."), ("long.wav", "Good morning everyone. I wanted to share a quick update on the office move. We signed the lease on Monday and the keys will be handed over next week. The painters start on Wednesday and they need about four days to finish. Please pack your desks by Friday evening and label every box with your name. On a different note, the audit season begins in February. We have twelve new files this year and two people are on leave. I would like each of you to send me your availability by Thursday. Finally, the annual dinner is on the twentieth. Bring your family and let me know how many people will come so that I can book the tables.")):
        subprocess.run(["pico2wave", "-l", "en-US", "-w", "/tmp/made.wav", words], check=True); sound, rate = soundfile.read("/tmp/made.wav", dtype="float32"); assert rate == 16000
        said[path] = words; soundfile.write(f"{out}/{path}", sound, rate, subtype="PCM_16")
json.dump(said, open(f"{out}/said.json", "w"), ensure_ascii=False)
