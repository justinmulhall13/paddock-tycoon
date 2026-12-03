--!strict
-- World layout: two rows of three plots facing each other across the central Grand Prix
-- circuit. Each row's doors open onto a promenade; the circuit (with the infield plaza, pits and
-- grandstands) fills the space between the promenades.
-- Plot-local frame: +Z points away from the centre, the facility sits at the promenade edge.

local World = {}

World.PLOT_SIZE_X = 640
World.PLOT_SIZE_Z = 500
World.PLOT_GAP = 40
World.ROW_EDGE = 430 -- plot fences nearest the centre sit at world |Z| = 430
World.PROMENADE_INNER = 380 -- promenades (doors open onto them) span |Z| 380..430
World.CIRCUIT_HALF_X = 960 -- everything that belongs to the GP circuit stays inside |X| <= 960
World.CIRCUIT_HALF_Z = 375 -- ... and |Z| <= 375 (catch fences, grandstands included)
World.ISLAND_X = 1040 -- quay walls
World.ISLAND_Z = World.ROW_EDGE + 500 + 2 -- 932: just past the plots' back fences
-- Kept for older callers: the "boulevard" is now the promenade band.
World.BOULEVARD_HALF_WIDTH = World.ROW_EDGE - World.PLOT_GAP / 2
World.GROUND_Y = 0

World.PLOT_COUNT = 6

-- Plot i: centre position and yaw (degrees). Row 1 (i 1..3) north of the boulevard, row 2 south.
export type PlotSpot = { index: number, x: number, z: number, yaw: number }
World.Plots = {} :: { PlotSpot }
do
	local cz = World.ROW_EDGE + World.PLOT_SIZE_Z / 2 -- 680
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
World.WORLD_HALF_Z = World.ROW_EDGE + World.PLOT_SIZE_Z + 160
World.FLIGHT_CEILING = 420 -- flying car height limit above ground

-- The south viewing terrace: the paved gap between the MainWest and MainEast stands, right behind
-- the starting grid, open to the south promenade through a gap in its wall under the GRAND PRIX
-- sign beam (Build/WorldHub). Spectators watch the grid from it; it is not the race lobby (the
-- race lobby, the spawn and the finish arrival are one hub on the infield plaza: Config/Circuit
-- Hub). Floodlight masts keep off it (Build/Circuit) and free roam sends a car driven in through
-- the opening back to the road (Services/VehicleService Roam.onTerrace).
World.Terrace = {
	x = -140, -- centre line of the gap between the MainWest and MainEast stands
	gapX0 = -168, -- terrace / beam span between the stand end walls
	gapX1 = -112,
	terraceZ0 = -378, -- terrace: from the promenade wall opening ...
	terraceZ1 = -344, -- ... to the catch fence
}

-- The promenade roads (Build/WorldHub): a two-lane road down each promenade, |z| ROAD_IN..ROAD_OUT,
-- flush with the paving (top y), from quay to quay. Cars leave a paddock through its gate onto it,
-- and at each end it runs on over a car bridge (Config/Island CarBridges) to a gate plaza and the
-- island roads. Sidewalks: the circuit side |z| 380..393 (benches, footbridge stair feet), the
-- fence side |z| 421..430 (lamps, hedges, door aprons).
World.PaddockRoad = {
	z = 407, -- centre line |z|
	inner = 393, -- circuit-side edge |z|
	outer = 421, -- fence-side edge |z|
	lane = 12,
	halfX = 1040, -- the promenades end at the quay walls
	y = 0.3, -- road top (the promenade paving top)
}

-- Owner door: the gap in each plot's fence on the promenade side.
World.DOOR_LOCAL_X = -95 -- inside the Starter Yard (Config/Land), near the camp
World.DOOR_WIDTH = 28

return World
