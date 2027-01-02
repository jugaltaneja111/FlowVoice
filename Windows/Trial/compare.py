# Trial only, removed before the report. TinyASR and Nemotron 3.5 in the Windows app on the same real recordings: FLEURS (CC BY 4.0) and MUCS 2021 (OpenSLR 104, CC BY-SA 4.0).
# compare.py <root> clips <english|hindi|hinglish|marathi> <count>   then   FlowVoice.exe --speech <engine> <root>/<set>   then   compare.py <root> score <set>
import io, json, os, re, sys, tarfile, unicodedata, urllib.request
import numpy as np, soundfile

root = sys.argv.pop(1)
def fetch(url, path):
    if not os.path.exists(path): urllib.request.urlretrieve(url, path)
    return path

def clips(name, count):
    os.makedirs(f"{root}/{name}", exist_ok=True)
    said = []
    def keep(text, audio):
        soundfile.write(f"{root}/{name}/{len(said)}.wav", audio, 16000, subtype="PCM_16"); said.append(text)
    if name != "hinglish":
        base = "https://huggingface.co/datasets/google/fleurs/resolve/main/data/" + {"english": "en_us", "hindi": "hi_in", "marathi": "mr_in"}[name] + "/"
        rows = [x.split("\t") for x in urllib.request.urlopen(base + "test.tsv").read().decode().splitlines()]
        words = {c[1]: c[2] for c in rows}
        with tarfile.open(fileobj=urllib.request.urlopen(base + "audio/test.tar.gz"), mode="r|gz") as tar:
            for item in tar:
                file = os.path.basename(item.name)
                if file not in words: continue
                audio, rate = soundfile.read(io.BytesIO(tar.extractfile(item).read()), dtype="float32"); assert rate == 16000
                keep(words[file], audio)
                if len(said) == count: break
    else:
        path = fetch("https://www.openslr.org/resources/104/Hindi-English_test.tar.gz", root + "/mucs.tar.gz")
        sounds, texts, segments = {}, {}, []
        with tarfile.open(path) as tar:
            for item in tar:
                file = os.path.basename(item.name)
                if item.isfile() and file.endswith(".wav"): sounds[file[:-4]] = tar.extractfile(item).read()
                elif item.isfile() and file == "text":
                    for line in tar.extractfile(item).read().decode().splitlines():
                        key, _, text = line.partition(" "); texts[key] = text
                elif item.isfile() and file == "segments":
                    segments = [x.split() for x in tar.extractfile(item).read().decode().splitlines()]
        print(len(sounds), "recordings,", len(segments), "sentences")
        # Spread over all speakers, with both languages in the sentence, 3 to 20 seconds.
        good = [s for s in segments if 3 <= float(s[3]) - float(s[2]) <= 20 and len(re.findall(r"[A-Za-z]{3,}", texts[s[0]])) >= 2 and re.search(r"[\u0900-\u097f]", texts[s[0]])]
        open_ = {}
        for s in good[::max(1, len(good) // count)][:count]:
            if s[1] not in open_: open_[s[1]] = soundfile.read(io.BytesIO(sounds[s[1]]), dtype="float32")
            audio, rate = open_[s[1]]; assert rate == 16000, rate
            keep(texts[s[0]], audio[int(float(s[2]) * rate):int(float(s[3]) * rate)])
    json.dump(said, open(f"{root}/{name}/said.json", "w", encoding="utf-8"))
    print(name, len(said), "clips")

def tokens(text):
    text = unicodedata.normalize("NFC", text.lower()).replace("’", "'").replace("\u093c", "")
    return "".join(c if c == "'" or unicodedata.category(c)[0] in "LMN" else " " for c in text).replace("'", "").split()
def wrong(a, b):
    row = list(range(len(b) + 1))
    for i, x in enumerate(a, 1):
        last, row[0] = row[0], i
        for j, y in enumerate(b, 1): last, row[j] = row[j], min(row[j] + 1, row[j - 1] + 1, last + (x != y))
    return row[-1]
def score(name):
    folder = f"{root}/{name}"; load = lambda f: json.load(open(f"{folder}/{f}", encoding="utf-8"))
    said = load("said.json"); latin_said = load("said-letters.json"); answers = {}; latin = {}
    for f in sorted(os.listdir(folder)):
        if f.endswith(".json") and not f.startswith("said"): got = load(f); answers[f[:-5]] = got["text"]; latin[f[:-5]] = got["letters"]
    for engine, heard in answers.items():
        rate = lambda a, b: 100 * sum(wrong(tokens(x), tokens(y)) for x, y in zip(a, b)) / sum(len(tokens(x)) for x in a)
        line = f"RESULT {name} {engine}: wrong words {rate(said, heard):.1f} in 100; with everything in English letters {rate(latin_said, latin[engine]):.1f}"
        if name == "hinglish":
            total = kept = after = 0
            for s, h, l in zip(said, heard, latin[engine]):
                h, l = tokens(h), tokens(l)
                for w in re.findall(r"[a-z]{3,}", s.lower()): total += 1; kept += w in h; after += w in l
            line += f"; of {total} English words, {100*kept/total:.0f}% came out in English letters, {100*after/total:.0f}% after FlowVoice's own conversion"
        print(line)
    # Engines write numbers as words or digits, so also score only the sentences where nobody used one.
    number = re.compile(r"\d|\b(?:one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|\w+teen|twenty|thirty|forty|fifty|sixty|seventy|eighty|ninety|hundred|thousand|million|first|second|third|percent)\b|[\u0966-\u096f]|(?<![\u0900-\u097f])(?:दो|तीन|चार|पाँच|पांच|छह|सात|आठ|नौ|दस|बीस|सौ|हज़ार|हजार|लाख|प्रतिशत)(?![\u0900-\u097f])", re.I)
    plain = [i for i in range(len(said)) if not any(number.search(x[i]) for x in [said, *answers.values()])]
    for engine, heard in answers.items():
        rate = lambda a, b: 100 * sum(wrong(tokens(a[i]), tokens(b[i])) for i in plain) / sum(len(tokens(a[i])) for i in plain)
        print(f"RESULT {name} {engine}, {len(plain)} sentences without numbers: wrong words {rate(said, heard):.1f} in 100; in English letters {rate(latin_said, latin[engine]):.1f}; empty answers {sum(not x.strip() for x in heard)}")
    for i in range(0, len(said), max(1, len(said) // 8)):
        print(f"\n{i} said      {said[i]}")
        for engine, heard in answers.items(): print(f"   {engine:12} {heard[i]}")

os.makedirs(root, exist_ok=True)
{"clips": lambda a: clips(a[0], int(a[1])), "score": lambda a: score(a[0])}[sys.argv[1]](sys.argv[2:])
