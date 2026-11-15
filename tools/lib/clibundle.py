#!/usr/bin/env python3
"""Bundle a test script plus every shared module it string-requires (recursively) into one file
that runs under the plain luau CLI with the rbxshim Vector3/CFrame as upvalues.
usage: clibundle.py <repo> <test.luau> <out.luau>
In the test, require shared modules as REQ("src/shared/Track/CircuitPath")."""
import os, re, sys
repo, test, out = sys.argv[1:4]
mods = {}
def norm(p):
    p = os.path.normpath(p)
    return p if p.endswith(".luau") else p + ".luau"
def transform(path, src):
    base = os.path.dirname(path)
    deps = []
    def rep(m):
        t = norm(os.path.join(base, m.group(1)))
        deps.append(t)
        return '__req("%s")' % os.path.relpath(t, repo)
    src = re.sub(r'require\("([^"]+)"\)', rep, src)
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
        load(d)
tsrc = open(test).read()
for m in re.finditer(r'REQ\("([^"]+)"\)', tsrc):
    load(norm(os.path.join(repo, m.group(1))))
tsrc = re.sub(r'REQ\("([^"]+)"\)', lambda m: '__req("%s")' % os.path.relpath(norm(os.path.join(repo, m.group(1))), repo), tsrc)
shim = open(os.path.join(repo, "tools/lib/rbxshim.luau")).read()
shim = re.sub(r'^export type', 'type', shim, flags=re.M).replace("--!strict", "")
with open(out, "w") as f:
    f.write("local Shim = (function()\n" + shim + "\nend)()\n")
    f.write("local Vector3 = Shim.Vector3\nlocal CFrame = Shim.CFrame\n")
    f.write("CFrame.identity = CFrame.identity or CFrame.new()\n")
    f.write("""do
	local mt = getmetatable(CFrame.new())
	local old = mt.__index
	mt.__index = function(t, k)
		if k == "ToOrientation" then
			return function(c) local lv = c.LookVector return 0, math.atan2(-lv.X, -lv.Z), 0 end
		end
		if type(old) == "function" then return old(t, k) end
		return old[k]
	end
end
""")
    f.write("local __mods = {}\nlocal __cache = {}\n")
    f.write("local function __req(name)\n  local c = __cache[name]\n  if c ~= nil then return c end\n  local fn = __mods[name]\n  if not fn then error('no module ' .. name) end\n  c = fn()\n  __cache[name] = c\n  return c\nend\n")
    for path, src in mods.items():
        f.write('__mods["%s"] = function()\n%s\nend\n' % (os.path.relpath(path, repo), src))
    f.write(tsrc)
