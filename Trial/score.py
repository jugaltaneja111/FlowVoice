# Trial only. score.py <language> <folder with said.json> <tsv>
import json, sys, unicodedata
said = json.load(open(sys.argv[2] + "/said.json")); heard = {}
for line in open(sys.argv[3], encoding="utf8"):
    file, _, text = line.rstrip("\n").split("\t", 2); heard[int(file.split(".")[0])] = text
def tok(t): return "".join(c if unicodedata.category(c)[0] in "LMN" else " " for c in unicodedata.normalize("NFC", t.lower()).replace("\u093c", "").replace("'", "")).split()
def wrong(a, b):
    row = list(range(len(b) + 1))
    for i, x in enumerate(a, 1):
        last, row[0] = row[0], i
        for j, y in enumerate(b, 1): last, row[j] = row[j], min(row[j] + 1, row[j - 1] + 1, last + (x != y))
    return row[-1]
n = sum(len(tok(x)) for x in said); w = sum(wrong(tok(x), tok(heard.get(i, ""))) for i, x in enumerate(said))
print(f"RESULT {sys.argv[1]}: {100*w/n:.1f} wrong words in 100, {len(said)} clips, empty {sum(not heard.get(i, '').strip() for i in range(len(said)))}")
for i in range(3): print("  said ", said[i][:140]); print("  heard", heard.get(i, "")[:140])
