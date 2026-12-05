-- Run in Studio's Edit datamodel (MCP execute_luau) after File > Import Roblox Model of
-- build/SyncBundle.rbxmx (`rojo build build/syncbundle.project.json`): copies every script from the
-- imported SyncBundle folder into the live tree, removes live scripts the bundle no longer has,
-- then deletes the bundle. The fallback for when the Assistant HTTP allowlist blocks tools/sync.luau.
local bundle = workspace:FindFirstChild("SyncBundle", true) or game:FindFirstChild("SyncBundle", true)
assert(bundle, "SyncBundle not found: import build/SyncBundle.rbxmx first")
local roots = {
	Shared = game:GetService("ReplicatedStorage"):FindFirstChild("Shared"),
	Server = game:GetService("ServerScriptService"):FindFirstChild("Server"),
	Client = game:GetService("StarterPlayer").StarterPlayerScripts:FindFirstChild("Client"),
}
local changed, added, removed = 0, 0, 0
local keep = {}
local function mirror(src: Instance, dst: Instance)
	keep[dst] = true
	for _, child in src:GetChildren() do
		local live = dst:FindFirstChild(child.Name)
		if live and live.ClassName ~= child.ClassName then
			local repl = Instance.new(child.ClassName)
			repl.Name = child.Name
			for _, c in live:GetChildren() do
				c.Parent = repl
			end
			live:Destroy()
			repl.Parent = dst
			live = repl
		end
		if not live then
			live = Instance.new(child.ClassName)
			live.Name = child.Name
			live.Parent = dst
			added += 1
		end
		if child:IsA("LuaSourceContainer") and (live :: any).Source ~= (child :: any).Source then
			(live :: any).Source = (child :: any).Source
			changed += 1
		end
		mirror(child, live :: Instance)
	end
end
for name, root in roots do
	local src = bundle:FindFirstChild(name)
	assert(src and root, "missing root " .. name)
	if src:IsA("LuaSourceContainer") and (root :: any).Source ~= (src :: any).Source then
		(root :: any).Source = (src :: any).Source
		changed += 1
	end
	mirror(src, root)
	for _, d in root:GetDescendants() do
		if d:IsA("LuaSourceContainer") and not keep[d] then
			d:Destroy()
			removed += 1
		end
	end
end
bundle:Destroy()
return ("applied: %d changed, %d added, %d removed"):format(changed, added, removed)
