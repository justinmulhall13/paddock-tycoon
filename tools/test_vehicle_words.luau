--!strict
-- Vehicle text the garage, the race picker and the showroom plaques show: whole words, no
-- abbreviations. Every class has a spelled-out display name (Vehicles.className: "Grand Prix", not
-- "GP"), and no blurb carries an all-capitals abbreviation such as "DRS" (car names like "GP-1"
-- are names, not abbreviations). Run from the repo root:
--   luau tools/test_vehicle_words.luau
local Vehicles = require("../src/shared/Config/Vehicles")

local failures = 0
local function check(ok: boolean, msg: string, ...: any)
	if not ok then
		failures += 1
		print("FAIL " .. string.format(msg, ...))
	end
end

-- An all-capitals run of two or more letters ("GP", "DRS", "AERO") is an abbreviation here.
local function capsWord(text: string): string?
	for word in string.gmatch(text, "%a+") do
		if #word >= 2 and string.upper(word) == word then
			return word
		end
	end
	return nil
end

-- looked up loosely, so a missing function is a test failure rather than a crash
local names: any = (Vehicles :: any).CLASS_NAMES
local className = (Vehicles :: any).className :: ((Vehicles.Vehicle) -> string)?
check(type(names) == "table", "Vehicles.CLASS_NAMES is missing")
check(type(className) == "function", "Vehicles.className is missing")

if type(names) == "table" and className then
	for _, v in Vehicles.List do
		check(names[v.class] ~= nil, "%s: class %q has no display name", v.id, v.class)
		local shown: string = className(v)
		check(capsWord(shown) == nil, "%s: class shows as %q (an abbreviation)", v.id, shown)
		check(#shown >= 4, "%s: class shows as %q (too short to be a word)", v.id, shown)
	end
	local gp: string = className(Vehicles.ById.F1)
	check(gp == "Grand Prix", "the GP-1's class reads %q", gp)
end

-- blurbs: strip the vehicles' own names first (a name may be capitals and digits, like GP-1)
for _, v in Vehicles.List do
	local text = v.blurb
	for _, other in Vehicles.List do
		local plain = string.gsub(other.name, "%p", "%%%0")
		text = string.gsub(text, plain, "")
	end
	local word = capsWord(text)
	check(word == nil, "%s: blurb has the abbreviation %q", v.id, tostring(word))
end

if failures > 0 then
	print(("test_vehicle_words: %d failure(s)"):format(failures))
	error("test_vehicle_words failed")
end
print("test_vehicle_words: ok")
