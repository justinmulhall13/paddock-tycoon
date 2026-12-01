--!strict
-- Number / time formatting shared by server and client.
-- All functions round their input themselves, so callers can pass raw floats.

local Format = {}

local SUFFIXES = { "", "K", "M", "B", "T", "Qa", "Qi", "Sx", "Sp", "Oc", "No", "Dc" }

local function stripZeros(s: string): string
	if string.find(s, "%.") then
		s = string.gsub(s, "0+$", "")
		s = string.gsub(s, "%.$", "")
	end
	return s
end

-- 999 -> "999", 1234 -> "1.23K", 12345 -> "12.3K", 1.5e9 -> "1.5B"
function Format.short(n: number): string
	if n ~= n then
		return "0"
	end
	local sign = if n < 0 then "-" else ""
	local v = math.abs(n)
	local rounded = math.floor(v + 0.5)
	if rounded < 1000 then
		return sign .. tostring(rounded)
	end
	v = math.max(v, rounded)
	local i = 1
	while v >= 1000 and i < #SUFFIXES do
		v /= 1000
		i += 1
	end
	local s
	if v >= 100 then
		s = tostring(math.floor(v))
	elseif v >= 10 then
		s = string.format("%.1f", math.floor(v * 10) / 10)
	else
		s = string.format("%.2f", math.floor(v * 100) / 100)
	end
	return sign .. stripZeros(s) .. SUFFIXES[i]
end

function Format.cash(n: number): string
	return "$" .. Format.short(n)
end

-- Passive income as the cash readouts show it, the unit spelled out: 12 -> "+$12 a second"
function Format.perSecond(n: number): string
	return "+" .. Format.cash(n) .. " a second"
end

-- 1234567 -> "1,234,567"
function Format.commas(n: number): string
	local s = tostring(math.floor(math.abs(n) + 0.5))
	local out = string.reverse((string.gsub(string.reverse(s), "(%d%d%d)", "%1,")))
	out = string.gsub(out, "^,", "")
	return (if n < 0 then "-" else "") .. out
end

-- 83.456 -> "1:23.456"
function Format.lapTime(seconds: number): string
	if seconds ~= seconds or seconds == math.huge or seconds <= 0 then
		return "--:--.---"
	end
	local ms = math.floor(seconds * 1000 + 0.5)
	local m = ms // 60000
	local s = (ms % 60000) // 1000
	local rest = ms % 1000
	return string.format("%d:%02d.%03d", m, s, rest)
end

-- signed split like "+0.214" / "-1.032"
function Format.delta(seconds: number): string
	local ms = math.floor(math.abs(seconds) * 1000 + 0.5)
	return string.format("%s%d.%03d", if seconds < 0 then "-" else "+", ms // 1000, ms % 1000)
end

-- A clock for elapsed or remaining time, with no unit letters (visible text has no abbreviations):
-- 3725 -> "1:02:05", 125 -> "2:05", 9 -> "0:09"
function Format.clock(seconds: number): string
	local t = math.max(0, math.floor(seconds + 0.5))
	local h = t // 3600
	local m = (t % 3600) // 60
	local s = t % 60
	if h > 0 then
		return string.format("%d:%02d:%02d", h, m, s)
	end
	return string.format("%d:%02d", m, s)
end

-- A short wait spelled out in whole seconds, rounded up (visible text has no "s"): 1 -> "1 second",
-- 4.2 -> "5 seconds"
function Format.seconds(seconds: number): string
	local t = math.max(0, math.ceil(seconds - 1e-9))
	return if t == 1 then "1 second" else string.format("%d seconds", t)
end

-- A finishing place for the race HUD, spelled as a place rather than "P3": 1 -> "1ST", 3 -> "3RD",
-- 11 -> "11TH", 22 -> "22ND"
function Format.ordinal(n: number): string
	local i = math.max(0, math.floor(n + 0.5))
	local suffix = "TH"
	local teen = i % 100
	if teen < 11 or teen > 13 then
		local last = i % 10
		suffix = if last == 1 then "ST" elseif last == 2 then "ND" elseif last == 3 then "RD" else "TH"
	end
	return tostring(i) .. suffix
end

function Format.percent(fraction: number): string
	return tostring(math.floor(fraction * 100 + 0.5)) .. "%"
end

function Format.multiplier(m: number): string
	return "x" .. stripZeros(string.format("%.2f", math.floor(m * 100 + 0.5) / 100))
end

return Format
