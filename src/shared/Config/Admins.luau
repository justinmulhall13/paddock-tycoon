--!strict
-- Who may use the admin commands (Services/AdminService, client UI/AdminPanel): Roblox user ids.
-- The server checks every admin call against this list, so a client can't grant itself access.
local Admins = {}

Admins.USER_IDS = {
	[11997307865] = true, -- the game's owner
} :: { [number]: boolean }

function Admins.is(player: Player): boolean
	return Admins.USER_IDS[player.UserId] == true
end

return Admins
