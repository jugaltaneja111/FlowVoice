#!/usr/bin/env python3
"""The iPhone app's backup rows live in the app itself, which Linux cannot build, so Cases has a copy of them. This fails when the two differ."""
import re, sys
def rows(path):
    found = {}
    for name, body in re.findall(r"struct (\w+Row|VoiceArchive): Codable \{\n(.*?)\n\}", open(path, encoding="utf-8").read(), re.S):
        found[name] = re.findall(r"^    let (\w+: [^\n]+?)\s*$", body, re.M)
    return found
app, copy = rows("FlowVoice/Models/DataSafetyView.swift"), rows("Android/Cases/Sources/cases/main.swift")
wrong = [name for name in {*app, *copy} if app.get(name) != copy.get(name)]
for name in wrong: print(name, "\n  app ", app.get(name), "\n  copy", copy.get(name))
if wrong or len(app) != 9: sys.exit(f"The backup rows differ: {wrong}, {len(app)} found")
print("The backup rows are the same as the iPhone app's")
