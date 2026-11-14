--!strict
-- Track tiers. Pure data (no Roblox types) so the economy simulator can run under plain Luau.
--
-- Plot-local space: X across the plot (-315..315), Z away from the boulevard (-250..250).
-- The facility sits at Z -250..-165 facing the boulevard; the pit lane runs at Z ~ -150;
-- every layout's main straight runs along Z = -125 heading +X, start/finish line at X = 0.
-- Points are {x, z} (optionally {x, z, y}) control points of a closed centripetal Catmull-Rom spline.

export type TrackTier = {
	id: string,
	tier: number,
	name: string,
	width: number,
	surface: string, -- "Dirt" | "CrackedAsphalt" | "Asphalt"
	lapBase: number, -- cash per lap before car/bonus multipliers; grows faster than length so every track upgrade raises $/s
	approxLength: number, -- studs, refreshed by tools/sim from the real spline
	points: { { number } },
	sectors: { number }, -- fractions of lap distance where sector lines sit (S1 end, S2 end); finish is 1.0
}

local Tracks = {}

Tracks.MAIN_STRAIGHT_Z = -125
Tracks.PIT_LANE_Z = -152

Tracks.Tiers = {
	{
		id = "DirtLoop",
		tier = 0,
		name = "Dirt Loop",
		width = 14,
		surface = "Dirt",
		lapBase = 50,
		approxLength = 215,
		points = { { -32, -125 }, { 32, -125 }, { 46, -110 }, { 32, -95 }, { -32, -95 }, { -46, -110 } },
		sectors = { 0.33, 0.66 },
	},
	{
		id = "KartCircuit",
		tier = 1,
		name = "Kart Circuit",
		width = 18,
		surface = "CrackedAsphalt",
		lapBase = 250,
		approxLength = 721,
		points = {
			{ -100, -125 }, { 100, -125 }, { 122, -105 }, { 112, -75 }, { 70, -68 }, { 48, -45 },
			{ 72, -18 }, { 55, 8 }, { 15, 10 }, { -10, -20 }, { -45, -28 }, { -85, -5 },
			{ -115, -30 }, { -122, -95 },
		},
		sectors = { 0.33, 0.66 },
	},
	{
		id = "ClubCircuit",
		tier = 2,
		name = "Club Circuit",
		width = 26,
		surface = "Asphalt",
		lapBase = 750,
		approxLength = 1429,
		points = {
			{ -170, -125 }, { 170, -125 }, { 205, -100 }, { 210, -40 }, { 180, 0 }, { 120, 10 },
			{ 90, 45 }, { 120, 85 }, { 150, 115 }, { 110, 135 }, { 30, 120 }, { -20, 80 },
			{ -60, 95 }, { -110, 130 }, { -170, 115 }, { -205, 60 }, { -180, 10 }, { -120, -10 },
			{ -150, -50 }, { -205, -80 },
		},
		sectors = { 0.33, 0.66 },
	},
	{
		id = "NationalCircuit",
		tier = 3,
		name = "National Circuit",
		width = 34,
		surface = "Asphalt",
		lapBase = 1500,
		approxLength = 1912,
		points = {
			{ -220, -125 }, { 220, -125 }, { 262, -95 }, { 268, -20 }, { 240, 30 }, { 180, 40 },
			{ 150, 75 }, { 185, 115 }, { 250, 140 }, { 262, 185 }, { 210, 205 }, { 120, 195 },
			{ 60, 150 }, { 0, 170 }, { -60, 200 }, { -140, 195 }, { -200, 160 }, { -160, 110 },
			{ -100, 90 }, { -110, 40 }, { -190, 30 }, { -255, 0 }, { -268, -80 },
		},
		sectors = { 0.33, 0.66 },
	},
	{
		id = "GrandPrixCircuit",
		tier = 4,
		name = "Grand Prix Circuit",
		width = 42,
		surface = "Asphalt",
		lapBase = 2500,
		approxLength = 2178,
		points = {
			{ -250, -125 }, { 250, -125 }, { 288, -95 }, { 292, -30 }, { 260, 15 }, { 200, 25 },
			{ 160, 55 }, { 175, 100 }, { 230, 120 }, { 285, 150 }, { 290, 205 }, { 240, 238 },
			{ 150, 235 }, { 90, 200 }, { 40, 150 }, { -10, 175 }, { -30, 225 }, { -90, 240 },
			{ -170, 232 }, { -230, 200 }, { -210, 150 }, { -150, 125 }, { -110, 85 }, { -150, 45 },
			{ -230, 40 }, { -285, 10 }, { -295, -60 }, { -285, -105 },
		},
		sectors = { 0.33, 0.66 },
	},
} :: { TrackTier }

Tracks.ById = {} :: { [string]: TrackTier }
for _, t in Tracks.Tiers do
	Tracks.ById[t.id] = t
end

function Tracks.byTier(tier: number): TrackTier
	return Tracks.Tiers[tier + 1]
end

return Tracks
