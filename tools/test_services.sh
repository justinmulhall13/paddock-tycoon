#!/bin/sh
# Offline tests of the server services that handle money and saves (and the client's broken
# props), each on the REAL source with a mocked Roblox (tools/lib/svcload.luau). The luau CLI cannot
# read files, so this hands each test its service's source. One luau at a time; stops at the first
# failure (exit status 1).
#   sh tools/test_services.sh          (from anywhere; a few seconds)
#   receipts     Monetization ProcessReceipt (with the real Purchases behind the Season Fee)
#   savestore    SaveStore session locks, lock stealing, rejoin handover, BindToClose
#   laps         the plot lap validator (Laps.step): valid laps, cuts, the floor, resets
#   purchases    Purchases.buy and newSeason: spend, season fee, credit, prepaid, final season
#   race_payout  the Grand Prix payout: classification, prizes, Race Day boost, stats
#   race_track   the Grand Prix progress tracker: steady driving, a network stall, a cut, off the track
#   race_exit    leaving a Grand Prix early: QUIT RACE, disqualified, car removed, quit on the grid
#   race_entry   entering a Grand Prix: enter, switch car, withdraw, refused cars, full grid, leaving
#   race_cycle   whole race slots: no entries, quit on the grid, never placed, AI run-out, cleanup;
#                a driver at the flag goes to the leaderboards at once (the race closing takes the
#                ones still running there too), paid and listed as before; 3,000 grid draws by the
#                real buildGrid: every car's box at random, not by car speed
#   race_ai      (tools/test_race_ai.luau, bundled with the real shared modules) the AI rivals' pace
#                on the real circuit, old rules against new: shaped profiles, launches, and how a
#                newcomer, a decent and a fast player fare over a few hundred Grand Prix each in the
#                Rental Kart, the GP-1 and the Hypercar (no row with a circuit best easier than before)
#   race_launch  (tools/test_race_launch.luau, bundled) RaceService's own prepareAI and pitStep on the
#                real circuit: reactions inside AI_REACTION, launches and pit exits on AI_LAUNCH;
#                tyres and stops: a stop pays from under 60 % with the final lap ahead and never on
#                tyres that stay above it, whole races on the real aiDistance (the planned stop beats
#                none in a Grand Prix and a Feature), the call at lap 2's pit entry on distance
#                alone, planStops (AI stops in a Grand Prix, none in a Shootout or Sprint, never on
#                a lap far off the best), queueing for a team-mate's stop and the BOX BOX call
#   migrate      PlayerData's save migration: damaged saves, Owner Door, GP best, pruning
#   daily        RewardService's daily streak, the Streak Save and the playtime gifts
#   trophies     RewardService: a burst of trophies (even over several checks seconds apart) is one
#                Celebrate with its count after it settles, no toast; each still saved at once; a
#                race entrant's go out at once, so a won first race shows one strip on the results
#   door         Plots' owner door: on foot (told once every 3 s), a seated driver left to
#                VehicleService's guard at any height, an open door
#   admin_boards admin and DevHook test progress stays off MOST SEASONS / TOP EARNERS; DevHook patches owned
#   feedback     player reports (Services/Feedback): saved with context under r_<time>_<userId> and
#                indexed, refusals, one a minute and ten a UTC day, one in flight, DataStore failures
#                (the Studio message), the owner's REPORTS list (admins only, newest first, paging,
#                filtered for the owner or "(could not filter)"); the pure rules: tools/test_feedback.luau
#   ai_offline   AI drivers' offline pay: waits for the pass check, quick leave, boost, five drivers, cap
#   ai_online    AI drivers' lap clock: staggered laps, five a fifth of a lap apart, the five-driver cap, clearing
#   buypads      when a buy pad fires: walked on (not driven or flown), Slow down retry, Sky Shuttle
#                toast, no chain buying when the next pad comes up underfoot
#   garage       Garage.relayout: every owned car in its own bay after a grant and after buying one by
#                one; an overflow car goes home as soon as its spot passes; nothing but the Robux
#                cars in the Robux corner; the drive chooser: E only offers it, the GarageDrive pick
#                (Take to track, Drive outside from a bay or the gate spots) and its refusals
#   collision    Physics collision groups: cars, walkers, a seated driver (Driver), ghosts, debris
#   breakables   HitProp: only a seated driver in a car free to move; reach from the ground the server
#                saw the car cover (not a written velocity) and in height; a hedge row at full speed;
#                the remote's guards; respawn waits for a clear spot
#   breakables_client  the client's broken props (Controllers/Breakables): a bulb string streaming in late hides
#   pad_guide    Controllers/PadGuide: no trail until FIND NEXT (button or DPadLeft) is pressed; a press
#                leads at once, a second press, buying the pad, the timeout or a race end it; nothing
#                affordable says how much more cash in one toast
#   sprint_hint  Controllers/Sprint: buying Running Shoes says how to sprint on the input in use, once
#   drive_input  Controllers/DriveInput: B tap toast, helicopter touch pad, tilt centre, touch controls by input
#   island_play  Services/IslandActivities: time trial runs (start, checkpoints in order, finish, the time,
#                personal best, finish and best cash, the finish cooldown, the record and its store
#                write), voids (out of the car, a reset jump, too fast for the car, a flying car, the
#                timeout), Golden Wrench pickups (distance and height from recent positions, once each,
#                the all-found bonus), the record store read (faked times skipped) and its budget;
#                the pure rules and the map: tools/test_island_play.luau
#   flight_floor Controllers/DriveController: the flight floor holds over the open sea, never over a deck on the water
#   drive_client Controllers/DriveController at speed: the safety net and a snap keep the speed and resync
#                the sim, a streaming pause holds the forces, the client streams ahead, the flight zone's sides
#   drive_camera Controllers/DriveCamera: the chase views trail the car the same at every frame rate, no
#                shimmer on uneven frames, no jump after a hitch
#   hud_words    UI/RaceHud, DriveHud, Tablet, TopBar, Tutorial, TutorialSteps: no S1 sector labels, RPM,
#                ABS or "/s" in shown text
#   race_colours UI/RaceHud: the Race Day buttons and Robux car cards are never ENTER RACE's colour or green
#   prompt_sight every ProximityPrompt in src: Roblox's camera line of sight off, the body's (client
#                PromptSight) on; the rule against floors, walls, glass, the roof and the displays;
#                nothing shows through the team fence (it takes no rays) to the promenade
#   tutorial_flow UI/Tutorial: the how-to-play cards wait for the team claim and any panel, drive or race,
#                come back on the same step, bind Y / Return / B only while shown, leave Y to a prompt on
#                it (the bike's Ride, Take to track), finish once (TutorialDone), replay after an admin
#                reset or the owner's SHOW TUTORIAL
#   island_far_probes Controllers/IslandFar: a terrain probe pass reads at most about 130 one-column
#                voxel regions out to the streamed radius plus two cells, 40 a frame, with no
#                closure or ExpandToGrid a probe, and hides the same far cells as a full read, on
#                flat ground and on hillsides falling away from each vertex across its column
#   ghost_plots  Controllers/GhostCars: driving the promenade past the plots does at most one piece
#                of plot work a frame (lap path, speed profile or one car clone); cars past 1000
#                studs leave the scene and come back without a new clone; destroyed past 1800
#   race_tags    Controllers/GhostCars: Grand Prix name tags are small (22 px tall, at most 104 px wide,
#                pixel sized, out to 160 studs; were 36 x 176 out to 240), an AI rival's says its
#                surname; a car right behind another stacks its tag a row up; another player's race
#                car gets the same tag and their own overhead name hides while they drive it; every
#                plate's name takes the ink (white or dark) with more contrast (Pink and Green dark)
#                ; on a racer's screen (UI/RaceCalm) no tag and no overhead name at all, all back after
#   race_calm    (tools/test_race_calm.luau, plain) UI/RaceCalm: who gets the calm race screen, what a
#                toast does on it, the compact tower's rows; the start lights a small lamp row (at
#                most a quarter of the old panel), GhostCars, TopBar, Notify and DriveHud following it
set -e
cd "$(dirname "$0")/.."
S=src/server/Services
luau tools/services/receipts.luau -a "$(cat $S/Monetization.luau)" "$(cat $S/Purchases.luau)" < /dev/null
luau tools/services/savestore.luau -a "$(cat $S/SaveStore.luau)" < /dev/null
luau tools/services/laps.luau -a "$(cat $S/Laps.luau)" < /dev/null
luau tools/services/purchases.luau -a "$(cat $S/Purchases.luau)" < /dev/null
luau tools/services/race_payout.luau -a "$(cat $S/RaceService.luau)" < /dev/null
luau tools/services/race_track.luau -a "$(cat $S/RaceService.luau)" < /dev/null
luau tools/services/race_exit.luau -a "$(cat $S/RaceService.luau)" < /dev/null
luau tools/services/race_entry.luau -a "$(cat $S/RaceService.luau)" < /dev/null
luau tools/services/race_cycle.luau -a "$(cat $S/RaceService.luau)" < /dev/null
mkdir -p build
python3 tools/lib/clibundle.py . tools/test_race_ai.luau build/test_race_ai.luau
luau build/test_race_ai.luau < /dev/null
python3 tools/lib/clibundle.py . tools/test_race_launch.luau build/test_race_launch.luau
luau build/test_race_launch.luau -a "$(cat $S/RaceService.luau)" < /dev/null
luau tools/services/migrate.luau -a "$(cat $S/PlayerData.luau)" < /dev/null
luau tools/services/daily.luau -a "$(cat $S/RewardService.luau)" < /dev/null
luau tools/services/trophies.luau -a "$(cat $S/RewardService.luau)" < /dev/null
luau tools/services/door.luau -a "$(cat $S/Plots.luau)" < /dev/null
luau tools/services/admin_boards.luau -a "$(cat $S/Leaderboards.luau)" "$(cat $S/AdminService.luau)" "$(cat $S/DevHook.luau)" < /dev/null
luau tools/services/feedback.luau -a "$(cat $S/Feedback.luau)" < /dev/null
luau tools/test_feedback.luau < /dev/null
luau tools/services/island_play.luau -a "$(cat $S/IslandActivities.luau)" < /dev/null
luau tools/test_island_play.luau < /dev/null
luau tools/services/ai_offline.luau -a "$(cat $S/AIDrivers.luau)" < /dev/null
luau tools/services/ai_online.luau -a "$(cat $S/AIDrivers.luau)" < /dev/null
luau tools/services/buypads.luau -a "$(cat $S/BuyPads.luau)" < /dev/null
luau tools/services/garage.luau -a "$(cat $S/Garage.luau)" < /dev/null
luau tools/services/collision.luau -a "$(cat $S/Physics.luau)" < /dev/null
luau tools/services/breakables.luau -a "$(cat $S/Breakables.luau)" < /dev/null
luau tools/services/breakables_client.luau -a "$(cat src/client/Controllers/Breakables.luau)" < /dev/null
luau tools/services/pad_guide.luau -a "$(cat src/client/Controllers/PadGuide.luau)" < /dev/null
luau tools/services/sprint_hint.luau -a "$(cat src/client/Controllers/Sprint.luau)" < /dev/null
luau tools/services/drive_input.luau -a "$(cat src/client/Controllers/DriveInput.luau)" < /dev/null
luau tools/services/flight_floor.luau -a "$(cat src/client/Controllers/DriveController.luau)" < /dev/null
luau tools/services/drive_client.luau -a "$(cat src/client/Controllers/DriveController.luau)" < /dev/null
luau tools/services/drive_camera.luau -a "$(cat src/client/Controllers/DriveCamera.luau)" < /dev/null
luau tools/services/island_far_probes.luau -a "$(cat src/client/Controllers/IslandFar.luau)" < /dev/null
luau tools/services/ghost_plots.luau -a "$(cat src/client/Controllers/GhostCars.luau)" < /dev/null
luau tools/services/race_tags.luau -a "$(cat src/client/Controllers/GhostCars.luau)" < /dev/null
U=src/client/UI
luau tools/test_race_calm.luau -a "$(cat $U/RaceHud.luau)" "$(cat src/client/Controllers/GhostCars.luau)" "$(cat $U/TopBar.luau)" "$(cat $U/Notify.luau)" "$(cat $U/DriveHud.luau)" < /dev/null
luau tools/services/hud_words.luau -a "$(cat $U/RaceHud.luau)" "$(cat $U/DriveHud.luau)" "$(cat $U/Tablet.luau)" "$(cat $U/TopBar.luau)" "$(cat $U/Tutorial.luau)" "$(cat $U/TutorialSteps.luau)" < /dev/null
luau tools/services/tutorial_flow.luau -a "$(cat $U/Tutorial.luau)" < /dev/null
luau tools/services/race_colours.luau -a "$(cat $U/RaceHud.luau)" "$(cat $U/Kit.luau)" < /dev/null
# every source that makes a prompt or starts PromptSight, as path / text pairs
set --
for f in $(grep -rlE 'Instance\.new\("ProximityPrompt"\)|"PromptSight"' src | sort); do
	set -- "$@" "$f" "$(cat "$f")"
done
set -- "$@" src/client/Controllers/PromptSight.luau "$(cat src/client/Controllers/PromptSight.luau)"
luau tools/services/prompt_sight.luau -a "$@" < /dev/null
echo "service tests passed"
