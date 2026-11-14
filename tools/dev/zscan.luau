-- Coplanar-face scan (z-fighting finder) over workspace.DevPreview.Plot_<pv.index>.Layers.
-- Flags pairs of block parts whose faces share a plane AND a facing direction AND overlap by
-- more than 0.02 studs. _G.zsLayers = { names } limits the scan; _G.zsDetail = "A x B" prints
-- sizes/positions for that kind.
-- _G.zsRoot = an instance scans that whole tree instead (world frame).
local pv = _G.pv or { index = 2 }
local L, o
if _G.zsRoot then
	L = { GetChildren = function() return { _G.zsRoot } end, FindFirstChild = function() return _G.zsRoot end }
	o = CFrame.identity
else
	L = workspace.DevPreview["Plot_" .. pv.index].Layers
	local World = require(game:GetService("ReplicatedStorage").Shared.Config.World)
	local spot = World.Plots[pv.index]
	o = CFrame.new(spot.x, 0, spot.z) * CFrame.Angles(0, math.rad(spot.yaw), 0)
end
local buckets = {}
local function r2(x)
	return math.floor(x * 50 + 0.5)
end
local layers = {}
if _G.zsLayers then
	for _, n in _G.zsLayers do
		local l = L:FindFirstChild(n)
		if l then
			table.insert(layers, l)
		end
	end
else
	layers = L:GetChildren()
end
for _, layer in layers do
	for _, p in layer:GetDescendants() do
		if p:IsA("Part") and p.Shape == Enum.PartType.Block and p.Transparency < 0.75 then
			local cf, s = p.CFrame, p.Size
			local axes = { cf.RightVector, cf.UpVector, -cf.LookVector }
			local half = { s.X / 2, s.Y / 2, s.Z / 2 }
			for ai = 1, 3 do
				for _, sg in { 1, -1 } do
					local nrm = axes[ai] * sg
					local fc = cf.Position + nrm * half[ai]
					local key = r2(nrm.X) .. "," .. r2(nrm.Y) .. "," .. r2(nrm.Z) .. "," .. r2(nrm:Dot(fc))
					local b = buckets[key]
					if not b then
						b = {}
						buckets[key] = b
					end
					table.insert(b, { p = p, c = fc, n = nrm, o1 = axes[ai % 3 + 1], o2 = axes[(ai + 1) % 3 + 1], h1 = half[ai % 3 + 1], h2 = half[(ai + 1) % 3 + 1] })
				end
			end
		end
	end
	task.wait()
end
local agg, ex, detail = {}, {}, {}
for _, b in buckets do
	if #b > 1 and #b < 600 then
		for i = 1, #b do
			for j = i + 1, #b do
				local A, B = b[i], b[j]
				if A.p ~= B.p then
					local dv = B.c - A.c
					local ok = true
					for q, ax in { A.o1, A.o2 } do
						local ha = q == 1 and A.h1 or A.h2
						local hb = math.abs(B.o1:Dot(ax)) * B.h1 + math.abs(B.o2:Dot(ax)) * B.h2
						if math.abs(dv:Dot(ax)) >= ha + hb - 0.02 then
							ok = false
						end
					end
					if ok then
						local k = A.p.Parent.Name .. "/" .. A.p.Name .. " x " .. B.p.Parent.Name .. "/" .. B.p.Name
						agg[k] = (agg[k] or 0) + 1
						local l = o:PointToObjectSpace(A.c)
						if not ex[k] then
							ex[k] = ("(%.1f,%.1f,%.1f)"):format(l.X, l.Y, l.Z)
						end
						if _G.zsDetail == k and #detail < 6 then
							local n = o:VectorToObjectSpace(A.n)
							table.insert(detail, ("face n=(%.2f,%.2f,%.2f) at (%.2f,%.2f,%.2f) | A size %s | B size %s"):format(n.X, n.Y, n.Z, l.X, l.Y, l.Z, tostring(A.p.Size), tostring(B.p.Size)))
						end
					end
				end
			end
		end
	end
end
local out = {}
for k, c in agg do
	table.insert(out, c .. "  " .. k .. " @" .. ex[k])
end
table.sort(out)
return #out .. " kinds\n" .. table.concat(out, "\n") .. (if #detail > 0 then "\n--\n" .. table.concat(detail, "\n") else "")
