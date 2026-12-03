--!nocheck
-- The Grand Prix progress tracker in Services/RaceService: the REAL newTracker, startTracker and
-- advance (reached through a test hook) on a straight 4000-stud lap with a stand-in TrackPath.
-- From the repo root (tools/test_services.sh runs every service test):
--
--   luau tools/services/race_track.luau -a "$(cat src/server/Services/RaceService.luau)"
--
-- Checks, for a GP-1-class car (vmax 185) sampled at 10 Hz at 170 studs/s:
--   1. steady driving: the distance follows the car and the lap stays valid
--   2. a network stall: the server sees the car stand still for 0.5 s, then jump to where it
--      really is; the distance catches up in full and the lap still counts (until 2026-11-30 the
--      catch-up was cut to 11 frames, so the car stayed about 60 studs short for the whole race)
--   3. a cut: a 300-stud jump along the lap after steady driving voids the lap and gains nothing
--      past the allowance (the distance stays well short of the jump)
--   4. off in the scenery for 3 s, rejoining further on: the lap is void, the distance counts
-- Errors (exit status 1) on any failure.
local SvcLoad = require("../lib/svcload")
local Vector3 = require("../lib/rbxshim").Vector3
local Races = require("../../src/shared/Config/Races")
local Shop = require("../../src/shared/Config/Shop")
local Format = require("../../src/shared/Util/Format")

local USAGE = 'luau tools/services/race_track.luau -a "$(cat src/server/Services/RaceService.luau)"'
local HOOK = [[RaceService.__t = {
	newTracker = newTracker,
	startTracker = startTracker,
	advance = advance,
	setTrack = function(p)
		path = p
		frames = p.frames
		frameCount = #p.frames
		spacing = p.spacing
		lapLength = p.length
		trackWidth = p.track.width
	end,
}]]
local source = SvcLoad.source((...), "RaceService", USAGE, HOOK)
local C = SvcLoad.checker("race_track")
local check = C.check

local sched = SvcLoad.sched()
local SPACING, N = 4, 1000
local LAP = SPACING * N
local frames = {}
for i = 1, N do
	frames[i] = { position = Vector3.new((i - 1) * SPACING, 0, 0), forward = Vector3.new(1, 0, 0), right = Vector3.new(0, 0, 1), curvature = 0 }
end
local stubs = {
	["Shared.Config.Races"] = Races,
	["Shared.Config.Shop"] = Shop,
	["Shared.Util.Format"] = Format,
	["Shared.Net.Net"] = SvcLoad.fakeNet(),
	["Services.PlayerData"] = SvcLoad.fakePlayerData(sched, {}),
	["Shared.Track.CircuitPath"] = {
		onPitLane = function()
			return false
		end,
	},
	["Shared.Track.TrackPath"] = {
		nearest = function(_, pos)
			local x = pos.X % LAP
			return math.floor(x / SPACING + 0.5) % N + 1, math.abs(pos.Z)
		end,
	},
}
for _, name in { "Shared.Config.Circuit", "Shared.Config.Vehicles", "Shared.Config.Catalog", "Shared.Config.Teams", "Shared.Config.LapTimes", "Shared.Config.Tyres", "Shared.Vehicle.VehicleSpecs", "Shared.Track.PitLane", "Shared.Track.SpeedProfile", "Services.Plots", "Services.Leaderboards", "Services.PitService", "Services.RewardService", "Services.VehicleService" } do
	stubs[name] = {}
end
-- the finish arrival at the hub, in front of the leaderboards (RaceService sendToBoards)
stubs["Services.Lobby"] = {
	spawnCFrame = function()
		return "hub"
	end,
}
local RaceService = SvcLoad.load(source, "RaceService", { sched = sched, stubs = stubs })
local T = RaceService.__t
assert(T and T.newTracker and T.startTracker and T.advance and T.setTrack, "RaceService test hook missing")
T.setTrack({ frames = frames, spacing = SPACING, length = LAP, track = { width = 44, id = "gp" } })

local VMAX, SPEED, DT = 185, 170, 0.1
local X0 = 400

-- a tracker started at X0, then `secs` of steady driving at SPEED; returns it, the true x and the clock
local function drive(secs)
	local t = T.newTracker(VMAX)
	T.startTracker(t, Vector3.new(X0, 0, 0), 0)
	local x, at = X0, 0
	for _ = 1, math.round(secs / DT) do
		x += SPEED * DT
		at += DT
		T.advance(t, Vector3.new(x, 0, 0), at)
	end
	return t, x, at
end
local function near(t, x)
	return math.abs(t.distance - x) <= SPACING
end

-- 1. steady driving
do
	local t, x = drive(3)
	check(near(t, x), "steady: distance %.1f, the car is at %.1f", t.distance, x)
	check(t.valid, "steady: the lap was voided")
end

-- 2. a 0.5 s stall on the server, then the catch-up jump, then 1 s more
do
	local t, x, at = drive(2)
	local seen = x
	for _ = 1, 5 do
		x += SPEED * DT
		at += DT
		T.advance(t, Vector3.new(seen, 0, 0), at) -- the server's copy of the car is frozen
	end
	x += SPEED * DT
	at += DT
	T.advance(t, Vector3.new(x, 0, 0), at) -- the replication catches up
	check(near(t, x), "stall: right after the catch-up, distance %.1f, the car is at %.1f", t.distance, x)
	for _ = 1, 10 do
		x += SPEED * DT
		at += DT
		T.advance(t, Vector3.new(x, 0, 0), at)
	end
	check(near(t, x), "stall: a second later, distance %.1f, the car is at %.1f (ground lost for good)", t.distance, x)
	check(t.valid, "stall: a network hiccup voided the lap")
end

-- 3. a cut: 300 studs along the lap in one tick
do
	local t, x, at = drive(3)
	x += 300
	at += DT
	T.advance(t, Vector3.new(x, 0, 0), at)
	check(not t.valid, "cut: a 300-stud jump kept the lap valid")
	check(t.distance < x - 100, "cut: distance %.1f gained most of the jump to %.1f", t.distance, x)
end

-- 4. off in the scenery (out past the lost margin) for 3 s, then back on the track further on
do
	local t, x, at = drive(2)
	for _ = 1, 30 do
		x += SPEED * DT
		at += DT
		T.advance(t, Vector3.new(x, 0, 200), at)
	end
	x += SPEED * DT
	at += DT
	T.advance(t, Vector3.new(x, 0, 0), at)
	check(not t.valid, "off in the scenery: the lap still counts")
	check(near(t, x), "off in the scenery: distance %.1f, the car is at %.1f", t.distance, x)
end

check(#sched.errors == 0, "%d task errors", #sched.errors)
C.finish()
