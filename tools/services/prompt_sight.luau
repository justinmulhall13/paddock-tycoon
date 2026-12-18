--!nocheck
-- Line of sight for the gameplay prompts (Studio play check, 2026-12-02: on the bike rack beside the
-- HQ lobby the camera sat behind the LobbyGlass wall, Roblox's camera-based line of sight hid the
-- Rusty Roadster's prompt and E did nothing until the camera was turned). From the repo root
-- (tools/test_services.sh runs every service test, handing it every source that makes a
-- ProximityPrompt or mentions PromptSight, as path / text pairs):
--
--   luau tools/services/prompt_sight.luau -a src/server/Services/Garage.luau "$(cat src/server/Services/Garage.luau)" ...
--
-- Checks:
--   P1 every Instance.new("ProximityPrompt") in src turns Roblox's line of sight off
--      (RequiresLineOfSight = false) and is either tagged for client PromptSight (the body's line
--      of sight: SIGHT_TAG = "PromptSight") or is VehicleService's "Reenter" (a parked vehicle's
--      own get-back-in prompt, standing in the open, whose reach DriveController owns; made in its
--      part VehicleServiceParts/Body, which counts as VehicleService here); the four
--      prompt makers are all found (Garage, Facility, Rewards, VehicleService), and the client
--      starts PromptSight (Main.client.luau)
--   P2 the rule (Controllers/PromptSightRule) against a small box world, with rays as the client
--      casts them (only parts the character collides with; the character, vehicles and the
--      plot's displays left out):
--      the bike rack by the lobby with the camera behind the glass: the camera's ray is blocked
--      (the old test hid it) and the body's is clear (it shows); a bike on the stands upstairs
--      from the bay below, a car in a bay from the floor above, the Sky Shuttle on the roof from
--      the top floor, a car behind a wall and one behind a glass wall: hidden; the back kart
--      behind the front kart, a car barrier the character walks through and a sign plate that
--      does not collide: shown; head blocked but waist clear: shown
--   P4 the team fence (review, 2026-12-02): its Post, Wrap, Mesh and Rail are car barriers the
--      character walks through and its FootWall takes no queries, so no body ray can see it. From
--      the promenade sidewalk against the fence, within reach of the Apex Hypercar's locked
--      showcase in the Robux corner (GarageSlots.HYPER_CORNER), the rays are clear (the camera's
--      met the fence's mesh): the fence guard (PromptSightRule.insideFence, the plot-local waist
--      against Land.rect) must hide it; the Aero-Formula's plinth and every overflow row slot
--      near the promenade likewise; a step inside the fence shows them. Every land level's fence
--      shares the promenade line; the controller asks the guard before its rays
--   P3 hiding waits for HIDE_AFTER blocked checks, showing is at once, a first check decides
--      alone; hidden means no reach; the watch zone reaches WATCH_MARGIN past the prompt's reach
-- Errors (exit status 1) on any failure.
local SvcLoad = require("../lib/svcload")
local Rule = require("../../src/client/Controllers/PromptSightRule")
local Land = require("../../src/shared/Config/Land")
local GarageSlots = require("../../src/shared/Config/GarageSlots")

local C = SvcLoad.checker("prompt_sight")
local check = C.check

local USAGE = 'luau tools/services/prompt_sight.luau -a <path> "$(cat <path>)" ... (see tools/test_services.sh)'
local args = { ... }
assert(#args >= 2 and #args % 2 == 0, "usage: " .. USAGE)
local files: { [string]: string } = {}
for i = 1, #args, 2 do
	files[args[i]] = args[i + 1]
end

------------------------------------------------------------------------------------------------
-- P1: every prompt maker

local function lineOf(src, at)
	return select(2, string.gsub(string.sub(src, 1, at), "\n", "")) + 1
end

local sites = 0
local makers: { [string]: boolean } = {}
for path, src in files do
	local from = 1
	while true do
		local s, e, var = string.find(src, "local ([%w_]+)%s*=%s*Instance%.new%(\"ProximityPrompt\"%)", from)
		if not s then
			-- an Instance.new("ProximityPrompt") not assigned to a local would slip past the checks
			local loose = string.find(src, "Instance.new(\"ProximityPrompt\")", from, true)
			check(loose == nil, "P1 %s:%d: a ProximityPrompt not made into a local (the check cannot follow it)", path, if loose then lineOf(src, loose) else 0)
			break
		end
		sites += 1
		-- a module's part (Services/VehicleServiceParts/Body) counts as the module (VehicleService)
		local name = string.match(path, "([%w_]+)Parts/[%w_]+%.luau$") or string.match(path, "([%w_]+)%.luau$") or path
		makers[name] = true
		-- the prompt's setup: up to the end of the function that makes it (an `end` one tab left
		-- of the line that makes the prompt)
		local lineStart = s
		while lineStart > 1 and string.sub(src, lineStart - 1, lineStart - 1) ~= "\n" do
			lineStart -= 1
		end
		local tabs = #(string.match(src, "^\t*", lineStart) or "")
		local close = "\n" .. string.rep("\t", math.max(tabs - 1, 0)) .. "end"
		local body = string.sub(src, e, (string.find(src, close, e, true) or #src))
		local where = ("%s:%d"):format(path, lineOf(src, s))
		local esc = string.gsub(var, "%p", "%%%0")
		check(string.find(body, esc .. "%.RequiresLineOfSight%s*=%s*false") ~= nil, "P1 %s: %s keeps Roblox's camera line of sight (glass behind the camera hides it)", where, var)
		local tagged = string.find(body, "AddTag%(" .. esc .. ",%s*SIGHT_TAG%)") ~= nil
			and string.find(src, "local SIGHT_TAG = \"PromptSight\"", 1, true) ~= nil
		local reenter = name == "VehicleService" and string.find(body, esc .. '%.Name = "Reenter"') ~= nil
		check(tagged or reenter, "P1 %s: %s is neither tagged for PromptSight (SIGHT_TAG) nor the Reenter prompt", where, var)
		from = e + 1
	end
end
for _, want in { "Garage", "Facility", "Rewards", "VehicleService" } do
	check(makers[want] == true, "P1 no ProximityPrompt found in %s (were its sources passed?)", want)
end
check(sites == 4, "P1 %d prompt makers, wanted 4 (a new one needs this test's look)", sites)
check(Rule.TAG == "PromptSight", "P1 PromptSightRule.TAG is %s", tostring(Rule.TAG))
local main = files["src/client/Main.client.luau"]
check(main ~= nil and string.find(main, '{ name = "PromptSight", path = { "Controllers", "PromptSight" } }', 1, true) ~= nil, "P1 Main.client.luau does not start Controllers/PromptSight")

------------------------------------------------------------------------------------------------
-- P2: the rule against a box world

type Box = { name: string, lo: { number }, hi: { number }, collide: boolean, group: string?, display: boolean?, query: boolean? }

local function v(x, y, z)
	return { x, y, z }
end
local function box(name, x0, y0, z0, x1, y1, z1, props): Box
	local b = { name = name, lo = v(math.min(x0, x1), math.min(y0, y1), math.min(z0, z1)), hi = v(math.max(x0, x1), math.max(y0, y1), math.max(z0, z1)), collide = true }
	for k, val in props or {} do
		b[k] = val
	end
	return b
end

-- whether the segment a -> b passes through the box (slab test)
local function hits(bx: Box, a, b): boolean
	local t0, t1 = 0, 1
	for i = 1, 3 do
		local d = b[i] - a[i]
		if math.abs(d) < 1e-9 then
			if a[i] < bx.lo[i] or a[i] > bx.hi[i] then
				return false
			end
		else
			local u0, u1 = (bx.lo[i] - a[i]) / d, (bx.hi[i] - a[i]) / d
			if u0 > u1 then
				u0, u1 = u1, u0
			end
			t0, t1 = math.max(t0, u0), math.min(t1, u1)
			if t0 > t1 then
				return false
			end
		end
	end
	return true
end

-- The client's ray (PromptSight): RespectCanCollide in the character's group ("Character", which
-- walks through CarBarrier), the plot's displays left out. The camera's ray (Roblox's own test)
-- stops at any part it meets, see-through or not.
local WALKS_THROUGH = { CarBarrier = true }
local function bodyRay(world: { Box })
	return function(a, b): boolean
		for _, bx in world do
			if bx.query ~= false and bx.collide and not bx.display and not WALKS_THROUGH[bx.group or ""] and hits(bx, a, b) then
				return true
			end
		end
		return false
	end
end
local function cameraRay(world: { Box })
	return function(a, b): boolean
		for _, bx in world do
			if bx.query ~= false and not bx.display and hits(bx, a, b) then
				return true
			end
		end
		return false
	end
end

-- a standing character: waist (HumanoidRootPart) 3 over the floor, head 4.5
local function body(x, floor, z)
	return { v(x, floor + 4.5, z), v(x, floor + 3, z) }
end
local function shows(world, origins, anchor): boolean
	return Rule.visible(origins, anchor, bodyRay(world))
end

-- the HQ lobby (Build/Facility lobby): its glass front at Z -238 between X 5 and 18, 10 high,
-- the bike rack outside it; the player by the rack, the camera behind them inside the glass
do
	local glass = box("LobbyGlass", 5, 0.4, -238.15, 18, 10.6, -237.85)
	local floor = box("Ground", -60, -1, -280, 60, 0, -200)
	local world = { glass, floor, box("Bike", 9, 0, -246, 11, 3, -244, { display = true }) }
	local anchor = v(10, 3.3, -245) -- just over the bike's box
	local player = body(10, 0, -240.5)
	local camera = v(11, 9, -233) -- inside the lobby, behind the glass
	check(cameraRay(world)(camera, anchor), "P2 lobby rack: the camera's ray should meet the glass (the old test)")
	check(shows(world, player, anchor), "P2 lobby rack: the prompt should show with the camera behind the glass")
end

-- a bike on the stands upstairs (slab 7.5..8 over the bays), the player in the bay under it
do
	local slab = box("UpperFloor", -20, 7.5, -20, 20, 8, 20)
	local world = { slab, box("Bike", -1, 8, -1, 1, 10.5, 1, { display = true }) }
	local anchor = v(0, 10.8, 0)
	local player = body(3, 0, 3)
	check(not shows(world, player, anchor), "P2 stands: a bike upstairs shows its prompt to the bay below")
	-- and the car in the bay below, seen from upstairs beside the bike
	local car = v(2, 2.3, 2)
	check(not shows(world, body(-2, 8, -2), car), "P2 stands: a car in the bay below shows its prompt upstairs")
	-- upstairs, the bike itself shows
	check(shows(world, body(3, 8, 3), anchor), "P2 stands: the bike upstairs hides from someone beside it")
end

-- the Sky Shuttle on the roof's helipad (roof 21..21.8), the player on the top floor under it
do
	local roof = box("Roof", -30, 21, -30, 30, 21.8, 30)
	local world = { roof, box("SkyShuttle", -3, 21.8, -4, 3, 26, 4, { display = true }) }
	local anchor = v(0, 26.3, 0)
	check(not shows(world, body(2, 14, 1), anchor), "P2 roof: the Sky Shuttle shows its prompt through the roof")
	check(shows(world, body(5, 21.8, 2), anchor), "P2 roof: the Sky Shuttle hides from someone on the helipad")
end

-- walls: a solid wall and a glass wall (it collides: the body cannot reach through it)
do
	local wall = box("Wall", -10, 0, -0.2, 10, 12, 0.2)
	local glassWall = box("Glazing", -10, 0, -0.2, 10, 12, 0.2)
	local anchor = v(0, 3.3, 3)
	check(not shows({ wall }, body(0, 0, -4), anchor), "P2 wall: a car behind a wall shows its prompt")
	check(not shows({ glassWall }, body(0, 0, -4), anchor), "P2 glass wall: a car behind a glass wall shows its prompt")
end

-- the stage-0 container: the back kart behind the front kart, both displays on the plot
do
	local sides = {
		box("ContainerLeft", -3, 0, -10, -2.8, 8, 10),
		box("ContainerRight", 2.8, 0, -10, 3, 8, 10),
		box("ContainerRoof", -3, 8, -10, 3, 8.3, 10),
		box("FrontKart", -1, 0, 4, 1, 2, 7, { display = true }),
		box("BackKart", -1, 0, -2, 1, 2, 1, { display = true }),
	}
	check(shows(sides, body(0, 0, 13), v(0, 2.3, -0.5)), "P2 container: the front kart hides the back kart's prompt")
end

-- things the character walks through or that do not collide never hide a prompt
do
	local barrier = box("CarBarrier", -10, 0, -0.2, 10, 6, 0.2, { group = "CarBarrier" })
	local plate = box("SignPlate", -10, 0, -0.2, 10, 6, 0.2, { collide = false })
	local anchor = v(0, 3.3, 3)
	check(shows({ barrier }, body(0, 0, -4), anchor), "P2 a car barrier the character walks through hides the prompt")
	check(shows({ plate }, body(0, 0, -4), anchor), "P2 a sign plate that does not collide hides the prompt")
	-- a beam at head height between: the waist still sees it
	local beam = box("Beam", -10, 4, -0.2, 10, 5, 0.2)
	check(shows({ beam }, body(0, 0, -4), v(0, 3, 3)), "P2 a beam in front of the head hides a prompt the waist sees")
end

------------------------------------------------------------------------------------------------
-- P4: the team fence

-- what the controller decides for a prompt on a plot: the fence guard, then the rays
local function decide(world, rect, waist, anchor): boolean
	return Rule.insideFence(rect, waist[1], waist[3]) and shows(world, { v(waist[1], waist[2] + 1.5, waist[3]), waist }, anchor)
end

do
	-- the promenade side of the fence (Build/Base fence, plot-local): the line at FRONT_Z + 0.5
	local fz = Land.FRONT_Z + Rule.FENCE_INSET
	local world = {
		box("Wrap", -320, 0.3, fz - 0.1, 320, 3.5, fz + 0.1, { group = "CarBarrier" }),
		box("Mesh", -320, 3.5, fz - 0.04, 320, 8.9, fz + 0.04, { group = "CarBarrier" }),
		box("Rail", -320, 8.875, fz - 0.125, 320, 9.125, fz + 0.125, { group = "CarBarrier" }),
		-- the walker wall: the character collides with it, no ray can ever hit it
		box("FootWall", -320, 0, fz - 0.3, 320, 9.5, fz + 0.3, { group = "FootBarrier", query = false }),
		box("Ground", -320, -1, -260, 320, 0, 250),
	}
	local level = 0
	local rect = Land.rect(level)
	-- the owner against the fence on the promenade sidewalk (waist 3 up, a stud off the wall)
	local h = GarageSlots.HYPER_CORNER
	local hyperAnchor = v(h.x, 4.5, h.z) -- over the locked Hypercar's box
	local hyperReach = math.max(10, h.l / 2 + 4) - 1 -- its reach (19 long: 13.5), a stud short
	local outside = v(h.x, 3, fz - 0.9)
	local d = math.sqrt((outside[1] - hyperAnchor[1]) ^ 2 + (outside[3] - hyperAnchor[3]) ^ 2)
	check(d <= hyperReach, "P4 setup: the promenade spot is %.1f from the Hypercar, past its reach %.1f", d, hyperReach)
	check(cameraRay(world)(v(h.x, 9, fz - 12), hyperAnchor), "P4 setup: the camera's ray should meet the fence (the old test hid it)")
	check(shows(world, { v(outside[1], 4.5, outside[3]), outside }, hyperAnchor), "P4 setup: the body's rays should pass the fence (it takes no rays)")
	check(not Rule.insideFence(rect, outside[1], outside[3]), "P4 the promenade sidewalk counts as inside the fence")
	check(not decide(world, rect, outside, hyperAnchor), "P4 the Hypercar's Robux prompt shows through the fence to the promenade")
	-- a step inside: it shows
	local inside = v(h.x, 3, fz + 1.2)
	check(Rule.insideFence(rect, inside[1], inside[3]), "P4 a step inside the fence counts as outside")
	check(decide(world, rect, inside, hyperAnchor), "P4 the Hypercar's prompt hides from someone inside the fence")
	-- the Aero-Formula's plinth and the overflow rows from the sidewalk, straight out from each
	local a = GarageSlots.AERO
	check(not decide(world, rect, v(a.x, 3, fz - 0.9), v(a.x, 4.5, a.z)), "P4 the Aero-Formula's plinth shows its prompt through the fence")
	local rows = 0
	for stage = 0, 6 do
		for _, slot in GarageSlots.overflow(stage) do
			if slot.z < fz + 20 then
				rows += 1
				check(not decide(world, rect, v(slot.x, 3, fz - 0.9), v(slot.x, 3.3, slot.z)), "P4 overflow slot %s (stage %d) shows its prompt through the fence", slot.key, stage)
			end
		end
	end
	check(rows > 0, "P4 no overflow slot near the promenade was found (the check looked at nothing)")
	-- every land level's fence: the promenade line is the same, the side fences follow the land
	for lv = 0, Land.MAX_LEVEL do
		local r = Land.rect(lv)
		check(r.z0 + Rule.FENCE_INSET == fz, "P4 land level %d: its fence's promenade line is not at %.1f", lv, fz)
		local mz, mx = (r.z0 + r.z1) / 2, (r.x0 + r.x1) / 2
		check(not Rule.insideFence(r, r.x1 + 0.4, mz) and Rule.insideFence(r, r.x1 - 1.5, mz), "P4 land level %d: the east fence line is wrong", lv)
		check(not Rule.insideFence(r, r.x0 - 0.4, mz) and Rule.insideFence(r, r.x0 + 1.5, mz), "P4 land level %d: the west fence line is wrong", lv)
		check(not Rule.insideFence(r, mx, r.z1 + 0.4) and Rule.insideFence(r, mx, r.z1 - 1.5), "P4 land level %d: the back fence line is wrong", lv)
	end
	-- the controller asks the guard (a plot's prompt, the player's own land) before its rays
	local ctl = files["src/client/Controllers/PromptSight.luau"]
	check(ctl ~= nil, "P4 Controllers/PromptSight.luau was not passed (tools/test_services.sh)")
	if ctl then
		local guard = string.find(ctl, "if not insideFence(prompt, root) then", 1, true)
		local rays = string.find(ctl, "Rule.visible(", 1, true)
		check(guard ~= nil and rays ~= nil and guard < rays, "P4 PromptSight does not hide a prompt outside the fence before its rays")
		check(string.find(ctl, "Rule.insideFence(Land.rect(level)", 1, true) ~= nil, "P4 PromptSight does not test the waist against the land's fence")
		check(string.find(ctl, "derived.land", 1, true) ~= nil, "P4 PromptSight does not read the owned land level")
	end
end

------------------------------------------------------------------------------------------------
-- P3: the steps, the reach, the watch zone

do
	local shown, misses = Rule.step(nil, 0, false)
	check(shown == false, "P3 a first blocked check should hide at once")
	shown, misses = Rule.step(nil, 0, true)
	check(shown == true and misses == 0, "P3 a first clear check should show")
	-- shown, then blocked: stays for HIDE_AFTER - 1 checks, then hides
	for k = 1, Rule.HIDE_AFTER - 1 do
		shown, misses = Rule.step(shown, misses, false)
		check(shown == true, "P3 hid after %d blocked check(s), wanted %d", k, Rule.HIDE_AFTER)
	end
	shown, misses = Rule.step(shown, misses, false)
	check(shown == false, "P3 still shown after %d blocked checks", Rule.HIDE_AFTER)
	shown, misses = Rule.step(shown, misses, false)
	check(shown == false, "P3 a hidden prompt came back while blocked")
	shown, misses = Rule.step(shown, misses, true)
	check(shown == true and misses == 0, "P3 a clear check should show it again at once")
	check(Rule.reach(10, true) == 10 and Rule.reach(10, false) == 0, "P3 reach: shown keeps its own, hidden is 0")
	check(Rule.watch(10 + Rule.WATCH_MARGIN, 10) and not Rule.watch(10 + Rule.WATCH_MARGIN + 0.1, 10), "P3 the watch zone is the reach plus WATCH_MARGIN")
	check(Rule.WATCH_MARGIN >= 16 * Rule.POLL * Rule.HIDE_AFTER, "P3 a walker (16 studs/s) crosses the watch zone before a prompt is decided")
end

C.finish()
