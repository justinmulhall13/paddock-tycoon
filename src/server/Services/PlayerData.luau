--!strict
-- Player progress on top of SaveStore: default data, migrations, derived state, cash helpers and
-- replication to the owning client (Sync on load, Patch per changed field).
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Catalog = require(Shared.Config.Catalog)
local Economy = require(Shared.Config.Economy)
local Progress = require(Shared.Config.Progress)
local Races = require(Shared.Config.Races)
local Rewards = require(Shared.Config.Rewards)
local Vehicles = require(Shared.Config.Vehicles)
local CircuitPath = require(Shared.Track.CircuitPath)
local Net = require(Shared.Net.Net)
local SaveMigrate = require(Shared.Util.SaveMigrate)
local Social = require(Shared.Config.Social)
local SaveStore = require(script.Parent.SaveStore)

local PlayerData = {}

PlayerData.VERSION = 6 -- 2: Grand Prix update (race stats, race boosts, driving settings; drops removed); 3: the Owner Door became an item;
-- 4: plot lap bests per track (any vehicle), the Team Vault removed (its balance paid into cash);
-- 5: the Third, Fourth and Fifth Drivers (a complete plot from before them is given them);
-- 6: the Grand Prix corners eased (a best on the old layout becomes gpPriorSkill)

PlayerData.DEFAULT = {
	version = PlayerData.VERSION,
	cash = 0,
	lifetimeCash = 0,
	owned = {}, -- [itemId] = true
	rebirths = 0,
	trophies = {}, -- [trophyId] = unix time
	stats = { laps = 0, playSeconds = 0, cleanLaps = 0 },
	race = { started = 0, finishes = 0, wins = 0, podiums = 0, gpBest = 0, gpBestVehicle = "", gpPriorSkill = 0 }, -- gpBest seconds, 0 = none;
	-- gpPriorSkill: the pace (ideal lap over best) of a best on a retired circuit layout, read by the AI
	-- until a best on the current one (0 = none)
	bestLaps = {}, -- [trackId] = seconds: the plot lap record on that layout, whatever the vehicle
	bestLapCars = {}, -- [trackId] = the vehicle id ("Foot" on foot) that set it
	boostSeconds = 0, -- remaining 2x boost time (only ticks while online)
	daily = { streak = 0, lastDay = 0, saved = false },
	-- today's daily challenges (Services/ChallengeService, Config/Challenges): the UTC day they were
	-- rolled for and up to three { id, goal, progress, claimed }; another day's are rolled again
	challenges = { day = 0, list = {} :: { any } },
	seasonTrim = 0, -- the season trim (Config/Rewards.SeasonTrims) painted on the cars' Accent; 0 = team colours
	seasonCredit = 0, -- prepaid New Season fees (Robux product)
	raceBoosts = 0, -- "Race Day" products: each triples the prize of one race
	receipts = {}, -- [purchaseId] = unix time
	settings = { door = "Locked", music = 0.5, sfx = 1, assists = "Standard", gearbox = "Auto", camera = "Chase" },
	lastOnline = 0,
	adminTested = false, -- the owner's admin tools gave this save cash or items: kept off the global boards
	tutorialSeen = false, -- the how-to-play cards were finished or skipped: they show once (UI/Tutorial). Older
	-- saves get false from SaveStore.reconcile, so everyone sees them once; an admin reset shows them again
	onboarding = 0, -- bit mask of the onboarding funnel steps already logged (Services/Analytics), so a
	-- rejoin never logs one again; older saves get 0 and Analytics marks what they already did, unlogged
	-- island activities (Services/IslandActivities): trial personal bests [trialId] = seconds, and the
	-- Golden Wrenches found [wrenchId] = true. Older saves get empty tables from SaveStore.reconcile
	-- (no version bump: nothing to convert)
	island = { trials = {} :: { [string]: number }, wrenches = {} :: { [string]: boolean } },
}

export type Data = typeof(PlayerData.DEFAULT)

