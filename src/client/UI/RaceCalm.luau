--!strict
-- The calm race screen (owner's play-test 2026-12-03: "Theres too much going on on the screen
-- during races ... Get rid of name tags while racing and the start lights are way too OD").
-- The rules are pure so tools/test_race_calm.luau runs them without Roblox; view() is the one
-- reader of live state, and it is only touched in the game.
--
-- Who gets the calm screen (racer): a driver held by the current race (Races.held: entered, and
-- not yet let go at the leaderboards past the flag) while it is on the Grid, under the Lights,
-- Racing or Finishing. As a safety net, anyone sitting in a race car the server has not let go
-- of (Mode "Race", no RaceDone; the same test as RaceHud's QUIT RACE), whatever the attributes
-- say. A spectator, someone in Open or Results, and a finisher let go at the boards are not
-- racers: they get the tags, the menu and the toasts back.
--
-- What it means (each module applies its own part):
--   * GhostCars: no name tag over any car and no Roblox overhead name over any other player;
--   * TopBar: the cash panel, 2X BOOST and the whole side menu (Robux offers, FIND NEXT) slide out;
--   * Notify: at most TOAST_RACING toast at a time, money and celebration toasts (Good, Gold) wait
--     until the race lets go, race news everyone gets (RaceNews: the chequered flag, a new circuit
--     record) is dropped, and anything about the race itself or the driver's own doing shows;
--   * RaceHud: the compact tower (towerRows), the small lamp row; DriveHud: no side panel.
--
--   RaceCalm.racer(state, held, seatMode, seatDone): boolean
--   RaceCalm.toast(kind, tag, racer): "show" | "hold" | "drop"
--   RaceCalm.towerRows(n, mine, slots?): { number }   positions the compact tower lists, in order
--   RaceCalm.view(): boolean                           racer() on the live game state
local RaceCalm = {}

-- RaceState values that hold a racer's screen (Config/Races States: Grid, Lights, Racing, Finishing)
RaceCalm.STATES = { Grid = true, Lights = true, Racing = true, Finishing = true } :: { [string]: boolean }
RaceCalm.TOAST_RACING = 1 -- toasts on screen at once while racing (3 otherwise)
RaceCalm.TOWER_ROWS = 5 -- rows the timing tower lists (was every car: 12 on a full grid)

function RaceCalm.racer(state: any, held: boolean, seatMode: any, seatDone: any): boolean
	if type(state) ~= "string" or RaceCalm.STATES[state] ~= true then
		return false
	end
	return held or (seatMode == "Race" and seatDone ~= true)
end

-- What a toast does on a racer's screen. Anything a race sends on purpose (tag "Race": a jump
-- start, a retirement, an abandoned pit stop) and anything that answers the driver's own doing
-- ("Bad" and "Info": a refusal such as "Use QUIT RACE to leave the race") shows; money and
-- celebration ("Good", "Gold": earnings while away, a purchase thank-you) waits for the race to let
-- go; race news everyone gets (tag "RaceNews") is dropped, as the tower already shows it. Off the
-- race screen everything shows.
function RaceCalm.toast(kind: string, tag: string?, racer: boolean): "show" | "hold" | "drop"
	if not racer or tag == "Race" then
		return "show"
	end
	if tag == "RaceNews" then
		return "drop"
	end
	if kind == "Good" or kind == "Gold" then
		return "hold"
	end
	return "show"
end

-- The compact timing tower: of n cars, `slots` rows (TOWER_ROWS): the leader, then a run of the
-- rest around you, two ahead and one behind, kept inside the field (near the front it is simply
-- the first `slots`; at the back, the last ones). `mine` is your position (nil: the first rows).
-- Returns the positions to list, top to bottom.
function RaceCalm.towerRows(n: number, mine: number?, slots: number?): { number }
	local k = math.max(1, slots or RaceCalm.TOWER_ROWS)
	local out: { number } = {}
	if n <= k or mine == nil or mine <= k - 2 then
		for i = 1, math.min(n, k) do
			table.insert(out, i)
		end
		return out
	end
	local w = k - 1 -- rows after the leader
	local lo = math.clamp(mine - (w - 2), 2, n - w + 1)
	table.insert(out, 1)
	for i = lo, lo + w - 1 do
		table.insert(out, i)
	end
	return out
end

-- racer() on the live game state (the client only). The shared Races module is required on first
-- use, so the pure rules above load without Roblox.
local held: ((any, any, any) -> boolean)? = nil
function RaceCalm.view(): boolean
	local ws = workspace
	local state = ws:GetAttribute("RaceState")
	if type(state) ~= "string" or RaceCalm.STATES[state] ~= true then
		return false
	end
	local fn = held
	if not fn then
		local Races = require(game:GetService("ReplicatedStorage"):WaitForChild("Shared"):WaitForChild("Config"):WaitForChild("Races")) :: any
		fn = Races.held
		held = fn
	end
	local player = game:GetService("Players").LocalPlayer
	local isHeld = (fn :: (any, any, any) -> boolean)(ws:GetAttribute("RaceId"), player:GetAttribute("RaceEntered"), player:GetAttribute("RaceFinished"))
	if isHeld then
		return true
	end
	-- the safety net: the race car the local player sits in
	local char = player.Character
	local hum = if char then char:FindFirstChildOfClass("Humanoid") else nil
	local seat = if hum then hum.SeatPart else nil
	-- the car is the seat's nearest ancestor carrying a Mode (VehicleService sets it on the model)
	local node: Instance? = if seat then seat.Parent else nil
	while node and node ~= ws and node:GetAttribute("Mode") == nil do
		node = node.Parent
	end
	if not node or node == ws then
		return false
	end
	return RaceCalm.racer(state, false, node:GetAttribute("Mode"), node:GetAttribute("RaceDone"))
end

return RaceCalm
