#!/usr/bin/env python3
"""Render every track tier (expanded by Tracks.expand via luau) to SVG + PNG for review.
Usage: python3 tools/plot_tracks.py <outdir>"""
import subprocess, sys, os, math
out = sys.argv[1]
os.makedirs(out, exist_ok=True)
lines = subprocess.run(["luau", "tools/dump_tracks.luau"], capture_output=True, text=True, check=True).stdout.splitlines()
tracks = []
for l in lines:
    f = l.split()
    if f[0] == "TRACK": tracks.append({"name": f[1], "w": float(f[2]), "V": [], "P": []})
    elif f[0] == "V": tracks[-1]["V"].append((float(f[1]), float(f[2]), float(f[3])))
    elif f[0] == "P": tracks[-1]["P"].append((float(f[1]), float(f[2])))
S = 1.0
for t in tracks:
    tx = lambda p: ((p[0] + 320) * S + 10, (p[1] + 250) * S + 10)
    poly = " ".join("%.1f,%.1f" % tx(p) for p in t["P"])
    vs = "".join('<circle cx="%.1f" cy="%.1f" r="2.5" fill="red"/><text x="%.1f" y="%.1f" font-size="10" fill="#fff">%d</text>' % (*tx(v), tx(v)[0] + 3, tx(v)[1] - 3, i + 1) for i, v in enumerate(t["V"]))
    w = t["w"]
    length = sum(math.dist(t["P"][i], t["P"][(i + 1) % len(t["P"])]) for i in range(len(t["P"])))
    svg = f'''<svg xmlns="http://www.w3.org/2000/svg" width="660" height="560" viewBox="0 0 660 560">
<rect width="100%" height="100%" fill="#222"/><rect x="10" y="10" width="640" height="500" fill="#5a8f45"/>
<rect x="10" y="10" width="640" height="88" fill="#aaa"/>
<rect x="24" y="24" width="612" height="472" fill="none" stroke="#fff" stroke-dasharray="4 4"/>
<polygon points="{poly}" fill="none" stroke="#9cc28a" stroke-width="{(w+28)*S}" stroke-linejoin="round"/>
<polygon points="{poly}" fill="none" stroke="#333" stroke-width="{w*S}" stroke-linejoin="round"/>
<polygon points="{poly}" fill="none" stroke="#ff0" stroke-width="0.8"/>
<line x1="{tx((0,-125-w/2))[0]}" y1="{tx((0,-125-w/2))[1]}" x2="{tx((0,-125+w/2))[0]}" y2="{tx((0,-125+w/2))[1]}" stroke="#fff" stroke-width="3"/>
{vs}<text x="12" y="545" font-size="15" fill="#fff">{t["name"]} w{w:.0f} len {length:.0f}</text></svg>'''
    fn = os.path.join(out, t["name"] + ".svg")
    open(fn, "w").write(svg)
    subprocess.run(["qlmanage", "-t", "-s", "700", "-o", out, fn], capture_output=True)
print("ok")