-- Runtime (non-saved) per-player state.
export type Session = {
	player: Player,
	profile: SaveStore.Profile,
	data: Data,
	derived: Progress.Derived,
	passes: { [string]: boolean },
	passesChecked: boolean, -- the first pass ownership check is done (Monetization); offline pay waits for it
	offlinePaid: boolean, -- AIDrivers has settled the time away (paid, or nothing due); until then saves keep the loaded lastOnline
	group: boolean, -- in the game's group (Social.groupId), checked once on join
	friend: boolean, -- a Roblox friend is in this server (Services/Social keeps it current)
	premium: boolean, -- Roblox Premium (Services/Social, Players.PlayerMembershipChanged)
	joinedAt: number,
	playtimeClaimed: { [number]: boolean },
	lastInput: number,
}

local sessions: { [Player]: Session } = {}
-- Services/Analytics, once it has started (setAnalytics); nil until then and in tests: nothing logged.
export type AnalyticsHooks = {
	cash: (player: Player, flow: string, amount: number, balance: number, sku: string) -> (),
	event: (player: Player, name: string, value: number?, field: string?) -> (),
}
local analytics: AnalyticsHooks? = nil
local loadedEvent = Instance.new("BindableEvent")
local changedEvent = Instance.new("BindableEvent")
PlayerData.Loaded = loadedEvent.Event -- (player, session)
PlayerData.Changed = changedEvent.Event -- (player, key)
-- Run in order, at once, as a player leaves, while their session is still loaded and before the
-- final save: the last chance to pay them (Players.PlayerRemoving handlers run in no set order).
local leavingHooks: { (Player) -> () } = {}

local ASSISTS = { Full = true, Standard = true, Pro = true }
local GEARBOX = { Auto = true, Manual = true }
local DOOR = { Locked = true, Friends = true, Open = true }
local CAMERA = { Chase = true, Far = true, Cockpit = true, Bumper = true }

-- Replace a field that is missing or has the wrong type with the default (a corrupt or
-- hand-edited save must never break the services that read it).
local function fixType(t: { [string]: any }, defaults: { [string]: any })
	for k, v in defaults do
		if type(t[k]) ~= type(v) or t[k] ~= t[k] then -- t[k] ~= t[k]: NaN
			t[k] = if type(v) == "table" then table.clone(v) else v
		end
	end
end

local function migrate(data: { [string]: any })
	local defaults = PlayerData.DEFAULT :: { [string]: any }
	data.version = if type(data.version) == "number" then data.version else 1
	if data.version > PlayerData.VERSION then
		-- saved by a newer build (items, settings and fields this one does not know): change
		-- nothing; the player is sent to rejoin on a new server (onPlayerAdded)
		return
	end
	-- SaveStore.reconcile has already filled missing keys (nested ones too); here we repair types
	-- for the dictionaries the Grand Prix update reads, so old or damaged saves load cleanly.
	fixType(data, {
		cash = 0,
		lifetimeCash = 0,
		rebirths = 0,
		boostSeconds = 0,
		lastOnline = 0,
		owned = {},
		trophies = {},
		bestLaps = {},
		bestLapCars = {},
		receipts = {},
		stats = defaults.stats,
		race = defaults.race,
		settings = defaults.settings,
		daily = defaults.daily,
		challenges = defaults.challenges,
		seasonTrim = 0,
		raceBoosts = 0,
		seasonCredit = 0,
		adminTested = false,
		tutorialSeen = false,
		onboarding = 0,
		island = defaults.island,
	})
	fixType(data.stats, defaults.stats)
	fixType(data.race, defaults.race)
	fixType(data.settings, defaults.settings)
	fixType(data.daily, defaults.daily)
	fixType(data.challenges, defaults.challenges) -- the list itself is checked as it is read (Challenges.valid)
	fixType(data.island, defaults.island)
	-- island: only positive finite times under known-looking keys, only true for wrenches
	for k, v in data.island.trials do
		if type(k) ~= "string" or type(v) ~= "number" or v ~= v or v <= 0 or v == math.huge then
			data.island.trials[k] = nil
		end
	end
	for k, v in data.island.wrenches do
		if type(k) ~= "string" or v ~= true then
			data.island.wrenches[k] = nil
		end
	end
	local set = data.settings
	if not ASSISTS[set.assists] then
		set.assists = defaults.settings.assists
	end
	if not GEARBOX[set.gearbox] then
		set.gearbox = defaults.settings.gearbox
	end
	if not DOOR[set.door] then
		set.door = defaults.settings.door
	end
	if not CAMERA[set.camera] then
		set.camera = defaults.settings.camera
	end
	data.raceBoosts = math.max(0, math.floor(data.raceBoosts))
	if data.version < 2 then
		data.stats.drops = nil -- random drops were removed in the Grand Prix update
	end
	if data.version < 3 and next(data.owned) ~= nil then
		-- the laser door was free before it became the Owner Door item: a team that had started
		-- keeps it (and its Locked / Friends / Open setting)
		data.owned.f_door = true
	end
	-- a GP best under the server's lap floor was saved before the floor existed (a faked lap): it
	-- would block every real personal best and set the AI rivals to their fastest, so drop it
	local race = data.race
	local bestCar = Vehicles.ById[race.gpBestVehicle]
	if race.gpBest > 0 and bestCar and race.gpBest < Races.minLap(bestCar.id, bestCar.vmax, CircuitPath.get().length) - 0.001 then
		race.gpBest, race.gpBestVehicle = 0, ""
	end
	-- v4: plot lap bests per track (any vehicle); the Team Vault's balance paid into cash
	SaveMigrate.bestLaps(data)
	SaveMigrate.vaultToCash(data)
	-- the Grand Prix Motorbike before the GP-1 (2026-12-01): a team past it is given it
	SaveMigrate.grantMotorbike(data)
	-- v5: the Third, Fourth and Fifth Drivers (2026-12-01): a plot complete without them is given them
	if data.version < 5 then
		SaveMigrate.grantDrivers(data)
	end
	-- v6: the Grand Prix corners eased (2026-12-03): a best on the old layout keeps its pace for the
	-- AI but is no longer shown or beaten as a best
	if data.version < 6 then
		SaveMigrate.easedCornersBest(race, Races.LAP_FLOOR)
	end
	data.version = PlayerData.VERSION
	-- prune receipts older than 90 days
	local cutoff = os.time() - 90 * 86400
	for id, t in data.receipts do
		if type(t) ~= "number" or t < cutoff then
			data.receipts[id] = nil
		end
	end
	-- drop unknown item ids (renamed/removed catalog entries)
	for id in data.owned do
		if not Catalog.ById[id] then
			data.owned[id] = nil
		end
	end
