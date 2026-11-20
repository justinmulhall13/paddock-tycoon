--!strict
-- Wraps a prop the builders make into a breakable Model (Config/Breakables has the contract):
--   local b = Breakable.new(parent, "Bench", groundCF); bench(b, ...)
-- The model streams whole (Atomic), so a client always has every part of it at once.
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Breakables = require(Shared.Config.Breakables)

local Breakable = {}

function Breakable.new(parent: Instance, kind: string, pivot: CFrame): Model
	assert(Breakables.Kinds[kind], "unknown breakable kind " .. kind)
	local m = Instance.new("Model")
	m.Name = kind
	m.ModelStreamingMode = Enum.ModelStreamingMode.Atomic
	m.WorldPivot = pivot
	m:SetAttribute("Breakable", kind)
	CollectionService:AddTag(m, Breakables.TAG)
	m.Parent = parent
	return m
end

-- A single part as its own prop (the island's wild shrubs: no extra Model per shrub).
function Breakable.part(p: BasePart, kind: string)
	assert(Breakables.Kinds[kind], "unknown breakable kind " .. kind)
	p:SetAttribute("Breakable", kind)
	CollectionService:AddTag(p, Breakables.TAG)
end

function Breakable.stay(p: BasePart): BasePart
	p:SetAttribute("Stay", true)
	return p
end

function Breakable.pole(p: BasePart): BasePart
	p:SetAttribute("Pole", true)
	return p
end

-- `other` falls with `prop` (a string of bulbs between two yard poles).
function Breakable.link(prop: Instance, other: Instance)
	local v = Instance.new("ObjectValue")
	v.Name = "Linked"
	v.Value = other
	v.Parent = prop
end

return Breakable
