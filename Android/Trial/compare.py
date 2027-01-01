# Trial only. TinyASR and Nemotron 3.5 on the same real recordings: FLEURS (CC BY 4.0) and MUCS 2021 (OpenSLR 104, CC BY-SA 4.0).
# compare.py clips <english|hindi|hinglish> <count>   then   compare.py run <engine> <set>   then   compare.py score <set>
import ctypes, hashlib, io, json, os, re, resource, subprocess, sys, tarfile, time, unicodedata, urllib.request
import numpy as np, soundfile

root = "/tmp/clips"
def fetch(url, path):
    if not os.path.exists(path): urllib.request.urlretrieve(url, path)
    return path

def clips(name, count):
    os.makedirs(f"{root}/{name}", exist_ok=True)
    said = []
    def keep(text, audio):
        soundfile.write(f"{root}/{name}/{len(said)}.wav", audio, 16000, subtype="PCM_16"); said.append(text)
    if name != "hinglish":
        base = "https://huggingface.co/datasets/google/fleurs/resolve/main/data/" + {"english": "en_us", "hindi": "hi_in"}[name] + "/"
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
        path = fetch("https://www.openslr.org/resources/104/Hindi-English_test.tar.gz", "/tmp/mucs.tar.gz")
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
    json.dump(said, open(f"{root}/{name}/said.json", "w"))
    print(name, len(said), "clips")

def nemotron(known=False):
    import sherpa_onnx
    repo = "https://huggingface.co/csukuangfj2/sherpa-onnx-nemotron-3.5-asr-streaming-0.6b-1120ms-int8-2026-06-11/resolve/cba1c96ca5ef0e8393b50584ae153a79145dc492/"
    os.makedirs("/tmp/model", exist_ok=True)
    f = {n: fetch(repo + n, "/tmp/model/" + n) for n in ("encoder.int8.onnx", "decoder.int8.onnx", "joiner.int8.onnx", "tokens.txt")}
    began = time.time()
    engine = sherpa_onnx.OnlineRecognizer.from_transducer(encoder=f["encoder.int8.onnx"], decoder=f["decoder.int8.onnx"], joiner=f["joiner.int8.onnx"],
        tokens=f["tokens.txt"], num_threads=4, sample_rate=16000, feature_dim=80, decoding_method="greedy_search", provider="cpu")
    def once(audio, language):
        s = engine.create_stream(); s.set_option("language", language)
        s.accept_waveform(16000, np.concatenate([np.zeros(8000, "float32"), audio, np.zeros(32000, "float32")])); s.input_finished()
        while engine.is_ready(s): engine.decode_stream(s)
        return engine.get_result(s)
    def run(audio, truth):
        if known: return once(audio, {"en": "en-US", "hi": "hi-IN"}[truth])
        text = once(audio, "auto")
        return once(audio, "hi-IN") if re.search(r"[\u0600-\u06ff]", text) else text
    return run, time.time() - began

def tiny(mode, padded=False):
    lib = ctypes.CDLL("/tmp/libtinyasr.so")
    for name, kind in (("tinyasr_load_file", ctypes.c_void_p), ("tinyasr_file_new", ctypes.c_void_p), ("tinyasr_file_next", ctypes.c_char_p), ("tinylid_load", ctypes.c_void_p)):
        getattr(lib, name).restype = kind
    base = "https://huggingface.co/TelegramMessenger/TinyASR/resolve/main/models/"
    def model(n):
        import gzip
        data = open(fetch(base + n + ".gz", "/tmp/" + n + ".gz"), "rb").read(); raw = gzip.decompress(data)
        open("/tmp/" + n, "wb").write(raw)
        print("file", n, len(data), "packed", len(raw), "bytes, sha256", hashlib.sha256(raw).hexdigest(), "packed sha256", hashlib.sha256(data).hexdigest())
        return ("/tmp/" + n).encode(), raw
    vad, vad_bytes = model("silero_vad.onnx")
    err = ctypes.create_string_buffer(512)
    wanted = {"hi": "hi-mr-ur.tzf", "en": "en-ru-uk.tzf"}
    began = time.time(); loaded = {}
    for code in (["hi", "en"] if mode in ("auto", "true") else [mode]):
        m = lib.tinyasr_load_file(model(wanted[code])[0], vad, err, 512); assert m, err.value
        lib.tinyasr_set_threads(ctypes.c_void_p(m), 4); loaded[code] = ctypes.c_void_p(m)
    lid = None
    if mode == "auto":
        raw = model("tinylid.bin")[1]
        lid = ctypes.c_void_p(lib.tinylid_load(raw, ctypes.c_size_t(len(raw)))); lib.tinylid_set_vad(lid, vad_bytes, ctypes.c_size_t(len(vad_bytes)))
    spent = time.time() - began
    picked = []
    def detect(audio):
        out, p = ctypes.create_string_buffer(32), ctypes.c_float()
        got = lib.tinylid_detect(lid, audio.ctypes.data_as(ctypes.c_void_p), ctypes.c_size_t(len(audio)), b"en,hi", out, ctypes.c_size_t(32), ctypes.byref(p))
        return (out.value.decode() if got == 1 else "none", p.value)
    def run(audio, truth):
        if padded: audio = np.concatenate([np.zeros(8000, "float32"), audio, np.zeros(8000, "float32")])
        audio = np.ascontiguousarray(audio, dtype="float32")
        code = mode if mode in ("hi", "en") else truth
        if lid:
            code, p = detect(audio); early = detect(audio[:32000].copy()); picked.append((code, round(p, 2), early[0], round(early[1], 2)))
            code = "hi" if code == "none" else code
        f = ctypes.c_void_p(lib.tinyasr_file_new(loaded[code], code.encode(), 0, err, 512)); assert f.value, err.value
        lib.tinyasr_file_push(f, audio.ctypes.data_as(ctypes.c_void_p), ctypes.c_size_t(len(audio))); lib.tinyasr_file_finish(f)
        text = ""
        while True:
            got = lib.tinyasr_file_next(f)
            if got is None: break
            for w in json.loads(got): text += ("" if w.get("join") or not text else " ") + w["text"]
        lib.tinyasr_file_free(f)
        return text
    run.picked = picked
    return run, spent

