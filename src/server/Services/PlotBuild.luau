--!strict
-- Keeps each plot's geometry in step with its owner's progress: builds the bare base for empty
-- plots, the owner's state on claim, a reset on release, and incremental rebuilds after
-- purchases. Also writes the live numbers on plot props (timing tower, team vault screen).
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Catalog = require(Shared.Config.Catalog)
local Tracks = require(Shared.Config.Tracks)
local Format = require(Shared.Util.Format)
local Economy = require(Shared.Config.Economy)

local Build = ServerScriptService:WaitForChild("Server"):WaitForChild("Build")
local Builder = require(Build.Builder)
-- Requiring a layer module registers its layers with Builder. World-only builders (WorldHub and
-- the central Grand Prix circuit) and the helpers register nothing, so they are skipped.
local NOT_LAYERS = { Builder = true, Palette = true, Placement = true, WorldHub = true, Circuit = true, Decor = true }
for _, m in Build:GetChildren() do
	if m:IsA("ModuleScript") and not NOT_LAYERS[m.Name] then
		local _ = require(m) :: any
	end
end

local PlayerData = require(script.Parent.PlayerData)
local Plots = require(script.Parent.Plots)

local PlotBuild = {}

local FANS_PER_POINT = 150

local busy: { [number]: boolean } = {}
local pending: { [number]: boolean } = {}

local function stateFor(plot: Plots.Plot): ({ [string]: boolean }, number)
	local owner = plot.owner
	local s = owner and PlayerData.get(owner)
	if s then
		return s.data.owned, s.data.rebirths
	end
	return {}, 0
end

-- Fans shown on the timing tower: every fan bonus point is a block of spectators.
function PlotBuild.fanCount(owned: { [string]: any }): number
	local b = Economy.bonusFromOwned(Catalog, owned, 0)
	return b.fans * FANS_PER_POINT
end

local function setText(root: Instance, name: string, text: string)
	local label = root:FindFirstChild(name, true)
	if label and label:IsA("TextLabel") then
		label.Text = text
	end
end

-- Timing tower: lap record on the current track, total laps, fans.
function PlotBuild.writeTower(plot: Plots.Plot)
	local layers = plot.model:FindFirstChild("Layers")
	local tower = layers and layers:FindFirstChild("Tower")
	if not tower then
		return
	end
	local owner = plot.owner
	local s = owner and PlayerData.get(owner)
	if not s then
		return
	end
	local track = Tracks.byTier(s.derived.trackTier)
	local best = math.huge
	for key, t in s.data.bestLaps do
		if string.sub(key, 1, #track.id + 1) == track.id .. "/" and t < best then
			best = t
		end
	end
	setText(tower, "RecordTime", if best < math.huge then Format.lapTime(best) else "--.---")
	setText(tower, "LapCount", Format.commas(s.data.stats.laps))
	setText(tower, "FanCount", Format.commas(PlotBuild.fanCount(s.data.owned)))
end

function PlotBuild.writeVault(plot: Plots.Plot)
	local layers = plot.model:FindFirstChild("Layers")
	local vault = layers and layers:FindFirstChild("Vault")
	if not vault then
		return
	end
	local owner = plot.owner
	local s = owner and PlayerData.get(owner)
	setText(vault, "VaultAmount", Format.cash(if s then s.data.vault else 0))
end

local function writeAll(plot: Plots.Plot)
	PlotBuild.writeTower(plot)
	PlotBuild.writeVault(plot)
end

-- Rebuild a plot from its current owner state. Coalesces overlapping requests.
function PlotBuild.rebuild(plot: Plots.Plot, animate: boolean?): { string }
	if busy[plot.index] then
		pending[plot.index] = true
		return {}
	end
	busy[plot.index] = true
	local owned, rebirths = stateFor(plot)
	local ok, rebuilt = pcall(Builder.apply, plot, owned, rebirths, animate)
	busy[plot.index] = nil
	if not ok then
		warn("[PlotBuild] plot " .. plot.index .. ": " .. tostring(rebuilt))
		rebuilt = {}
	end
	writeAll(plot)
	if pending[plot.index] then
		pending[plot.index] = nil
		task.defer(PlotBuild.rebuild, plot, animate)
	end
	plot.model:SetAttribute("BuiltAt", workspace:GetServerTimeNow())
	return rebuilt
end

function PlotBuild.init()
	for _, plot in Plots.list do
		task.spawn(PlotBuild.rebuild, plot, false)
	end
	Plots.Claimed:Connect(function(plot)
		task.spawn(PlotBuild.rebuild, plot, false)
	end)
	Plots.Released:Connect(function(plot)
		task.spawn(PlotBuild.rebuild, plot, false)
	end)
	PlayerData.Changed:Connect(function(player: Player, key: string)
		local plot = Plots.of(player)
		if not plot then
			return
		end
		if key == "vault" then
			PlotBuild.writeVault(plot)
		elseif key == "stats" or key == "bestLaps" then
			PlotBuild.writeTower(plot)
		end
	end)
end

return PlotBuild
