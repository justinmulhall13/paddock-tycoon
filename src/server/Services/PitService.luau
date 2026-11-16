--!strict
-- Pit crews and the jack for Grand Prix pit stops. One crew per team works the box in front of its
-- garage on the circuit's pit lane (Shared/Track/PitLane), for whichever of the team's cars stops
-- there; RaceService decides when. Every client draws and animates the crews itself
-- (Client/Controllers/PitCrew) from one Configuration per team under ReplicatedStorage.PitStops:
--   Bay      garage number (Teams.List order)
--   State    "Idle" (in the garage) | "Ready" (out at the box, waiting for the car) | "Service"
--   Seq      bumped on every change (clients restart their timeline)
--   At       server time of the change (Service: the moment the car stopped)
--   Time     Service: seconds from the stop to the release (Tyres.STOP_TIME)
--   Car      CFrame of the car: on the ground under its centre, facing the way out
--   Vehicle  Vehicles id (the crew read its wheel layout from the vehicle template)
--   Owner    the driver's UserId, 0 for an AI rival
--   Ghost    an AI rival's race id, "" for a player
-- A bay serves one car at a time: the first car to claim it holds it until done(). A player's real
-- car is lifted on the jack here (anchored by the server for the lift, then handed back to its
-- driver); an AI rival's ghost car is lifted by each client (PitCrew.ghostLift).
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Teams = require(Shared.Config.Teams)
local Tyres = require(Shared.Config.Tyres)
local PitLane = require(Shared.Track.PitLane)
local VehicleService = require(script.Parent.VehicleService)

local PitService = {}

PitService.FOLDER = "PitStops"

export type Stop = {
	vehicle: string,
	car: CFrame,
	owner: number,
	ghost: string,
}

type Bay = {
	config: Configuration,
	holder: string?, -- race car id holding the crew (Ready or Service)
	state: string,
	seq: number,
}

type Lift = {
	token: number,
	base: CFrame?,
}

local bays: { [string]: Bay } = {}
local lifts: { [Model]: Lift } = {}
local liftToken = 0

local function now(): number
	return workspace:GetServerTimeNow()
end

local function publish(bay: Bay, state: string, stop: Stop?, duration: number?)
	bay.state = state
	bay.seq += 1
	local c = bay.config
	c:SetAttribute("State", state)
	c:SetAttribute("At", now())
	c:SetAttribute("Time", duration or 0)
	if stop then
		c:SetAttribute("Car", stop.car)
		c:SetAttribute("Vehicle", stop.vehicle)
		c:SetAttribute("Owner", stop.owner)
		c:SetAttribute("Ghost", stop.ghost)
	end
	c:SetAttribute("Seq", bay.seq)
end

function PitService.init()
	local old = ReplicatedStorage:FindFirstChild(PitService.FOLDER)
	if old then
		old:Destroy()
	end
	local folder = Instance.new("Folder")
	folder.Name = PitService.FOLDER
	for _, team in Teams.List do
		local info = PitLane.bay(team.id)
		local c = Instance.new("Configuration")
		c.Name = team.id
		c:SetAttribute("Bay", if info then info.index else 0)
		c:SetAttribute("State", "Idle")
		c:SetAttribute("Seq", 0)
		c:SetAttribute("At", 0)
		c:SetAttribute("Time", 0)
		c:SetAttribute("Car", if info then info.box else CFrame.identity)
		c:SetAttribute("Vehicle", "")
		c:SetAttribute("Owner", 0)
		c:SetAttribute("Ghost", "")
		c.Parent = folder
		bays[team.id] = { config = c, holder = nil, state = "Idle", seq = 0 }
	end
	folder.Parent = ReplicatedStorage
end

-- The race car id holding a team's crew, if any.
function PitService.holder(team: string): string?
	local bay = bays[team]
	return if bay then bay.holder else nil
end

-- Busy with another car (out waiting for it, or working on it).
function PitService.busy(team: string, key: string): boolean
	local bay = bays[team]
	return bay ~= nil and bay.holder ~= nil and bay.holder ~= key
end

