--!strict
-- Friends, the group and Roblox Premium (DESIGN "Social bonuses"). Pure: read by Services/PlayerData
-- (the group check), Services/Social (friend and Premium bonuses), UI/TopBar (the bonus chip) and
-- tools/test_social.luau. The multipliers themselves live in Config/Economy (GROUP_MULT,
-- FRIEND_MULT, PREMIUM_MULT) and stack in Economy.globalMult with 2x Cash, VIP, Seasons and boosts.
local Social = {}

-- The group whose members get the group bonus while the game is NOT owned by a group.
-- A group-owned game always uses its own group (game.CreatorId) and ignores this.
-- nil = no group bonus on a user-owned game. To use one, put the group's id here, the number in
-- its Roblox address (roblox.com/communities/<id>/...), for example: Social.GROUP_ID = 12345678
Social.GROUP_ID = nil :: number?

-- The group to check membership of: the owning group when the game belongs to a group, else
-- `fallback` (Social.GROUP_ID) when it is a whole number above 0, else nil (no group bonus).
function Social.groupId(groupOwned: boolean, creatorId: number, fallback: number?): number?
	if groupOwned and creatorId > 0 then
		return creatorId
	end
	if type(fallback) == "number" and fallback > 0 and fallback == math.floor(fallback) then
		return fallback
	end
	return nil
end

-- The bonus chip under the cash (UI/TopBar): the bonuses on, each one's share, multiplied the way
-- Economy.globalMult stacks them. nil when none is on.
function Social.chipText(friend: boolean, premium: boolean, friendMult: number, premiumMult: number): string?
	local m = 1
	local names: { string } = {}
	if friend then
		m *= friendMult
		table.insert(names, "FRIEND")
	end
	if premium then
		m *= premiumMult
		table.insert(names, "PREMIUM")
	end
	if #names == 0 then
		return nil
	end
	local pct = math.floor((m - 1) * 100 + 0.5)
	return table.concat(names, " AND ") .. " BONUS +" .. tostring(pct) .. "%"
end

-- Retry wait after a friend lookup fails (a web error is not "not friends"), and how many tries
-- one pair gets while both stay in the server.
Social.FRIEND_RETRY_SECONDS = 15
Social.FRIEND_TRIES = 3

return Social
