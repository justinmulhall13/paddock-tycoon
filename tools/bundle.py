#!/usr/bin/env python3
"""Bundle src/ into build/bundle.json for the Studio-side sync snippet (tools/sync.luau).
Follows Rojo conventions: *.server.luau -> Script, *.client.luau -> LocalScript,
other *.luau -> ModuleScript, init.luau makes its folder a ModuleScript."""
import json, os, hashlib
ROOTS = [("src/shared", "ReplicatedStorage/Shared"), ("src/server", "ServerScriptService/Server"),
         ("src/client", "StarterPlayer/StarterPlayerScripts/Client")]
items = []
for src, dest in ROOTS:
    for dirpath, dirnames, filenames in os.walk(src):
        dirnames.sort()
        rel = os.path.relpath(dirpath, src)
        base = dest if rel == "." else dest + "/" + rel.replace(os.sep, "/")
        for f in sorted(filenames):
            if not f.endswith(".luau"):
                continue
            stem = f[:-5]
            cls = "ModuleScript"
            if stem.endswith(".server"):
                stem, cls = stem[:-7], "Script"
            elif stem.endswith(".client"):
                stem, cls = stem[:-7], "LocalScript"
            path = base if stem == "init" else base + "/" + stem
            source = open(os.path.join(dirpath, f)).read()
            items.append({"path": path, "class": cls, "source": source,
                          "hash": hashlib.sha1(source.encode()).hexdigest()[:12]})
os.makedirs("build", exist_ok=True)
json.dump({"roots": [d for _, d in ROOTS], "items": items}, open("build/bundle.json", "w"))
print(f"bundled {len(items)} scripts")