end

SaveStore.configure(PlayerData.DEFAULT, migrate)

-- Trophies that add the cash bonus (the season trophies from Season 5 on are for show).
local function trophyCount(data: Data): number
	return Rewards.bonusCount(data.trophies)
end

-- Remotes drop sparse numeric keys; send { ["3"] = true } instead of { [3] = true }.
local function stringKeys(t: { [number]: boolean }): { [string]: boolean }
	local out = {}
	for k, v in t do
		out[tostring(k)] = v
	end
	return out
end

local function replicatedSnapshot(s: Session): { [string]: any }
	local d = s.data
	return {
		cash = d.cash,
		lifetimeCash = d.lifetimeCash,
		owned = d.owned,
		rebirths = d.rebirths,
		trophies = d.trophies,
		stats = d.stats,
		bestLaps = d.bestLaps,
		bestLapCars = d.bestLapCars,
		boostSeconds = d.boostSeconds,
		daily = d.daily,
		challenges = d.challenges,
		seasonTrim = d.seasonTrim,
		seasonCredit = d.seasonCredit,
		race = d.race,
		raceBoosts = d.raceBoosts,
		settings = d.settings,
		passes = s.passes,
		derived = s.derived,
		incomeRate = PlayerData.incomeRate(s.player),
		passiveRate = PlayerData.passiveRate(s.player),
		lapPayout = PlayerData.lapPayout(s.player),
		seasonFee = Progress.seasonFee(d.rebirths),
		joinedAt = s.joinedAt,
		playtimeClaimed = stringKeys(s.playtimeClaimed),
		tutorialSeen = d.tutorialSeen,
		island = d.island,
	}
end

function PlayerData.get(player: Player): Session?
	return sessions[player]
end

-- Yields until the player's data is loaded (or they leave). Returns nil if they left.
function PlayerData.wait(player: Player, timeout: number?): Session?
	local t0 = os.clock()
	while player.Parent and not sessions[player] and os.clock() - t0 < (timeout or 60) do
		task.wait(0.1)
	end
	return sessions[player]
end

function PlayerData.all(): { [Player]: Session }
	return sessions
end

