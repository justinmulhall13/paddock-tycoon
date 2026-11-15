-- Build workspace.World (and the sea + lighting) from freshly synced modules and report part
-- counts per section. Set _G.pwSea = false to skip the (slow) sea fill.
local SSS = game:GetService("ServerScriptService")
local Http = game:GetService("HttpService")
loadstring(Http:GetAsync("http://127.0.0.1:34999/tools/dev/fresh.luau"))()
local WorldHub = require(SSS.Server.Build.WorldHub)
local t = os.clock()
local m = WorldHub.build()
WorldHub.lighting()
-- selene: allow(global_usage)
local filled = if _G.pwSea ~= false then WorldHub.sea() else false

local function count(root: Instance): number
	local n = 0
	for _, d in root:GetDescendants() do
		if d:IsA("BasePart") then
			n += 1
		end
	end
	return n
end

local parts = {}
for _, child in m:GetChildren() do
	if child.Name == "Circuit" then
		for _, sec in child:GetChildren() do
			table.insert(parts, ("Circuit/%s %d"):format(sec.Name, count(sec)))
		end
	elseif child:IsA("Model") then
		table.insert(parts, ("%s %d"):format(child.Name, count(child)))
	end
end
return ("world: %d parts, %.2fs, sea filled: %s\n%s"):format(count(m), os.clock() - t, tostring(filled), table.concat(parts, "\n"))
