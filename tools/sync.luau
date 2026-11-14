-- Paste once into Studio via the MCP execute_luau tool; then call _G.sync() to pull build/bundle.json
-- from `python3 -m http.server 34999 --bind 127.0.0.1` running in the repo root.
_G.sync = function()
	local Http = game:GetService("HttpService")
	local bundle = Http:JSONDecode(Http:GetAsync("http://127.0.0.1:34999/build/bundle.json?t=" .. os.clock()))
	local function resolve(path: string, leafClass: string?)
		local parts = string.split(path, "/")
		local node: Instance = game:GetService(parts[1])
		for i = 2, #parts do
			local child = node:FindFirstChild(parts[i])
			local want = if i == #parts and leafClass then leafClass else nil
			if child and want and child.ClassName ~= want then
				-- class changed (e.g. folder became an init module): replace, keep children
				local repl = Instance.new(want)
				repl.Name = child.Name
				for _, c in child:GetChildren() do c.Parent = repl end
				child:Destroy()
				repl.Parent = node
				child = repl
			end
			if not child then
				child = Instance.new(want or "Folder")
				child.Name = parts[i]
				child.Parent = node
			end
			node = child
		end
		return node
	end
	local keep, changed = {}, 0
	for _, it in bundle.items do
		local inst = resolve(it.path, it.class) :: any
		keep[inst] = true
		if inst:GetAttribute("SyncHash") ~= it.hash then
			inst.Source = it.source
			inst:SetAttribute("SyncHash", it.hash)
			changed += 1
		end
	end
	local removed = 0
	for _, root in bundle.roots do
		local r = resolve(root)
		keep[r] = true
		for _, d in r:GetDescendants() do
			if d:IsA("LuaSourceContainer") and not keep[d] then
				d:Destroy()
				removed += 1
			end
		end
	end
	return ("synced %d items, %d changed, %d removed"):format(#bundle.items, changed, removed)
end
return "sync ready"
