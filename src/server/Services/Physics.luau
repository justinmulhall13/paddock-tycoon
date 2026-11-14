--!strict
-- Collision groups. Cars only hit barriers and the ground; characters walk through barriers
-- (so players can always reach the track on foot); ghosts (AI cars) hit nothing.
local PhysicsService = game:GetService("PhysicsService")

local Physics = {}

Physics.GROUPS = { "Car", "CarBarrier", "Character", "Ghost", "Drop" }

function Physics.init()
	for _, g in Physics.GROUPS do
		if not PhysicsService:IsCollisionGroupRegistered(g) then
			PhysicsService:RegisterCollisionGroup(g)
		end
	end
	PhysicsService:CollisionGroupSetCollidable("Car", "Character", false)
	PhysicsService:CollisionGroupSetCollidable("Car", "Car", false)
	PhysicsService:CollisionGroupSetCollidable("Character", "CarBarrier", false)
	PhysicsService:CollisionGroupSetCollidable("Character", "Character", false)
	for _, g in Physics.GROUPS do
		PhysicsService:CollisionGroupSetCollidable("Ghost", g, false)
		PhysicsService:CollisionGroupSetCollidable("Drop", g, g == "Default")
	end
end

return Physics
