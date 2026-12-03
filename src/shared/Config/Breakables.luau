--!strict
-- Breakable street furniture (DESIGN "Breakable props"). A car that hits a tagged prop at
-- MIN_SPEED or more breaks it: benches and crates splinter, lamp posts snap at the base and
-- topple, hedges and bushes are knocked flat, cones, chairs and junk scatter. The car gives up
-- the share of its speed the prop's weight takes (`speedLoss`). Slower than MIN_SPEED the prop
-- is solid and the car just bumps it.
--
-- Contract (builders, Build/Breakable):
--   * a Model (or a single BasePart) tagged TAG, attribute "Breakable" = a key of Kinds, its
--     pivot at the ground under the prop;
--   * parts with attribute "Stay" stay standing (a lamp's base block), seen but no longer solid;
--   * the part with attribute "Pole" is what snaps (Topple): a stub stays, the rest falls;
--   * ObjectValues named "Linked" point at models that fall with it (a yard pole's bulb strings).
-- Server (Services/Breakables): validates the driver's HitProp, then sets "BrokenAt"
-- (workspace:GetServerTimeNow()) and "HitVel" on the prop; clears both RESPAWN s later once the
-- spot is clear. Clients (Controllers/Breakables) draw their own debris from those attributes.
local Breakables = {}

Breakables.TAG = "Breakable"

export type Style = "Splinter" | "Scatter" | "Topple" | "Flatten"
export type Kind = {
	mass: number, -- kg the car shoves out of its way (momentum exchange plus the break itself)
	style: Style,
}

-- Masses are tuned so the Rental Kart (165 kg with its driver) loses about 1 % on a bush, 5 % on
-- a bench and 15 % on a lamp post; an 800 kg formula car loses a fifth of that.
Breakables.Kinds = {
	Bench = { mass = 9, style = "Splinter" } :: Kind,
	Crate = { mass = 5, style = "Splinter" } :: Kind,
	Cafe = { mass = 5, style = "Scatter" } :: Kind,
	Chair = { mass = 2, style = "Scatter" } :: Kind,
	Cone = { mass = 0.6, style = "Scatter" } :: Kind,
	Junk = { mass = 6, style = "Scatter" } :: Kind,
	Lamp = { mass = 29, style = "Topple" } :: Kind,
	YardPole = { mass = 22, style = "Topple" } :: Kind,
	Hedge = { mass = 1.6, style = "Flatten" } :: Kind,
	Bush = { mass = 1.2, style = "Flatten" } :: Kind,
}

Breakables.MIN_SPEED = 9 -- studs/s (14 km/h)
Breakables.DEBRIS_LIFE = 30 -- s before loose pieces fade
Breakables.FADE = 1.5 -- s
Breakables.RESPAWN = 180 -- s after the hit
Breakables.RESPAWN_CLEAR = 8 -- studs past the prop's own reach that must hold no car or walker
Breakables.RESPAWN_RETRY = 5 -- s between respawn checks
Breakables.PREDICT_TIMEOUT = 2.5 -- s a client waits for the server to confirm its own hit
Breakables.MAX_DEBRIS = 160 -- loose local parts per client (100 on a phone)
Breakables.MAX_DEBRIS_TOUCH = 100
Breakables.DEBRIS_RANGE = 320 -- studs from the camera: farther breaks just vanish
Breakables.HEDGE_SECTION = 6 -- studs: promenade hedges are built in sections this long

-- Server checks on a reported hit
Breakables.REACH = 14 -- studs past the prop's own radius the chassis may be (the car moves on)
Breakables.LAG = 0.5 -- s of travel allowed for the report's latency
-- studs/s the driver's claimed speed may add over the server's view when the reach is worked out
-- (the server's copy lags a car that is speeding up): a claim alone never stretches the reach
Breakables.LAG_GAIN = 20
-- The car's speed for the reach is never taken from its replicated velocity alone (the driver's
-- client owns the chassis and can write any velocity): the server samples every car's position
-- each TRACK_PERIOD s and keeps TRACK_KEEP s of them; the reach uses the lower of the velocity
-- and the ground the car really covered in the last LAG s (trackSpeed).
Breakables.TRACK_PERIOD = 0.1
Breakables.TRACK_KEEP = 1
-- studs the chassis may be above the prop's top or below its foot (a tall car's chassis sits a
-- few studs over a low hedge), plus the height it really climbed or dropped in the last LAG s
Breakables.CLIMB = 8
-- Not too often: hits cost RATE_COST (1 unless listed) and a player may spend RATE per
-- RATE_WINDOW, with at most RATE_MAX_HITS hits of any kind. The densest line is a promenade
-- hedge row: a lamp every 60 studs and eight 6-stud hedge sections between them (3 per 60
-- studs), so the fastest car (the Apex Hypercar, 200 studs/s) along it spends about 30 per window.
Breakables.RATE = 36
Breakables.RATE_WINDOW = 3
Breakables.RATE_MAX_HITS = 100
Breakables.RATE_COST = { Hedge = 0.25, Bush = 0.25, Cone = 0.25 } :: { [string]: number }

-- The share of its speed a car of `carKg` gives up breaking `kind` (0..1).
function Breakables.speedLoss(carKg: number, kind: string): number
	local k = Breakables.Kinds[kind]
	if not k then
		return 0
	end
	return k.mass / (math.max(carKg, 1) + k.mass)
end

export type Track = { { t: number, p: Vector3 } }

-- How fast the car really moved (flat studs/s, vertical studs/s), from the server's samples
-- `track` (oldest first) to its position `pos` now: the straight line from the newest sample at
-- least LAG old (or the oldest there is). No usable history reads as stopped.
function Breakables.trackSpeed(track: Track?, pos: Vector3, now: number): (number, number)
	if not track or #track == 0 then
		return 0, 0
	end
	local from = track[1]
	for i = #track, 1, -1 do
		if now - track[i].t >= Breakables.LAG then
			from = track[i]
			break
		end
	end
	local dt = now - from.t
	if dt < Breakables.TRACK_PERIOD * 0.5 then
		return 0, 0
	end
	local dx, dy, dz = pos.X - from.p.X, pos.Y - from.p.Y, pos.Z - from.p.Z
	return math.sqrt(dx * dx + dz * dz) / dt, math.abs(dy) / dt
end

-- Whether the chassis is near enough in height: `gap` studs above the prop's top or below its
-- foot (0 when level with it), `climb` the vertical speed the server saw (studs/s).
function Breakables.plausibleHeight(gap: number, climb: number, cap: number): boolean
	if gap ~= gap or climb ~= climb then
		return false
	end
	return gap <= Breakables.CLIMB + math.min(climb, cap) * Breakables.LAG
end

-- Whether a reported hit is believable. `dist`: flat distance from the car's chassis (as the
-- server sees it) to the prop's pivot; `radius`: the prop's own reach; `serverSpeed`: the
-- chassis speed the server sees; `claimed`: the speed the driver reports; `cap`: the car's own
-- speed cap (the speed guard's, top speed x 1.35 + 20). The claim is held to the cap, not to the
-- server's view: that lags the driver by a few tenths of a second (in Studio Play a car launched
-- at 37 studs/s still read 0 on the server when it hit a lamp 0.3 s later). The reach, though,
-- comes from the server's speed, plus at most LAG_GAIN of the claim: a car parked or creeping
-- with a made-up 250 studs/s must not break props 150 studs away. The server's speed is held to
-- the cap as well.
function Breakables.plausible(dist: number, radius: number, serverSpeed: number, claimed: number, cap: number): (boolean, string?)
	if claimed ~= claimed or serverSpeed ~= serverSpeed or dist ~= dist then
		return false, "nan"
	end
	if claimed < Breakables.MIN_SPEED * 0.9 then
		return false, "slow"
	end
	if claimed > cap then
		return false, "speed"
	end
	serverSpeed = math.min(serverSpeed, cap)
	local speed = math.max(serverSpeed, math.min(claimed, serverSpeed + Breakables.LAG_GAIN))
	local reach = radius + Breakables.REACH + speed * Breakables.LAG
	if dist > reach then
		return false, "far"
	end
	return true, nil
end

export type RateLog = { { t: number, cost: number } }

-- Whether one more hit on a prop of `kind` at time `now` (s) fits the player's rate budget;
-- when it does it is logged in `log` (the player's recent hits, oldest first).
function Breakables.rateAllow(log: RateLog, now: number, kind: string): boolean
	while #log > 0 and now - log[1].t > Breakables.RATE_WINDOW do
		table.remove(log, 1)
	end
	local cost = Breakables.RATE_COST[kind] or 1
	local spent = 0
	for _, h in log do
		spent += h.cost
	end
	if #log >= Breakables.RATE_MAX_HITS or spent + cost > Breakables.RATE + 1e-6 then
		return false
	end
	table.insert(log, { t = now, cost = cost })
	return true
end

-- Clamp a reported velocity to the car's speed cap.
function Breakables.clampVelocity(v: Vector3, cap: number): Vector3
	local m = v.Magnitude
	if m > cap and m > 0 then
		return v * (cap / m)
	end
	return v
end

return Breakables
