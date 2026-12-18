--!strict
-- Admin commands for the game's owner, for testing in Studio and on live servers. The client
-- (UI/AdminPanel: the ADMIN panel and the chat commands) calls the "Admin" RemoteFunction with a
-- command name and up to two arguments; the server runs it only when the caller's UserId is in
-- Config/Admins, whatever the client sends. Every call answers (ok, message) and is printed to
-- the server output. An admin can also type the commands in chat ("/cash 5m"): the server reads
-- them from Player.Chatted, so they work with the legacy chat too, and answers with a toast.
--
--   cash <amount>          add cash
--   setcash <amount>       set cash exactly
--   next                   buy the cheapest upgrade you can buy next, for free
--   grant                  own every upgrade of this season (the plot jumps to its last stage)
--   pass <key> <on|off>    turn a Robux pass on or off for this session (Shop.Passes keys)
--   passes <on|off>        every Robux pass, for this session
--   race <event> <seconds> bring the next race forward: Sprint, GrandPrix, Feature or Shootout,
--                          lights out in `seconds` (at least the entry lead, about a minute)
--   wear <percent>         tyre wear of your race car (in a race)
--   time <hour>            jump the server clock (0-24; day, night, dusk and dawn work too)
--   reset                  start over: a fresh save (driving settings and Robux receipts kept); every
--                          pass goes off until Roblox confirms the ones the player really owns
--   reports <first|older>  the players' bug reports and suggestions (Services/Feedback.list), 30 at
--                          a time, newest first, each text filtered for the admin; the rows come back
--                          as a third value for the panel's REPORTS view
--
-- cash, setcash, next, grant, pass and passes mark the save as admin-tested
-- (PlayerData.markAdminTested): it stays off the global MOST SEASONS and TOP EARNERS boards, which
-- never go down again once written. reset clears the mark with the rest of the save.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Admins = require(Shared.Config.Admins)
local Catalog = require(Shared.Config.Catalog)
local Progress = require(Shared.Config.Progress)
local Shop = require(Shared.Config.Shop)
local Format = require(Shared.Util.Format)
local Net = require(Shared.Net.Net)
local PlayerData = require(script.Parent.PlayerData)
local Plots = require(script.Parent.Plots)
local PlotBuild = require(script.Parent.PlotBuild)
local Purchases = require(script.Parent.Purchases)
local VehicleService = require(script.Parent.VehicleService)

local AdminService = {}

local MAX_CASH = 1e15
local MIN_GAP = 0.2 -- seconds between two admin calls from one player

type Handler = (Player, any, any) -> (boolean, string, any?)

local function amountOf(v: any): number?
	local n = tonumber(v)
	if not n or n ~= n or math.abs(n) == math.huge then
		return nil
	end
	return math.clamp(math.floor(n + 0.5), 0, MAX_CASH)
end

local function onOff(v: any): boolean
	local s = string.lower(tostring(v or "on"))
	return not (s == "off" or s == "false" or s == "0" or s == "no")
end

local function deepCopy<T>(t: T): T
	if type(t) ~= "table" then
		return t
	end
	local out = {}
	for k, v in t :: any do
		out[k] = deepCopy(v)
	end
	return out :: any
end

local commands: { [string]: Handler } = {}

commands.cash = function(p, a)
	local n = amountOf(a)
	if not n or n <= 0 then
		return false, "Usage: cash <amount>"
	end
	PlayerData.markAdminTested(p)
	PlayerData.addCash(p, n)
	return true, "Added " .. Format.cash(n)
end

commands.setcash = function(p, a)
	local s = PlayerData.get(p)
	local n = amountOf(a)
	if not s then
		return false, "Still loading"
	end
	if not n then
		return false, "Usage: setcash <amount>"
	end
	PlayerData.markAdminTested(p)
	s.data.cash = n
	PlayerData.patch(p, "cash")
	return true, "Cash set to " .. Format.cash(n)
end

