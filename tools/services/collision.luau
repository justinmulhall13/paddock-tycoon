--!nocheck
-- The collision groups in Services/Physics: the REAL source with a fake PhysicsService that keeps
-- the collidable table Roblox would. From the repo root (tools/test_services.sh runs every service
-- test):
--
--   luau tools/services/collision.luau -a "$(cat src/server/Services/Physics.luau)"
--
-- Checks: cars pass through each other, characters and foot barriers (rocks, tyre markers, the
-- paddock fence wall) but hit car barriers and the world; walkers stop at foot barriers and walk
-- through car barriers; a seated driver (Driver) hits only the world, so a rock or a tyre stack
-- the car passes through never catches the driver and stops or flips the car; ghosts hit nothing;
-- debris never touches a car, a walker or a driver. Errors (exit status 1) on any failure.
local SvcLoad = require("../lib/svcload")

local USAGE = 'luau tools/services/collision.luau -a "$(cat src/server/Services/Physics.luau)"'
local source = SvcLoad.source((...), "Physics", USAGE)
local C = SvcLoad.checker("collision")
local check = C.check

-- Roblox's table: every pair of groups (Default included) collides until set otherwise
local registered = { Default = true }
local off = {}
local function key(a, b)
	return if a < b then a .. "|" .. b else b .. "|" .. a
end
local PhysicsService = {
	IsCollisionGroupRegistered = function(_, g)
		return registered[g] == true
	end,
	RegisterCollisionGroup = function(_, g)
		registered[g] = true
	end,
	CollisionGroupSetCollidable = function(_, a, b, on)
		assert(registered[a] and registered[b], ("unregistered group in %s / %s"):format(a, b))
		off[key(a, b)] = if on then nil else true
	end,
}
local function collides(a, b)
	return off[key(a, b)] == nil
end

local sched = SvcLoad.sched()
local Physics = SvcLoad.load(source, "Physics", {
	sched = sched,
	services = { PhysicsService = PhysicsService },
})
Physics.init()

check(not collides("Car", "Car") and not collides("Car", "Character") and not collides("Car", "FootBarrier"), "cars pass through cars, walkers and foot barriers")
check(collides("Car", "CarBarrier") and collides("Car", "Default"), "cars hit car barriers and the world")
check(collides("Character", "FootBarrier") and collides("Character", "Default") and not collides("Character", "CarBarrier"), "walkers stop at foot barriers and walk through car barriers")
check(registered.Driver == true, "the Driver group is registered")
check(collides("Driver", "Default"), "a seated driver still meets the world")
for _, g in { "Car", "CarBarrier", "FootBarrier", "Character", "Driver", "Ghost", "Debris" } do
	check(not collides("Driver", g), "a seated driver never meets %s", g)
	check(not collides("Ghost", g), "ghosts never meet %s", g)
end
check(not collides("Debris", "Car") and not collides("Debris", "Character") and collides("Debris", "Debris"), "debris lies on itself, never on a car or a walker")

C.finish()