function PlayerData.patch(player: Player, key: string)
	local s = sessions[player]
	if not s then
		return
	end
	local value: any
	if key == "passes" then
		value = s.passes
	elseif key == "derived" then
		value = s.derived
	elseif key == "incomeRate" then
		value = PlayerData.incomeRate(player)
	elseif key == "passiveRate" then
		value = PlayerData.passiveRate(player)
	elseif key == "lapPayout" then
		value = PlayerData.lapPayout(player)
	elseif key == "seasonFee" then
		value = Progress.seasonFee(s.data.rebirths)
	elseif key == "playtimeClaimed" then
		value = stringKeys(s.playtimeClaimed) -- sparse numeric keys don't survive remotes
	else
		value = (s.data :: any)[key]
	end
	Net.event("Patch"):FireClient(player, key, value)
	changedEvent:Fire(player, key)
	if key == "incomeRate" then
		-- everything that moves the income estimate (items, passes, boosts) moves these too
		PlayerData.patch(player, "passiveRate")
		PlayerData.patch(player, "lapPayout")
	end
end

function PlayerData.sync(player: Player)
	local s = sessions[player]
	if s then
		Net.event("Sync"):FireClient(player, replicatedSnapshot(s))
	end
end

-- Recompute derived state after ownership/trophy changes.
function PlayerData.refresh(player: Player)
	local s = sessions[player]
	if not s then
		return
	end
	s.derived = Progress.derive(s.data.owned, trophyCount(s.data))
	player:SetAttribute("TrackTier", s.derived.trackTier)
	player:SetAttribute("Rebirths", s.data.rebirths)
	PlayerData.patch(player, "derived")
	PlayerData.patch(player, "incomeRate")
end

local function mult(player: Player, withBoost: boolean): number
	local s = sessions[player]
	if not s then
		return 1
	end
	return Economy.globalMult({
		rebirths = s.data.rebirths,
		rebirthStep = Catalog.REBIRTH_MULT_STEP,
		cashPass = s.passes.CashX2 == true,
		vip = s.passes.VIP == true,
		group = s.group,
		friend = s.friend,
		premium = s.premium,
		boostMult = if withBoost and s.data.boostSeconds > 0 then 2 else 1,
	})
end

-- Global cash multiplier (rebirths, passes, group, friend, Premium, active boost).
function PlayerData.globalMult(player: Player): number
	return mult(player, true)
end