commands["next"] = function(p)
	local s = PlayerData.get(p)
	if not s then
		return false, "Still loading"
	end
	local it = Progress.nextItems(s.data.owned, s.data.rebirths)[1]
	if not it then
		return false, "Nothing left to buy this season"
	end
	-- pay for it, then buy it the normal way (celebration, plot rebuild, rewards)
	PlayerData.markAdminTested(p)
	s.data.cash += it.price
	local ok, why = Purchases.buy(p, it.id)
	if not ok then
		s.data.cash = math.max(0, s.data.cash - it.price)
		PlayerData.patch(p, "cash")
		return false, why or "Could not buy it"
	end
	return true, "Unlocked " .. it.name
end

commands.grant = function(p)
	local s = PlayerData.get(p)
	if not s then
		return false, "Still loading"
	end
	PlayerData.markAdminTested(p)
	for _, it in Catalog.Items do
		if it.rebirth <= s.data.rebirths then
			s.data.owned[it.id] = true
		end
	end
	PlayerData.patch(p, "owned")
	PlayerData.refresh(p)
	local plot = Plots.of(p)
	if plot then
		task.spawn(PlotBuild.rebuild, plot, true)
	end
	return true, "Unlocked everything this season"
end

commands.pass = function(p, key, on)
	local k = tostring(key or "")
	if not Shop.PassByKey[k] then
		local keys = {}
		for _, pass in Shop.Passes do
			table.insert(keys, pass.key)
		end
		return false, "Passes: " .. table.concat(keys, ", ")
	end
	local want = onOff(on)
	if want then
		PlayerData.markAdminTested(p)
	end
	PlayerData.setPass(p, k, want)
	return true, ("%s %s"):format(Shop.PassByKey[k].name, if want then "on" else "off")
end

commands.passes = function(p, on)
	local want = onOff(on)
	if want then
		PlayerData.markAdminTested(p)
	end
	for _, pass in Shop.Passes do
		PlayerData.setPass(p, pass.key, want)
	end
	return true, "Every pass " .. (if want then "on" else "off")
end

commands.race = function(_p, eventKey, seconds)
	local RaceService = require(script.Parent.RaceService) :: any
	local key = if type(eventKey) == "string" and eventKey ~= "" then eventKey else nil
	local ok, msg = RaceService.devRace(key, tonumber(seconds), true)
	return ok == true, tostring(msg)
end

commands.wear = function(p, pct)
	local RaceService = require(script.Parent.RaceService) :: any
	local ok, msg = RaceService.devWear(p, tonumber(pct) or 0, true)
	return ok == true, tostring(msg)
end

local TIME_WORDS: { [string]: number } = { day = 12, noon = 12, night = 0, midnight = 0, dusk = 18, dawn = 6 }

commands.time = function(_p, h)
	local hour = TIME_WORDS[string.lower(tostring(h or ""))] or tonumber(h)
	if not hour or hour ~= hour then
		return false, "Usage: time <hour 0-24 | day | night | dusk | dawn>"
	end
	hour = hour % 24
	local DayNight = require(script.Parent.DayNight) :: any
	DayNight.setClock(hour)
	return true, ("Clock set to %02d:%02d"):format(math.floor(hour), math.floor((hour % 1) * 60 + 0.5))
end

commands.reset = function(p)
	local s = PlayerData.get(p)
	if not s then
		return false, "Still loading"
	end
	VehicleService.despawn(p)
	local old = s.data
	local fresh = deepCopy(PlayerData.DEFAULT)
	fresh.settings = old.settings
	fresh.receipts = old.receipts -- Robux purchases already granted stay granted
	fresh.lastOnline = old.lastOnline
	fresh.onboarding = old.onboarding -- (the analytics funnel counts each step once per player ever)
	local data = s.data :: any
	for k in data do
		if (fresh :: any)[k] == nil then
			data[k] = nil
		end
	end
	for k, v in fresh :: any do
		data[k] = v
	end
	p:SetAttribute("LifetimeCash", 0)
	p:SetAttribute("AdminTested", false) -- a clean save again (fresh.adminTested is false)
	-- passes turned on with pass/passes must not outlive the mark (2x Cash and VIP earnings would
	-- reach the global boards): every pass goes off, then Roblox's answer brings the real ones back
	for _, pass in Shop.Passes do
		PlayerData.setPass(p, pass.key, false)
	end
	local Monetization = require(script.Parent.Monetization) :: any
	task.spawn(Monetization.refreshPasses, p)
	PlayerData.refresh(p)
	for k in fresh :: any do
		PlayerData.patch(p, k)
	end
	PlayerData.sync(p)
	local plot = Plots.of(p)
	if plot then
		task.spawn(function()
			PlotBuild.rebuild(plot, false)
			local char = p.Character
			if char then
				char:PivotTo(Plots.spawnCFrame(plot))
			end
		end)
	end
	return true, "Save reset: back to the start"
