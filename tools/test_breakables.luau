--!strict
-- Breakable props (Config/Breakables): the speed a car gives up by prop and car weight, and the
-- server's hit checks. From the repo root: luau tools/test_breakables.luau
local B = require("../src/shared/Config/Breakables")

local failures = 0
local checks = 0
local function check(ok: boolean, what: string)
	checks += 1
	if not ok then
		failures += 1
		print("FAIL " .. what)
	end
end
local function near(a: number, b: number, tol: number): boolean
	return math.abs(a - b) <= tol
end

-- the owner's picks: a Rental Kart (165 kg with its driver) loses about 1 % on a bush, 5 % on a
-- bench and 15 % on a lamp post; heavier cars lose less
local KART, F1 = 165, 798
check(near(B.speedLoss(KART, "Bush"), 0.01, 0.004), ("kart bush %.3f"):format(B.speedLoss(KART, "Bush")))
check(near(B.speedLoss(KART, "Hedge"), 0.01, 0.004), "kart hedge")
check(near(B.speedLoss(KART, "Bench"), 0.05, 0.01), ("kart bench %.3f"):format(B.speedLoss(KART, "Bench")))
check(near(B.speedLoss(KART, "Lamp"), 0.15, 0.01), ("kart lamp %.3f"):format(B.speedLoss(KART, "Lamp")))
for kind in B.Kinds do
	check(B.speedLoss(F1, kind) < B.speedLoss(KART, kind), "heavier car loses less: " .. kind)
	check(B.speedLoss(KART, kind) > 0 and B.speedLoss(KART, kind) < 0.2, "loss in range: " .. kind)
end
check(B.speedLoss(KART, "Nothing") == 0, "unknown kind loses nothing")
check(B.speedLoss(KART, "Lamp") > B.speedLoss(KART, "Bench") and B.speedLoss(KART, "Bench") > B.speedLoss(KART, "Bush"), "lamp > bench > bush")

-- server checks: near enough, fast enough, honest speed
check((B.plausible(4, 1, 30, 30)), "a plain hit passes")
check(not (B.plausible(4, 1, 30, B.MIN_SPEED * 0.5)), "too slow is refused")
check(not (B.plausible(4, 1, 10, 80)), "a claimed speed far over the server's is refused")
check((B.plausible(4, 1, 0, 20)), "a car the server still sees stopped (lag) may hit at 20")
check(not (B.plausible(200, 1, 30, 30)), "a prop far from the car is refused")
check((B.plausible(1 + B.REACH + 30 * B.LAG - 0.1, 1, 30, 30)), "the reach allows half a second of travel")
check(not (B.plausible(0 / 0, 1, 30, 30)), "NaN is refused")

-- timings the owner picked
check(B.DEBRIS_LIFE == 30 and B.RESPAWN == 180, "debris 30 s, back in 3 min")
check(B.MAX_DEBRIS_TOUCH <= B.MAX_DEBRIS, "phones get the smaller debris cap")

if failures > 0 then
	error(("breakables: %d of %d checks failed"):format(failures, checks))
end
print(("breakables: %d checks passed"):format(checks))
