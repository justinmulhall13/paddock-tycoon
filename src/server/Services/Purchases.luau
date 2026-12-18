--!strict
-- Cash purchases from the walk-over pads (BuyPads) and the New Season (rebirth) flow, started at
-- the Team Office in the HQ. Upgrades are only bought by walking onto their pad: the client's
-- "Buy" remote is refused, so no client can buy from wherever it stands.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Catalog = require(Shared.Config.Catalog)
local Land = require(Shared.Config.Land)
local Progress = require(Shared.Config.Progress)
local Format = require(Shared.Util.Format)
local Net = require(Shared.Net.Net)
local PlayerData = require(script.Parent.PlayerData)
local Plots = require(script.Parent.Plots)
local PlotBuild = require(script.Parent.PlotBuild)
local RewardService = require(script.Parent.RewardService)

local Purchases = {}

-- newSeason stops here: the last season a team can reach (the client mirrors it).
Purchases.FINAL_REBIRTH = Catalog.MAX_GATED_REBIRTH + 6

local lastBuy: { [Player]: number } = {}
local seasonHooks: { (Player) -> () } = {}

-- Other services (vehicles, AI) reset per-season state through this.
function Purchases.onNewSeason(fn: (Player) -> ())
	table.insert(seasonHooks, fn)
end

local function buy(player: Player, itemId: any): (boolean, string?)
	if type(itemId) ~= "string" then
		return false, "Bad item"
	end
	local now = os.clock()
	if lastBuy[player] and now - lastBuy[player] < 0.15 then
		return false, "Slow down"
	end
	lastBuy[player] = now
	local s = PlayerData.get(player)
	local plot = Plots.of(player)
	if not s then
		return false, "Still loading"
	end
	if not plot then
		return false, "Claim a paddock first"
	end
	local ok, why = Progress.available(s.data.owned, s.data.rebirths, itemId)
	if not ok then
		return false, why
	end
	local it = Catalog.ById[itemId]
	local wasComplete = Progress.isComplete(s.data.owned, s.data.rebirths)
	if not PlayerData.spend(player, it.price, itemId) then
		if it.luxury then
			-- (no "Need $x more" for the Sky Shuttle: Notify would offer a cash pack against it)
			return false, ("The %s costs $%s"):format(it.name, Format.commas(it.price))
		end
		return false, ("Need %s more"):format(Format.cash(it.price - s.data.cash))
	end
	s.data.owned[itemId] = true
	PlayerData.patch(player, "owned")
	PlayerData.refresh(player)
	Net.event("Celebrate"):FireClient(player, "Purchase", itemId)
	task.spawn(PlotBuild.rebuild, plot, true)
	RewardService.check(player)
	-- only the buy that completes the plot says so (the Sky Shuttle comes after, and a New Season
	-- would take it away); the final season has no New Season to point at
	if not wasComplete and Progress.isComplete(s.data.owned, s.data.rebirths) then
		local text = if s.data.rebirths >= Purchases.FINAL_REBIRTH
			then "Plot complete! This is the final season. Your team is a dynasty."
			else "Plot complete! Start the New Season at the Team Office in your HQ."
		Net.event("Notify"):FireClient(player, text, "Gold")
	end
	return true, nil
end
Purchases.buy = buy -- the walk-over pads (BuyPads) buy through these checks

-- New Season: needs a complete plot plus the season fee (or a prepaid fee).
function Purchases.newSeason(player: Player, prepaid: boolean?): (boolean, string?)
	local s = PlayerData.get(player)
	local plot = Plots.of(player)
	if not s then
		return false, "Still loading"
	end
	if not plot then
		return false, "Claim a paddock first"
	end
	local d = s.data
	if not Progress.isComplete(d.owned, d.rebirths) then
		return false, "Finish every upgrade first"
	end
	if d.rebirths >= Purchases.FINAL_REBIRTH then
		return false, "You've reached the final season"
	end
	local fee = Progress.seasonFee(d.rebirths)
	local usedCredit = not prepaid and d.seasonCredit > 0
	if prepaid or d.seasonCredit > 0 then
		if not prepaid then
			d.seasonCredit -= 1
		end
	elseif not PlayerData.spend(player, fee, "SeasonFee") then
		return false, ("Need %s more"):format(Format.cash(fee - d.cash))
	end
	d.rebirths += 1
	d.owned = {}
	local leftover = d.cash
	d.cash = 0
	PlayerData.reportCash(player, "Sink", leftover, "SeasonReset") -- (the cash a New Season clears)
	PlayerData.logEvent(player, "NewSeason", d.rebirths + 1, if prepaid or usedCredit then "Prepaid" else "Cash")
	for _, fn in seasonHooks do
		task.spawn(fn, player)
	end
	for _, key in { "owned", "cash", "rebirths", "seasonFee", "seasonCredit" } do
		PlayerData.patch(player, key)
	end
	PlayerData.refresh(player)
	Net.event("Celebrate"):FireClient(player, "Season", tostring(d.rebirths + 1))
	Net.event("Notify"):FireClient(player, ("Season %d begins! Lap cash is now %s."):format(d.rebirths + 1, Format.multiplier(1 + d.rebirths * Catalog.REBIRTH_MULT_STEP)), "Gold")
	task.spawn(PlotBuild.rebuild, plot, true)
	RewardService.check(player)
	return true, nil
end

-- Saves from before land existed own track tiers and annexes without the land under them
-- (Progress already counts that land as owned): write the implied Land items into the save once,
-- so the Team Office and the pads agree.
local function grantImpliedLand(player: Player, s: PlayerData.Session)
	local owned = s.data.owned
	local level = Land.level(owned)
	local added = false
	for _, t in Land.Tiers do
		local id = t.id
		if id and t.level <= level and not owned[id] then
			owned[id] = true
			added = true
		end
	end
	if added then
		PlayerData.patch(player, "owned")
		PlayerData.refresh(player)
	end
end

function Purchases.init()
	PlayerData.Loaded:Connect(grantImpliedLand)
	-- nothing in the client buys through this any more (the HQ tablet's Upgrades page is gone):
	-- refuse it, so upgrades are only bought on their pads
	Net.func("Buy").OnServerInvoke = function(): (boolean, string?)
		return false, "Walk onto its pad in your paddock to buy it"
	end
	Net.func("NewSeason").OnServerInvoke = function(player: Player)
		return Purchases.newSeason(player, false)
	end
	game:GetService("Players").PlayerRemoving:Connect(function(p)
		lastBuy[p] = nil
	end)
end

return Purchases
