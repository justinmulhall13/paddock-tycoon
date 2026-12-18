--!strict
-- Seasonal dressing (DESIGN.md "Seasonal: Christmas"). Christmas is on by date: from 1 December to
-- 6 January inclusive (UTC), decided once when this module is first required (Season.Christmas),
-- so a server keeps what it started with until it restarts (one started on 6 January keeps the
-- snow until then). Season.OVERRIDE (true / false; nil = by date) forces it for testing. Off, the
-- next server start builds the normal green island with nothing festive:
--   * terrain colours (Config/Island MaterialColors, FarView.hubColor): Grass, LeafyGrass and
--     Ground read as snow; sand, rock, slate, basalt, lava and the sea keep their own;
--   * every part built with Grass or LeafyGrass through Util/Geometry (lawns, verges, turf, the
--     plots' slabs, weeds) becomes Snow, keeping the grass grip and rolling drag (Grip / Drag
--     attributes) so lap times and the AI never change; foliage (FOLIAGE names) only frosts;
--   * the falling snow (Controllers/Snowfall), a colder light (Build/WorldHub.lighting) and the
--     decorations (Build/Festive, laid out by Util/FestivePlan) under workspace.Festive.
-- Pure data: no requires, so Util/Geometry and Config/Island can read it. Clients follow their
-- server: the server writes its answer to the workspace attribute "Christmas" when it first
-- requires this module, and a client reads that (by date only if the attribute is missing).
local Season = {}

-- true or false forces Christmas on or off (testing); nil decides by the date.
Season.OVERRIDE = nil :: boolean?

-- Christmas by the UTC date of a Unix time: 1 December to 6 January inclusive.
function Season.byDate(unixTime: number): boolean
	local d = os.date("!*t", unixTime) :: any
	return d.month == 12 or (d.month == 1 and d.day <= 6)
end

-- The override if set, else the server's answer (on a client), else the date.
function Season.decide(override: boolean?, unixTime: number, serverSays: boolean?): boolean
	if override ~= nil then
		return override
	end
	if serverSays ~= nil then
		return serverSays
	end
	return Season.byDate(unixTime)
end

local function fromServer(): boolean?
	local ok, said = pcall(function()
		local run = game:GetService("RunService")
		if run:IsClient() and not run:IsServer() then
			return workspace:GetAttribute("Christmas")
		end
		return nil
	end)
	return if ok and type(said) == "boolean" then said else nil
end

Season.Christmas = Season.decide(Season.OVERRIDE, os.time(), fromServer())

-- the server tells its clients (no game outside Roblox: the pcall just fails)
pcall(function()
	if game:GetService("RunService"):IsServer() then
		workspace:SetAttribute("Christmas", Season.Christmas)
	end
end)

-- Snow on parts (Util/Geometry): the colour, and the shade a darker grass part takes on (up to
-- SNOW_SHADE_MAX of the way to SNOW_SHADE), so neighbouring lawns, verges and weeds still read apart.
Season.SNOW = { 242, 246, 255 }
Season.SNOW_SHADE = { 212, 222, 238 }
Season.SNOW_SHADE_MAX = 0.35

-- Foliage built with the Grass material keeps it and only frosts: its colour moves FROST_AMOUNT of
-- the way to FROST (dark hedges read as snow-dusted evergreen, palms as chilly palms).
Season.FROST = { 226, 236, 246 }
Season.FROST_AMOUNT = 0.3
Season.FOLIAGE = table.freeze({
	PalmCrown = true,
	PalmFrond = true,
	Leaves = true,
	Hedge = true,
	PlanterShrub = true,
}) :: { [string]: boolean }

-- What the snow drives like: exactly the grass it replaces (Vehicle/VehicleSpecs SURFACE_GRIP and
-- SURFACE_DRAG for Grass / LeafyGrass; tools/test_festive.luau keeps them equal).
Season.GRASS_GRIP = 0.6
Season.GRASS_DRAG = 1.6
Season.LEAFY_DRAG = 1.7

-- Terrain material colours that replace Config/Island's while Christmas is on (blue-whites: the
-- forest a shade bluer, bare ground a packed grey-white), and the far view's hub stand-in.
Season.TerrainColors = table.freeze({
	Grass = { 236, 241, 250 },
	LeafyGrass = { 222, 231, 244 },
	Ground = { 210, 218, 230 },
}) :: { [string]: { number } }
Season.FarHubColor = { 234, 239, 248 }

-- A colder, crisper day (Build/WorldHub.lighting writes these before Services/DayNight snapshots
-- the day look, so dusk and night scale from them as before).
Season.Lighting = table.freeze({
	outdoor = { 120, 126, 140 },
	exposure = -0.2, -- the white ground reflects more: a touch darker so it does not burn out
	atmDensity = 0.28,
	atmColor = { 200, 218, 240 },
	atmDecay = { 112, 124, 148 },
	atmHaze = 1.5,
	ccTint = { 244, 248, 255 },
	ccSaturation = 0.04,
})

-- Falling snow (Controllers/Snowfall): one ParticleEmitter filling an invisible box (area x depth
-- x area) whose middle rides `height` over the camera, so flakes are born at every height and the
-- air is full the moment the snow starts; the box is led `lead` seconds ahead of the camera's
-- motion (at most leadMax). rate flakes a second on most devices, lowRate on phones and at
-- graphics quality 1..3; each lives `lifetime` seconds falling at `speed` studs/s. No new flakes
-- while something solid is within `cover` studs over the camera (indoors, under a stand roof or a
-- bridge deck); the ones in the air go once it has been covered for coverClear seconds.
Season.Snowfall = table.freeze({
	rate = 80,
	lowRate = 30,
	lifetime = { 5, 7 },
	speed = { 6, 9 },
	size = { 0.22, 0.42 },
	area = 100,
	depth = 60,
	height = 12,
	lead = 2,
	leadMax = 160,
	cover = 40,
	coverEvery = 0.25,
	coverClear = 0.75,
	wind = { 1.2, 0, 0.6 },
})

return Season
