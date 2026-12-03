--!strict
-- Every purchasable plot upgrade (cash-priced). Pure data so tools/sim.luau can run it.
--
-- Branches: "Track" (layouts + trackside, and land), "Facility" (team HQ building), "Team"
-- (vehicles, running gear, drivers, crew). Land items (effects.land) grow the owned patch of the
-- plot (Config/Land holds the rects); each track layout and the far annexes require their land. Builders read ownership by item id, so item ids double as
-- visual feature flags (e.g. Track builder draws kerbs when "t_kerbs" is owned).
--
-- Bonus points are additive percentages applied to all lap cash (player + AI):
--   fans (bleachers/grandstands), sponsors (boards/banners/hospitality), prestige (everything else).

export type Effects = {
	fans: number?,
	sponsors: number?,
	prestige: number?,
	trackTier: number?,
	vehicle: string?,
	walkSpeed: number?,
	aiDrivers: number?,
	facilityStage: number?,
	land: number?, -- Config/Land level this buys
}

export type Item = {
	id: string,
	name: string,
	branch: string,
	price: number,
	requires: { string },
	rebirth: number, -- minimum rebirths to see/buy it
	effects: Effects,
	desc: string,
	order: number, -- filled in below (catalog order)
	-- out of reach on purpose (the Sky Shuttle): not part of a complete plot (Progress.isComplete),
	-- the plot completion count or the economy sim's shopping list
	luxury: boolean?,
}

local Catalog = {}

-- Rebirth ("New Season") rules
Catalog.REBIRTH_CASH_BASE = 7_000_000 -- cash needed on top of a complete plot, times REBIRTH_CASH_GROWTH^rebirths
Catalog.REBIRTH_CASH_GROWTH = 1.6
Catalog.REBIRTH_MULT_STEP = 0.8 -- +0.5x lap cash per rebirth (additive)
Catalog.MAX_GATED_REBIRTH = 3 -- the plot is "maxed" once R3 content is bought

local function item(id: string, name: string, branch: string, price: number, requires: { string }, effects: Effects, desc: string, rebirth: number?): Item
	return {
		id = id,
		name = name,
		branch = branch,
		price = price,
		requires = requires,
		rebirth = rebirth or 0,
		effects = effects,
		desc = desc,
		order = 0,
	}
end

