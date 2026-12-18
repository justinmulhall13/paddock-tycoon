--!strict
-- Roblox AnalyticsService behind one small module (DESIGN.md "Analytics"): the one-time onboarding
-- funnel, the Cash economy (sources and sinks with the balance after) and a few custom events.
-- Every call is wrapped in pcall. In Studio nothing is sent unless the workspace attribute
-- AnalyticsDebug is true (then each event is also printed); Roblox itself only records events from
-- published games. Saves marked adminTested (the owner's admin tools) are never logged, and the
-- admin tools add cash without a sku, so their cash is never logged either.
--
-- The services never require this module: they hand PlayerData a sku (addCash / spend) or call
-- PlayerData.logEvent, and PlayerData forwards to the hooks set here (PlayerData.setAnalytics).
-- Lap and AI driver cash comes often, so it is summed per player and sent once a minute and as the
-- player leaves. The pure helpers below run offline in tools/services/analytics.luau.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Catalog = require(Shared.Config.Catalog)
local PlayerData = require(script.Parent.PlayerData)
local Plots = require(script.Parent.Plots)

local Analytics = {}

Analytics.CURRENCY = "Cash"
Analytics.FLUSH_SECONDS = 60
-- sources summed per player and sent once a minute (and as the player leaves)
Analytics.AGGREGATED = { Lap = true, AIDrivers = true } :: { [string]: boolean }

-- The onboarding funnel, in order. Each is logged once per player ever (the save's onboarding mask).
Analytics.STEPS = {
	{ step = 1, name = "Joined" },
	{ step = 2, name = "Claimed Team" },
	{ step = 3, name = "First Lap Finished" },
	{ step = 4, name = "First Vehicle Bought" },
	{ step = 5, name = "First Grand Prix Finished" },
	{ step = 6, name = "First Team Driver Hired" }, -- (an AI driver: the Hire Reserve Driver pad)
}

-- Transaction types of the named sources (Enum.AnalyticsEconomyTransactionType names). Any sku
-- starting "Robux" is a Developer Product (IAP); a sink is a pad purchase (Shop) unless named here.
local SOURCE_TYPES: { [string]: string } = {
	Lap = "Gameplay",
	GrandPrix = "Gameplay",
	AIDrivers = "Gameplay",
	AIDriversOffline = "Gameplay",
	DailyReward = "TimedReward",
	PlaytimeGift = "TimedReward",
}
local SINK_TYPES: { [string]: string } = {
	SeasonFee = "Gameplay",
	SeasonReset = "Gameplay",
}

-- ── pure helpers (tested offline) ─────────────────────────────────────────────────────────────

function Analytics.transactionType(flow: string, sku: string): string
	if flow == "Source" then
		if string.sub(sku, 1, 5) == "Robux" then
			return "IAP"
		end
		return SOURCE_TYPES[sku] or "Gameplay"
	end
	return SINK_TYPES[sku] or "Shop"
end

-- The balance before a change, from the balance after it.
function Analytics.balanceBefore(flow: string, amount: number, balanceAfter: number): number
	return math.max(0, if flow == "Source" then balanceAfter - amount else balanceAfter + amount)
end

function Analytics.hasStep(mask: number, step: number): boolean
	return bit32.btest(mask, bit32.lshift(1, step - 1))
end

function Analytics.withStep(mask: number, step: number): number
	return bit32.bor(mask, bit32.lshift(1, step - 1))
end

local function ownsWith(owned: { [string]: any }, field: string): boolean
	for id in owned do
		local it = Catalog.ById[id]
		if it and (it.effects :: any)[field] ~= nil then
			return true
		end
	end
	return false
end

-- A save that has never played: nothing earned, owned or played.
function Analytics.isFresh(data: { [string]: any }): boolean
	return data.lifetimeCash == 0 and data.rebirths == 0 and next(data.owned) == nil and data.stats.playSeconds == 0 and data.stats.laps == 0
end

-- Whether the save shows funnel step `step` done (steps 1 and 2 leave no trace in a save: false).
function Analytics.stepDone(data: { [string]: any }, step: number): boolean
	if step == 3 then
		return data.stats.laps > 0
	elseif step == 4 then
		return data.rebirths > 0 or ownsWith(data.owned, "vehicle")
	elseif step == 5 then
		return data.race.finishes > 0
	elseif step == 6 then
		return data.rebirths > 0 or ownsWith(data.owned, "aiDrivers")
	end
	return false
end

-- The mask for a save as it loads: a save from before the funnel (mask 0, not fresh) gets every
-- step it already shows (and joining and the team claim) marked unlogged, so only new progress is
-- logged. A fresh save keeps its mask.
function Analytics.seed(data: { [string]: any }): number
	local mask = if type(data.onboarding) == "number" then data.onboarding else 0
	if mask == 0 and not Analytics.isFresh(data) then
		mask = Analytics.withStep(Analytics.withStep(mask, 1), 2)
		for step = 3, #Analytics.STEPS do
			if Analytics.stepDone(data, step) then
				mask = Analytics.withStep(mask, step)
			end
		end
	end
	return mask
end

-- Adds `amount` of `sku` to a player's pending sums; returns the pending table.
function Analytics.addPending(pending: { [string]: number }, sku: string, amount: number): { [string]: number }
	pending[sku] = (pending[sku] or 0) + amount
	return pending
end

-- ── sending ──────────────────────────────────────────────────────────────────────────────────

local service: any = nil
local enabled = false
local debugPrint = false
local pendingCash: { [Player]: { [string]: number } } = {}
-- players whose save mask has been seeded this session: no funnel step is logged before that (a
-- team claimed as the save loads waits for the seed, so an old save is never logged as new)
local seeded: { [Player]: boolean } = {}

local function send(method: string, ...: any)
	if not enabled then
		return
	end
	if debugPrint then
		local parts = {}
		for i = 2, select("#", ...) do
			parts[#parts + 1] = tostring((select(i, ...)))
		end
		print(("[Analytics] %s %s"):format(method, table.concat(parts, " ")))
	end
	local args = table.pack(...)
	local ok, err = pcall(function()
		service[method](service, table.unpack(args, 1, args.n))
	end)
	if not ok then
		warn(("[Analytics] %s: %s"):format(method, tostring(err)))
	end
end

local function logged(player: Player): PlayerData.Session?
	local s = PlayerData.get(player)
	if s and s.data.adminTested ~= true then
		return s
	end
	return nil
end

local function economy(player: Player, flow: string, amount: number, balance: number, sku: string)
	local flowType = if flow == "Source" then Enum.AnalyticsEconomyFlowType.Source else Enum.AnalyticsEconomyFlowType.Sink
	send("LogEconomyEvent", player, flowType, Analytics.CURRENCY, math.floor(amount + 0.5), math.max(0, math.floor(balance + 0.5)), Analytics.transactionType(flow, sku), sku)
end

-- Sends a player's pending lap and AI driver sums, ending at `balance` (the cash now by default).
local function flush(player: Player, balance: number?)
	local pending = pendingCash[player]
	if not pending then
		return
	end
	pendingCash[player] = nil
	local s = logged(player)
	if not s then
		return
	end
	local b = balance or s.data.cash
	for sku, amount in pending do
		if amount > 0 then
			economy(player, "Source", amount, b, sku)
		end
	end
end

local function onCash(player: Player, flow: string, amount: number, balance: number, sku: string)
	if not logged(player) then
		return
	end
	if flow == "Source" and Analytics.AGGREGATED[sku] then
		pendingCash[player] = Analytics.addPending(pendingCash[player] or {}, sku, amount)
		return
	end
	-- the summed cash came in before this change: sent first, at the balance before it
	flush(player, Analytics.balanceBefore(flow, amount, balance))
	economy(player, flow, amount, balance, sku)
end

local function onEvent(player: Player, name: string, value: number?, field: string?)
	if not logged(player) then
		return
	end
	local fields = if field then { CustomField01 = field } else nil
	send("LogCustomEvent", player, name, value or 1, fields)
end

-- Logs funnel step `step` once per player ever.
local function step(player: Player, n: number)
	local s = logged(player)
	if not s or not seeded[player] then
		return
	end
	local data = s.data :: any
	local mask = if type(data.onboarding) == "number" then data.onboarding else 0
	if Analytics.hasStep(mask, n) then
		return
	end
	data.onboarding = Analytics.withStep(mask, n)
	send("LogOnboardingFunnelStepEvent", player, n, Analytics.STEPS[n].name)
end

local function checkSteps(player: Player)
	local s = logged(player)
	if s then
		for n = 3, #Analytics.STEPS do
			if Analytics.stepDone(s.data :: any, n) then
				step(player, n)
			end
		end
	end
end

local WATCHED = { stats = true, owned = true, race = true }

function Analytics.init()
	local studio = RunService:IsStudio()
	debugPrint = studio and workspace:GetAttribute("AnalyticsDebug") == true
	enabled = not studio or debugPrint
	local ok, svc = pcall(function()
		return game:GetService("AnalyticsService")
	end)
	if not ok or not svc then
		enabled = false
		return
	end
	service = svc
	PlayerData.setAnalytics({ cash = onCash, event = onEvent })
	PlayerData.Loaded:Connect(function(player: Player, s: PlayerData.Session)
		local data = s.data :: any
		local fresh = Analytics.isFresh(data)
		data.onboarding = Analytics.seed(data)
		seeded[player] = true
		if fresh then
			step(player, 1)
		end
		if Plots.of(player) then
			step(player, 2)
		end
		checkSteps(player)
	end)
	Plots.Claimed:Connect(function(_plot, player: Player)
		step(player, 2)
	end)
	PlayerData.Changed:Connect(function(player: Player, key: string)
		if WATCHED[key] then
			checkSteps(player)
		end
	end)
	-- (PlayerData runs this as the player leaves, session still loaded: the last sums go out)
	PlayerData.onLeaving(function(player: Player)
		flush(player)
		pendingCash[player] = nil
		seeded[player] = nil
	end)
	task.spawn(function()
		while true do
			task.wait(Analytics.FLUSH_SECONDS)
			for player in table.clone(pendingCash) do
				flush(player)
			end
		end
	end)
end

return Analytics
