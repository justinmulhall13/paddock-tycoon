--!strict
-- Economy formulas shared by server, client (for display) and tools/sim.luau. Pure Luau.

local Economy = {}

Economy.AI_SHARE = 0.5 -- AI drivers earn this fraction of a player lap
Economy.AI_LAP_SLOWDOWN = 1.15 -- AI lap time vs a clean player lap in the same car
Economy.OFFLINE_SHARE = 0.25 -- of AI vault income while offline
Economy.OFFLINE_CAP_SECONDS = 8 * 3600
Economy.TROPHY_BONUS = 2 -- prestige points per trophy
Economy.STREAK_STEP = 0.05 -- +5% per consecutive clean lap
Economy.STREAK_MAX = 0.5 -- capped at +50%
Economy.VIP_MULT = 1.2
Economy.CASH_PASS_MULT = 2
Economy.GROUP_MULT = 1.1
Economy.MIN_LAP_FRACTION = 0.8 -- server rejects laps faster than length / (vmax * 1.25)

export type Bonus = { fans: number, sponsors: number, prestige: number, trophies: number }

function Economy.emptyBonus(): Bonus
	return { fans = 0, sponsors = 0, prestige = 0, trophies = 0 }
end

-- Sum bonus points from owned catalog items. `catalog` is Config.Catalog, `owned` a set of item ids.
function Economy.bonusFromOwned(catalog: any, owned: { [string]: any }, trophyCount: number?): Bonus
	local b = Economy.emptyBonus()
	for id in owned do
		local it = catalog.ById[id]
		if it then
			local e = it.effects
			b.fans += e.fans or 0
			b.sponsors += e.sponsors or 0
			b.prestige += e.prestige or 0
		end
	end
	b.trophies = (trophyCount or 0) * Economy.TROPHY_BONUS
	return b
end

function Economy.bonusPct(b: Bonus): number
	return b.fans + b.sponsors + b.prestige + b.trophies
end

function Economy.rebirthMult(rebirths: number, step: number): number
	return 1 + rebirths * step
end

function Economy.streakMult(cleanLaps: number): number
	return 1 + math.min(Economy.STREAK_MAX, math.max(0, cleanLaps - 1) * Economy.STREAK_STEP)
end

export type MultCtx = {
	rebirths: number,
	rebirthStep: number,
	cashPass: boolean,
	vip: boolean,
	group: boolean,
	boostMult: number, -- active timed boosts (dev products, drops), 1 when none
}

function Economy.globalMult(ctx: MultCtx): number
	local m = Economy.rebirthMult(ctx.rebirths, ctx.rebirthStep)
	if ctx.cashPass then
		m *= Economy.CASH_PASS_MULT
	end
	if ctx.vip then
		m *= Economy.VIP_MULT
	end
	if ctx.group then
		m *= Economy.GROUP_MULT
	end
	return m * (ctx.boostMult or 1)
end

-- Cash for one completed lap.
function Economy.lapCash(lapBase: number, lapMult: number, bonusPct: number, globalMult: number, streak: number?): number
	return lapBase * lapMult * (1 + bonusPct / 100) * globalMult * (streak or 1)
end

-- Expected lap time for a speed (studs/s) on a track of `length` studs.
function Economy.lapTime(length: number, vmax: number, cornerFactor: number): number
	return length / math.max(1, vmax * cornerFactor)
end

-- Server sanity floor for a lap: nothing legit is faster than this.
function Economy.minLapTime(length: number, vmax: number): number
	return length / (vmax * 1.3)
end

-- Drop value in seconds of the player's current income rate (min floor so early drops still feel good).
Economy.DropSeconds = {
	Cash = 20,
	Crate = 90,
	GoldenNut = 300,
	CashRain = 6, -- per pickup during a Cash Rain event
}
Economy.DROP_MIN_VALUE = 15

return Economy
