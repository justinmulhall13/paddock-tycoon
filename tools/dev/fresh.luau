-- Dev harness (run via loadstring from execute_luau): sync, then swap the synced trees for clones
-- so require() returns fresh modules, and register collision groups.
_G.sync()
local RS = game:GetService("ReplicatedStorage")
local SSS = game:GetService("ServerScriptService")
for _, pair in { { RS, "Shared" }, { SSS, "Server" } } do
	local old = pair[1]:FindFirstChild(pair[2])
	local c = old:Clone()
	old:Destroy()
	c.Parent = pair[1]
end
require(SSS.Server.Services.Physics).init()
return "fresh"