-- The global multiplier without a timed boost: for numbers painted on the world that should not
-- flip while a boost runs (the buy pads' "+$x PER LAP").
function PlayerData.lastingMult(player: Player): number
	return mult(player, false)
end

-- Estimated $/s used to scale race prizes, gifts and income products.
function PlayerData.incomeRate(player: Player): number
	local s = sessions[player]
	if not s then
		return 0
	end
	return Progress.incomeRate(s.derived, PlayerData.globalMult(player))
end

-- Passive income per second: the hired AI drivers' pay (Progress.aiRate), 0 before one is hired.
-- The cash panel's "+$x a second" shows this and only this.
function PlayerData.passiveRate(player: Player): number
	local s = sessions[player]
	if not s then
		return 0
	end
	return Progress.aiRate(s.derived, PlayerData.globalMult(player))
end

-- Cash one clean lap of the plot track pays now in the player's best way round it (no streak):
-- the Team Office's LAP CASH. Every track upgrade raises it.
function PlayerData.lapPayout(player: Player): number
	local s = sessions[player]
	if not s then
		return 0
	end
	return Progress.lapPayout(s.derived, PlayerData.globalMult(player))
end

function PlayerData.setAnalytics(hooks: AnalyticsHooks?)
	analytics = hooks
end

-- Tells Analytics about a cash change that has happened ("Source" or "Sink", a positive amount,
-- `sku` saying what for). addCash and spend call it when given a sku; Purchases calls it for the
-- cash a New Season clears. Never errors.
function PlayerData.reportCash(player: Player, flow: string, amount: number, sku: string)
	local s = sessions[player]
	local hooks = analytics
	if hooks and s and amount > 0 then
		local ok, err = pcall(hooks.cash, player, flow, amount, s.data.cash, sku)
		if not ok then
			warn("[PlayerData] analytics: " .. tostring(err))
		end
	end
end

-- A custom analytics event (Services/Analytics: "NewSeason", "GrandPrixFinish"); never errors.
function PlayerData.logEvent(player: Player, name: string, value: number?, field: string?)
	local hooks = analytics
	if hooks and sessions[player] then
		local ok, err = pcall(hooks.event, player, name, value, field)
		if not ok then
			warn("[PlayerData] analytics: " .. tostring(err))
		end
	end
end

-- Adds cash that has already had multipliers applied. Use for laps, AI drivers, race prizes, products.
-- `sku` names the source for the economy analytics ("Lap", "GrandPrix", ...); without one (the
-- admin tools) nothing is logged.
function PlayerData.addCash(player: Player, amount: number, sku: string?)
	local s = sessions[player]
	-- (never NaN, a negative or an infinite amount: cash stays a whole, finite number)
	if not s or amount ~= amount or amount <= 0 or amount == math.huge then
		return
	end
	amount = math.floor(amount + 0.5)
	s.data.cash += amount
	s.data.lifetimeCash += amount
	player:SetAttribute("LifetimeCash", s.data.lifetimeCash)
	PlayerData.patch(player, "cash")
	if sku then
		PlayerData.reportCash(player, "Source", amount, sku)
	end
end

-- The owner's admin tools (AdminService, DevHook) gave this save cash, items or passes: it is
-- saved, and Leaderboards keeps the save off MOST SEASONS and TOP EARNERS from now on (an admin
-- reset starts a clean save again).
function PlayerData.markAdminTested(player: Player)
	local s = sessions[player]
	if s then
		s.data.adminTested = true
	end
	player:SetAttribute("AdminTested", true)
end

-- `sku` names the sink for the economy analytics (an item id, "SeasonFee"); without one nothing is logged.
function PlayerData.spend(player: Player, amount: number, sku: string?): boolean
	local s = sessions[player]
	-- (NaN fails every comparison, so `not (amount >= 0)` turns it away; an infinite price too)
	if not s or not (amount >= 0) or amount == math.huge or s.data.cash < amount then
		return false
	end
	s.data.cash -= amount
	PlayerData.patch(player, "cash")
	if sku then
		PlayerData.reportCash(player, "Sink", amount, sku)
	end
	return true
end

-- Seconds of current income, at least `minimum`.
function PlayerData.incomeSeconds(player: Player, seconds: number, minimum: number?): number
	return math.max(minimum or 0, PlayerData.incomeRate(player) * seconds)
end

function PlayerData.addBoost(player: Player, minutes: number)
	local s = sessions[player]
	if not s then
		return
	end
	s.data.boostSeconds += minutes * 60
	PlayerData.patch(player, "boostSeconds")
	PlayerData.patch(player, "incomeRate")
end

function PlayerData.setPass(player: Player, key: string, owned: boolean)
	local s = sessions[player]
	if not s then
		return
	end
	s.passes[key] = owned
	PlayerData.patch(player, "passes")
	PlayerData.patch(player, "incomeRate")
end

-- The friend bonus or the Premium perk ("friend" / "premium") turned on or off for a player
-- (Services/Social). Not saved. Mirrored on the player as the FriendBonus / PremiumBonus
-- attributes for the HUD chip, and it moves the income estimate like a pass does.
function PlayerData.setBonus(player: Player, kind: string, on: boolean)
	local s = sessions[player]
	if not s then
		return
	end
	if kind == "friend" then
		if s.friend == on then
			return
		end
		s.friend = on
		player:SetAttribute("FriendBonus", on)
	elseif kind == "premium" then
		if s.premium == on then
			return
		end
		s.premium = on
		player:SetAttribute("PremiumBonus", on)
	else
		return
	end
	PlayerData.patch(player, "incomeRate")
end

-- fn(player) runs as the player leaves, with their session still loaded (see leavingHooks).
function PlayerData.onLeaving(fn: (Player) -> ())
	table.insert(leavingHooks, fn)
end

function PlayerData.markInput(player: Player)
	local s = sessions[player]
	if s then
		s.lastInput = os.clock()
	end
end

function PlayerData.isAfk(player: Player, seconds: number): boolean
	local s = sessions[player]
	return s == nil or os.clock() - s.lastInput > seconds
end

local function onPlayerAdded(player: Player)
	local profile = SaveStore.load(player)
	if not profile or not player.Parent then
		return
	end
	local data = profile.data :: Data
	if (data.version :: number) > PlayerData.VERSION then
		-- this server runs an older build than the one that last saved: it must never write the
		-- save back with its migrations (it would drop items it does not know)
		player:Kick("This server is out of date. Please rejoin to play on the latest version.")
		SaveStore.release(player.UserId, player)
		return
	end
	-- The group bonus: the owning group when the game belongs to one (game.CreatorType Group,
	-- game.CreatorId is then the group's id), else Config/Social.GROUP_ID when it is set, else none.
	-- Checked once per join (Roblox caches IsInGroup per server).
	local inGroup = false
	local groupId = Social.groupId(game.CreatorType == Enum.CreatorType.Group, game.CreatorId, Social.GROUP_ID)
	if groupId then
		local ok, result = pcall(function()
			return player:IsInGroup(groupId)
		end)
		inGroup = ok and result == true
	end
	if not player.Parent or profile.released then
		return -- left during the group check (PlayerRemoving has released it)
	end
	local s: Session = {
		player = player,
		profile = profile,
		data = data,
		derived = Progress.derive(data.owned, trophyCount(data)),
		passes = {},
		passesChecked = false,
		offlinePaid = false,
		group = inGroup,
		friend = false,
		premium = false,
		joinedAt = workspace:GetServerTimeNow(),
		playtimeClaimed = {},
		lastInput = os.clock(),
	}
	sessions[player] = s
	-- Every write stamps lastOnline and the play time so far into the saved copy only, so a missed
	-- final write can't pay offline earnings for time spent online. The live lastOnline stays as
	-- loaded for the offline payout (AIDrivers). A session that ends before that payout ran (a quick
	-- leave, a shutdown) saves the loaded lastOnline, so the time away is paid on the next join.
	profile.stamp = function(snapshot: { [string]: any })
		snapshot.lastOnline = if s.offlinePaid then os.time() else data.lastOnline
		snapshot.stats.playSeconds += math.floor(workspace:GetServerTimeNow() - s.joinedAt)
	end
	player:SetAttribute("TrackTier", s.derived.trackTier)
	player:SetAttribute("Rebirths", data.rebirths)
	player:SetAttribute("LifetimeCash", data.lifetimeCash)
	player:SetAttribute("AdminTested", data.adminTested)
	player:SetAttribute("Assists", data.settings.assists)
	player:SetAttribute("Gearbox", data.settings.gearbox)
	player:SetAttribute("Camera", data.settings.camera)
	player:SetAttribute("GroupBonus", inGroup)
	loadedEvent:Fire(player, s)
	PlayerData.sync(player)
end

function PlayerData.init()
	Players.PlayerAdded:Connect(onPlayerAdded)
	for _, p in Players:GetPlayers() do
		task.spawn(onPlayerAdded, p)
	end
	Players.PlayerRemoving:Connect(function(player)
		for _, hook in leavingHooks do
			local ok, err = pcall(hook, player)
			if not ok then
				warn("[PlayerData] leaving hook: " .. tostring(err))
			end
		end
		-- lastOnline and playSeconds come from profile.stamp, so a release BindToClose started first has them too
		sessions[player] = nil
		SaveStore.release(player.UserId, player)
	end)
	Net.event("Ready").OnServerEvent:Connect(function(player)
		PlayerData.sync(player)
	end)
	-- The how-to-play cards were finished or skipped. Only ever sets the sender's own flag, once,
	-- so a flood of these costs nothing.
	Net.event("TutorialDone").OnServerEvent:Connect(function(player)
		local s = sessions[player]
		if s and s.data.tutorialSeen ~= true then
			s.data.tutorialSeen = true
			PlayerData.patch(player, "tutorialSeen")
		end
	end)
	-- Boost countdown + playtime (1 Hz)
	task.spawn(function()
		while true do
			task.wait(1)
			for player, s in sessions do
				if s.data.boostSeconds > 0 then
					s.data.boostSeconds = math.max(0, s.data.boostSeconds - 1)
					if s.data.boostSeconds == 0 then
						PlayerData.patch(player, "boostSeconds")
						PlayerData.patch(player, "incomeRate")
					elseif s.data.boostSeconds % 15 == 0 then
						PlayerData.patch(player, "boostSeconds")
					end
				end
			end
		end
	end)
end

return PlayerData
