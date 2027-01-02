#!/usr/bin/env python3
"""Compares every download of TinyASR that the app names with the file itself: its size and checksum, and the languages its makers offer it for."""
import json, os, re, sys, urllib.request
here = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../app/src/main/java/com/jugaltaneja/flowvoice/speech/")
store, tongues = (open(here + name, encoding="utf-8").read() for name in ("ModelStore.kt", "Tongues.kt"))
site, revision = re.search(r'TINY = "https://huggingface\.co/([\w/]+)/resolve/(\w+)/models/"', store).groups()
get = lambda url: json.load(urllib.request.urlopen(url, timeout=60))
real = {f["path"]: (f["size"], f["lfs"]["oid"]) for f in get(f"https://huggingface.co/api/models/{site}/tree/{revision}/models") if "lfs" in f}
offered = {}
for entry in get(f"https://huggingface.co/{site}/resolve/{revision}/models.json"):
    for code in entry["languages"]: offered.setdefault(re.split("[-_]", code)[0], entry["model"].split("/")[-1])
wrong, named = [], {}
for line in re.search(r'LIST = """(.*?)"""', tongues, re.S)[1].split("\n"):
    if not line.strip(): continue
    pack, size, sum_, names = line.strip().split("|")
    if real.get(f"models/{pack}.tzf.gz") != (int(size), sum_): wrong.append((pack, size, sum_, real.get(f"models/{pack}.tzf.gz")))
    for name in names.split(", "): named[name.split("=")[0]] = pack + ".tzf.gz"
for file, size, sum_ in re.findall(r'TINY \+ "([\w.]+)", (\d+), "(\w+)"', store):
    if real.get("models/" + file) != (int(size), sum_): wrong.append((file, size, sum_, real.get("models/" + file)))
helpers = {"tinylid", "tinypar", "silero"}
for code in (set(offered) | set(named)) - helpers:
    if offered.get(code) != named.get(code): wrong.append((code, "the app:", named.get(code), "its makers:", offered.get(code)))
print(f"{len(named)} languages, {len(set(named.values()))} downloads at {revision[:8]}, {len(wrong)} differ", *wrong, sep="\n")
sys.exit(bool(wrong) or len(named) < 70)
