--!strict
-- Plot lap records, judged the way they are shown. Services/Laps times a lap on its 10 Hz tick, so
-- on a steady-pace oval most laps take the same number of ticks and differ only by a fraction of a
-- millisecond of scheduling jitter. Compared as raw floats, such a lap "beat" the best: the HUD
-- said TRACK RECORD (delta -0.000) while the best it showed and the save kept read the same
-- 0:12.142, so the record looked unsaved (owner, play-test 2026-11-23). Every lap time is now
-- rounded to the whole millisecond that Format.lapTime and Format.delta show, before it is
-- compared, stored or sent, so a record always moves the shown best by at least 0.001 s and the
-- stored best is exactly the one on screen. Pure Luau: tools/test_lap_record.luau checks it.

local LapRecord = {}

-- Seconds rounded to the whole millisecond (as Format.lapTime rounds).
function LapRecord.ms(seconds: number): number
	return math.floor(seconds * 1000 + 0.5) / 1000
end

export type Verdict = {
	time: number, -- the lap, in whole milliseconds
	best: number, -- the best after this lap (whole milliseconds)
	record: boolean, -- the lap is the new best on this track (also the first lap there)
	delta: number?, -- time - previous best, in whole milliseconds; nil on a first lap
}

-- `prev` is the saved best on this track (nil when there is none; saves from before this rule
-- may hold a time finer than a millisecond, which is judged as shown).
function LapRecord.judge(prev: number?, seconds: number): Verdict
	local t = LapRecord.ms(seconds)
	local p = if prev ~= nil and prev == prev and prev > 0 and prev < math.huge then LapRecord.ms(prev) else nil
	local record = p == nil or t < p
	return {
		time = t,
		best = if record then t else p :: number,
		record = record,
		delta = if p ~= nil then LapRecord.ms(t - p) else nil,
	}
end

return LapRecord
