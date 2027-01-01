# Trial only. Real recordings from FLEURS (CC BY 4.0) and joined English and Hindi clips.
import hashlib, io, json, os, resource, tarfile, time, urllib.request
import numpy as np, soundfile, sherpa_onnx

repo = "csukuangfj2/sherpa-onnx-nemotron-3.5-asr-streaming-0.6b-1120ms-int8-2026-06-11"
rev = "cba1c96ca5ef0e8393b50584ae153a79145dc492"
parts = {"encoder.int8.onnx": "2fff2166acaa535bd969fb223c1f0783d71029f143cb298bc54c2afe85abf772",
         "decoder.int8.onnx": "19f9c98fc6d0a2c33a65a43b36fdb2e914c26c0aa9764be3aebc502a1e982fb0",
         "joiner.int8.onnx": "4101c7c679a0bc30483794b27a059e34e79232aa2068d78d51231a22c8b0d7ce",
         "tokens.txt": "729cc103155bafa785f9cd45746cd41cabe97eab7182fc04d594129587958f8a"}
os.makedirs("/tmp/model", exist_ok=True)
for name, want in parts.items():
    path = "/tmp/model/" + name
    urllib.request.urlretrieve(f"https://huggingface.co/{repo}/resolve/{rev}/{name}", path)
    got = hashlib.file_digest(open(path, "rb"), "sha256").hexdigest()
    print(name, os.path.getsize(path), "ok" if got == want else "WRONG HASH")
    assert got == want

def clips(config, n):
    base = f"https://huggingface.co/datasets/google/fleurs/resolve/main/data/{config}/"
    lines = urllib.request.urlopen(base + "dev.tsv").read().decode().splitlines()
    said = {c[1]: c[2] for c in (x.split("\t") for x in lines)}
    with tarfile.open(fileobj=urllib.request.urlopen(base + "audio/dev.tar.gz"), mode="r|gz") as tar:
        for item in tar:
            name = os.path.basename(item.name)
            if name not in said: continue
            audio, rate = soundfile.read(io.BytesIO(tar.extractfile(item).read()), dtype="float32")
            assert rate == 16000, rate
            yield said[name], audio
            n -= 1
            if n == 0: return

peak = lambda: resource.getrusage(resource.RUSAGE_SELF).ru_maxrss // 1024
start = time.time()
print("before loading, MB", peak())
engine = sherpa_onnx.OnlineRecognizer.from_transducer(
    encoder="/tmp/model/encoder.int8.onnx", decoder="/tmp/model/decoder.int8.onnx", joiner="/tmp/model/joiner.int8.onnx",
    tokens="/tmp/model/tokens.txt", num_threads=4, sample_rate=16000, feature_dim=80, decoding_method="greedy_search", provider="cpu")
print(f"RESULT load {time.time()-start:.1f} s, peak {peak()} MB")

def run(audio, language="auto"):
    s = engine.create_stream()
    s.set_option("language", language)
    began = time.time()
    s.accept_waveform(16000, np.concatenate([np.zeros(8000, "float32"), audio, np.zeros(32000, "float32")]))
    s.input_finished()
    while engine.is_ready(s): engine.decode_stream(s)
    return engine.get_result(s), (time.time() - began) / (len(audio) / 16000)

english, hindi = list(clips("en_us", 5)), list(clips("hi_in", 5))
for name, group in (("English", english), ("Hindi", hindi)):
    for want, audio in group:
        text, speed = run(audio)
        print(f"\n{name} {len(audio)/16000:.1f} s, {speed:.2f} of real time\n  said  {want}\n  heard {text}")
gap = np.zeros(8000, "float32")
for i in range(3):
    audio = np.concatenate([english[i][1], gap, hindi[i][1]])
    print("\nJoined English then Hindi\n  ", run(audio)[0])
print(f"\nRESULT peak {peak()} MB")
