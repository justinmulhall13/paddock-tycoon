--!strict
-- Shared run-to-grab drops on the public boulevard. First player to touch one gets it.
-- Value is "seconds of the grabber's own income" with a floor, so drops stay worth it all game.

export type Rarity = {
	key: string,
	name: string,
	weight: number, -- relative spawn weight when a timed drop rolls
	seconds: number, -- seconds of income awarded
	boostMinutes: number?, -- optional 2x boost instead of extra cash
	lifetime: number, -- seconds before it despawns
	beam: string, -- hex colour for the light pillar
}

local Drops = {}

Drops.SPAWN_INTERVAL = { 22, 34 } -- seconds between timed rolls (server-wide)
Drops.MAX_ACTIVE = 5
Drops.MIN_VALUE = 25
Drops.PICKUP_RADIUS = 7 -- server check, studs from the drop to the character root
Drops.MIN_SPAWN_DISTANCE = 45 -- from any player, so nobody camps a spawn
Drops.AFK_SECONDS = 300 -- AFK players can't collect
Drops.RAIN_EVERY = { 1500, 2100 } -- natural Cash Rain every 25-35 min
Drops.RAIN_PICKUPS = 36
Drops.RAIN_DURATION = 40
Drops.RAIN_SECONDS_EACH = 8

Drops.Rarities = {
	{ key = "Cash", name = "Cash Bag", weight = 78, seconds = 20, lifetime = 40, beam = "#3DDC84" },
	{ key = "Crate", name = "Sponsor Crate", weight = 18, seconds = 90, lifetime = 45, beam = "#4FA3FF" },
	{ key = "GoldenNut", name = "Golden Wheel Nut", weight = 4, seconds = 300, boostMinutes = 5, lifetime = 50, beam = "#FFC72C" },
} :: { Rarity }

Drops.ByKey = {} :: { [string]: Rarity }
for _, r in Drops.Rarities do
	Drops.ByKey[r.key] = r
end

return Drops
