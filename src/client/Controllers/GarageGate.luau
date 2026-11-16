--!strict
-- Parked vehicle prompts (server Services/Garage). Every display on every plot carries a
-- "Take to track" ProximityPrompt (tag "GarageDisplayPrompt") and a ClickDetector (tag
-- "GarageDisplayClick"), and they replicate to everyone. This client keeps them only on its own
-- displays (the display model's OwnerUserId) and turns them off while seated, so E and clicks stay
-- with the vehicle being driven. Everyone still sees the vehicles; the server checks the owner
-- again on every use.
--
-- The server never changes these two properties after building a display, so the local values
-- stick; a display streamed back in (or rebuilt) is a new instance and is gated as it arrives.
--
-- API: GarageGate.init()
local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")

local GarageGate = {}

local PROMPT_TAG = "GarageDisplayPrompt"
local CLICK_TAG = "GarageDisplayClick"
local CLICK_DISTANCE = 32 -- Services/Garage CLICK_DISTANCE

local player = Players.LocalPlayer

local function allowed(inst: Instance): boolean
	if player:GetAttribute("Vehicle") ~= nil then
		return false
	end
	local display = inst:FindFirstAncestorOfClass("Model")
	return display ~= nil and display:GetAttribute("OwnerUserId") == player.UserId
end

local function gatePrompt(inst: Instance)
	if inst:IsA("ProximityPrompt") then
		local on = allowed(inst)
		if inst.Enabled ~= on then
			inst.Enabled = on
		end
	end
end

local function gateClick(inst: Instance)
	if inst:IsA("ClickDetector") then
		local reach = if allowed(inst) then CLICK_DISTANCE else 0
		if inst.MaxActivationDistance ~= reach then
			inst.MaxActivationDistance = reach
		end
	end
end

local function gateAll()
	for _, inst in CollectionService:GetTagged(PROMPT_TAG) do
		gatePrompt(inst)
	end
	for _, inst in CollectionService:GetTagged(CLICK_TAG) do
		gateClick(inst)
	end
end

function GarageGate.init()
	CollectionService:GetInstanceAddedSignal(PROMPT_TAG):Connect(gatePrompt)
	CollectionService:GetInstanceAddedSignal(CLICK_TAG):Connect(gateClick)
	player:GetAttributeChangedSignal("Vehicle"):Connect(gateAll)
	gateAll()
end

return GarageGate