-- A car is on its way in: the crew come out to the box and wait. False when the crew are busy.
function PitService.ready(team: string, key: string, stop: Stop): boolean
	local bay = bays[team]
	if not bay or (bay.holder ~= nil and bay.holder ~= key) then
		return false
	end
	if bay.holder == key and bay.state ~= "Idle" then
		return true
	end
	bay.holder = key
	publish(bay, "Ready", stop, nil)
	return true
end

-- The car went by without stopping: the crew go back in.
function PitService.unready(team: string, key: string)
	local bay = bays[team]
	if bay and bay.holder == key and bay.state == "Ready" then
		bay.holder = nil
		publish(bay, "Idle", nil, nil)
	end
end

-- The car has stopped in its box: the crew go to work. False when they are busy with another car.
function PitService.begin(team: string, key: string, stop: Stop): boolean
	local bay = bays[team]
	if not bay or (bay.holder ~= nil and bay.holder ~= key) then
		return false
	end
	bay.holder = key
	publish(bay, "Service", stop, Tyres.STOP_TIME)
	return true
end

-- Released (or the stop was abandoned): the crew go back into the garage.
function PitService.done(team: string, key: string)
	local bay = bays[team]
	if bay and bay.holder == key then
		bay.holder = nil
		publish(bay, "Idle", nil, nil)
	end
end

-- Race over: every crew back in its garage.
function PitService.reset()
	for _, bay in bays do
		if bay.holder ~= nil or bay.state ~= "Idle" then
			bay.holder = nil
			publish(bay, "Idle", nil, nil)
		end
	end
end

------------------------------------------------------------------------------------------------
-- The jack (players' real cars)

-- Puts a lifted car back down and, if its driver is still in it, back under their control.
local function lower(model: Model, player: Player, lift: Lift)
	local chassis = model.PrimaryPart
	local base = lift.base
	if not chassis or not chassis.Parent or not base then
		return
	end
	if not chassis.Anchored then
		return -- someone else (re-entry) already handed it back: never move a driven car from here
	end
	model:PivotTo(base)
	chassis.AssemblyLinearVelocity = Vector3.zero
	chassis.AssemblyAngularVelocity = Vector3.zero
	if player.Parent and VehicleService.occupied(player) and VehicleService.active(player) == model then
		chassis.Anchored = false
		pcall(function()
			chassis:SetNetworkOwner(player)
		end)
	end
end

-- Runs the jack for a player's car whose stop began at server time `startAt`: up between
-- Tyres.JACK_UP, down between Tyres.JACK_DOWN. The car is anchored only while it is off the
-- ground (the server owns it then), so the driver's client never fights the lift.
function PitService.jack(model: Model, player: Player, startAt: number, height: number)
	PitService.cancelJack(model, player)
	liftToken += 1
	local lift: Lift = { token = liftToken, base = nil }
	lifts[model] = lift
	task.spawn(function()
		local function alive(): boolean
			return lifts[model] == lift and model.Parent ~= nil and model.PrimaryPart ~= nil
		end
		while alive() and now() - startAt < Tyres.JACK_UP[1] do
			task.wait(0.03)
		end
		local chassis = model.PrimaryPart
		if not alive() or not chassis or chassis.Anchored then
			-- gone, cancelled, or already parked by someone else (the driver got out): leave it be
			if lifts[model] == lift then
				lifts[model] = nil
			end
			return
		end
		pcall(function()
			chassis:SetNetworkOwner(nil)
		end)
		chassis.Anchored = true
		chassis.AssemblyLinearVelocity = Vector3.zero
		chassis.AssemblyAngularVelocity = Vector3.zero
		local base = model:GetPivot()
		lift.base = base
		while alive() and chassis.Anchored do
			local elapsed = now() - startAt
			if elapsed >= Tyres.JACK_DOWN[2] then
				break
			end
			model:PivotTo(base + Vector3.new(0, height * Tyres.jack(elapsed), 0))
			task.wait(1 / 30)
		end
		if lifts[model] == lift then
			lifts[model] = nil
			lower(model, player, lift)
		end
	end)
end

-- A stop abandoned mid-lift: down at once.
function PitService.cancelJack(model: Model, player: Player)
	local lift = lifts[model]
	if lift then
		lifts[model] = nil
		lower(model, player, lift)
	end
end

return PitService
