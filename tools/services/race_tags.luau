--!nocheck
-- Grand Prix name tags (Controllers/GhostCars; owner's play-test 2026-12-03: "in the race the
-- floating names were way too big"): the REAL controller with a mocked Roblox, its nameTag,
-- declutterTags and scanPlayerCars reached through a test hook. From the repo root
-- (tools/test_services.sh runs every service test):
--
--   luau tools/services/race_tags.luau -a "$(cat src/client/Controllers/GhostCars.luau)"
--
-- Text widths are FredokaOne's own advances (Roblox Studio's FredokaOne-Regular.ttf, 1000 units
-- to the em), so the sizes printed are the ones TextService gives in Studio, to the pixel or so.
-- Checks:
--   T1 every AI rival's tag is small: at most TAG_H_MAX px tall and TAG_W_MAX px wide, sized in
--      pixels (no scale part, so it never grows as a car comes close), drawn out to at most
--      MAX_DISTANCE studs; the old tags were 36 px tall, up to 176 px wide, out to 240 studs
--   T2 an AI rival's tag says its surname, a player's tag their whole display name
--   T3 stacking works at the new size: with three cars' tags on the same screen spot the nearest
--      keeps its row, the next steps up one row (its height and the 3 px gap: SizeOffset 25/22;
--      the old step of exactly one height always came within the gap of the tag below, so the
--      second car's name hid instead), a third hides until it is clear; a tag switched off
--      takes no room
--   T5 every plate's name has the ink (white or dark) with more contrast, at least 4:1: the Pink and
--      lifted Green plates take dark ink (about 5.2:1; white with no stroke at 14 px was 3.3:1)
--   T4 another player's race car gets the same small tag and their own overhead name hides while
--      they sit in it; it comes back when they get out, and the tag goes and the name comes back
--      when the race is over (the car leaves race mode); no tag on your own car or a plot car
--   T6 the racer's screen (UI/RaceCalm, owner 2026-12-03: "Get rid of name tags while racing"):
--      while RaceCalm.view() says you race (grid to flag) every AI rival's tag is off, no player
--      car has a tag, and every other player's overhead name is hidden, on foot or driving, your
--      own left alone; a rival spawned mid-race and a character that respawns mid-race are caught
--      too; when the race lets go every name comes back as it was and the tags come back; a
--      spectator (not racing) keeps the tags and their names
-- Errors (exit status 1) on any failure.
local SvcLoad = require("../lib/svcload")
local Shim = require("../lib/rbxshim")
local Vector3 = Shim.Vector3

local USAGE = 'luau tools/services/race_tags.luau -a "$(cat src/client/Controllers/GhostCars.luau)"'
local HOOK = "GhostCars._test = { nameTag = nameTag, tagText = tagText, declutterTags = declutterTags, raceGhosts = raceGhosts, playerTags = playerTags, scanPlayerCars = scanPlayerCars, calmStep = calmStep, labelDistance = LABEL_DISTANCE }"
local source = SvcLoad.source((...), "GhostCars", USAGE, HOOK)
local C = SvcLoad.checker("race_tags")
local check = C.check

local TAG_H_MAX = 24 -- px: two thirds of the old 36 at most
local TAG_W_MAX = 104 -- px: well under the old 176
local MAX_DISTANCE = 160 -- studs (old 240)

local sched = SvcLoad.sched()

-- FredokaOne advance widths, units per 1000 (from the font's hmtx table)
local ADV = { ["A"] = 765, ["B"] = 646, ["C"] = 679, ["D"] = 704, ["E"] = 638, ["F"] = 637, ["G"] = 714, ["H"] = 699, ["I"] = 257, ["J"] = 549, ["K"] = 639, ["L"] = 587, ["M"] = 870, ["N"] = 720, ["O"] = 775, ["P"] = 632, ["Q"] = 830, ["R"] = 631, ["S"] = 583, ["T"] = 731, ["U"] = 726, ["V"] = 783, ["W"] = 999, ["X"] = 741, ["Y"] = 686, ["Z"] = 643, ["a"] = 596, ["b"] = 592, ["c"] = 517, ["d"] = 598, ["e"] = 573, ["f"] = 450, ["g"] = 585, ["h"] = 605, ["i"] = 255, ["j"] = 252, ["k"] = 536, ["l"] = 327, ["m"] = 851, ["n"] = 606, ["o"] = 600, ["p"] = 582, ["q"] = 582, ["r"] = 457, ["s"] = 489, ["t"] = 449, ["u"] = 606, ["v"] = 638, ["w"] = 793, ["x"] = 567, ["y"] = 604, ["z"] = 586, [" "] = 253, ["-"] = 433, ["."] = 237 }
local function textWidth(text, size)
	local u = 0
	for ch in string.gmatch(text, ".") do
		u += ADV[ch] or 600
	end
	return u * size / 1000
end

-- mock instances
local function inst(class, fields)
	local o = fields or {}
	o.ClassName = class
	o.children = o.children or {}
	o.attrs = o.attrs or {}
	o.GetAttribute = function(self, k)
		return self.attrs[k]
	end
	o.SetAttribute = function(self, k, v)
		self.attrs[k] = v
	end
	o.GetChildren = function(self)
		return self.children
	end
	o.IsA = function(self, c)
		return self.ClassName == c or (c == "BasePart" and self.ClassName == "Part") or (c == "GuiObject" and self.ClassName == "Frame")
	end
	o.FindFirstChild = function(self, n)
		for _, c in self.children do
			if c.Name == n then
				return c
			end
		end
		return nil
	end
	o.FindFirstChildOfClass = function(self, cls)
		for _, c in self.children do
			if c.ClassName == cls then
				return c
			end
		end
		return nil
	end
	o.IsDescendantOf = function(self, a)
		local p = self.Parent
		while p do
			if p == a then
				return true
			end
			p = p.Parent
		end
		return false
	end
	o.Destroy = function(self)
		self.destroyed = true
		local p = self.Parent
		if p and p.children then
			local i = table.find(p.children, self)
			if i then
				table.remove(p.children, i)
			end
		end
		self.Parent = nil
	end
	return setmetatable(o, {
		__newindex = function(t, k, v)
			if k == "Parent" then
				local old = rawget(t, "_parent")
				if old and old.children then
					local i = table.find(old.children, t)
					if i then
						table.remove(old.children, i)
					end
				end
				rawset(t, "_parent", v)
				if v and v.children then
					table.insert(v.children, t)
				end
				return
			end
			rawset(t, k, v)
		end,
		__index = function(t, k)
			if k == "Parent" then
				return rawget(t, "_parent")
			end
			return nil
		end,
	})
end

local UDim2 = {
	fromOffset = function(x, y)
		return { X = { Scale = 0, Offset = x }, Y = { Scale = 0, Offset = y } }
	end,
	new = function(xs, xo, ys, yo)
		return { X = { Scale = xs, Offset = xo }, Y = { Scale = ys, Offset = yo } }
	end,
	fromScale = function(x, y)
		return { X = { Scale = x, Offset = 0 }, Y = { Scale = y, Offset = 0 } }
	end,
}
local Vector2 = {
	new = function(x, y)
		return { X = x, Y = y }
	end,
}
local function color(r, g, b)
	return {
		R = r,
		G = g,
		B = b,
		ToHSV = function(self)
			local r, g, b = self.R, self.G, self.B
			local hi, lo = math.max(r, g, b), math.min(r, g, b)
			local d = hi - lo
			local h = 0
			if d > 0 then
				if hi == r then
					h = ((g - b) / d) % 6
				elseif hi == g then
					h = (b - r) / d + 2
				else
					h = (r - g) / d + 4
				end
			end
			return h / 6, (if hi > 0 then d / hi else 0), hi
		end,
	}
end
local Color3 = {
	fromRGB = function(r, g, b)
		return color(r / 255, g / 255, b / 255)
	end,
	fromHex = function(h)
		h = string.gsub(h, "#", "")
		return color(tonumber(string.sub(h, 1, 2), 16) / 255, tonumber(string.sub(h, 3, 4), 16) / 255, tonumber(string.sub(h, 5, 6), 16) / 255)
	end,
	fromHSV = function(h, sat, v)
		local i = math.floor(h * 6) % 6
		local f = h * 6 - math.floor(h * 6)
		local p, q, t = v * (1 - sat), v * (1 - f * sat), v * (1 - (1 - f) * sat)
		local rgb = ({ { v, t, p }, { q, v, p }, { p, v, t }, { p, q, v }, { t, p, v }, { v, p, q } })[i + 1]
		return color(rgb[1], rgb[2], rgb[3])
	end,
	new = function(r, g, b)
		return color(r, g, b)
	end,
}

-- Kit's real colours (UI/Kit: Ink rgb(24, 26, 40), Text white, Disabled rgb(118, 126, 150))
local INK, WHITE = Color3.fromRGB(24, 26, 40), Color3.fromRGB(255, 255, 255)
local function luma(c)
	return 0.299 * c.R + 0.587 * c.G + 0.114 * c.B
end
local Kit = {
	Colors = { Disabled = Color3.fromRGB(118, 126, 150), Outline = Color3.fromRGB(20, 20, 30), White = WHITE, Text = WHITE, Ink = INK },
	Fonts = { Title = "FredokaOne" },
	corner = function() end,
	stroke = function(parent, _c, thickness)
		parent.strokeThickness = thickness
	end,
	flatLip = function(parent, lip)
		parent.lip = lip
	end,
	-- as the real Kit.inkOn: dark ink on a light fill, or under 18 px on a fill with luma over 0.55
	inkOn = function(fill, size)
		local hi, lo = math.max(fill.R, fill.G, fill.B), math.min(fill.R, fill.G, fill.B)
		local sat = if hi > 0 then (hi - lo) / hi else 0
		local l = luma(fill)
		if l > 0.82 or (l > 0.62 and sat < 0.22) or (size and size < 18 and l > 0.55) then
			return INK
		end
		return WHITE
	end,
	text = function(props)
		local t = inst("TextLabel", { Name = props.Name, Text = props.Text, TextSize = props.TextSize, TextColor3 = props.Color, Size = props.Size })
		t.Parent = props.Parent
		return t
	end,
}

local Teams = {
	ById = {
		-- every team's primary (Shared.Config.Teams)
		Vesuvio = { id = "Vesuvio", primary = "#C1121F" },
		Kestrel = { id = "Kestrel", primary = "#FF6F1F" },
		Argent = { id = "Argent", primary = "#C7CCD1" },
		Tempest = { id = "Tempest", primary = "#13203F" },
		Ironbridge = { id = "Ironbridge", primary = "#0E4D3A" },
		Flare = { id = "Flare", primary = "#FF3E9A" },
	},
}
local AI_NAMES = { "Teo Ashcombe", "Rhea Lindqvist", "Dario Venn", "Ines Moreau", "Kofi Asante-Reid", "Bruno Castellan", "Aled Penhallow", "Noor Haddad", "Oskar Brekke", "Tomas Ferreiro", "Leon Achterberg", "Cass Delaney", "Priya Raman", "Felix Okoro", "Zara Quinlan", "Matteo Lunardi", "Elsa Norberg", "Diego Arancibia", "Ren Okabe", "Sacha Morel" }

-- the world: the camera, workspace.Vehicles, the players
local camera = {
	CFrame = Shim.CFrame.new(0, 0, 0),
	-- every tag lands on the same screen point: the stacking has to sort them out
	WorldToScreenPoint = function(_, _at)
		return Vector3.new(500, 300, 10), true
	end,
}
local vehicles = inst("Folder", { Name = "Vehicles" })
local workspaceMock = {
	CurrentCamera = camera,
	FindFirstChild = function(_, n)
		return if n == "Vehicles" then vehicles else nil
	end,
	GetServerTimeNow = function()
		return sched.now
	end,
	GetAttribute = function()
		return nil
	end,
	GetAttributeChangedSignal = function()
		return SvcLoad.signal(sched)
	end,
}
local me = { UserId = 1, DisplayName = "Me" }
local rival = { UserId = 2, DisplayName = "Speedy" }
local walker = { UserId = 4, DisplayName = "Watcher" } -- a spectator on foot on the plaza (T6)
local byId = { [1] = me, [2] = rival, [4] = walker }
local Players = {
	LocalPlayer = me,
	GetPlayerByUserId = function(_, id)
		return byId[id]
	end,
	GetPlayers = function()
		return { me, rival, walker }
	end,
}

local GhostCars = SvcLoad.load(source, "GhostCars", {
	sched = sched,
	stubs = {
		["Shared.Config.Vehicles"] = { ById = {} },
		["Shared.Config.Economy"] = {},
		["Shared.Config.Teams"] = Teams,
		["Shared.Config.Races"] = { States = {} },
		["Shared.Util.Geometry"] = {},
		["Shared.Track.TrackPath"] = {},
		["Shared.Track.CircuitPath"] = {},
		["Shared.Track.PitLane"] = {},
		["Shared.Config.Tyres"] = {},
		["Shared.Track.SpeedProfile"] = {},
		["Shared.Vehicle.VehicleSpecs"] = {},
		["Shared.Vehicle.BodyKit"] = {},
		["Shared.Net.Net"] = {},
		[".UI.Kit"] = Kit,
		[".UI.RaceCalm"] = { view = function()
			return false
		end },
	},
	services = {
		RunService = { PreRender = SvcLoad.signal(sched) },
		Players = Players,
		TextService = {
			GetTextSize = function(_, text, size)
				return { X = textWidth(text, size), Y = size }
			end,
		},
	},
	globals = {
		workspace = workspaceMock,
		UDim2 = UDim2,
		Vector2 = Vector2,
		Color3 = Color3,
		Instance = {
			new = function(cls)
				return inst(cls, { Enabled = true, SizeOffset = Vector2.new(0, 0) })
			end,
		},
	},
	quiet = true,
})
local T = GhostCars._test

local function part(name)
	return inst("Part", { Name = name, Position = Vector3.new(0, 0, 0), PivotOffset = Shim.CFrame.new(0, -0.5, 0) })
end

------------------------------------------------------------------------------------------------
-- T1, T2: sizes

check(T.labelDistance <= MAX_DISTANCE, "T1 tags draw out to %s studs (want at most %d)", tostring(T.labelDistance), MAX_DISTANCE)
local minW, maxW, sumW = math.huge, 0, 0
print("AI rival tags (old: 36 px tall, 130 to 176 px wide, 18 px capitals of the full name):")
for _, name in AI_NAMES do
	local root = part("Root")
	local text = T.tagText(name, true)
	local bb = T.nameTag(root, text, "Vesuvio")
	local w, h = bb.Size.X.Offset, bb.Size.Y.Offset
	minW, maxW, sumW = math.min(minW, w), math.max(maxW, w), sumW + w
	print(("  %-18s %-12s %3d x %d px"):format(name, text, w, h))
	check(bb.Size.X.Scale == 0 and bb.Size.Y.Scale == 0, "T1 %s: tag sized in pixels only", name)
	check(h <= TAG_H_MAX, "T1 %s: tag %d px tall (want at most %d)", name, h, TAG_H_MAX)
	check(w <= TAG_W_MAX, "T1 %s: tag %d px wide (want at most %d)", name, w, TAG_W_MAX)
	check(bb.MaxDistance <= MAX_DISTANCE, "T1 %s: MaxDistance %s", name, tostring(bb.MaxDistance))
	check(bb.Adornee == root and bb.Parent == root and bb.Name == "Tag", "T1 %s: the tag sits on the car's root as Tag", name)
	local plate = bb:FindFirstChild("Plate")
	local label = plate and plate:FindFirstChild("Name")
	check(label ~= nil and label.TextSize >= 14, "T1 %s: crisp Kit text (at least 14 px)", name)
	check(not string.find(text, " ") and string.sub(name, -#text) == text, "T2 %s: says the surname (%s)", name, text)
	check(text ~= string.upper(text), "T2 %s: plain case, not capitals", name)
end
print(("  widths %d to %d px, mean %.0f"):format(minW, maxW, sumW / #AI_NAMES))
check(T.tagText("Cool Racer", false) == "Cool Racer", "T2 a player's display name is kept whole")
-- T5 the ink: 14 px text has no stroke in the Kit, so the ink alone has to stand out. Each plate
-- takes whichever of white and dark ink has more WCAG contrast; the old Kit.inkOn left the mid-tone
-- Pink and lifted Green plates plain white at about 3.3:1 (dark ink about 5.2:1).
local function lin(x)
	return if x <= 0.04045 then x / 12.92 else ((x + 0.055) / 1.055) ^ 2.4
end
local function lum(c)
	return 0.2126 * lin(c.R) + 0.7152 * lin(c.G) + 0.0722 * lin(c.B)
end
local function ratio(a, b)
	local la, lb = lum(a), lum(b)
	return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05)
end
local MIN_CONTRAST = 4.0 -- the worst plate (the no-team grey) manages 4.3 with its better ink
local WANT_INK = { Argent = INK, Kestrel = INK, Flare = INK, Ironbridge = INK, Vesuvio = WHITE, Tempest = WHITE }
print("Tag ink by plate (contrast with white / dark ink):")
for _, teamId in { "Vesuvio", "Kestrel", "Argent", "Tempest", "Ironbridge", "Flare", "none" } do
	local bb = T.nameTag(part("Root"), "Moreau", if teamId == "none" then nil else teamId)
	local plate = bb:FindFirstChild("Plate")
	local fill = plate.BackgroundColor3
	local ink = plate:FindFirstChild("Name").TextColor3
	local w, d = ratio(fill, WHITE), ratio(fill, INK)
	local got = ratio(fill, ink)
	print(("  %-10s luma %.2f  white %.2f  dark %.2f  -> %s"):format(teamId, luma(fill), w, d, if ink == INK then "dark" else "white"))
	check(ink == INK or ink == WHITE, "T5 %s: the ink is the Kit's white or dark ink", teamId)
	check(got >= math.max(w, d) - 1e-9, "T5 %s: the ink with more contrast (%.2f, the other ink %.2f)", teamId, got, if ink == INK then w else d)
	check(got >= MIN_CONTRAST, "T5 %s: name contrast %.2f (want at least %.1f)", teamId, got, MIN_CONTRAST)
	if WANT_INK[teamId] then
		check(ink == WANT_INK[teamId], "T5 %s: %s ink", teamId, if WANT_INK[teamId] == INK then "dark" else "white")
	end
end

------------------------------------------------------------------------------------------------
-- T3: stacking at the new size

local function rig(name, d)
	local model = inst("Model", { Name = name })
	local root = part("Root")
	root.Position = Vector3.new(0, 0, d)
	root.Parent = model
	model.Parent = vehicles -- any parent: in the scene
	local tag = T.nameTag(root, T.tagText(name, true), "Vesuvio")
	return { rig = { model = model, root = root, tag = tag } }
end
T.raceGhosts.a = rig("Teo Ashcombe", 20)
T.raceGhosts.b = rig("Ines Moreau", 30)
T.raceGhosts.c = rig("Dario Venn", 40)
T.raceGhosts.off = rig("Ren Okabe", 10)
T.raceGhosts.off.rig.tag.Enabled = false -- switched off
-- the ghost models sit in the Vehicles mock only to have a parent; keep them out of the player scan
for _, g in T.raceGhosts do
	g.rig.model.attrs.Mode = nil
end
T.declutterTags(camera, Vector3.new(0, 0, 0))
local function rowOf(g)
	local plate = g.rig.tag:FindFirstChild("Plate")
	return if plate.Visible == false then -1 else g.rig.tag.SizeOffset.Y
end
check(rowOf(T.raceGhosts.a) == 0, "T3 the nearest tag keeps its row (row %s)", tostring(rowOf(T.raceGhosts.a)))
local ROW = (22 + 3) / 22
check(math.abs(rowOf(T.raceGhosts.b) - ROW) < 1e-9, "T3 the next tag steps up one row (SizeOffset %s, want %.3f)", tostring(rowOf(T.raceGhosts.b)), ROW)
check(rowOf(T.raceGhosts.c) == -1, "T3 a third tag on the same spot hides (row %s)", tostring(rowOf(T.raceGhosts.c)))
check(T.raceGhosts.off.rig.tag.SizeOffset.Y == 0 and T.raceGhosts.off.rig.tag:FindFirstChild("Plate").Visible == nil, "T3 a tag switched off is left alone and takes no room")
for _, g in T.raceGhosts do
	g.rig.model.Parent = nil
end
table.clear(T.raceGhosts)

------------------------------------------------------------------------------------------------
-- T4: other players' race cars

local function car(owner, mode, team)
	local model = inst("Model", { Name = "Vehicle_" .. owner.UserId })
	model.attrs = { Mode = mode, OwnerUserId = owner.UserId, TeamId = team }
	local chassis = part("Chassis")
	chassis.Parent = model
	model.PrimaryPart = chassis
	local seat = part("DriverSeat")
	seat.Parent = model
	model.Parent = vehicles
	return model, seat
end
local function character(owner)
	local char = inst("Model", { Name = owner.DisplayName })
	local hum = inst("Humanoid", { DisplayDistanceType = "Viewer" })
	hum.Parent = char
	owner.Character = char
	return hum
end
local rivalHum = character(rival)
local myHum = character(me)
local rivalCar, rivalSeat = car(rival, "Race", "Vesuvio")
local myCar, mySeat = car(me, "Race", "Argent")
local plotCar = car({ UserId = 2 }, "Plot", "Vesuvio")
plotCar.attrs.OwnerUserId = 3 -- nobody in the server
rivalHum.SeatPart = rivalSeat
myHum.SeatPart = mySeat

T.scanPlayerCars()
local tag = rivalCar.PrimaryPart:FindFirstChild("Tag")
check(tag ~= nil, "T4 another player's race car gets a tag")
if tag then
	local label = tag:FindFirstChild("Plate"):FindFirstChild("Name")
	check(label.Text == "Speedy", "T4 it says their display name (%s)", tostring(label.Text))
	check(tag.Size.Y.Offset <= TAG_H_MAX and tag.Size.X.Offset <= TAG_W_MAX, "T4 the same small size (%d x %d)", tag.Size.X.Offset, tag.Size.Y.Offset)
	check(math.abs(tag.StudsOffsetWorldSpace.Y - 4.1) < 1e-6, "T4 the tag sits as high over the ground as an AI rival's (%.2f over the chassis)", tag.StudsOffsetWorldSpace.Y)
end
check(rivalHum.DisplayDistanceType == "None", "T4 their own overhead name hides while they drive (%s)", tostring(rivalHum.DisplayDistanceType))
check(myCar.PrimaryPart:FindFirstChild("Tag") == nil, "T4 no tag on your own car")
check(myHum.DisplayDistanceType == "Viewer", "T4 your own humanoid is left alone")
check(plotCar.PrimaryPart:FindFirstChild("Tag") == nil, "T4 no tag on a car outside a race")

-- the stacking takes player tags too: alone, it keeps its row
T.declutterTags(camera, Vector3.new(0, 0, 0))
check(tag ~= nil and tag.SizeOffset.Y == 0 and tag:FindFirstChild("Plate").Visible ~= false, "T4 the player's tag is placed by the stacking")

rivalHum.SeatPart = nil -- out of the car (the get-back-in countdown)
T.scanPlayerCars()
check(rivalHum.DisplayDistanceType == "Viewer", "T4 out of the car their name comes back (%s)", tostring(rivalHum.DisplayDistanceType))
check(rivalCar.PrimaryPart:FindFirstChild("Tag") == tag, "T4 the parked race car keeps its tag")
rivalHum.SeatPart = rivalSeat
T.scanPlayerCars()
check(rivalHum.DisplayDistanceType == "None", "T4 back in, the name hides again")

rivalCar.attrs.Mode = "Plot" -- race over
T.scanPlayerCars()
check(rivalCar.PrimaryPart:FindFirstChild("Tag") == nil, "T4 the tag goes when the race is over")
check(rivalHum.DisplayDistanceType == "Viewer", "T4 the name comes back when the race is over")
check(next(T.playerTags) == nil, "T4 nothing left tracked")

rivalCar.attrs.Mode = "Race"
T.scanPlayerCars()
rivalCar.Parent = nil -- the car is removed
T.scanPlayerCars()
check(rivalHum.DisplayDistanceType == "Viewer" and next(T.playerTags) == nil, "T4 a removed car takes its tag and gives the name back")

------------------------------------------------------------------------------------------------
-- T6: the racer's screen

-- the world: an AI rival on the grid, the rival player seated in their race car, a spectator on
-- foot (their own overhead name), and you in your race car
rivalCar.Parent = vehicles
rivalHum.SeatPart = rivalSeat
local walkerHum = character(walker)
walkerHum.DisplayDistanceType = "Subject" -- not the default: it has to come back as it was
local walkerChar = walker.Character
vehicles.Parent = workspaceMock -- so "in the workspace" (IsDescendantOf) holds for what is in it
local function inWorld(char)
	char.Parent = vehicles -- any parent under the workspace mock's tree
end
inWorld(walkerChar)
inWorld(rival.Character)
inWorld(me.Character)
T.raceGhosts.g1 = rig("Teo Ashcombe", 20)
T.raceGhosts.g1.rig.model.attrs.Mode = nil
local function tagsOn()
	local n = 0
	for _, g in T.raceGhosts do
		if g.rig.tag.Enabled then
			n += 1
		end
	end
	return n
end

-- a spectator (not racing): the scan tags the race car, the rival tag stays on
T.calmStep(false, true)
check(rivalCar.PrimaryPart:FindFirstChild("Tag") ~= nil, "T6 a spectator sees the player's race car tag")
check(tagsOn() == 1, "T6 a spectator sees the AI rival's tag")
check(walkerHum.DisplayDistanceType == "Subject", "T6 a spectator sees the walker's own name")

-- the grid: you race
T.calmStep(true, false)
check(tagsOn() == 0, "T6 racing: the AI rival's tag is off")
check(rivalCar.PrimaryPart:FindFirstChild("Tag") == nil and next(T.playerTags) == nil, "T6 racing: no tag on the player's race car")
check(rivalHum.DisplayDistanceType == "None", "T6 racing: the rival driver's own name stays hidden (%s)", tostring(rivalHum.DisplayDistanceType))
check(walkerHum.DisplayDistanceType == "None", "T6 racing: a spectator's name on foot is hidden (%s)", tostring(walkerHum.DisplayDistanceType))
check(myHum.DisplayDistanceType == "Viewer", "T6 racing: your own humanoid is left alone")

-- mid-race: a rival spawns, the scans run, the spectator respawns
T.raceGhosts.g2 = rig("Ines Moreau", 30)
T.raceGhosts.g2.rig.model.attrs.Mode = nil
T.calmStep(true, true)
check(tagsOn() == 0, "T6 racing: a rival spawned mid-race has its tag off too")
check(next(T.playerTags) == nil, "T6 racing: the scan makes no player tag")
walkerChar.Parent = nil -- died: the old character goes
local walkerHum2 = character(walker)
inWorld(walker.Character)
T.calmStep(true, true)
check(walkerHum2.DisplayDistanceType == "None", "T6 racing: a respawned character's name is hidden too (%s)", tostring(walkerHum2.DisplayDistanceType))

-- the race lets go (the flag, QUIT RACE, the car gone): everything comes back
T.calmStep(false, false)
check(tagsOn() == 2, "T6 after the race: every AI rival's tag is back (%d of 2)", tagsOn())
check(walkerHum2.DisplayDistanceType == "Viewer", "T6 after the race: the walker's name is back (%s)", tostring(walkerHum2.DisplayDistanceType))
check(walkerHum.DisplayDistanceType == "Subject", "T6 the old character got its own setting back when it left (%s)", tostring(walkerHum.DisplayDistanceType))
check(rivalCar.PrimaryPart:FindFirstChild("Tag") ~= nil, "T6 after the race: the player's race car tag is back")
check(rivalHum.DisplayDistanceType == "None", "T6 after the race: a rival still driving keeps the tag, not their own name (%s)", tostring(rivalHum.DisplayDistanceType))
rivalHum.SeatPart = nil
T.calmStep(false, true)
check(rivalHum.DisplayDistanceType == "Viewer", "T6 after the race: out of the car their own name is back as it was (%s)", tostring(rivalHum.DisplayDistanceType))

check(#sched.errors == 0, "no task errors (%d)", #sched.errors)
C.finish()