def run(engine, name):
    said = json.load(open(f"{root}/{name}/said.json"))
    call, load = nemotron(engine == "nemotron-known") if engine.startswith("nemotron") else tiny(engine.split("-")[1], engine.endswith("padded"))
    base = resource.getrusage(resource.RUSAGE_SELF).ru_maxrss // 1024
    heard, sound, spent = [], 0, 0
    truth = {"english": "en", "hindi": "hi", "hinglish": "hi"}[name]
    for i in range(len(said)):
        audio, _ = soundfile.read(f"{root}/{name}/{i}.wav", dtype="float32")
        t = time.time(); heard.append(call(audio, truth)); spent += time.time() - t; sound += len(audio) / 16000
    json.dump(heard, open(f"{root}/{name}/{engine}.json", "w"))
    print(f"RESULT {name} {engine}: {len(said)} clips, {sound/60:.1f} min; load {load:.1f} s; {spent/sound:.3f} of real time; peak memory {resource.getrusage(resource.RUSAGE_SELF).ru_maxrss//1024} MB")
    if getattr(call, "picked", None):
        p = call.picked
        for at, what in ((0, "whole clip"), (2, "first 2 s")): print(f"RESULT {name} language from the {what}:", {k: sum(x[at] == k for x in p) for k in sorted({x[at] for x in p})})

def tokens(text):
    text = unicodedata.normalize("NFC", text.lower()).replace("’", "'").replace("\u093c", "")
    return "".join(c if c == "'" or unicodedata.category(c)[0] in "LMN" else " " for c in text).replace("'", "").split()
def wrong(a, b):
    row = list(range(len(b) + 1))
    for i, x in enumerate(a, 1):
        last, row[0] = row[0], i
        for j, y in enumerate(b, 1): last, row[j] = row[j], min(row[j] + 1, row[j - 1] + 1, last + (x != y))
    return row[-1]
def letters(lines):
    return subprocess.run(["/tmp/letters"], input="\n".join(x.replace("\n", " ") for x in lines), capture_output=True, text=True, check=True).stdout.splitlines()

def score(name):
    said = json.load(open(f"{root}/{name}/said.json")); latin_said = letters(said)
    answers = {f[:-5]: json.load(open(f"{root}/{name}/{f}")) for f in sorted(os.listdir(f"{root}/{name}")) if f.endswith(".json") and f != "said.json"}
    for engine, heard in answers.items():
        rate = lambda a, b: 100 * sum(wrong(tokens(x), tokens(y)) for x, y in zip(a, b)) / sum(len(tokens(x)) for x in a)
        line = f"RESULT {name} {engine}: wrong words {rate(said, heard):.1f} in 100; with everything in English letters {rate(latin_said, letters(heard)):.1f}"
        if name == "hinglish":
            total = kept = after = 0
            for s, h, l in zip(said, heard, letters(heard)):
                h, l = tokens(h), tokens(l)
                for w in re.findall(r"[a-z]{3,}", s.lower()): total += 1; kept += w in h; after += w in l
            line += f"; of {total} English words, {100*kept/total:.0f}% came out in English letters, {100*after/total:.0f}% after FlowVoice's own conversion"
        print(line)
    # Engines write numbers as words or digits, so also score only the sentences where nobody used one.
    number = re.compile(r"\d|\b(?:one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|\w+teen|twenty|thirty|forty|fifty|sixty|seventy|eighty|ninety|hundred|thousand|million|first|second|third|percent)\b|[\u0966-\u096f]|(?<![\u0900-\u097f])(?:दो|तीन|चार|पाँच|पांच|छह|सात|आठ|नौ|दस|बीस|सौ|हज़ार|हजार|लाख|प्रतिशत)(?![\u0900-\u097f])", re.I)
    plain = [i for i in range(len(said)) if not any(number.search(x[i]) for x in [said, *answers.values()])]
    for engine, heard in answers.items():
        rate = lambda a, b: 100 * sum(wrong(tokens(a[i]), tokens(b[i])) for i in plain) / sum(len(tokens(a[i])) for i in plain)
        print(f"RESULT {name} {engine}, {len(plain)} sentences without numbers: wrong words {rate(said, heard):.1f} in 100; in English letters {rate(latin_said, letters(heard)):.1f}; empty answers {sum(not x.strip() for x in heard)}")
    for i in range(0, len(said), max(1, len(said) // 8)):
        print(f"\n{i} said      {said[i]}")
        for engine, heard in answers.items(): print(f"   {engine:12} {heard[i]}")

os.makedirs(root, exist_ok=True)
{"clips": lambda a: clips(a[0], int(a[1])), "run": lambda a: run(*a), "score": lambda a: score(a[0])}[sys.argv[1]](sys.argv[2:])
