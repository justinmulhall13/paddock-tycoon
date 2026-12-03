--!strict
-- Line of sight for the gameplay prompts, measured from the body instead of the camera (the rule
-- and why: Controllers/PromptSightRule). Every prompt tagged "PromptSight" (the garage displays'
-- Drive / Ride / Fly, Services/Garage; the Team Office kiosk, Build/Facility; the plaza's Daily
-- Reward kiosk, UI/Rewards) has RequiresLineOfSight off, and this client hides one, by setting its
-- MaxActivationDistance to 0, while a floor, wall or glass wall the character would bump into
-- stands between the character and it. Its own reach comes back as soon as the line is clear.
-- Enabled is left to the systems that own it (GarageGate, Tablet, Rewards), and nothing else on
-- this client reads or writes these prompts' reach (the drive chooser counts the server's).
--
-- The rays: RespectCanCollide in the character's collision group (a part the character walks
-- through, a car barrier, a light or a sign plate that does not collide, never hides a prompt),
-- leaving out the character, workspace.Vehicles, the prompt's own part and, for a garage display,
-- every display on that plot.
--
-- The team fence takes no rays (its parts are car barriers, its walker wall takes no queries), so
-- a prompt on a plot (an ancestor with the plot's Origin) also hides at once while the waist is
-- outside that plot's fence: the owned land (derived.land) on the player's own plot, the whole
-- estate on another (its promenade side is the same line at every land level).
--
-- API: PromptSight.init()
local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Land = require(Shared.Config.Land)
local State = require(script.Parent.Parent.State)
local Rule = require(script.Parent.PromptSightRule)

local PromptSight = {}

type Entry = { reach: number, shown: boolean?, misses: number }

local player = Players.LocalPlayer
local entries: { [ProximityPrompt]: Entry } = {}
local params = RaycastParams.new()
params.FilterType = Enum.RaycastFilterType.Exclude
params.RespectCanCollide = true

local function add(inst: Instance)
	if inst:IsA("ProximityPrompt") and not entries[inst] then
		entries[inst] = { reach = inst.MaxActivationDistance, shown = nil, misses = 0 }
	end
end

local function remove(inst: Instance)
	if inst:IsA("ProximityPrompt") then
		local e = entries[inst]
		entries[inst] = nil
		if e and inst.Parent then
			-- untagged while it still stands: give it its reach back
			inst.MaxActivationDistance = e.reach
		end
	end
end

-- The part a prompt hangs off (its own, or its attachment's) and where the prompt stands.
local function hostOf(prompt: ProximityPrompt): (BasePart?, Vector3?)
	local p = prompt.Parent
	if p and p:IsA("Attachment") then
		local part = p.Parent
		return if part and part:IsA("BasePart") then part else nil, p.WorldPosition
	elseif p and p:IsA("BasePart") then
		return p, p.Position
	end
	return nil, nil
end

-- The plot a prompt stands on (the nearest ancestor carrying the plot's Origin), or nil.
local function plotOf(prompt: ProximityPrompt): (Instance?, CFrame?)
	local p = prompt.Parent
	while p and p ~= workspace do
		local origin = p:GetAttribute("Origin")
		if typeof(origin) == "CFrame" then
			return p, origin
		end
		p = p.Parent
	end
	return nil, nil
end

-- Whether the waist is inside the team fence of the plot the prompt stands on (true off a plot).
local function insideFence(prompt: ProximityPrompt, root: BasePart): boolean
	local plot, origin = plotOf(prompt)
	if not plot or not origin then
		return true
	end
	local level = Land.MAX_LEVEL
	local idx = player:GetAttribute("PlotIndex")
	local derived = State.get("derived")
	if idx ~= nil and plot:GetAttribute("Index") == idx and type(derived) == "table" and type(derived.land) == "number" then
		level = derived.land
	end
	local l = origin:PointToObjectSpace(root.Position)
	return Rule.insideFence(Land.rect(level), l.X, l.Z)
end

local function apply(prompt: ProximityPrompt, e: Entry, shown: boolean, misses: number)
	e.shown, e.misses = shown, misses
	local reach = Rule.reach(e.reach, shown)
	if prompt.MaxActivationDistance ~= reach then
		prompt.MaxActivationDistance = reach
	end
end

local function check(prompt: ProximityPrompt, e: Entry, char: Model, origins: { Vector3 }, root: BasePart)
	local part, at = hostOf(prompt)
	if not at then
		return
	end
	if not Rule.watch((at - root.Position).Magnitude, e.reach) then
		return
	end
	if not insideFence(prompt, root) then
		-- through the fence: hidden at once, no rays
		apply(prompt, e, false, Rule.HIDE_AFTER)
		return
	end
	local ignore: { Instance } = { char }
	local vehicles = workspace:FindFirstChild("Vehicles")
	if vehicles then
		table.insert(ignore, vehicles)
	end
	if part then
		table.insert(ignore, part)
		local model = part.Parent
		-- a garage display: every display on the plot (its folder) stays out of the way
		if model and model:IsA("Model") and model:GetAttribute("VehicleId") ~= nil and model.Parent then
			table.insert(ignore, model.Parent)
		end
	end
	params.FilterDescendantsInstances = ignore
	params.CollisionGroup = root.CollisionGroup
	local target: Vector3 = at
	local clear = Rule.visible(origins, target, function(from: Vector3, to: Vector3): boolean
		return workspace:Raycast(from, to - from, params) ~= nil
	end)
	local shown, misses = Rule.step(e.shown, e.misses, clear)
	apply(prompt, e, shown, misses)
end

local function poll()
	local char = player.Character
	local root = char and char:FindFirstChild("HumanoidRootPart")
	if not (char and root and root:IsA("BasePart")) then
		return
	end
	local origins: { Vector3 } = {}
	local head = char:FindFirstChild("Head")
	if head and head:IsA("BasePart") then
		table.insert(origins, head.Position)
	end
	table.insert(origins, root.Position)
	for prompt, e in entries do
		if prompt.Parent and prompt.Enabled then
			check(prompt, e, char, origins, root)
		end
	end
end

function PromptSight.init()
	CollectionService:GetInstanceAddedSignal(Rule.TAG):Connect(add)
	CollectionService:GetInstanceRemovedSignal(Rule.TAG):Connect(remove)
	for _, inst in CollectionService:GetTagged(Rule.TAG) do
		add(inst)
	end
	task.spawn(function()
		while true do
			task.wait(Rule.POLL)
			-- protected: one bad prompt must not stop the loop (prompts would stay as they are)
			local ok, err = pcall(poll)
			if not ok then
				warn("[PromptSight] " .. tostring(err))
			end
		end
	end)
end

return PromptSight