end

commands.reports = function(p, mode)
	local Feedback = require(script.Parent.Feedback) :: any
	local ok, msg, rows = Feedback.list(p, if mode == "older" then "older" else "first")
	return ok == true, tostring(msg), rows
end

local lastCall: { [Player]: number } = {}

local function run(player: Player, cmd: any, a: any, b: any): (boolean, string, any?)
	if not Admins.is(player) then
		return false, "Not allowed"
	end
	local now = os.clock()
	if lastCall[player] and now - lastCall[player] < MIN_GAP then
		return false, "Slow down"
	end
	lastCall[player] = now
	local name = string.lower(tostring(cmd or ""))
	local handler = commands[name]
	if not handler then
		local names = {}
		for n in commands do
			table.insert(names, n)
		end
		table.sort(names)
		return false, "Commands: " .. table.concat(names, ", ")
	end
	local ok, res, msg, extra = pcall(handler, player, a, b)
	local good = ok and res == true
	local text = if ok then tostring(msg) else "Error: " .. tostring(res)
	print(("[Admin] %s: %s %s %s -> %s"):format(player.Name, name, tostring(a or ""), tostring(b or ""), text))
	return good, text, if ok then extra else nil
end

-- "5m" -> 5000000 for the chat path (the panel sends plain numbers); anything else passes through
local CASH_ARGS: { [string]: boolean } = { cash = true, setcash = true }
local function chatAmount(s: string?): any
	if not s then
		return nil
	end
	local num, suffix = string.match(string.lower(s), "^%$?([%d%.]+)([kmb]?)$")
	local n = tonumber(num)
	if not n then
		return s
	end
	return n * (if suffix == "k" then 1e3 elseif suffix == "m" then 1e6 elseif suffix == "b" then 1e9 else 1)
end

-- Chat commands typed by an admin ("/cash 5m"), read from Player.Chatted so they work with the
-- legacy chat as well as TextChatService (where UI/AdminPanel's local TextChatCommands catch them
-- first and the message is never sent, so nothing runs twice). The answer comes back as a toast.
local function hookChat(player: Player)
	if not Admins.is(player) then
		return
	end
	player.Chatted:Connect(function(message: string)
		if string.sub(message, 1, 1) ~= "/" then
			return
		end
		local words = {}
		for w in string.gmatch(string.sub(message, 2), "%S+") do
			table.insert(words, w)
		end
		local name = string.lower(words[1] or "")
		if not commands[name] then
			return -- not ours (/e dance, /admin, other slash commands)
		end
		local a: any, b: any = words[2], words[3]
		if CASH_ARGS[name] then
			a = chatAmount(a)
		elseif name == "race" then
			b = tonumber(b) or 0
		elseif name == "wear" then
			a = tonumber(a) or 0
		end
		local ok, text = run(player, name, a, b)
		Net.event("Notify"):FireClient(player, text, if ok then "Good" else "Bad")
	end)
end

function AdminService.init()
	Net.func("Admin").OnServerInvoke = function(player: Player, cmd: any, a: any, b: any)
		return run(player, cmd, a, b)
	end
	for _, p in Players:GetPlayers() do
		hookChat(p)
	end
	Players.PlayerAdded:Connect(hookChat)
	Players.PlayerRemoving:Connect(function(p)
		lastCall[p] = nil
	end)
end

return AdminService
