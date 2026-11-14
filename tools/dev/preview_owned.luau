-- Preview plot _G.pvIndex owning every item up to (and including) catalog item _G.pvUpTo.
local RS = game:GetService("ReplicatedStorage")
local Http = game:GetService("HttpService")
_G.sync()
local cat = RS.Shared.Config.Catalog:Clone()
cat.Parent = RS.Shared.Config
local C = require(cat)
cat:Destroy()
local owned = {}
for _, it in C.Items do
	if it.rebirth <= (_G.pvRebirths or 0) then
		owned[it.id] = true
	end
	if it.id == _G.pvUpTo then break end
end
_G.pv = { index = _G.pvIndex or 2, owned = owned, reset = _G.pvReset ~= false, rebirths = _G.pvRebirths or 0 }
return loadstring(Http:GetAsync("http://127.0.0.1:34999/tools/dev/preview_plot.luau"))()
