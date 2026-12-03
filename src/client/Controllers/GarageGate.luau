--!strict
-- Parked vehicle prompts (server Services/Garage). Every display on every plot carries one
-- "Drive" / "Ride" / "Fly" ProximityPrompt (tag "GarageDisplayPrompt"; using it opens the drive
-- chooser, UI/DriveChoice) and a ClickDetector (tag "GarageDisplayClick"), and they replicate to
-- everyone. This client keeps them only on its own
-- displays (the display model's OwnerUserId) and turns them off while seated, so E and clicks stay
-- with the vehicle being driven. Everyone still sees the vehicles; the server checks the owner
-- again on every use.
--
-- E also puts the owner back on a bike they left parked (VehicleService's "Ride" prompt, named
-- "Reenter", on the bike's DriverSeat), and only one E prompt shows at a time. While that prompt
-- is on and in reach, a display's prompt stands down unless the character is DISPLAY_WINS studs
-- nearer the display than the bike (measured to each one's box): E straight after getting off
-- gets back on, and E at a display walked up to takes that vehicle out. The click is left alone.
-- Checked every RIDE_POLL seconds, and only while one of the owner's bikes stands parked.
--
-- The server never changes these two properties after building a display, so the local values
-- stick; a display streamed back in (or rebuilt) is a new instance and is gated as it arrives.
-- (Line of sight is Controllers/PromptSight's: it hides a display's prompt, through its
-- MaxActivationDistance, while a floor or wall stands between the character and it.)
--
-- API: GarageGate.init()
local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")

local GarageGate = {}

local PROMPT_TAG = "GarageDisplayPrompt"
local CLICK_TAG = "GarageDisplayClick"
local CLICK_DISTANCE = 32 -- Services/Garage CLICK_DISTANCE
local RIDE_PROMPT = "Reenter" -- Services/VehicleService: the prompt on a parked bike's DriverSeat
local DISPLAY_WINS = 1
local RIDE_POLL = 0.2

local player = Players.LocalPlayer

local rides: { [ProximityPrompt]: true } = {} -- Ride prompts on the owner's own vehicles
local yielding: { [ProximityPrompt]: true } = {} -- display prompts standing down for one of them

local function allowed(inst: Instance): boolean
	if player:GetAttribute("Vehicle") ~= nil then
		return false
	end
	local display = inst:FindFirstAncestorOfClass("Model")
	return display ~= nil and display:GetAttribute("OwnerUserId") == player.UserId
end

local function gatePrompt(inst: Instance)
	if inst:IsA("ProximityPrompt") then
		local on = allowed(inst) and not yielding[inst]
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

-- Distance from p to a part's box (0 inside it).
local function toBox(part: BasePart, p: Vector3): number
	local l = part.CFrame:PointToObjectSpace(p)
	local h = part.Size / 2
	return Vector3.new(math.max(math.abs(l.X) - h.X, 0), math.max(math.abs(l.Y) - h.Y, 0), math.max(math.abs(l.Z) - h.Z, 0)).Magnitude
end

-- How far the character is from the nearest of the owner's parked bikes whose Ride prompt is on
-- and in reach (to its chassis box), or nil when there is none.
local function nearestRide(at: Vector3): number?
	local best: number? = nil
	for pp in rides do
		local seat = pp.Parent
		local model = seat and seat.Parent
		if pp.Enabled and seat and seat:IsA("BasePart") and model and model:IsA("Model") and (seat.Position - at).Magnitude <= pp.MaxActivationDistance then
			local d = toBox(model.PrimaryPart or seat, at)
			if best == nil or d < best then
				best = d
			end
		end
	end
	return best
end

local function checkRides()
	local char = player.Character
	local root = char and char:FindFirstChild("HumanoidRootPart")
	local at = if root and root:IsA("BasePart") then root.Position else nil
	local ride = if at and player:GetAttribute("Vehicle") == nil then nearestRide(at) else nil
	for _, inst in CollectionService:GetTagged(PROMPT_TAG) do
		if inst:IsA("ProximityPrompt") then
			local stand = false
			local box = inst.Parent and inst.Parent.Parent -- the prompt hangs off an attachment on the box
			if at and ride and box and box:IsA("BasePart") then
				stand = toBox(box, at) + DISPLAY_WINS > ride
			end
			if (yielding[inst] == true) ~= stand then
				if stand then
					yielding[inst] = true
				else
					yielding[inst] = nil
				end
				gatePrompt(inst)
			end
		end
	end
end

local function watchRide(d: Instance)
	if d:IsA("ProximityPrompt") and d.Name == RIDE_PROMPT then
		local model = d.Parent and d.Parent.Parent
		if model and model:GetAttribute("OwnerUserId") == player.UserId then
			rides[d] = true
		end
	end
end

function GarageGate.init()
	CollectionService:GetInstanceAddedSignal(PROMPT_TAG):Connect(gatePrompt)
	CollectionService:GetInstanceAddedSignal(CLICK_TAG):Connect(gateClick)
	CollectionService:GetInstanceRemovedSignal(PROMPT_TAG):Connect(function(inst: Instance)
		if inst:IsA("ProximityPrompt") then
			yielding[inst] = nil
		end
	end)
	player:GetAttributeChangedSignal("Vehicle"):Connect(gateAll)
	gateAll()
	task.spawn(function()
		-- a timeout keeps the 5 s "Infinite yield" warning quiet while the server boots
		local folder = workspace:WaitForChild("Vehicles", math.huge) :: Instance
		for _, d in folder:GetDescendants() do
			watchRide(d)
		end
		folder.DescendantAdded:Connect(watchRide)
		folder.DescendantRemoving:Connect(function(d: Instance)
			if d:IsA("ProximityPrompt") then
				rides[d] = nil
			end
		end)
		while true do
			task.wait(RIDE_POLL)
			if next(rides) ~= nil or next(yielding) ~= nil then
				checkRides()
			end
		end
	end)
end

return GarageGate
