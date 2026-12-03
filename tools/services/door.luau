--!nocheck
-- The owner door in Services/Plots: the REAL claim and door enforcement loop with the real World and
-- Teams, and stand-ins for Land, Net and PlayerData. From the repo root (tools/test_services.sh
-- runs every service test):
--
--   luau tools/services/door.luau -a "$(cat src/server/Services/Plots.luau)"
--
-- Checks the door rule (DESIGN Flight: "It can fly over any paddock but cannot land in a closed
-- one"):
--   * someone on foot inside a locked paddock is sent out to the promenade, the owner is not; walked
--     back in again and again, they are told once every 3 s, not on every 0.25 s check
--   * a seated driver is never moved or told by Plots, at any height, flying or not: VehicleService's
--     guard sends the car out (frozen and server-owned while it moves; tools/test_roam.luau part 2 p)
--   * an open door lets everyone in
--   * a player with no paddock flying high over a free one is not given it; landing in it is
-- Errors (exit status 1) on any failure.
local SvcLoad = require("../lib/svcload")
local Shim = require("../lib/rbxshim")
local World = require("../../src/shared/Config/World")
local Teams = require("../../src/shared/Config/Teams")
local Vector3 = Shim.Vector3
local CFrame = Shim.CFrame

local USAGE = 'luau tools/services/door.luau -a "$(cat src/server/Services/Plots.luau)"'
local source = SvcLoad.source((...), "Plots", USAGE)
local C = SvcLoad.checker("door")
local check = C.check

local sched = SvcLoad.sched()
local net = SvcLoad.fakeNet()
local PD = SvcLoad.fakePlayerData(sched, { owned = {}, settings = { door = "Locked" } })

local function attributes(obj)
	local a = {}
	function obj.GetAttribute(_, k)
		return a[k]
	end
	function obj.SetAttribute(_, k, v)
		a[k] = v
	end
	return obj
end

local players = {}
local Players = {
	GetPlayers = function()
		return players
	end,
	PlayerRemoving = SvcLoad.signal(sched),
}

-- a player with a character standing at `pos`; sit(vehicleId) seats them in a vehicle model
local function newPlayer(name, pos)
	local p = attributes({ Name = name, DisplayName = name, UserId = #players + 1, Parent = true, CharacterAdded = SvcLoad.signal(sched) })
	local root = { Position = pos, AssemblyLinearVelocity = Vector3.new(0, 0, 0) }
	local hum = { SeatPart = nil }
	local char = { pivots = 0 }
	function char.FindFirstChild(_, n)
		return if n == "HumanoidRootPart" then root else nil
	end
	function char.FindFirstChildOfClass(_, cls)
		return if cls == "Humanoid" then hum else nil
	end
	function char.PivotTo(_, cf)
		char.pivots += 1
		root.Position = cf.Position
	end
	p.Character = char
	p.root, p.hum = root, hum
	table.insert(players, p)
	return p
end

local function sit(p, vehicleId, flying)
	local vehicle = attributes({ pivots = 0 })
	vehicle:SetAttribute("IsVehicle", true)
	vehicle:SetAttribute("VehicleId", vehicleId)
	vehicle:SetAttribute("Flying", flying)
	function vehicle.PivotTo(_, cf)
		vehicle.pivots += 1
		p.root.Position = cf.Position
	end
	function vehicle.GetDescendants()
		return {}
	end
	p.hum.SeatPart = {
		FindFirstAncestorWhichIsA = function(_, cls)
			return if cls == "Model" then vehicle else nil
		end,
	}
	return vehicle
end

local models = {}
local folder = {
	FindFirstChild = function(_, n)
		local m = models[n]
		if not m then
			m = attributes({ Name = n })
			models[n] = m
		end
		return m
	end,
}
local content = {
	FindFirstChild = function(_, n)
		return if n == "Plots" then folder else nil
	end,
}

local Plots = SvcLoad.load(source, "Plots", {
	sched = sched,
	stubs = {
		["Shared.Config.World"] = World,
		["Shared.Config.Land"] = {
			spawn = function()
				return 0, 0, 0
			end,
		},
		["Shared.Config.Teams"] = Teams,
		["Shared.Net.Net"] = net,
		["Services.PlayerData"] = PD,
	},
	services = { Players = Players },
})
Plots.init(content)
local claim = net.funcs.ClaimPlot.OnServerInvoke
assert(type(claim) == "function", "Plots.init did not set ClaimPlot")

-- A owns the north middle paddock (plot 2, round (0, 680)) with the Owner Door bought and Locked
local spot = World.Plots[2]
local centre = Vector3.new(spot.x, World.GROUND_Y, spot.z)
local owner = newPlayer("Owner", Vector3.new(0, 4, 0))
PD.join(owner, { owned = { f_door = true }, settings = { door = "Locked" } })
local ok = sched.run(claim, owner, Teams.List[2].id)
check(ok == true and Plots.of(owner) == Plots.list[2], "the owner claims plot 2")
check(models.Plot_2:GetAttribute("DoorMode") == "Locked", "plot 2's door: Locked (%s)", tostring(models.Plot_2:GetAttribute("DoorMode")))

-- B owns a south-row paddock (plot 4)
local visitor = newPlayer("Visitor", Vector3.new(0, 4, 0))
PD.join(visitor, { owned = {}, settings = { door = "Open" } })
sched.advance(1)
check(sched.run(claim, visitor, Teams.List[4].id) == true and Plots.of(visitor) == Plots.list[4], "the visitor claims plot 4")

local function doorNotes(p)
	local n = 0
	for _, s in net.of("Notify", p) do
		if string.find(tostring(s.args[1]), "Owners only", 1, true) then
			n += 1
		end
	end
	return n
end

-- on foot: the owner stays, the visitor is sent out
owner.root.Position = centre + Vector3.new(20, 4, 0)
visitor.root.Position = centre + Vector3.new(-20, 4, 0)
sched.advance(0.5)
check(owner.Character.pivots == 0, "the owner on foot in their own paddock: left alone")
check(visitor.Character.pivots >= 1 and not Plots.contains(Plots.list[2], visitor.root.Position), "the visitor on foot in a locked paddock: sent out")
check(doorNotes(visitor) == 1, "the visitor is told it is the team's paddock (%d)", doorNotes(visitor))
-- walked straight back in, three times in a second: sent out each time, told once
do
	local pivots0 = visitor.Character.pivots
	for _ = 1, 3 do
		visitor.root.Position = centre + Vector3.new(-20, 4, 0)
		sched.advance(0.3)
	end
	check(visitor.Character.pivots == pivots0 + 3, "walked back in three times: sent out three times (%d)", visitor.Character.pivots - pivots0)
	check(doorNotes(visitor) == 1, "walked back in within 3 s: no second toast (%d)", doorNotes(visitor))
	sched.advance(3)
	visitor.root.Position = centre + Vector3.new(-20, 4, 0)
	sched.advance(0.3)
	check(doorNotes(visitor) == 2, "back in after 3 s: told again (%d)", doorNotes(visitor))
end

-- seated in a vehicle: VehicleService's guard, never Plots (flying high, low, or with its flight off)
for _, id in { "AeroFormula", "Helicopter", "F1" } do
	local notes0 = doorNotes(visitor)
	local charPivots0 = visitor.Character.pivots
	for _, case in { { 800, true }, { Plots.FLYOVER_HEIGHT + 5, true }, { 60, true }, { 800, false }, { 2, false } } do
		local v = sit(visitor, id, case[2])
		visitor.root.Position = centre + Vector3.new(0, case[1], 0)
		sched.advance(0.5)
		check(v.pivots == 0, "%s at %d (flying %s) over a locked paddock: Plots does not move the car (%d pivots)", id, case[1], tostring(case[2]), v.pivots)
	end
	check(visitor.Character.pivots == charPivots0 and doorNotes(visitor) == notes0, "%s seated: no character move, no toast from Plots", id)
	visitor.hum.SeatPart = nil
end

-- the door opens: everyone in
sched.run(net.funcs.SetDoor.OnServerInvoke, owner, "Open")
check(models.Plot_2:GetAttribute("DoorMode") == "Open", "the owner opens the door")
local pivots0 = visitor.Character.pivots
visitor.root.Position = centre + Vector3.new(-20, 4, 0)
sched.advance(1)
check(visitor.Character.pivots == pivots0, "an open door: the visitor walks in")

-- a player with no paddock flying high over a free one is not given it; landing in it claims it
do
	local free = Plots.list[3]
	check(free.owner == nil, "plot 3 is free (test setup)")
	local fc = free.origin.Position
	local drifter = newPlayer("Drifter", fc + Vector3.new(0, 800, 0))
	PD.join(drifter, { owned = {}, settings = { door = "Open" } })
	sit(drifter, "Helicopter", true)
	sched.advance(1)
	check(Plots.of(drifter) == nil and free.owner == nil, "flying 800 over a free paddock: claimed it")
	drifter.root.Position = fc + Vector3.new(0, 20, 0)
	sched.advance(0.5)
	check(Plots.of(drifter) == free, "landing in a free paddock: not claimed")
end

check(#sched.errors == 0, "no task errors (%d)", #sched.errors)
C.finish()
