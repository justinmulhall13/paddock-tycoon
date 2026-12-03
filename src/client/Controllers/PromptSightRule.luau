--!strict
-- When a gameplay prompt shows (client Controllers/PromptSight), pure so
-- tools/services/prompt_sight.luau can run it without Roblox.
--
-- Roblox's own line-of-sight test (ProximityPrompt.RequiresLineOfSight) casts from the CAMERA, and
-- see-through glass stops that ray while the camera never pops in for it. On the bike rack beside
-- the HQ lobby the camera sat behind the LobbyGlass wall, so the Rusty Roadster's prompt never
-- showed and E did nothing until the camera was turned (Studio play check, 2026-12-02). So every
-- gameplay prompt turns that test off (RequiresLineOfSight = false) and wears the PromptSight tag,
-- and this client asks the body instead: a prompt shows only while a straight line from the
-- character's head or waist to the prompt meets nothing the character would bump into (a floor,
-- a wall, a glass wall, a roof: parts the character collides with), whichever way the camera faces.
-- A bike on the stands upstairs never offers itself to someone in the bay below, the Sky Shuttle
-- on the roof never to someone on the top floor, a car behind a wall never to someone outside it.
-- The vehicles, the character and the prompt's own display (every display on that plot: one
-- parked in front of another never hides it) are not in the way.
--
-- The team fence is the one wall the rays cannot see (review, 2026-12-02): its Post, Wrap, Mesh
-- and Rail are car barriers the character walks through, and the invisible FootWall that stops
-- walkers takes no queries (Build/Base fence). So a prompt on a plot shows only while the
-- character's waist is inside that plot's fence (insideFence, in plot-local studs): the Robux
-- corner's showcase, the plinth and the overflow rows by the promenade never offer themselves
-- (or a Robux pass) through the fence to someone on the promenade sidewalk. The fence runs
-- FENCE_INSET inside the owned land's edges (Land.rect), the promenade side included.
--
-- A prompt hides only after HIDE_AFTER blocked checks in a row (one ray grazing a door frame does
-- not flicker it) and shows again on the first clear one; a prompt seen for the first time is
-- decided by its first check. Only prompts within WATCH_MARGIN studs past their reach are checked
-- (every POLL seconds), so one is decided before the player walks into its reach.
--
-- API: PromptSightRule.watch(distance, reach) -> boolean
--      PromptSightRule.visible(origins, target, blocked) -> boolean (any origin with a clear line)
--      PromptSightRule.step(shown, misses, clear) -> (shown, misses)
--      PromptSightRule.reach(original, shown) -> number (the prompt's MaxActivationDistance now)
--      PromptSightRule.insideFence(rect, x, z) -> boolean (plot-local x, z inside the team fence)
local PromptSightRule = {}

export type Rect = { x0: number, x1: number, z0: number, z1: number }

PromptSightRule.TAG = "PromptSight" -- CollectionService tag on every prompt this governs
PromptSightRule.POLL = 0.1 -- seconds between checks
PromptSightRule.WATCH_MARGIN = 6 -- studs past a prompt's reach where it is checked
PromptSightRule.HIDE_AFTER = 2 -- blocked checks in a row before a shown prompt hides
PromptSightRule.FENCE_INSET = 0.5 -- the team fence's line inside the owned land's edges (Build/Base fence)

-- Whether a plot-local point (the character's waist) is inside the team fence round `rect` (the
-- owned land, Land.rect). The fence's wall is 0.6 thick on its line, so a character pressed
-- against it stands about a stud clear on either side.
function PromptSightRule.insideFence(rect: Rect, x: number, z: number): boolean
	local m = PromptSightRule.FENCE_INSET
	return x >= rect.x0 + m and x <= rect.x1 - m and z >= rect.z0 + m and z <= rect.z1 - m
end

-- Whether a prompt `distance` studs away with this reach is checked now.
function PromptSightRule.watch(distance: number, reach: number): boolean
	return distance <= reach + PromptSightRule.WATCH_MARGIN
end

-- Whether any of the origins (head, waist) has a clear line to the target. `blocked(from, to)`
-- says whether something solid stands on the segment.
function PromptSightRule.visible<P>(origins: { P }, target: P, blocked: (P, P) -> boolean): boolean
	for _, o in origins do
		if not blocked(o, target) then
			return true
		end
	end
	return false
end

-- One check: `shown` is nil for a prompt not checked before. Returns whether it shows now and the
-- blocked checks in a row so far.
function PromptSightRule.step(shown: boolean?, misses: number, clear: boolean): (boolean, number)
	if clear then
		return true, 0
	end
	if shown == nil then
		return false, PromptSightRule.HIDE_AFTER
	end
	local m = misses + 1
	if shown and m < PromptSightRule.HIDE_AFTER then
		return true, m
	end
	return false, m
end

-- The prompt's MaxActivationDistance: its own reach while it shows, 0 (never in reach) while hidden.
-- (Enabled stays with the systems that own it: GarageGate, Tablet, Rewards.)
function PromptSightRule.reach(original: number, shown: boolean): number
	return if shown then original else 0
end

return PromptSightRule
