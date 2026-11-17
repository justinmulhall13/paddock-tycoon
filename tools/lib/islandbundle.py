#!/usr/bin/env python3
"""Bundle an offline harness with the server modules it loads into one file that runs under the
plain luau CLI on the mocked Roblox runtime in tools/lib/rbxmock.luau (Instances, Enum, Color3,
a frame scheduler, a ModuleScript tree). Used by tools/measure_island.luau.

usage (repo root): python3 tools/lib/islandbundle.py <harness.luau> [out.luau]
  default out: build/<harness name>.luau (build/ is gitignored)

* In the harness, load modules with REQ("src/server/Island/Roads"); every module they require is
  bundled too.
* Every module gets `local script = __script("<repo path>")`, a mock ModuleScript in a mock tree
  that mirrors the repo folders, so `script.Parent:FindFirstChild(name)` and `require(module)` work
  (IslandBuild loads its builders that way: REQ them in the harness so they are in the tree).
* `require(script.Parent.A.B)` chains and `require(Shared.A.B)` resolve statically; string requires
  ("../Config/Island", "./RoadPath") resolve relative to the module's folder."""
import os, re, sys

here = os.path.dirname(os.path.abspath(__file__))
repo = os.path.dirname(os.path.dirname(here))
if len(sys.argv) < 2:
    sys.exit(__doc__)
test = sys.argv[1]
out = sys.argv[2] if len(sys.argv) > 2 else os.path.join(repo, "build", os.path.basename(test))
mods = {}
SHARED = os.path.join(repo, "src/shared")


def norm(p):
    p = os.path.normpath(p)
    return p if p.endswith(".luau") else p + ".luau"


def script_chain(path, chain):
    cur = path  # the module file itself
    for name in chain.split(".")[1:]:  # after "script"
        cur = os.path.dirname(cur) if name == "Parent" else os.path.join(cur, name)
    return norm(cur)


def transform(path, src):
    base = os.path.dirname(path)
    deps = []

    def rel(t):
        deps.append(t)
        return '__req("%s")' % os.path.relpath(t, repo)

    src = re.sub(r'require\("([^"]+)"\)', lambda m: rel(norm(os.path.join(base, m.group(1)))), src)
    src = re.sub(r'require\(Shared\.([A-Za-z_.]+)\)', lambda m: rel(norm(os.path.join(SHARED, *m.group(1).split(".")))), src)
    src = re.sub(r'require\((script(?:\.[A-Za-z_]+)+)\)', lambda m: rel(script_chain(path, m.group(1))), src)
    src = re.sub(r'^export type', 'type', src, flags=re.M)
    src = re.sub(r'^--!\w+', '', src, flags=re.M)
    return src, deps


def load(path):
    if path in mods:
        return
    mods[path] = None
    src, deps = transform(path, open(path).read())
    mods[path] = src
    for d in deps:
        if os.path.exists(d):
            load(d)
        else:
            print("islandbundle: missing dependency", os.path.relpath(d, repo), "from", os.path.relpath(path, repo), file=sys.stderr)


tsrc = open(test).read()
for m in re.finditer(r'REQ\("([^"]+)"\)', tsrc):
    load(norm(os.path.join(repo, m.group(1))))
tsrc = re.sub(r'REQ\("([^"]+)"\)', lambda m: '__req("%s")' % os.path.relpath(norm(os.path.join(repo, m.group(1))), repo), tsrc)
tsrc = re.sub(r'^--!\w+', '', tsrc, flags=re.M)
shim = open(os.path.join(here, "rbxshim.luau")).read()
shim = re.sub(r'^export type', 'type', shim, flags=re.M).replace("--!strict", "")
mock = open(os.path.join(here, "rbxmock.luau")).read().replace("--!nocheck", "")
os.makedirs(os.path.dirname(os.path.abspath(out)), exist_ok=True)
with open(out, "w") as f:
    f.write("local Shim = (function()\n" + shim + "\nend)()\n")
    f.write("local Vector3 = Shim.Vector3\nlocal CFrame = Shim.CFrame\n")
    f.write(mock + "\n")
    f.write("local __mods = {}\nlocal __cache = {}\n")
    f.write("local function __req(name)\n  local c = __cache[name]\n  if c ~= nil then return c end\n  local fn = __mods[name]\n  if not fn then error('no module ' .. name) end\n  c = fn()\n  __cache[name] = c\n  return c\nend\n")
    f.write("__reqHook.fn = __req\n")
    f.write("__scriptPaths({%s})\n" % ", ".join('"%s"' % os.path.relpath(p, repo) for p in mods))
    for path, src in mods.items():
        rp = os.path.relpath(path, repo)
        f.write('__mods["%s"] = function()\nlocal script = __script("%s")\n%s\nend\n' % (rp, rp, src))
    f.write(tsrc)
print("islandbundle: %d modules -> %s" % (len(mods), os.path.relpath(os.path.abspath(out), repo)))
