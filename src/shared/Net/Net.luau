--!strict
-- Remote contract. The server creates every remote under ReplicatedStorage.NetRemotes at boot;
-- clients wait for them. Payload shapes are documented next to each name.
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Net = {}

-- Client -> server, RemoteFunction (returns ok: boolean, message: string?)
Net.Functions = {
	"Buy", -- (itemId: string) refused: upgrades are bought on their walk-over pads (BuyPads)
	"SpawnVehicle", -- (vehicleId: string)
	"NewSeason", -- ()
	"ClaimDaily", -- ()
	"ClaimPlaytime", -- (index: number)
	"ClaimChallenge", -- (index: number) a finished daily challenge's reward (Services/ChallengeService)
	"SetTrim", -- (season: number) the season trim on your cars, 0 = team colours (Services/RewardService)
	"SetDoor", -- (mode: "Locked" | "Friends" | "Open")
	"JoinRace", -- (vehicleId: string) enter the next Grand Prix in this car while registration is open
	"LeaveRace", -- () withdraw before the start, or retire from the race you are in (QUIT RACE)
	"GoToRace", -- () registration is open: teleport to the hub (the race lobby on the infield plaza)
	"ClaimPlot", -- (teamId: string?) claim a free paddock (nil = any free one)
	"GoToPlot", -- () teleport to your own paddock
	"SetAssists", -- (level: "Full" | "Standard" | "Pro")
	"Admin", -- (command: string, a: any?, b: any?) admins only (Config/Admins, Services/AdminService);
	-- "reports" also returns a third value: the REPORTS rows (Services/Feedback.list)
	"SendFeedback", -- (kind: "Bug" | "Suggestion", text: string, platform: "Touch" | "Gamepad" | "Keyboard") a player report (Services/Feedback)
	"IslandCollect", -- (wrenchId: string) pick up a Golden Wrench beside you (Services/IslandActivities); returns ok, count or reason
}

-- Client -> server, RemoteEvent
Net.ClientEvents = {
	"ExitVehicle", -- ()
	"Ready", -- () client finished loading UI; server sends the first Sync
	"Flight", -- (on: boolean) Aero-Formula pilot toggles flight mode (server validates the pass)
	"SetCamera", -- (mode: "Chase" | "Far" | "Cockpit" | "Bumper") saved drive camera view
	"HitProp", -- (prop: Instance, velocity: Vector3) your car broke a breakable prop (Services/Breakables checks it)
	"TutorialDone", -- () the first-join how-to-play cards were finished or skipped (PlayerData saves tutorialSeen)
	"GarageDrive", -- (display: Model, choice: "Track" | "Outside") the drive chooser's pick for a garage display (Services/Garage checks it)
}

-- Server -> client, RemoteEvent
Net.ServerEvents = {
	"Sync", -- (state: table) full replicated profile snapshot
	"Patch", -- (key: string, value: any) one replicated field changed
	"Lap", -- (info: { time, cash, best, delta, streak, clean, sectors, record, vehicle }) a counted plot lap
	"LapVoid", -- () a plot lap that went round was not counted (the clean streak is back to 0)
	"Sector", -- (info: { index, time, delta, clean })
	"Notify", -- (text: string, kind: "Info" | "Good" | "Bad" | "Gold", tag: "Race" | "RaceNews" | nil; UI/RaceCalm.toast)
	"Celebrate", -- (kind: string, id: string)
	"RaceUpdate", -- (standings: Races.Standings) ~4 Hz to everyone while a race runs
	"RaceLights", -- (lit: number) 0..5 red lights; -1 = lights out (go)
	"RaceResult", -- (result: Races.Result) final classification, to everyone
	"PadSpots", -- (plotIndex: number, spots: { { id, x, y, z, price } }) the owner's unlocked item pads, plot-local (BuyPads -> PadGuide)
	"IslandPlay", -- (kind: "start" | "cp" | "finish" | "void" | "records", data: table) island time trials and records (Services/IslandActivities)
	"GarageOffer", -- (display: Model, offer: { name: string, ride: boolean, reach: number }) E or a click on your own garage display: open the drive chooser (UI/DriveChoice)
}

local FOLDER = "NetRemotes"

local function folder(): Folder
	if RunService:IsServer() then
		local f = ReplicatedStorage:FindFirstChild(FOLDER) :: Folder?
		if not f then
			local nf = Instance.new("Folder")
			nf.Name = FOLDER
			for _, n in Net.Functions do
				local r = Instance.new("RemoteFunction")
				r.Name = n
				r.Parent = nf
			end
			for _, n in Net.ClientEvents do
				local r = Instance.new("RemoteEvent")
				r.Name = n
				r.Parent = nf
			end
			for _, n in Net.ServerEvents do
				local r = Instance.new("RemoteEvent")
				r.Name = n
				r.Parent = nf
			end
			nf.Parent = ReplicatedStorage
			f = nf
		end
		return f :: Folder
	end
	return ReplicatedStorage:WaitForChild(FOLDER) :: Folder
end

function Net.event(name: string): RemoteEvent
	return folder():WaitForChild(name) :: RemoteEvent
end

function Net.func(name: string): RemoteFunction
	return folder():WaitForChild(name) :: RemoteFunction
end

-- Server only: create everything up front.
function Net.init()
	folder()
end

return Net
