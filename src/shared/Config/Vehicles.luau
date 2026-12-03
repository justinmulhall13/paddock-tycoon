--!strict
-- Vehicle ladder: on foot -> bicycles -> karts -> junior formulas -> GP cars.
-- Pure data (no Roblox types) so tools/sim.luau can run under plain Luau.
--
-- Units: 1 stud/s ~= 1 km/h (1 stud = 0.28 m). The HUD shows speed * DISPLAY_SPEED_SCALE
-- as "km/h" so GP cars read like real ones while the tracks stay a playable size.

export type Handling = {
	accel: number, -- studs/s^2 at low speed
	steerLow: number, -- degrees at standstill
	steerHigh: number, -- degrees at top speed
	grip: number, -- lateral grip coefficient (arcade)
	downforce: number, -- extra grip per (speed/vmax)^2
	brake: number, -- studs/s^2
	rideHeight: number, -- studs from hull bottom to ground at rest
	springHz: number,
	damping: number, -- ratio, ~0.35-0.5
}

export type Vehicle = {
	id: string,
	name: string,
	class: string, -- "Bicycle" | "Kart" | "Formula" | "Motorbike" | "GP" | "Hyper" | "Aero" | "Helicopter"
	-- ladder order (also showroom order and the trophies' "highest car owned"); the Grand Prix
	-- leaderboard stores its own fixed code per car (Services/Leaderboards LAP_CODE), not this
	order: number,
	vmax: number, -- studs/s
	cornerFactor: number, -- average lap speed / vmax on a typical layout
	lapMult: number, -- lap cash multiplier
	minTrackTier: number,
	offTracks: { number }?, -- plot track tiers it can't be driven on (too big for their bends)
	asset: string, -- name of the template under ReplicatedStorage.Assets.Vehicles
	length: number, -- target model length in studs after normalisation
	seat: string, -- "Bike" | "Kart" | "Cockpit"
	flying: boolean?,
	-- a helicopter (the Sky Shuttle): VehiclePhysics flies it on its rotor (spec.heli), it lives
	-- on the rooftop helipad and never races or laps for cash
	heli: boolean?,
	pass: string?, -- Shop pass id that unlocks it (Robux exclusive)
	rebirth: number?, -- minimum rebirth count to buy
	handling: Handling,
	blurb: string,
}

local Vehicles = {}

Vehicles.DISPLAY_SPEED_SCALE = 1.6
Vehicles.FOOT_CORNER_FACTOR = 0.97

local function h(accel, steerLow, steerHigh, grip, downforce, brake, rideHeight, springHz, damping): Handling
	return {
		accel = accel,
		steerLow = steerLow,
		steerHigh = steerHigh,
		grip = grip,
		downforce = downforce,
		brake = brake,
		rideHeight = rideHeight,
		springHz = springHz,
		damping = damping,
	}
end

Vehicles.List = {
	{
		id = "RustyBike",
		name = "Rusty Roadster",
		class = "Bicycle",
		order = 1,
		vmax = 41,
		cornerFactor = 0.95,
		lapMult = 1.25, -- on the 300-stud Dirt Track oval: 8.2 $/s by Config/LapTimes and ~38 % more than the quickest sprint, Turbo Shoes included (was 1.1)
		minTrackTier = 0,
		asset = "RustyBike",
		length = 5.2,
		seat = "Bike",
		handling = h(22, 34, 22, 1.4, 0, 40, 0.2, 2.5, 0.5),
		blurb = "Squeaky, rusty and faster than your legs.",
	},
	{
		id = "RoadBike",
		name = "Carbon Sprint",
		class = "Bicycle",
		order = 2,
		vmax = 47,
		cornerFactor = 0.93,
		lapMult = 1.6, -- on the Dirt Track oval: 11.0 $/s, ~85 % more than the quickest sprint (was 1.4)
		minTrackTier = 0,
		asset = "RoadBike",
		length = 5.2,
		seat = "Bike",
		handling = h(30, 32, 18, 1.5, 0, 50, 0.2, 2.5, 0.5),
		blurb = "A featherweight carbon road bike. Pedal hard.",
	},
	{
		id = "RentalKart",
		name = "Rental Kart",
		class = "Kart",
		order = 3,
		vmax = 50,
		cornerFactor = 0.85,
		lapMult = 4,
		minTrackTier = 0,
		asset = "RentalKart",
		length = 7,
		seat = "Kart",
		handling = h(38, 30, 14, 1.6, 0.1, 70, 0.35, 3.0, 0.45),
		blurb = "Bumper-ringed, petrol-scented, your first engine.",
	},
	{
		id = "RacingKart",
		name = "Shifter Kart",
		class = "Kart",
		order = 4,
		vmax = 66,
		cornerFactor = 0.82,
		lapMult = 6.5,
		minTrackTier = 1,
		asset = "RacingKart",
		length = 7.5,
		seat = "Kart",
		handling = h(55, 30, 12, 1.8, 0.2, 90, 0.3, 3.0, 0.45),
		blurb = "Six gears, no roof, all reflexes.",
	},
	{
		id = "F4",
		name = "Cigar Classic",
		class = "Formula",
		order = 5,
		vmax = 90,
		cornerFactor = 0.78,
		lapMult = 11,
		-- laps the Kart Circuit (owner, play-test 2026-12-01: "let the cigar car be available on the
		-- cart track"): its 16.5-stud full-lock circle fits the r12 hairpins on the 18-wide track
		-- (tools/test_physics: 6.6 off the centreline at most). The Formula 3 and up stay off it.
		minTrackTier = 1,
		asset = "F4",
		length = 14,
		seat = "Cockpit",
		handling = h(60, 28, 9, 1.9, 0.4, 110, 0.45, 2.6, 0.42),
		blurb = "A sixties single-seater: cigar body, wire wheels, no wings.",
	},
	{
		id = "F3",
		name = "Formula 3",
		class = "Formula",
		order = 6,
		vmax = 112,
		cornerFactor = 0.76,
		lapMult = 18,
		minTrackTier = 2,
		asset = "F3",
		length = 15,
		seat = "Cockpit",
		handling = h(68, 27, 8, 2.0, 0.6, 130, 0.45, 2.6, 0.4),
		blurb = "Wings at last: a high nose and a V6 with proper pace.",
	},
	{
		id = "F2",
		name = "Formula 2",
		class = "Formula",
		order = 7,
		vmax = 135,
		cornerFactor = 0.74,
		lapMult = 29,
		minTrackTier = 3,
		asset = "F2",
		length = 16,
		seat = "Cockpit",
		handling = h(76, 26, 7, 2.1, 0.8, 150, 0.45, 2.6, 0.4),
		blurb = "One step from the top. Low nose, turbo V6 and an opening rear wing.",
	},
	{
		-- the race motorbike (owner, play-test 2026-12-01: "I want at the end as well moto bikes,
		-- add it before GP-1"): a Grand Prix prototype bike with a full fairing and winglets, the
		-- rider tucked in behind the screen. Powered, so it has an engine voice, a rev counter and
		-- gears (its box shifts itself, a quickshifter); it leans into bends like the bicycles.
		-- Sits between the Formula 2 and the GP-1 on every lap it is allowed (tools/test_physics).
		id = "Moto",
		name = "Grand Prix Motorbike",
		class = "Motorbike",
		order = 8,
		vmax = 150,
		cornerFactor = 0.74,
		lapMult = 37,
		minTrackTier = 3,
		asset = "Moto",
		length = 6.6,
		seat = "Bike",
		handling = h(80, 30, 7, 2.2, 0.3, 160, 0.3, 3.0, 0.5),
		blurb = "Full fairing, winglets and a screaming four-cylinder. Tuck in and lean.",
	},
	{
		id = "F1",
		name = "GP-1",
		class = "GP",
		order = 9,
		vmax = 160,
		cornerFactor = 0.73,
		lapMult = 46,
		minTrackTier = 4,
		asset = "F1",
		length = 17,
		seat = "Cockpit",
		handling = h(88, 25, 6.5, 2.3, 1.0, 175, 0.45, 2.8, 0.4),
		blurb = "The pinnacle. A thousand horsepower and a halo.",
	},
	{
		id = "F1Evo",
		name = "GP-1 Evo",
		class = "GP",
		order = 10,
		vmax = 172,
		cornerFactor = 0.74,
		lapMult = 58,
		minTrackTier = 4,
		asset = "F1Evo",
		length = 17,
		seat = "Cockpit",
		rebirth = 1,
		handling = h(94, 25, 6.5, 2.4, 1.15, 185, 0.45, 2.8, 0.4),
		blurb = "Season-two aero package. More wing, more grip.",
	},
	{
		id = "F1Champion",
		name = "GP-1 Champion",
		class = "GP",
		order = 11,
		vmax = 185,
		cornerFactor = 0.75,
		lapMult = 72,
		minTrackTier = 4,
		asset = "F1Champion",
		length = 17,
		seat = "Cockpit",
		rebirth = 2,
		handling = h(100, 25, 6.5, 2.5, 1.3, 195, 0.45, 2.8, 0.4),
		blurb = "Title-winning spec with gold pinstripes.",
	},
	{
		id = "Heritage76",
		name = "Heritage '76",
		class = "GP",
		order = 12,
		vmax = 165,
		cornerFactor = 0.72,
		lapMult = 88, -- out-earns the GP-1 Champion per second on its tier-4 lap (needs > 84.1; was 80)
		minTrackTier = 4,
		asset = "Heritage76",
		length = 15,
		seat = "Cockpit",
		rebirth = 3,
		handling = h(84, 27, 8, 2.1, 0.5, 160, 0.5, 2.4, 0.38),
		blurb = "A tall-airbox legend from the golden era.",
	},
	-- Robux exclusives: earn like your best earned car, never more per lap nor per second (fun, not
	-- pay-to-win; Progress.lapMult scales a faster car's lap down), and AI rivals never race them
	-- (RaceService ladder). The Apex Hypercar is the fastest car in the game (owner, 2026-12-03: "they are paying for that car, it should be
	-- ridiculously over powered"): 200 studs/s, the most grip and four-wheel steering
	-- (VehicleSpecs: steerLow is its front lock, the rear wheels add to it at low speed).
	{
		id = "Hypercar",
		name = "Apex Hypercar",
		class = "Hyper",
		order = 20,
		vmax = 200,
		cornerFactor = 0.75,
		lapMult = 0, -- 0 = the owner's best earned lapMult, per second (Progress.lapMult)
		minTrackTier = 0,
		-- drives every plot track: it sat the Kart Circuit out (owner, 2026-11-20: it couldn't turn
		-- tightly enough even at a crawl) until its four-wheel steering (2026-12-03) gave it a
		-- tighter circle than the Rental Kart's (tools/test_physics laps the hairpins 1.2 studs off
		-- the centreline)
		asset = "Hypercar",
		length = 17,
		seat = "Cockpit",
		pass = "Hypercar",
		handling = h(120, 40, 10, 2.8, 1.6, 220, 0.5, 2.6, 0.42),
		blurb = "Four-wheel steering: turns like a kart and outruns everything.",
	},
	{
		id = "AeroFormula",
		name = "Aero-Formula",
		class = "Aero",
		order = 21,
		vmax = 160,
		cornerFactor = 0.8,
		lapMult = 0,
		minTrackTier = 0,
		offTracks = { 1 }, -- the GP-1 body can't make the Kart Circuit's hairpins
		asset = "AeroFormula",
		length = 17,
		seat = "Cockpit",
		flying = true,
		pass = "FlyingCar",
		handling = h(80, 25, 8, 2.2, 1.0, 160, 0.5, 2.6, 0.4),
		blurb = "The GP-1, cleared for take-off. Fly anywhere, even over the Grand Prix circuit.",
	},
	{
		-- the rooftop helipad's helicopter (owner, 2026-11-22: "a helicopter that actually works but
		-- with a price so high that no one will ever be able to get"): bought with cash on its
		-- helipad pad (Config/Catalog v_Helicopter), parked on the HelicopterSpot. It flies (never
		-- races, never laps for cash) and its length is the BodyKit template's, rotor included.
		id = "Helicopter",
		name = "Sky Shuttle",
		class = "Helicopter",
		order = 22,
		vmax = 110,
		cornerFactor = 0.8,
		lapMult = 0,
		minTrackTier = 0,
		asset = "Helicopter",
		length = 22,
		seat = "Cockpit",
		flying = true,
		heli = true,
		handling = h(20, 20, 8, 1.2, 0, 40, 0.5, 1.5, 0.6),
		blurb = "A real helicopter for your roof. Priced so no team will ever own one.",
	},
} :: { Vehicle }

Vehicles.ById = {} :: { [string]: Vehicle }
for _, v in Vehicles.List do
	Vehicles.ById[v.id] = v
end

-- The code each vehicle has in a saved Grand Prix lap (Services/Leaderboards: the stored value is
-- milliseconds × 100 + this code, in the LB_GPLap_v1 board). Fixed for good: a code is never
-- reused or changed, or old records would name the wrong car. They were the ladder `order` until
-- the Grand Prix Motorbike came in before the GP-1 (2026-12-01) and moved the orders after it;
-- a new vehicle takes the next free code (under 100).
Vehicles.LAP_CODE = {
	RustyBike = 1,
	RoadBike = 2,
	RentalKart = 3,
	RacingKart = 4,
	F4 = 5,
	F3 = 6,
	F2 = 7,
	F1 = 8,
	F1Evo = 9,
	F1Champion = 10,
	Heritage76 = 11,
	Moto = 12,
	Hypercar = 20,
	AeroFormula = 21,
	Helicopter = 22,
} :: { [string]: number }
do
	local seen: { [number]: string } = {}
	for _, v in Vehicles.List do
		local code = Vehicles.LAP_CODE[v.id]
		assert(code and code >= 1 and code <= 99 and code == math.floor(code), "Vehicles.LAP_CODE: no code for " .. v.id)
		assert(seen[code] == nil, "Vehicles.LAP_CODE: " .. v.id .. " reuses " .. tostring(seen[code]) .. "'s code")
		seen[code] = v.id
	end
end

-- What the UI calls each class: whole words, never "GP" or "AERO" (the class keys stay as they are
-- for the code that checks them).
Vehicles.CLASS_NAMES = {
	Bicycle = "Bicycle",
	Kart = "Kart",
	Formula = "Formula",
	Motorbike = "Motorbike",
	GP = "Grand Prix",
	Hyper = "Hypercar",
	Aero = "Flying Car",
	Helicopter = "Helicopter",
} :: { [string]: string }

function Vehicles.className(v: Vehicle): string
	return Vehicles.CLASS_NAMES[v.class] or v.class
end

-- True when `v` may be driven on a plot whose track is tier `tier` (VehicleService and the Tablet
-- both ask this).
function Vehicles.allowedOn(v: Vehicle, tier: number): boolean
	local off = v.offTracks
	return v.minTrackTier <= tier and not (off ~= nil and table.find(off, tier) ~= nil)
end

-- True when `v` is barred from tier `tier` by offTracks (too big), not by minTrackTier.
function Vehicles.tooBigFor(v: Vehicle, tier: number): boolean
	local off = v.offTracks
	return off ~= nil and table.find(off, tier) ~= nil
end

-- On-foot "vehicle" used for lap maths (WalkSpeed comes from shoe upgrades).
Vehicles.Foot = {
	id = "Foot",
	name = "On Foot",
	lapMult = 1,
}

return Vehicles
