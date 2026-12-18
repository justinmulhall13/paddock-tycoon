--!nocheck
-- Robux on the race screens never wears the free action's colour (Studio play check, 2026-12-02:
-- the car picker's small Race Day button was the same green as ENTER RACE and read as the main
-- action). A scan of the REAL UI/RaceHud (with its parts, UI/RaceHudParts, read as one text) and
-- UI/Kit sources. From the repo root (tools/test_services.sh runs every service test):
--
--   luau tools/services/race_colours.luau -a "$(cat src/client/UI/RaceHud.luau)" "$(cat src/client/UI/Kit.luau)" \
--     "$(cat src/client/UI/RaceHudParts/Layout.luau)" "$(cat src/client/UI/RaceHudParts/Helpers.luau)" "$(cat src/client/UI/RaceHudParts/Build.luau)" "$(cat src/client/UI/RaceHudParts/Picker.luau)"
--
-- Checks: the picker's ENTER RACE / READY button is green (the free action); the picker's Race Day
-- button and the results card's Race Day buy button are Kit Robux buttons (they carry the glyph
-- and price) whose fill is neither ENTER RACE's colour nor any green (hue 80 to 170 degrees, the
-- Kit's Green and Robux both fall in it); a Robux car's card in the picker has neither a green
-- outline (the SELECTED card's) nor a green price tag.
-- Errors (exit status 1) on any failure.
local SvcLoad = require("../lib/svcload")

local C = SvcLoad.checker("race_colours")
local check = C.check

local USAGE = 'luau tools/services/race_colours.luau -a "$(cat src/client/UI/RaceHud.luau)" "$(cat src/client/UI/Kit.luau)" <the four UI/RaceHudParts sources>'
local hud, kit = ...
assert(type(hud) == "string" and string.find(hud, "local RaceHud", 1, true), "usage: " .. USAGE)
for i, name in { "Layout", "Helpers", "RaceHudBuild", "RaceHudPicker" } do
	local part = select(2 + i, ...)
	assert(type(part) == "string" and string.find(part, "return " .. name, 1, true), "usage: " .. USAGE)
	hud ..= "\n" .. part
end
assert(type(kit) == "string" and string.find(kit, "Kit.Colors = {", 1, true), "usage: " .. USAGE)

-- Kit.Colors: Name = rgb(r, g, b)
local colors: { [string]: { number } } = {}
local block = string.match(kit, "Kit%.Colors = (%b{})")
for name, r, g, b in string.gmatch(block, "([%w_]+) = rgb%((%d+), (%d+), (%d+)%)") do
	colors[name] = { tonumber(r), tonumber(g), tonumber(b) }
end
check(colors.Green ~= nil and colors.Robux ~= nil and colors.Blue ~= nil, "Kit.Colors not read (Green, Robux, Blue)")

-- RaceHud's Paint table: NAME = C.X or Color3.fromRGB(r, g, b)
local paint: { [string]: { number } } = {}
local pblock = string.match(hud, "local Paint = (%b{})") or ""
for line in string.gmatch(pblock, "[^\n]+") do
	local name, ref = string.match(line, "^%s*([%w_]+) = C%.([%w_]+)")
	if name then
		paint[name] = colors[ref]
	else
		local n2, r, g, b = string.match(line, "^%s*([%w_]+) = Color3%.fromRGB%((%d+), (%d+), (%d+)%)")
		if n2 then
			paint[n2] = { tonumber(r), tonumber(g), tonumber(b) }
		end
	end
end

-- a colour expression as RaceHud writes it
local function resolve(expr: string?): { number }?
	if not expr then
		return nil
	end
	local k = string.match(expr, "^C%.([%w_]+)$")
	if k then
		return colors[k]
	end
	k = string.match(expr, "^Paint%.([%w_]+)$")
	if k then
		return paint[k]
	end
	return nil
end

local function hue(c: { number }): number
	local r, g, b = c[1] / 255, c[2] / 255, c[3] / 255
	local hi, lo = math.max(r, g, b), math.min(r, g, b)
	local d = hi - lo
	if d == 0 then
		return -1 -- grey: no hue
	end
	local h
	if hi == r then
		h = ((g - b) / d) % 6
	elseif hi == g then
		h = (b - r) / d + 2
	else
		h = (r - g) / d + 4
	end
	return h * 60
end
local function green(c: { number }): boolean
	local h = hue(c)
	return h >= 80 and h <= 170
end
local function same(a: { number }?, b: { number }?): boolean
	return a ~= nil and b ~= nil and a[1] == b[1] and a[2] == b[2] and a[3] == b[3]
end
local function show(c: { number }?): string
	return if c then ("rgb(%d, %d, %d)"):format(c[1], c[2], c[3]) else "nil"
end
check(green(colors.Green) and green(colors.Robux), "the green test misses Kit's Green or Robux")

-- the props table of the Kit button call (`maker`: "button" or "robuxButton") named `name`
local function buttonProps(maker: string, name: string): string?
	local from = 1
	while true do
		local s, e = string.find(hud, "Kit%." .. maker .. "(%b())", from)
		if not s then
			return nil
		end
		local call = string.sub(hud, s, e)
		if string.find(call, 'Name = "' .. name .. '"', 1, true) then
			return call
		end
		from = e + 1
	end
end
-- the button's fill: its Color prop, else the maker's default (a Robux button's is Kit's Robux)
local function fill(maker: string, call: string?): { number }?
	if not call then
		return nil
	end
	local expr = string.match(call, "\n%s*Color = ([%w_%.]+),")
	if not expr then
		return if maker == "robuxButton" then colors.Robux else nil
	end
	return resolve(expr)
end

local enterCall = buttonProps("button", "Enter")
check(enterCall ~= nil and string.find(enterCall, 'Text = "ENTER RACE"', 1, true) ~= nil, "the picker's ENTER RACE button not found")
local enter = fill("button", enterCall)
check(enter ~= nil and green(enter), "ENTER RACE should be the green free action, is %s", show(enter))

for _, b in { { name = "RaceDay", where = "the picker's Race Day button" }, { name = "Buy", where = "the results card's Race Day buy button" } } do
	local call = buttonProps("robuxButton", b.name)
	check(call ~= nil, "%s is not a Kit Robux button (it must carry the glyph and price)", b.where)
	local c = fill("robuxButton", call)
	check(c ~= nil, "%s: its colour could not be read", b.where)
	if c then
		check(not same(c, enter), "%s is ENTER RACE's colour %s", b.where, show(c))
		check(not green(c), "%s is green (%s, hue %d): it reads as the free action", b.where, show(c), math.floor(hue(c)))
	end
end

-- a Robux car's card in the picker (paintCard)
local cardFn = string.match(hud, "local function paintCard%(c: PickCard%)(.-)\nend\n")
check(cardFn ~= nil, "paintCard not found")
if cardFn then
	local strokeLine = string.match(cardFn, "c%.stroke%.Color = ([^\n]+)")
	check(strokeLine ~= nil and not string.find(strokeLine, "robux then C.Robux", 1, true), "a Robux car's card has the Robux green outline: %s", tostring(strokeLine))
	local tagExpr = string.match(cardFn, "elseif robux then%s+c%.tag%.BackgroundColor3 = ([%w_%.]+)")
	local tag = resolve(tagExpr)
	check(tag ~= nil and not green(tag), "a Robux car's price tag is green or unreadable: %s = %s", tostring(tagExpr), show(tag))
end

C.finish()