Catalog.Items = {
	-- ───────────── Season start: on foot on the dirt loop ─────────────
	item("t_junk", "Clear the Junk", "Track", 50, {}, { prestige = 4 }, "Haul the scrap tyres and rubbish off the infield."),
	item("shoes1", "Running Shoes", "Team", 25, {}, { walkSpeed = 19 }, "Proper trainers. Run laps faster and unlock sprinting."),
	item("t_cones", "Cone Markers", "Track", 70, { "t_junk" }, { prestige = 4 }, "Orange cones mark the racing line."),
	item("f_chair", "Plastic-Chair Pit Wall", "Facility", 75, {}, { prestige = 4 }, "Two chairs, one umbrella, zero budget."),
	item("shoes2", "Trail Runners", "Team", 80, { "shoes1" }, { walkSpeed = 22 }, "Grippy, light, quick."),
	item("t_hay", "Hay Bale Barriers", "Track", 85, { "t_cones" }, { prestige = 6 }, "Straw bales soften the corners."),
	-- owner, 2026-12-03: the Running Shoes come before the bike (first buy $25, then the Rusty Roadster)
	item("v_RustyBike", "Rusty Roadster", "Team", 40, { "shoes1" }, { vehicle = "RustyBike" }, "A squeaky old bicycle. Faster than running!"),
	item("f_door", "Owner Door", "Facility", 400, {}, { prestige = 3 }, "A laser door in team colours on the gate. Lock your paddock or let only friends in."),
	item("t_yardlights", "Yard Lights", "Track", 120, { "t_junk" }, { prestige = 4 }, "Work lights on wooden poles and a string of bulbs, run off an old generator. Lap the yard after dark."),
	item("l_back", "Back Field", "Track", 150, {}, { land = 1, prestige = 3 }, "The weedy field behind the loop. Room to grow."),
	item("t_startline", "Painted Start Line", "Track", 330, { "t_junk" }, { prestige = 6 }, "A wobbly spray-painted chequered line."),
	item("f_lamp", "Work Lamp", "Facility", 380, { "f_chair" }, { prestige = 5 }, "A single flickering floodlamp for night laps."),
	item("t_chairs", "Folding Chairs", "Track", 400, { "t_hay" }, { fans = 8 }, "Your first fans bring their own chairs."),
	item("f_tools", "Toolbox & Tyre Stack", "Facility", 450, { "f_chair" }, { prestige = 6 }, "Spanners, a jack, and a pile of used tyres."),
	item("v_RoadBike", "Carbon Sprint Bike", "Team", 500, { "v_RustyBike" }, { vehicle = "RoadBike" }, "A featherweight carbon racing bike."),
	item("l_west", "West Lot", "Track", 450, { "l_back" }, { land = 2, prestige = 3 }, "The rubble lot past the west fence."),
	item("t_sign1", "Hand-Painted Sponsor Sign", "Track", 800, { "t_startline" }, { sponsors = 8 }, "The local garage pays for a plywood sign."),
	item("shoes3", "Carbon Spikes", "Team", 1_000, { "shoes2" }, { walkSpeed = 25 }, "Featherweight racing spikes."),
	item("v_RentalKart", "Rental Kart", "Team", 1_200, { "v_RoadBike" }, { vehicle = "RentalKart" }, "Your first engine. Bumper-ringed and loud."),
	item("l_east", "East Lot", "Track", 600, { "l_west" }, { land = 3, prestige = 4 }, "The scrubland east of the yard. Enough room for a kart circuit."),

	-- ───────────── Kart circuit era ─────────────
	item("t_kart", "Kart Circuit", "Track", 3_000, { "t_hay", "t_startline", "l_east" }, { trackTier = 1 }, "Tarmac at last: a twisty kart track with a hairpin."),
	item("f_workshop", "Steel Workshop", "Facility", 8_000, { "f_tools" }, { facilityStage = 1, prestige = 8 }, "Swap the shipping container for a real workshop."),
	item("t_tyrewall", "Tyre Walls", "Track", 9_000, { "t_kart" }, { prestige = 8 }, "Stacked, belted tyre barriers."),
	item("t_kerbs", "Red & White Kerbs", "Track", 9_500, { "t_kart" }, { prestige = 9 }, "Proper kerbs at every apex and exit."),
	item("t_bleach1", "Wooden Bleachers", "Track", 10_000, { "t_chairs", "t_kart" }, { fans = 12 }, "Rough plank bleachers along the straight."),
	-- AI drivers (owner, 2026-12-01: up to five, all from the kart days on). The first needs what the
	-- Shifter Kart needs; each next one needs only the one before, so their pads share one HQ spot
	-- (Land ROLE "driver"). Prices are hand-tuned with tools/sim.luau like land (ladder 4K / 60K /
	-- 400K / 3M / 20M; the first was 11K until the 2026-12-02 pacing pass), so check the diff after
	-- tools/apply_prices.py. a_driver5 must stay before t_crew (calibrate's last anchor).
	-- 2026-12-02 pacing pass (docs/TIME_TO_MAX.md "What to change" 1, 2, 3, 5), with the owner's
	-- 2026-12-03 order (Running Shoes 25 first, then the Rusty Roadster 40, which requires them):
	-- East Lot 600, Sponsor Sign 800, Carbon Spikes 1K, Rental Kart 1.2K, Kart Circuit 3K, Reserve
	-- Driver 4K, Shifter Kart 12K and Cigar Classic 35K are hand-set from tools/sim_players.luau, so
	-- the shoes then the Rusty Roadster are the first buys and passive income comes early; tools/calibrate.luau would
	-- undo them, so put them back after tools/apply_prices.py.
	item("a_driver1", "Hire Reserve Driver", "Team", 4_000, { "v_RentalKart", "t_kart" }, { aiDrivers = 1 }, "A driver who laps your track on their own. Their winnings go straight into your cash."),
	item("f_emblem", "Team Emblem Sign", "Facility", 18_000, { "f_workshop" }, { prestige = 8 }, "Your team crest, lit up on the workshop."),
	item("v_RacingKart", "Shifter Kart", "Team", 12_000, { "v_RentalKart", "t_kart" }, { vehicle = "RacingKart" }, "Six gears and serious pace."),
	item("l_farm", "Old Farm", "Track", 30_000, { "l_east" }, { land = 4, prestige = 5 }, "The overgrown farmland out back. A club circuit fits here."),
	item("t_boards1", "Sponsor Boards", "Track", 38_000, { "t_sign1", "t_kart" }, { sponsors = 12 }, "Printed sponsor boards around the circuit."),
	item("f_bay2", "Second Garage Bay", "Facility", 40_000, { "f_workshop" }, { prestige = 9 }, "Room for a second car and a proper lift."),

	-- ───────────── Club circuit era ─────────────
	item("t_club", "Club Circuit", "Track", 45_000, { "t_kerbs", "t_tyrewall", "l_farm" }, { trackTier = 2 }, "A proper club circuit with sweeping esses."),
	item("t_gravel", "Gravel Traps", "Track", 50_000, { "t_club" }, { prestige = 10 }, "Gravel run-off on the fast corners."),
	item("t_armco", "Armco Guardrail", "Track", 55_000, { "t_club" }, { prestige = 10 }, "Double steel guardrail on posts."),
	-- on sale from the Kart Circuit with the Shifter Kart (owner, 2026-12-01); listed here, after the
	-- Club Circuit, so tools/calibrate's anchors (t_club, then v_F4) stay in order
	item("v_F4", "Cigar Classic", "Team", 35_000, { "v_RacingKart", "t_kart" }, { vehicle = "F4" }, "Your first single-seater: a sixties racer on wire wheels."),
	item("a_driver2", "Hire Second Driver", "Team", 60_000, { "a_driver1" }, { aiDrivers = 2 }, "A second driver lapping for your team. Doubles your passive income."),
	item("f_factory", "Factory Floor", "Facility", 65_000, { "f_bay2", "l_west" }, { facilityStage = 2, prestige = 12 }, "A clean white build hall with car lifts."),
	item("t_stand1", "Steel Grandstand", "Track", 140_000, { "t_bleach1", "t_club" }, { fans = 16 }, "Tiered steel seating for a real crowd."),
	item("t_lights", "Start-Light Gantry", "Track", 150_000, { "t_club" }, { prestige = 10 }, "Five red lights over the grid."),
	item("f_lobby", "Reception & Trophy Cabinet", "Facility", 160_000, { "f_factory" }, { prestige = 10 }, "A lobby with a glass cabinet for your trophies."),
	item("t_banners", "Sponsor Banners", "Track", 170_000, { "t_boards1", "t_club" }, { sponsors = 14 }, "Big vinyl banners on the fences."),
	-- needs the Club Circuit too: it can't lap the Kart Circuit (minTrackTier 2), so it is never for sale before it can drive
	item("v_F3", "Formula 3", "Team", 180_000, { "v_F4", "t_club" }, { vehicle = "F3" }, "High nose, one big rear wing and a V6."),
	item("l_hill", "Hillside", "Track", 200_000, { "l_farm" }, { land = 5, prestige = 6 }, "The far hillside. Room for a national circuit."),
	item("f_floor2", "Design Office (Floor 2)", "Facility", 270_000, { "f_lobby" }, { facilityStage = 3, prestige = 12 }, "A second storey of engineers and airflow screens."),

	-- ───────────── National circuit era ─────────────
	item("t_national", "National Circuit", "Track", 300_000, { "t_gravel", "t_armco", "t_lights", "l_hill" }, { trackTier = 3 }, "A national-grade circuit with a fast back section."),
	item("t_pitlane", "Pit Lane & Pit Wall", "Track", 330_000, { "t_national" }, { prestige = 12 }, "Pit lane, boxes and a pit-wall stand."),
	item("t_runoff", "Run-off Stripes", "Track", 350_000, { "t_national" }, { prestige = 10 }, "Blue and red painted run-off."),
	item("a_driver3", "Hire Third Driver", "Team", 400_000, { "a_driver2" }, { aiDrivers = 3 }, "A third driver lapping for your team. Every driver earns as much as the first."),
	item("t_stand2", "Covered Grandstand", "Track", 400_000, { "t_stand1", "t_national" }, { fans = 20 }, "A grandstand with a cantilever roof in team colours."),
	item("f_glass", "Glass Facade", "Facility", 450_000, { "f_floor2" }, { prestige = 12 }, "Floor-to-ceiling glass and steel."),
	item("v_F2", "Formula 2", "Team", 500_000, { "v_F3", "t_national" }, { vehicle = "F2" }, "Low nose, dark sidepods, turbo V6 and an overtaking wing."),
	item("t_led", "LED Sponsor Boards", "Track", 550_000, { "t_banners", "t_national" }, { sponsors = 18 }, "Animated LED boards around the lap."),
	item("f_sim", "Simulator Room", "Facility", 600_000, { "f_floor2" }, { prestige = 12 }, "A cockpit on a motion rig with a wrap-around screen."),
	item("l_estate", "The Whole Estate", "Track", 700_000, { "l_hill" }, { land = 6, prestige = 6 }, "Every last acre, fence to fence. A championship circuit needs it."),
	item("t_tower", "Timing Tower", "Track", 750_000, { "t_national" }, { prestige = 12 }, "A tower showing your lap record."),
	item("t_foam", "Foam Barrier Blocks", "Track", 800_000, { "t_national" }, { prestige = 12 }, "Modern energy-absorbing barriers in team colours."),
	item("f_windtunnel", "Wind Tunnel Wing", "Facility", 850_000, { "f_sim", "l_farm" }, { prestige = 14 }, "A wind tunnel with a scale model on a sting."),
	item("t_flood", "Floodlight Pylons", "Track", 900_000, { "t_national" }, { prestige = 14 }, "Truss floodlights for night racing."),
	item("f_floor3", "Trophy Hall (Floor 3)", "Facility", 950_000, { "f_glass" }, { facilityStage = 4, prestige = 14 }, "A third storey to show off every trophy."),

	-- ───────────── Grand Prix era ─────────────
	item("t_gp", "Championship Circuit", "Track", 1_000_000, { "t_pitlane", "t_foam", "t_tower", "l_estate" }, { trackTier = 4 }, "A full championship circuit on your own plot. The big leagues."),
	-- the race motorbike before the GP-1 (owner, play-test 2026-12-01): laps the National Circuit
	-- like the Formula 2; the GP-1 now needs it
	item("v_Moto", "Grand Prix Motorbike", "Team", 1_800_000, { "v_F2", "t_national" }, { vehicle = "Moto" }, "Full fairing, winglets, slick tyres and a screaming four-cylinder. Tuck in and lean."),
	item("a_driver4", "Hire Fourth Driver", "Team", 3_000_000, { "a_driver3" }, { aiDrivers = 4 }, "A fourth driver in your best car. One more share of passive income on every lap."),
	item("v_F1", "GP-1", "Team", 3_500_000, { "v_Moto", "t_gp" }, { vehicle = "F1" }, "The pinnacle of motorsport."),
	item("t_stand3", "Main Straight Grandstand", "Track", 4_500_000, { "t_stand2", "t_gp" }, { fans = 24 }, "A huge covered stand over the start straight."),
	item("t_screen", "Giant LED Screen", "Track", 5_000_000, { "t_gp" }, { fans = 14 }, "A big screen replaying your laps."),
	item("f_ribbon", "Facade LED Ribbon", "Facility", 5_500_000, { "f_floor3" }, { prestige = 14 }, "Team-colour light strips wrap the building."),
	item("t_bridge", "Sponsor Footbridge", "Track", 6_000_000, { "t_gp" }, { sponsors = 20 }, "A branded bridge over the main straight."),
	item("t_fence", "Debris Fencing", "Track", 6_500_000, { "t_gp" }, { prestige = 12 }, "Tall catch fencing behind the barriers."),
	item("f_hospitality", "Hospitality Suite", "Facility", 7_000_000, { "f_floor3" }, { sponsors = 20 }, "A rooftop lounge for VIP guests."),
	item("t_podium", "Podium", "Track", 7_500_000, { "t_gp" }, { prestige = 14 }, "A three-step podium with champagne."),
	item("f_helipad", "Rooftop Helipad", "Facility", 8_000_000, { "f_hospitality" }, { prestige = 16 }, "A helicopter lands on your roof."),
	-- the owner (2026-11-22): a helicopter that really flies, priced far out of reach; cash only (no
	-- Robux pass), on its pad on the helipad. 2026-11-23: $100B (was $999T), a late-game goal.
	-- Format.cash shows it as $100B.
	item("v_Helicopter", "Sky Shuttle", "Team", 100_000_000_000, { "f_helipad" }, { vehicle = "Helicopter" }, "A real helicopter that lives on your helipad."),
	item("t_nightrig", "Night Race LED Rig", "Track", 8_500_000, { "t_flood", "t_gp" }, { prestige = 18 }, "LED ribbons outline the whole circuit at night."),
	item("a_driver5", "Hire Fifth Driver", "Team", 20_000_000, { "a_driver4" }, { aiDrivers = 5 }, "Your fifth and last seat: five drivers lapping your track while you race."),
	item("t_crew", "Pit Crew", "Team", 9_000_000, { "t_pitlane", "t_gp" }, { prestige = 14 }, "A full pit crew in team overalls."),

	-- ───────────── Rebirth-gated (New Season) content ─────────────
	item("v_F1Evo", "GP-1 Evo", "Team", 14_000_000, { "v_F1" }, { vehicle = "F1Evo" }, "Season-two aero package.", 1),
	item("f_floor4", "Esports Lounge (Floor 4)", "Facility", 18_000_000, { "f_floor3" }, { facilityStage = 5, prestige = 16 }, "A fourth storey of sim rigs and screens.", 1),
	item("t_arch", "LED Hotel Arch", "Track", 20_000_000, { "t_gp" }, { prestige = 18 }, "A colour-cycling LED arch over the track.", 1),
	item("v_F1Champion", "GP-1 Champion", "Team", 27_000_000, { "v_F1Evo" }, { vehicle = "F1Champion" }, "Title-winning spec with gold pinstripes.", 2),
	item("f_museum", "Heritage Museum", "Facility", 35_000_000, { "f_floor4", "l_hill" }, { prestige = 18 }, "Every car you've owned, on plinths.", 2),
	item("f_lake", "Reflecting Lake", "Facility", 38_000_000, { "f_floor3" }, { prestige = 18 }, "A mirror-still lake in front of headquarters.", 2),
	item("v_Heritage76", "Heritage '76", "Team", 50_000_000, { "v_F1Champion" }, { vehicle = "Heritage76" }, "A tall-airbox legend from the golden era.", 3),
	item("f_skylounge", "Sky Lounge (Floor 5)", "Facility", 55_000_000, { "f_floor4" }, { facilityStage = 6, prestige = 20 }, "A glass penthouse with a view of the whole lap.", 3),
	item("t_harbour", "Harbour & Fireworks", "Track", 60_000_000, { "t_arch" }, { fans = 20 }, "Yachts in the harbour and fireworks on new lap records.", 3),
} :: { Item }

-- Items out of reach on purpose (see Item.luxury).
local LUXURY: { [string]: boolean } = { v_Helicopter = true }

Catalog.ById = {} :: { [string]: Item }
for i, it in Catalog.Items do
	it.order = i
	if LUXURY[it.id] then
		it.luxury = true
	end
	assert(Catalog.ById[it.id] == nil, "duplicate catalog id " .. it.id)
	Catalog.ById[it.id] = it
end
for _, it in Catalog.Items do
	for _, req in it.requires do
		assert(Catalog.ById[req], ("%s requires unknown item %s"):format(it.id, req))
	end
end

-- Vehicle purchase item id for a vehicle id ("F1" -> "v_F1").
function Catalog.vehicleItemId(vehicleId: string): string
	return "v_" .. vehicleId
end

return Catalog
