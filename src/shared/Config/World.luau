--!strict
-- World layout: two rows of three plots facing "Paddock Boulevard", a public strip along world X.
-- Plot-local frame: +Z points away from the boulevard, the facility sits at the boulevard edge.

local World = {}

World.PLOT_SIZE_X = 640
World.PLOT_SIZE_Z = 500
World.PLOT_GAP = 40
World.BOULEVARD_HALF_WIDTH = 70 -- boulevard spans world Z -70..70
World.PLAZA_HALF_LENGTH = 130 -- central plaza (spawn, leaderboards, Robux showroom) X -130..130
World.GROUND_Y = 0

World.PLOT_COUNT = 6

-- Plot i: centre position and yaw (degrees). Row 1 (i 1..3) north of the boulevard, row 2 south.
export type PlotSpot = { index: number, x: number, z: number, yaw: number }
World.Plots = {} :: { PlotSpot }
do
	local cz = World.BOULEVARD_HALF_WIDTH + World.PLOT_GAP / 2 + World.PLOT_SIZE_Z / 2
	local step = World.PLOT_SIZE_X + World.PLOT_GAP
	for i = 1, 6 do
		local col = (i - 1) % 3 - 1 -- -1, 0, 1
		local north = i <= 3
		table.insert(World.Plots, {
			index = i,
			x = col * step,
			z = if north then cz else -cz,
			-- local +Z must point away from the boulevard
			yaw = if north then 0 else 180,
		})
	end
end

World.WORLD_HALF_X = 1.5 * World.PLOT_SIZE_X + World.PLOT_GAP + 160
World.WORLD_HALF_Z = World.BOULEVARD_HALF_WIDTH + World.PLOT_GAP + World.PLOT_SIZE_Z + 160
World.FLIGHT_CEILING = 420 -- flying car height limit above ground

-- Owner door: the gap in each plot's fence on the boulevard side.
World.DOOR_LOCAL_X = -235
World.DOOR_WIDTH = 28

return World
