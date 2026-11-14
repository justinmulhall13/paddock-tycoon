-- Builds plot _G.pv.index with owned set _G.pv.owned into workspace.DevPreview (edit mode).
local RS = game:GetService("ReplicatedStorage")
local SSS = game:GetService("ServerScriptService")
local Http = game:GetService("HttpService")
loadstring(Http:GetAsync("http://127.0.0.1:34999/tools/dev/fresh.luau"))()
local World = require(RS.Shared.Config.World)
local Teams = require(RS.Shared.Config.Teams)
local Build = SSS.Server.Build
local Builder = require(Build.Builder)
for _, m in Build:GetChildren() do
	if m:IsA("ModuleScript") and m.Name ~= "Builder" and m.Name ~= "Palette" and m.Name ~= "Placement" then
		require(m)
	end
end
local pv = _G.pv or { index = 2, owned = {} }
local folder = workspace:FindFirstChild("DevPreview") or Instance.new("Folder")
folder.Name = "DevPreview"
folder.Parent = workspace
local name = "Plot_" .. pv.index
if pv.reset and folder:FindFirstChild(name) then folder[name]:Destroy() end
local model = folder:FindFirstChild(name) or Instance.new("Model")
model.Name = name
model.Parent = folder
local spot = World.Plots[pv.index]
local plot = {
	index = pv.index,
	team = Teams.List[pv.index],
	origin = CFrame.new(spot.x, 0, spot.z) * CFrame.Angles(0, math.rad(spot.yaw), 0),
	model = model,
}
local t0 = os.clock()
local rebuilt = Builder.apply(plot, pv.owned, pv.rebirths or 0, false)
local parts = 0
for _, d in model:GetDescendants() do if d:IsA("BasePart") then parts += 1 end end
return ("rebuilt %s in %.2fs, %d parts"):format(table.concat(rebuilt, ","), os.clock() - t0, parts)
