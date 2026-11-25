--!strict
-- Audio asset ids (Roblox-licensed ProSoundEffects/APM library; Monstercat music).
local Sounds = {
	EngineHigh = "rbxassetid://9112782019",
	EngineLow = "rbxassetid://9112782186",
	Crowd = "rbxassetid://9119562527",
	CashRegister = "rbxassetid://9113728648",
	CashSmall = "rbxassetid://9113728042",
	Pickup = "rbxassetid://9126073001",
	Click = "rbxassetid://9119717523",
	StartBeep = "rbxassetid://9117060347",
	Fireworks = "rbxassetid://9114447104",
	-- Music playlists (Controllers/Ambience shuffles each one, no back-to-back repeats). All from
	-- Roblox's licensed music library (APM Music and Monstercat uploads), so they play in any
	-- experience. A track that fails to load is skipped.
	-- Around the plots, promenades and plaza: bright, light, upbeat pop.
	MusicPaddock = {
		"rbxassetid://1839839447", -- Sunshine (a): bright, happy feel-good pop
		"rbxassetid://9042468120", -- Come A Little Closer: bouncy, sunny indie pop
		"rbxassetid://9045442144", -- All I Need Is Me (Instrumental): upbeat pop, funky guitars
		"rbxassetid://1839957233", -- Bright Lights: uplifting electro-pop
		"rbxassetid://1839849877", -- Run With It (a): positive, funky nu jazz
		"rbxassetid://1846743916", -- It's Party Time (B): playful party groove
		"rbxassetid://9042466266", -- Beach Rapture: warm, bouncy summer pop
	},
	-- The Grand Prix zone while a race is on: driving, energetic.
	MusicRace = {
		"rbxassetid://1839962612", -- Sonik Boom: high-octane electro indie guitar
		"rbxassetid://1839853749", -- Action Strike: powerful rocking indie
		"rbxassetid://1842330569", -- The Heat Is On (a): optimistic theme over a driving rhythm
		"rbxassetid://9043762394", -- Thrill of It (b): stomping, handclap stadium rock
		"rbxassetid://9045548492", -- Get Up And Go (underscore, no leads): fast, playful rock
		"rbxassetid://7028548115", -- Rogue - Move Me: Monstercat dance house
	},
	TyreSqueal = "rbxassetid://109487442763183", -- seamless drift/skid loop, volume follows tyre slip
}
return Sounds
