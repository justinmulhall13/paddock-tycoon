--!strict
-- Collision groups. Cars only hit barriers and the ground; characters walk through barriers
-- (so players can always reach the track on foot); foot barriers (the tier-0 tyre markers) stop
-- characters only; ghosts (AI cars) hit nothing; Debris (broken props, client-local) hits the
-- world and itself only. Driver is a character seated in a vehicle (VehicleService): it hits only
-- the world (Default), so a seated driver's head and torso never catch a rock or a tyre stack the
-- car itself passes through (FootBarrier), which would stop or flip the car.
-- Car-to-car contact is off on purpose: every car is simulated by its own driver's client, so
-- contact between two client-owned cars resolves late and unevenly (launches, cars stuck together)
-- and would let one player wreck another's race. Drivers race wheel to wheel and pass through.
local PhysicsService = game:GetService("PhysicsService")

local Physics = {}

Physics.GROUPS = { "Car", "CarBarrier", "FootBarrier", "Character", "Driver", "Ghost", "Debris" }

function Physics.init()
	for _, g in Physics.GROUPS do
		if not PhysicsService:IsCollisionGroupRegistered(g) then
			PhysicsService:RegisterCollisionGroup(g)
		end
	end
	PhysicsService:CollisionGroupSetCollidable("Car", "Character", false)
	PhysicsService:CollisionGroupSetCollidable("Car", "Car", false)
	PhysicsService:CollisionGroupSetCollidable("Character", "CarBarrier", false)
	PhysicsService:CollisionGroupSetCollidable("Car", "FootBarrier", false)
	PhysicsService:CollisionGroupSetCollidable("Character", "Character", false)
	for _, g in Physics.GROUPS do
		PhysicsService:CollisionGroupSetCollidable("Driver", g, false)
	end
	for _, g in Physics.GROUPS do
		PhysicsService:CollisionGroupSetCollidable("Ghost", g, false)
	end
	PhysicsService:CollisionGroupSetCollidable("Ghost", "Default", false)
	-- broken-prop debris (local to each client) lies on the ground and on itself, never on a car
	-- or a walker, so a plank can never launch a car
	PhysicsService:CollisionGroupSetCollidable("Debris", "Car", false)
	PhysicsService:CollisionGroupSetCollidable("Debris", "Character", false)
end

return Physics
