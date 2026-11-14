-- Build workspace.World (and the sea + lighting) from freshly synced modules.
local SSS = game:GetService("ServerScriptService")
local Http = game:GetService("HttpService")
loadstring(Http:GetAsync("http://127.0.0.1:34999/tools/dev/fresh.luau"))()
local WorldHub = require(SSS.Server.Build.WorldHub)
local t = os.clock()
local m = WorldHub.build()
WorldHub.lighting()
local filled = if _G.pwSea ~= false then WorldHub.sea() else false
local n = 0
for _, d in m:GetDescendants() do
	if d:IsA("BasePart") then n += 1 end
end
return ("world: %d parts, %.2fs, sea filled: %s"):format(n, os.clock() - t, tostring(filled))
