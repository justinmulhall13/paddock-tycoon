--!strict
-- Plot lap records: the HUD and the save must agree (play-test 2026-11-23: "after many clean laps
-- the HUD sometimes shows a new record but the record is not stored"). Run from the repo root:
--   luau tools/test_lap_record.luau
-- Services/Laps clocks a lap on its 10 Hz tick, so steady laps differ only by sub-millisecond
-- jitter. The old rule (raw float compare) called such a lap a record while the best on screen and
-- in the save stayed the same 0:12.142. Checks:
--   * the old rule really makes those phantom records on a steady run (the bug reproduces)
--   * with Util/LapRecord, every lap the HUD calls a TRACK RECORD moves the shown best down by at
--     least 0.001 s, and every lap that moves the shown best is called a record
--   * the stored best is exactly what Format.lapTime shows (whole milliseconds) and matches the
--     best the Lap event sends
--   * first laps, equal times, saves holding sub-millisecond bests and bad saved values
local LapRecord = require("../src/shared/Util/LapRecord")
local Format = require("../src/shared/Util/Format")

local failures = 0
local function check(ok: boolean, msg: string, ...: any)
	if not ok then
		failures += 1
		print("FAIL " .. string.format(msg, ...))
	end
end

-- deterministic jitter (LCG), so the run is the same every time
local seed = 12345
local function rand(): number
	seed = (seed * 1103515245 + 12345) % 2147483648
	return seed / 2147483648
end

-- The HUD's call (UI/RaceHud onPlotLap): TRACK RECORD when the server says record and there was a
-- previous best to beat.
local function hudSaysRecord(info: { record: boolean, delta: number? }): boolean
	return info.record == true and info.delta ~= nil
end

-- 1. the old rule on a steady run: laps of 121 ticks plus up to +-0.9 ms of scheduling jitter
do
	local best: number? = nil
	local phantom = 0
	for _ = 1, 400 do
		local t = 12.1 + 0.042 + (rand() - 0.5) * 0.0018
		local prev = best
		local record = prev == nil or t < prev
		if record then
			best = t
			if prev ~= nil and Format.lapTime(prev) == Format.lapTime(t) then
				phantom += 1
			end
		end
	end
	check(phantom > 0, "the old raw-float rule should make phantom records on a steady run (got none)")
	print(("old rule: %d phantom records in 400 steady laps"):format(phantom))
end

-- 2. LapRecord on steady runs, mixed with genuinely quicker and slower laps
do
	seed = 777
	local stored: number? = nil
	local records, moves = 0, 0
	for i = 1, 2000 do
		local base = 12.142 - math.floor(i / 250) * 0.0007 -- the driver slowly finds time
		local t = base + (rand() - 0.5) * 0.0018 + (if rand() < 0.05 then 0.1 else 0)
		local before = stored
		local v = LapRecord.judge(before, t)
		-- the server stores the verdict and sends best = stored, delta = verdict.delta
		if v.record then
			stored = v.time
		end
		local sent = { record = v.record, delta = v.delta, best = stored }
		local shownBefore = if before then Format.lapTime(before) else nil
		local shownAfter = Format.lapTime(stored :: number)
		local moved = shownBefore ~= shownAfter
		if hudSaysRecord(sent) then
			records += 1
			check(moved, "lap %d: HUD says TRACK RECORD but the shown best stayed %s", i, shownAfter)
			check((v.delta :: number) <= -0.001 + 1e-9, "lap %d: record delta %s is not at least a millisecond", i, Format.delta(v.delta :: number))
		elseif before ~= nil then
			check(not moved, "lap %d: the shown best moved %s -> %s without a TRACK RECORD", i, tostring(shownBefore), shownAfter)
		end
		if moved then
			moves += 1
		end
		check(stored == LapRecord.ms(stored :: number), "lap %d: stored best %s is not whole milliseconds", i, tostring(stored))
		check(sent.best == stored and v.best == stored, "lap %d: the Lap event's best is not the stored best", i)
		check(v.time == LapRecord.ms(t), "lap %d: the reported lap time is not the shown one", i)
	end
	check(records > 0 and records == moves - 1, "records %d vs shown-best changes %d (the first lap sets it without a record banner)", records, moves)
	print(("LapRecord: %d records in 2000 laps, every one moved the shown best"):format(records))
end

-- 3. edge cases
do
	local first = LapRecord.judge(nil, 30.12345)
	check(first.record and first.delta == nil and first.time == 30.123, "first lap: record %s delta %s time %s", tostring(first.record), tostring(first.delta), tostring(first.time))
	local equal = LapRecord.judge(30.123, 30.1234)
	check(not equal.record and equal.delta == 0 and equal.best == 30.123, "an equal lap is not a record (delta %s)", tostring(equal.delta))
	-- a save from before the rule may hold a best finer than a millisecond
	local legacy = LapRecord.judge(12.1424, 12.1421)
	check(not legacy.record, "12.1421 must not beat a saved 12.1424 (both show 0:12.142)")
	local legacyBeat = LapRecord.judge(12.1424, 12.1414)
	check(legacyBeat.record and legacyBeat.time == 12.141 and legacyBeat.delta == -0.001, "12.1414 beats a saved 12.1424 by -0.001 (got %s)", tostring(legacyBeat.delta))
	local slower = LapRecord.judge(12.142, 12.3)
	check(not slower.record and slower.best == 12.142 and slower.delta == 0.158, "a slower lap keeps the best (delta %s)", tostring(slower.delta))
	for _, bad in { 0 / 0, -1, 0, math.huge } do
		local v = LapRecord.judge(bad, 20)
		check(v.record and v.delta == nil, "a bad saved best (%s) counts as none", tostring(bad))
	end
	-- a whole-millisecond best survives a round trip through the text shown on screen
	for _, t in { 12.142, 59.999, 61.001, 123.456 } do
		local shown = Format.lapTime(LapRecord.ms(t))
		local m, s, f = string.match(shown, "^(%d+):(%d+)%.(%d+)$")
		local back = tonumber(m) :: number * 60 + tonumber(s) :: number + tonumber(f) :: number / 1000
		check(math.abs(back - LapRecord.ms(t)) < 1e-9, "%s does not read back as %s", shown, tostring(t))
	end
end

if failures > 0 then
	error(("%d lap record check(s) failed"):format(failures))
end
print("all lap record tests passed")
