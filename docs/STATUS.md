# Development status

Updated 2026-12-18. Newest first. A new chat should read this, then `CLAUDE.md`. Sections older
than 2026-12-03 are in [`docs/history/STATUS-2026-11.md`](history/STATUS-2026-11.md) (verbatim).

## Where things stand (2026-12-18)
- **Live:** the game has been public since 2026-12-05. `master` is at `5d30100` (the Grand Prix
  field always full). The approved cleanup proposal (items 4 to 18, 21 to 23) is merged on
  `claude/project-thread-q5uq1m`, [PR 1](https://github.com/justinmulhall13/paddock-tycoon/pull/1):
  analytics (DESIGN.md "Analytics"), INVITE plus friend and Premium bonuses ("Social bonuses"),
  daily challenges and season trims ("Daily challenges and season trims"), the island map, time
  trials and Golden Wrenches ("Island activities"), road strip merging (65,484 to 63,590 island
  parts), lava and sign fixes, and the tooling below. All offline checks pass
  (`sh tools/run_all_checks.sh`, 37 of 37) and it was reviewed in Studio on 2026-12-18 (section
  below: four small fixes, the rest as listed there). New save fields
  `onboarding`, `challenges`, `seasonTrim`, `island`, filled in on load (VERSION still 6).
  The repo is on GitHub; work goes to branches there.
- **Christmas is live:** snow and decorations (DESIGN.md "Seasonal: Christmas"). From the tooling
  lane it switches by date (1 December to 6 January inclusive, UTC, decided at each server start;
  `Season.OVERRIDE` for testing): servers started from 7 January are green, running ones keep the
  snow until they restart. `Terrain.Decoration` stays unticked in the place file until someone ticks
  it in Studio.
- **Tooling lane (2026-12-18):** player reports are filtered when sent (stored as `filtered`; the
  REPORTS list no longer depends on the author being in the server); `tools/test_services.sh` and
  `check_generated.sh` hand sources through `tools/lib/argrun.py` (Linux refused arguments over 128
  KB); `tools/run_all_checks.sh` runs every offline check and GitHub Actions runs it on every push
  and pull request (`.github/workflows/checks.yml`).

- **Phone side menu (2026-12-18):** on a short touch screen only the first row of the side menu
  showed and nothing said it scrolls. Owner's pick: a scroll hint. `TopBar` shows a MORE pill under
  the menu while it scrolls (tap: one row; hidden at the end). Then the owner, looking at it: "that
  is wayyyy too much of the screen ... Maximize screen space". On phones (`Kit.isPhone`) the corner
  column and the toasts are now at 0.8 (`Kit.cornerScale`), 4 px from the edges, and the NEXT
  RACE chip sits in the Roblox top bar's row at 0.7 while on foot. Studio (Device Simulator):
  Galaxy A16 (684x338) and iPhone 16 Pro (750x401) at 0.8, one whole row plus MORE, the pill clear
  of the thumbstick; iPad 10th generation and desktop unchanged (scale 1, no pill); scrolling
  lands on whole rows (fixed: the step was in design px, CanvasPosition is in screen px, which left
  a sliver of the next row; the view also showed part of a second row), MORE hides at the end and
  comes back on scrolling up, slides out with the menu in a race. Not checked: a real finger tap
  on MORE (the simulator's touch mode ignores the mouse; the tween was run directly), the chip
  against a real phone's top bar buttons (Studio's capture leaves the bar out).

**Open Studio checks** (one list from the sections below and the island's "Still open"; the
details, coordinates and steps are in each section):
- Cleanup work (PR 1), still open after the 2026-12-18 review: a season trim on a driven car,
  parked cars and the helmet (needs a save at Season 5 or later), the longer New Season dialog; the
  bonus chip at scale 2 and in a race; INVITE on a live server; the map on 4K and with a gamepad;
  merged kerbs and skirts close up, the Anvil and bridge signs; the funnel prints with
  `AnalyticsDebug` on a fresh (not admin-tested) save; the Tablet DRIVE, TEAM and SEASON pages and
  the flight reset; after publishing, events in the Creator Hub dashboards.
- Christmas (2026-12-05): every decoration cluster in place (coordinates in its section), the
  ground reads as snow, snow stops under roofs, dusk and night blend, phone frame rate.
- Player feedback (2026-12-05): the panel on touch, gamepad and keyboard; the Studio Access message;
  a saved report in `Feedback1` / `Feedback1Index`; READ REPORTS, now with the send-time filtered text.
- Calm race screen (2026-12-03): a racer's screen (no tags, names, menu or cash; small lamp row;
  five-row tower), a spectator's unchanged, everything back after QUIT RACE or the flag.
- Pavilion ceiling lights (2026-12-03): both pavilions by night and day, nothing through the roof.
- Grand Prix eased corners (2026-12-03): a GP-1 round, no gaps or z-fighting at the four corners,
  the pit entry, AI ghost cars on the new line.
- Pit stops (2026-12-03): the tyre gauge and BOX BOX timing, skipping the stop in a Rental Kart and
  the Grand Prix Motorbike, AI pit stops and team-mate queueing, no stops in a Sprint or Shootout.
- One hub (2026-12-03): spawn on the RACE LOBBY pad, respawn, GO TO RACE, arrival after a race, the
  terrace message.
- Race name tags (2026-12-03): a full grid, a phone, the Silver plate, a two-player race.
- Driver seat and helmet (2026-12-03): centred in the Hypercar and a GP-1, helmet on and off, R6
  and scaled avatars, seen by another player.
- Owner asks 2026-12-03 (shoes first, FIND NEXT, Hypercar, races): Running Shoes before the
  Roadster; FIND NEXT's look, press, second press, toasts, timeout, DPadLeft with panels open; the
  Hypercar's four-wheel steering, full-lock screenshots and island speed; Hypercar and Heritage '76
  Grand Prix draws; random grid, AI pace, landing at the boards after the flag.
- Open-world pass (2026-12-03): the locked-paddock eject (needs a second player), Aero-Formula and
  Sky Shuttle edges, plot AI cars, the other viaduct ends, a real phone.
- Island (from the island's "Still open", history file): confirm the place's bake is VERSION 6
  (`_G.islandBake.verify()`); review the screenshot fixes from `1840779` plus headlights, the kerb
  step and crib wall copings; a keyboard drive of every road class, the R key, flight; phones (part
  count near 11,200 in the busiest circle against about 10,000, the far view, streaming radius,
  memory); a live server's frames with the MicroProfiler, also during a Grand Prix.

**Known open items**
- Owner decisions (2026-12-03): whether the Hypercar should dominate races (`Races.aiVehicle`) or
  out-earn the ladder (`Progress.lapMult`); AI difficulty (`Races.AI_SKILL_SPREAD`); FIND NEXT's
  yellow, no on-screen DPadLeft hint, the 60 s timeout.
- Feedback: whether `ScrollingFrame.CanvasPosition` past the end is clamped (keeps the caret in view).
- Touch: drag-look and button routing are checked offline and in the Play client only; still to
  check on a real phone (notched screens, a finger sliding onto a button, look sensitivity, menu
  and focus loss releasing held buttons, real GET OFF and Ride taps).
- Island: about 65,300 of 75,000 parts and it looks empty (about 2,100 trees, 7 points of interest,
  no buildings); one direction sign missing (Ember Basin Road at the Lava Track turnoff), no bridge
  names; no map, minimap or waypoints; no island sounds; a character on foot can stand in the lava
  lake; Roads built 22 more parts in Studio than offline; a stale comment in `Build/Trackside.luau`
  about the island quay's z.
- Yard Lights: TrackLayers dressing reshuffled without a signature bump; price hand-set.
- Test-only: DevHook `grant` gives season-1 cars only (no GP-1 Champion, GP-1 Evo or Apex Hypercar).

## Studio review of PR 1 (2026-12-18, `claude/project-thread-q5uq1m`)
Cloud place (not the local rbxlx) synced from the branch through Import Roblox Model (the
Assistant has no HTTP); bake confirmed current (IslandVersion 6, IslandRoadsVersion 6,
`isBaked()` true); island ready about 103 s after start, no errors in Output. The owner's own
save was used, so the DevHook marked it admin-tested (cash and season-1 items).
- Seen working: team claim; REWARDS DAILY (streak, three challenges, scrolling, the Earn
  challenge reaching CLAIM); TROPHIES trim swatches (grey until Season 5, by design); FIRST LAP!
  strip; FRIEND AND PREMIUM BONUS chip at scale 1; MAP, waypoint and world guide plate; every
  vehicle kind spawns and seats; Gold Livery repaints the driven car live; wrenches w01 to w05,
  w19, w20 sit about 3 studs above the ground; Brightwater Sprint finished in 0:24.960 (server
  jump check worst 0.71 of its limit); water and lava resets ("Splash! Back on the road", "Lava!
  Back on the causeway"); a full Grand Prix (calm grid, five-row tower, TYRES chip, QUIT RACE,
  results card). An admin-tested save logs no analytics at all, by design.
- Fixed: Island map window centred and shrunk to its content on wide short screens (a third of it
  was empty at 1271 x 588); world guide plate under RaceHud (DisplayOrder 2: it covered the
  results card); island sign text shrinks to fit its board (TextScaled with an 18 to size
  constraint: "Emberline East Plaza" was cut to "Plaz" on the Lava Track sign, others overflowed);
  no NOW ENTERING banner on a racer's calm screen (it covered the start lights on the grid).
- Not a bug: "Finish a Grand Prix" stayed 0 of 1 because the test car never took the flag
  (`race.finishes` stayed 0); the counter path was read and is right.
- Phone (Studio Device Simulator, Galaxy A16 size 684 x 338; the frame rate is the Mac's, not a
  phone's, and memory is the whole Studio process, about 6.2 GB): hub plaza 60 fps, about 70,300
  client workspace instances; Mount Emberhold causeway 60 fps, 13,500; Grand Prix racing 48 to 50
  fps (worst frame 48 ms), 64,700. HUD, REWARDS, the map and the race HUD all fit. On a touch
  phone the side menu shows one row (PADDOCK, HQ, REWARDS) and scrolls with no scroll bar, so MAP,
  SHOP, INVITE and FEEDBACK are out of sight until scrolled: owner decision.
- Text check: the BRAKEWELL and ZEPHYRA sponsor boards report text not fitting on the server
  (36 labels); not looked at.

## Grand Prix: the field is always full (2026-12-05, master)
Owner: "i want the race full always just Ai Drivers = Drivers - actual players". `Races.aiFill`:
AI = 8 - entrants (1 player 7 AI, 6 players 2 AI). This was already the rule; a short-lived change
the same day (no AI with two or more players, place v5) is undone. Test: test_grid 1b.

## Christmas: lane `playtest/1205-xmas` (2026-12-05, not yet checked in Studio)
Owner: "make it snowy on the map and chuck christmas shit everywhere", before going public. One
switch, `Season.Christmas` (`src/shared/Config/Season.luau`); DESIGN.md "Seasonal: Christmas".
- **Snow:** terrain Grass, LeafyGrass and Ground colours white (and the far view's hub slab);
  `Terrain.Decoration` false; every Grass / LeafyGrass part built through `Util/Geometry` (lawns,
  turf, verges, plot slabs, later plot builds) becomes Snow with the grass grip and drag kept;
  falling snow round the camera (`Controllers/Snowfall`, 30 a second on phones); a colder day look
  that DayNight snapshots as before; cars kick up snow.
- **Decorations** (`Build/Festive`, positions in `Util/FestivePlan`, under `workspace.Festive`):
  about 2,800 parts, 11 PointLights (NightLight, on at night), the rest Neon. Nothing collides,
  queries or touches except the giant tree's trunk; every cluster is an Atomic model.
- **Tests:** `tools/test_festive.luau` (footprints off roads, circuit, pit lane, gates, plaza props;
  strings between real lamps; snow drives like grass). selene, check_compile, check_island,
  check_circuit and check_tracks pass.
- **Studio checks** (world centre x, y, z; point the camera at each):
  - Giant tree, plaza by the hub pad: (66, 0.5, 56), about 43 tall; star at about (66, 40.5, 56).
  - Plaza snowmen: (58, 0.5, -30), (-20, 0.5, 70), (-22, 0.5, -60). Showroom presents: (-91, 1.5, 0),
    (-67, 1.5, 34), (-67, 1.5, -34).
  - Infield: tree (-17, 0.3, 152) and snowman (16, 0.3, 152) by the north footbridge path; snowman
    (317, 0.3, -150) by the south one.
  - Paddock gates (canes either side of the apron, tree and presents on the sidewalk, snowman on
    plots 1, 2, 4 and 6): Plot1 (-775, 0.3, 424), tree (-748.5, 0.3, 425.6); Plot2 (-95, 0.3, 424),
    tree (-68.5, 0.3, 425.6); Plot3 (585, 0.3, 424), tree (558.5, 0.3, 425.6); Plot4 (-585, 0.3, -424),
    tree (-558.5, 0.3, -425.6); Plot5 (95, 0.3, -424), tree (121.5, 0.3, -425.6); Plot6 (775, 0.3, -424),
    tree (801.5, 0.3, -425.6). Check the tree stands clear of the gate and the road.
  - String lights: north promenade x -1010..970 at z 425.4, south x -1010..970 at z -425.4, y about
    13 (28 strings each, none over a gate). Check they hang from the poles under the lamp arms.
  - Pit building wreaths: end walls (-187.9, 8.2, -244) and (187.9, 8.2, -244); paddock-side wall
    z -226.4, y 7.1, at x -139, -77, -15, 47, 109, 171 (check none covers a door, sign or stripe).
  - Start gantry: garland along the cap at x 0, y 19.8, z -346..-284; wreath on the header
    (0, 26.7, -310).
  - Quay lawn snowmen: (+-1020, -0.2, +-770).
  - Island pads (a snowman and a tree in from the corner lamps; centres): AW (-1780, 90, 3500),
    AE (1780, 90, 3500), BW (-1300, 79, -2350), BE (1300, 79, -2350), DC (-5480, 16, -900),
    SUMMIT (-3118, 826, 3052), BRINK (2640, 398, 1010). Check they stand on the pad, off the
    road mouths and parking.
  - The ground everywhere reads as snow (no green lawn or grass blades; if the server warns
    "Terrain.Decoration not set", untick it in Studio and save); snow falls outdoors and stops under
    the pit building roof; dusk and night still blend; frame rate on a phone emulator.

## Player feedback: lane `playtest/1205-feedback` (2026-12-05, not yet checked in Studio)
Owner: "a tab somewhere to report bugs or suggestions" before going public (DESIGN.md "Feedback").
- **FEEDBACK button** (TopBar, order 4: after FIND NEXT, before SHOP; blue with a new speech-bubble
  icon) opens `UI/Feedback`: BUG / SUGGESTION toggles, a 500-character box with a live counter,
  SEND, and "Thanks! The developer reads every report." (the server's answer replaces it).
- **Server** `Services/Feedback` (booted after AdminService), RemoteFunction `SendFeedback`
  (kind, text, platform) -> (ok, message): rules in `Util/FeedbackRules` (10 to 500 characters
  after cleaning, one a minute, ten a UTC day, per user id in this server's memory). Saved to
  DataStore `Feedback1`, key `r_<os.time()>_<userId>`, plus OrderedDataStore `Feedback1Index`
  (key to time). Context: name, display name, place version, JobId, device, team, plot, cash, season.
- **Owner reading:** ADMIN panel, new PLAYERS row, READ REPORTS: the newest 30, OLDER / NEWEST /
  BACK; each text filtered for the owner on the server ("(could not filter)" on failure). The admin
  `reports` command returns the rows as a third value (AdminService `run` now passes one through).
- **Tests:** `tools/test_feedback.luau` (pure rules, 66 checks) and `tools/services/feedback.luau`
  (the real service on mocked DataStores and TextService, 87 checks), both in test_services.sh.
  `tools/lib/svcload.luau`'s fake BindableEvent gained `Destroy`.
- **Studio checks:**
  - With Studio Access to API Services OFF: send a report; the panel says to turn it on (after
    about 3 s of retries), no error in the output, the button is SEND again.
  - With it ON: the side menu shows FEEDBACK after FIND NEXT with the bubble icon drawn cleanly at
    44 px; captions do not collide; the menu still slides out on a race grid.
  - Panel: SEND with no kind says "Pick Bug or Suggestion first."; with 5 characters asks for 10;
    typing or pasting past 500 stops at 500 and the counter turns yellow; a long text scrolls in the
    box and the caret stays in view; a good report shows the green thanks and clears the box; a
    second one at once says to wait about 60 seconds.
  - Output shows `[Feedback] Bug from <name> ...`; Creator Hub (or `DataStoreService` in the command
    bar) has the `Feedback1` entry with team, plot, cash and season filled in, and `Feedback1Index`.
  - ADMIN > READ REPORTS lists it (kind colour, name, "just now", device, season, the filtered text);
    OLDER with fewer than 30 says "No older reports"; BACK returns to the tools; the X closes both.
  - Device Simulator (phone): the panel fits, text at least 14 px, the on-screen keyboard can type
    into the box, buttons tap. Gamepad: BUG selected on open, D-pad down to the box, A types, SEND
    selected after the keyboard closes, B closes the panel (also while seated in a car).
  - Opening another panel (HQ, SHOP, REWARDS) closes FEEDBACK; Escape (Roblox menu) closes it.
- **Unsure:** whether `TextService:FilterStringAsync` accepts an author who is not in the server
  (offline authors may always show "(could not filter)"; the raw text is still in Creator Hub), and
  that setting `ScrollingFrame.CanvasPosition` past the end is clamped (used to keep the caret in view).

## Calm race screen: lane `playtest/1203-calm` (2026-12-03, not yet checked in Studio)
Owner: "Theres too much going on on the screen during races like im getting face fucked. Get rid
of name tags while racing and the start lights are way too OD." New `UI/RaceCalm` says who gets
the calm screen: a racer is held by the race (entered, not yet let go at the leaderboards) in Grid,
Lights, Racing or Finishing, or sits in a race car without `RaceDone`. Spectators keep everything.
- **Before** (1080p, one screenshot): money panel, 2X BOOST and the whole side menu (PADDOCK, HQ,
  REWARDS, FIND NEXT, SHOP, 2X CASH, VIP, FLY CAR with prices, ADMIN) on the grid and under the
  lights; a 352 × 156 START SEQUENCE panel (yellow beam, kerb, five pods of two 40 px lamps) from
  the grid to 1.6 s after lights out; name tags over every rival (AI and players) and Roblox names
  over spectators; the 116 × 176 THROTTLE / BRAKE / TRACTION / ANTI-LOCK / AUTOMATIC / ASSISTS
  panel; a 240 × 36 TRACTION tyre gauge; a 272 × 344 tower of 12 rows; a solid red 140 × 32 QUIT
  RACE; up to 3 toasts, money and race news included.
- **After** (racer only): no name tags and no overhead names at all (GhostCars: rivals' tags off,
  no player-car tags, every other player's `DisplayDistanceType` None on this client, restored
  after); the TopBar column (cash, 2X BOOST, menu, FIND NEXT, Robux) slides out from the grid;
  start lights a 176 × 40 Carbon pill of five 24 px lamps (13 % of the old area), only while they
  light in sequence, gone with the go (all dark, 0.14 s pop); no DriveHud side panel in a race car
  (dial, gear, km/h and rev lights stay); TYRES gauge 180 × 28 (renamed: it is the grip left, and
  TRACTION was also the traction-control lamp); tower 272 × 162, five rows (leader, two ahead, you,
  one behind); QUIT RACE 120 × 28 Carbon with red outline and text (solid red once armed); one
  toast at a time, Good and Gold held until the race lets go (max 8), the chequered flag and
  circuit record notifies (tag `RaceNews`) dropped, jump start / retired / pit stop abandoned
  (tag `Race`) and other Bad or Info toasts shown. Kept: lap panel, BOX BOX, pit lane status,
  YOUR BAY, penalties, the world gantry and the beeps.
- **Comes back:** the flag (RaceFinished at the leaderboards), QUIT RACE, disqualification or the
  race car removed (off the entry list), the race closing; a respawn changes nothing (it is all
  read from attributes; a new character's name is hidden on the next scan while racing and its own
  value comes back after).
- **Tests:** `tools/test_race_calm.luau` (in test_services.sh): who is a racer, the toast rule, the
  tower rows for every field and place, the lights at most a quarter of the old area, and that
  GhostCars, TopBar, Notify and DriveHud follow RaceCalm. `tools/services/race_tags.luau` T6 runs the
  real GhostCars: racing hides every tag and name (a rival spawned mid-race and a respawned
  spectator too), after the race all come back as they were; a spectator keeps them.
- **Studio checks:** enter a race with a second player and an on-foot spectator: on the grid only
  the car, the gantry and QUIT RACE top right; under the lights the small lamp row lights one a
  second and vanishes at the go; while racing no names over any car or person, no menu or cash,
  the tacho without its side panel, the TYRES chip under the lap panel, the five-row tower; a
  purchase or AI earnings toast waits until after the flag; QUIT RACE mid-race brings the menu and
  names back; the spectator's screen still has the tags and the menu throughout. Also check the
  screenshot mismatch noted in the audit: 2X BOOST and the priced buttons showed under the lights
  although the old quiet fold should have hidden them (moot now, the column is gone from the grid).



## Pavilion ceiling lights (branch playtest/1203-lights, 2026-12-03)
Owner: "theres also no lights currently in the pavalion". The plaza's Robux Showroom (the glass
pavilion beside the hub) had only two narrow turntable spots, and each team HQ's glass reception
pavilion had only the trophy cabinet's light.
- Showroom: two warm ceiling strips under the roof (either side of the turntables), three
  PointLights each (range 26), always on like the spots.
- HQ reception: three ceiling lights under the glow band (over the desk, the doorway and the cabinet).
- Studio checks: walk into both at night and by day; nothing pokes through the roof or glass.

## Grand Prix corners eased: lane track, branch playtest/1203-track (2026-12-03, not yet checked in Studio)
Owner: "Also Like the race course I feel like had too many super sharp turns ease up the turns
slightly".
- **Measured first** (`SpeedProfile`, ideal line, the minimum speed in each arc): the super sharp
  ones were T1 (r 45, 90 degrees, after the 1,330-stud straight), the bus-stop chicane T6-T9 (four
  r 40 flicks of 45 degrees), the hairpin T11-T12 (two r 40 vertices, 165 degrees together) and
  T13, the tight left at the top of the "V" (r 45, 132 degrees). The GP-1 took all of them at
  69-74 km/h, the Rental Kart at 57-61. T2-T5, T10 and T14 (r 70-150, 94-149 km/h) were left alone.
- **Eased** about 30% (`Config/Circuit.Points`, radii only: no vertex moved, so the layout, the
  straights and the overtaking spots, the T1 stop, the chicane and the hairpin, are the same):

  | Corner | Radius before / after | Turn | GP-1 km/h before / after | Rental Kart km/h before / after |
  |---|---|---|---|---|
  | T1 | 45 / 59 (+31%) | 90 degrees | 74 / 86 | 60 / 68 |
  | T6-T9 chicane | 40 / 52 (+30%) | 4 x 45 degrees | 69-70 / 80 | 57 / 65 |
  | T11 hairpin | 40 / 52 (+30%) | 78.5 degrees | 69 / 80 | 57 / 65 |
  | T12 hairpin | 40 / 52 (+30%) | 86.9 degrees | 69 / 80 | 57 / 64 |
  | T13 | 45 / 59 (+31%) | 132 degrees | 74 / 86 | 61 / 68 |

  The sharpest corner is now r 52 (was 40); `tools/check_circuit.luau` fails any corner under r
  52. Why not more: r 52 is the most the hairpin takes without moving its vertices (its two arcs now
  meet), and the Grand Prix Motorbike has to stay quicker than the Formula 2 here (test_physics,
  "add it before GP-1"): the bike gains in slow corners, and every corner eased costs it a little
  against the F2. A first cut (T1 62, chicane 58, hairpin 55 with a vertex moved, T13 60) left the
  bike 0.01 s slower than the F2; at these radii it is 0.06 s quicker (was 0.34).
- **Lap:** 4,869 studs (was 4,915, -0.9%). Ideal laps (`Config/LapTimes`, regenerated): GP-1
  56.29 to 54.10 s, GP-1 Champion 53.01 to 50.90, Apex Hypercar 48.28 to 46.50, Formula 2 58.69 to
  56.46, Grand Prix Motorbike 58.35 to 56.40, Formula 4 69.21 to 66.64, Rental Kart 104.72 to
  101.49, Rusty Roadster 123.32 to 120.63. `Config/TyrePace` regenerated (the worn-tyre factors
  moved by at most 0.008). Sector lines now at 0.369 / 0.726 of the lap (were 0.366 / 0.721): still
  on the back straight at x 600 and the west straight at z 0.
- **What moved in the world:** only the track inside the eased arcs (each corner cut a little
  tighter to the inside: T13's apex sits about 20 studs further into the "V", T1's about 6 into
  the infield, the hairpin's 3 to 5, the chicane's about 1), with its kerbs, gravel, barriers and catch
  fences, which follow the track. The dressing placed by lap distance was moved so each item stands
  where it stood: the sponsor zones, camera towers, hoardings, marshal posts and the three Turn One
  floodlight extras (by up to 45 studs past T13, most by under 10). `Build/Circuit` keeps treating
  the eased corners as tight: masts on the inside (`TIGHT_CORNER` 50 to 60) and a straight inside
  barrier (chord when the barrier radius is under 30, was 25), as reviewed in Studio before; r 70
  and up are unchanged (the lap now has 50 masts, one more than before, and one more hoarding
  board). The longer arcs add kerb, verge and tyre-wall pieces: about 250 more parts in the West
  Gate's 1024-stud circle and 30 in the East Gate's (9,430 and 7,849 of the 14,000 cap;
  `tools/lib/island_cal.luau` updated). The brake boards stay 300 / 200 / 100 before T1's arc, which now starts 14
  studs earlier (x 791); the GP-1 brakes 335 before it (was 353), so the 300 board is still its
  marker. Unchanged: the pit lane (its entry point is now 3 studs before the end of T13's arc, 8
  to the right of the centreline, still on the racing surface), the pit building, grid, gantry,
  grandstands, footbridges, plaza and hub, record board and screens.
- **Checks:** check_circuit (zone spare 29.0, closest separate sections 127.9, pit lane 37.1 from
  the track, edges step 0.053 / slope 8.0 degrees, sharpest corner r 52), check_generated,
  test_physics (the bike between the F2 and the GP-1), test_race_ai, test_race_launch,
  check_island / measure_island and the full suite (33 ok).
- **Studio checks:** drive a GP-1 round: T1, the chicane, the hairpin and T13 feel quicker and
  more open; no kerb, gravel or barrier gaps or z-fighting round the four eased corners (screenshot
  each from all sides); the pit entry at T13's exit still reads (lane surface under the track, no
  step) and AI cars take it cleanly; the marshal posts, camera towers, floodlight masts outside
  Turn One and the hoardings at T13 stand clear behind the barriers; the brake boards stand before
  T1; the AI rivals' ghost cars follow the new line.
- **Saved bests (save version 6):** a GP best set before the corners were eased is a time on a
  layout that is gone, and against the quicker ideal laps it read about 4% slow, so the AI field
  drawn round a returning player (`driverSkill`, `Races.AI_SKILL_SPREAD`) was about 4% too slow
  for their first race. The migration (`SaveMigrate.easedCornersBest`, with the old ideal laps as
  `GP_IDEAL_4915`) keeps the pace it showed there, old ideal over best, as `race.gpPriorSkill` and
  clears the old best; the AI use that pace until the player sets a best on the eased lap, and the
  Tablet says "The corners were eased: set a best lap on the new circuit." The global lap board
  keeps the old-layout laps that were driven (a lap driven as well on the eased circuit beats them). Tested in
  tools/services/migrate (5b) and race_cycle (6).

## Pit stops pay under 60% traction, AI rivals pit in every Grand Prix (lane pit, branch playtest/1203-pit, 2026-12-03, not yet checked in Studio)
Owner: "I feel like theres not benefit to pitting right now make it more necessary once you get
like under 60% traction and make other AI drivers pit as well."
- **Measured first** (RaceService's own `prepareAI` wear and `pitStep`, the real circuit, AI at
  0.85 of the ideal lap): a stop costs 9.3 s in a Rental Kart, 13.6 s in an F2, 14.3 s in a GP-1,
  14.0 s in the Hypercar (lane entry to back on the profile, against the profile). Before, wear was
  8.7 / 13.9 / 14.3 / 17.9 % a lap (Rental Kart / F2 / GP-1 / Hypercar), grip 1.0 down to 0.9 at
  75% then 0.6 at the 50% floor (karts 0.5-0.55), and a lap held at 70 / 60 / 55 / 50% lost
  2.0 / 2.8 / 4.1 / 6.8 s in the kart and 6.1 / 12.3 / 16.2 / 20.5 s in the GP-1. A Grand Prix
  ended at 57-78%, so a stop lost 5-9 s there (and 7 s even in a kart Feature); only the Feature
  called BOX BOX and only Feature AI stopped (`AI_STOP_LAPS` 4).
- **After** (`Config/Tyres`): wear mostly by distance (`BASE_WEAR` 4.3, `LOAD_WEAR` 1.5): 22.5 /
  24.0 / 24.1 / 25.0 % a lap (22-26% at 0.75-0.95). Grip close to new to the knee at 60% (0.95
  there), then down to the floor grip at a 40% floor: 0.45 (karts 0.3; first 0.25 Racing and 0.2 Rental, softened the same day for beginners). Lap
  lost at 70 / 60 / 55 / 50%: kart 0.5 / 0.6 / 2.3 / 4.3 s, F2 1.2 / 1.6 / 6.3 / 12.6, GP-1 1.3 /
  1.8 / 6.8 / 13.4, Hypercar 0.6 / 0.8 / 3.8 / 8.6 (at the 40% floor 26-40 s). From the pit entry
  under 60% (58 to 45%) with the final lap ahead a stop gains 3-39 s; with tyres that stay above
  60% to the flag it loses its whole cost. Whole races at 0.85: Shootout ends near 77%, no stop;
  Sprint ends at 50-55%, a stop would lose 9-12 s; Grand Prix: the stop at the end of lap 2 gains
  12 s (Rental Kart), 14-15 s (F2, GP-1), 9 s (Hypercar); Feature: 33-52 s.
- **BOX BOX** (`PitCall`) under 60% (`BOX_CALL`) in any race while a stop can still come before
  the final lap: this lap's pit entry still ahead, or the next lap not the last (it no longer
  shows after lap 2's pit entry in a Grand Prix, where only the final lap is left). PitHud's
  gauge: green from 85%, yellow from 72%, orange from 60%, red under it.
- **AI rivals** plan one stop by the same rule (`Tyres.stopLap`): the end of the first lap whose
  pit entry they reach under 60%, never the final lap; 25% a lap early, 15% a lap late;
  team-mates on different laps (one crew a team). Seeded fields of 16: Shootout and Sprint none,
  Grand Prix all (half at the end of lap 1, half lap 2: team-mates split), Feature all (laps 1-3,
  mostly 2). They drive in through the real `startPit` / `pitStep` in a race of any length (the
  test runs a Sprint, a Grand Prix and a Feature on `aiDistance`: one stop served, back on the
  profile, never over `PIT_LIMIT` between the limit lines).
- **Review fixes (same day):** (1) the call at lap 2's pit entry hung on the cornering term:
  distance alone left 60.9% there (59.3-59.6% for a kart at the AI floor of 0.62, about 60.0% on
  the eased lap of `playtest/1203-track`), so a slow driver could get no BOX BOX and an AI rival no
  stop, then crawl lap 3 on floor grip. Now `BASE_WEAR` 4.9, `LOAD_WEAR` 0.75: 24.6-26.6% a lap at
  0.75-0.95 (24.4-25.1% at 0.62); distance alone reaches lap 2's pit entry at 55.5% (56.8% on a lap
  3% shorter), the 0.62 AI at 53.7-54.8%, called 1,045-1,239 studs before it. Shootout ends near
  75%, Sprint at 47-51%. (2) In the Feature, the variety rolls and the team-mate split put about
  half the AI on lap 1 or 3, where a stop gains 20-29 s less than at lap 2 (into the floor);
  `startPit` also moved a lap-2 stop to lap 3 when the crew were busy. Now `planStops` moves a stop
  only to a lap within `Tyres.AI_SPREAD` (3% of a lap) of the best by `Tyres.raceLoss` (Grand Prix:
  laps 1 and 2 are 0.1-0.6 s apart, still split; Feature: lap 2 only, team-mates together), and a
  car whose crew is busy goes a lap later only onto such a lap, else queues 26 studs short of its
  box (a 4 s hold costs 3.5-5.7 s). Whole races at 0.85 now: Grand Prix stop gains 21 / 18 / 18 /
  10 s (Rental Kart / F2 / GP-1 / Hypercar), Feature 60 / 48 / 50 / 34 s, Sprint stop loses 8-11 s.
- Bicycles unchanged (no wear). `Config/TyrePace` regenerated with grip columns down to 0.2.
- Tests: `tools/test_race_launch.luau` (in `tools/test_services.sh`) checks all of the above;
  `race_cycle` stubs `Tyres.stopLap` instead of `AI_STOP_LAPS` (gone).
- **Studio checks:**
  1. Grand Prix in a GP-1: the gauge near 76% after lap 1 and under 60% (red) before lap 2's pit
     entry; BOX BOX shows then and goes once past that entry without stopping.
  2. Skip the stop: lap 3 from about 55% down to the 40% floor should feel clearly slower and
     slide, but stay drivable. Check the Rental Kart (0.2 grip at the floor) and the Grand Prix
     Motorbike (0.45) especially: if either is undrivable, raise its floor grip.
  3. Watch the pit lane at the end of laps 1 and 2: AI rivals drive in at the limit, stop in
     their own box, the crew works, they rejoin; no two cars of one team in a box at once.
  4. Sprint and One-Lap Shootout: no BOX BOX and no AI in the pit lane. Feature: every AI stops at
     the end of lap 2; when team-mates arrive together the second waits just short of the box
     (not inside it) and goes in once the first is released.
  5. In a slow kart (Rental Kart, gentle driving): BOX BOX still shows well before lap 2's pit
     entry.
  6. Uncertain: the Sprint now ends at 47-51% (every car loses a few seconds on its last part-lap
     with no stop possible); wear is about 1.8x the 2026-11-19 rate (2.8x in a kart), though grip
     stays near full above 60%.

## One hub: spawn, race lobby and trophies in one spot (lane hub, branch playtest/1203-hub, 2026-12-03, not yet checked in Studio)
Owner: "Wait bro the race lobby should be the same spot where u spawn in which should eb the same
spot as the main place with all the trophies and leaderboards and shi."
- **Before:** three places. The spawn and race lobby (GO TO RACE) on a RACE LOBBY pad on the south
  viewing terrace at (-140, -365) behind the grid; the trophy monument and the three leaderboards
  on the infield plaza; the finish arrival (`Circuit.BoardsArrival`, (76, 0)) on that plaza.
- **After:** one hub, `Circuit.Hub` = (76, 0) on the infield plaza, between the monument's team
  flags and the leaderboards. The RACE LOBBY pad (22 across, the same rim, ring and chequered
  paint, turned with the hub's facing) and the SpawnLocation (`HubSpawn`, 12 by 12, invisible,
  on the pad) moved there. `Lobby.spawnCFrame` is the hub: a random point within 6 studs of the
  pad's centre, standing on it, facing TOP EARNERS (MOST SEASONS and FASTEST LAP either side, the
  monument 76 behind). First spawn, respawns before a paddock is claimed (after that respawns go
  home, unchanged in `Plots`), GO TO RACE, the chequered flag (`RaceService` sendToBoards now
  calls `Lobby.spawnCFrame`; `Lobby.boardsCFrame` is gone) and QUIT RACE without a paddock all land
  there. `Lobby.contains` (GO TO RACE's "already there") is the whole plaza (`Circuit.Plaza`, under
  y 60).
- **Removed:** the pad and the spawn on the terrace, and the "RACE LOBBY" lettering on the
  terrace beam's promenade face (it now reads GRAND PRIX on both faces). `World.Lobby` became
  `World.Terrace` (only the terrace box: no spawn z, no lobby box). The terrace itself (paving,
  benches, beam, team band, promenade wall opening, piers, zebra crossing) stays, renamed in the
  build (`ViewingTerrace`, `TerraceBeam`, `TerraceSign`, `TerraceBand`, `TerracePier`). Free roam
  still sends a car driven onto it back to the road, now with "That's the viewing terrace: cars
  stay on the road" (`Roam.onTerrace`, was `Roam.inLobby`); floodlight masts still keep off it.
- **Facing:** no spot on the plaza frames the monument and all three boards together (the boards
  face the monument, so standing in front of them puts it behind you; from the plaza's north or
  south edge both fit only at the screen's edges, with the boards 60 to 120 studs off and edge
  on). The hub keeps the finish arrival's view of the boards, close enough to read (25 to 50 studs).
- **Streaming:** the hub is the SpawnLocation, so the join streams in round it as before; GO TO
  RACE (`Lobby.teleport`) and the finish (sendToBoards) still stream the target in first. The grid
  spawn already streams the grid in when it is far from the character (it is about 270 studs from
  the hub, was about 100 from the terrace).
- **Checks:** `tools/check_circuit.luau` keeps the hub pad on the paving (10 in from its edge) and
  3 studs clear of the dais, the six team flags, the four planters, the daily kiosk, the corner
  lamps, the showroom and the three boards' frames; the spawn square inside the pad's dark centre;
  every arrival point 25 to 50 from each board and in front of its screen; the facing on TOP
  EARNERS. Service tests (race_entry, race_exit, race_cycle, race_payout, race_track) use one hub
  stub; test_roam checks the terrace message.
- **Studio checks:** join fresh: you stand on the RACE LOBBY pad on the plaza facing the boards,
  the chequered paint reads the right way up from where you stand, nothing streams in late round
  you; respawn (reset) before claiming comes back to the pad, after claiming goes home; GO TO RACE
  from a paddock and from the island lands on the pad, and from the plaza does nothing; finish a
  race and land on the pad; walk from the pad to a north and a south paddock over the footbridges;
  the south terrace has no pad and no RACE LOBBY sign, and a motorbike driven onto it is sent
  back with the terrace message; the race grid, the pit lane and the car picker work as before.

## Race name tags much smaller: lane `playtest/1203-tags` (2026-12-03, not yet checked in Studio)
Owner: "in the race the floating names were way too big". `Controllers/GhostCars` nameTag:
- **Before:** 36 px tall (30 px plate, 3 px outline), 130 to 176 px wide (18 px capitals of the
  full name, 10 px padding, 170 px plate cap), drawn out to 240 studs.
- **After:** 22 px tall (18 px plate, 2 px outline, 2 px lip), 52 to 100 px wide for the 20 AI
  names (mean 73; cap 104), 14 px FredokaOne (Kit.MIN_TEXT) in plain case, the AI rival's
  surname only, dark ink on light plates (Silver), drawn out to 160 studs. Still pixel sized, so
  it never balloons near the camera. About 0.6 of the old height, 0.45 of the width, 0.27 of the area.
- **Stacking fix:** a row up is now the tag's height plus the 3 px gap (SizeOffset 25/22); a step
  of exactly one height always came within the gap of the tag below, so a car right behind
  another hid its name instead of stacking. RaceHud's gantry hiding reads the new sizes and
  SizeOffset off the tag itself.
- **Other players' race cars:** they had Roblox's own overhead name over the driver (another look,
  another size). Now, on each screen, another player's race car (workspace.Vehicles, Mode "Race")
  gets the same small tag (display name, team plate) and their Humanoid name is hidden locally
  while they sit in it; it comes back when they get out or the race ends. The start-gantry hiding
  covers those tags too.
- Test: `tools/services/race_tags.luau` (in `tools/test_services.sh`), widths from FredokaOne's
  own advance table; fails on the old controller.
- **Studio checks:** a full grid behind the gantry and mid-race, on a phone too; the Silver plate's
  dark text; a two-player race (Play with 2 players) to see the other driver's tag and no
  overhead name.

## Driver seated centred, and a helmet (lane seat, branch playtest/1203-seat, 2026-12-03)
The owner, after a race: "the way I sat in the car was awful like off center. Also slap a helmet on
me". Not checked in Studio (offline tests only).
- Why off centre: the Apex Hypercar's Seat attachment sat at x = -0.55 (the left seat of a
  two-seater), so the avatar sat 0.55 studs left of the centreline, 0.68 from the left tub wall and
  1.78 from the right. Roblox's SeatWeld has no sideways term (C0 = (0, Seat.Size.Y / 2, 0) and C1 =
  (0, -h, 0), both with the same -90 degree pitch), the seat is unrotated, the wheel track is
  centred (ground() shifts nothing sideways) and no car pose moves the body, so the seat
  attachment's X is the driver's X. Every other car was already on x = 0.
- Fix: the Hypercar's seat is on the centreline (0, 0.72, 0.4), between its twin headrest fairings.
  The Seat part's size is `BodyKit.SEAT_SIZE` (VehicleService uses it). Heights and fore-aft unchanged.
- Seat points (x, y, z; root = the HumanoidRootPart a scale-1 R15 gets; walls = left / right
  clearance at the hips): karts (0, 0.72, 0.45) root y 2.42; Cigar Classic (0, 0.62, 0.25) walls
  0.78 / 0.78; Formula 3, Formula 2, GP-1, Evo, Champion, Aero-Formula (0, 0.62, 1.05) walls
  0.64 / 0.64, rim 1.58, head top 4.52; Heritage '76 (0, 0.66, 0.8) walls 0.64 / 0.64; Hypercar
  was (-0.55, 0.72, 0.4) walls 0.68 / 1.78, now (0, 0.72, 0.4) walls 1.24 / 1.24, rim 1.92, head top
  4.62. Sky Shuttle unchanged: its pilot sits on the right (0.95) as in a real helicopter.
- Helmet (`Shared/Vehicle/Helmet`): on the player's own avatar whenever they sit in anything but a
  bicycle or the Sky Shuttle (the Grand Prix Motorbike too). A Primary shell (1.3 x the head's
  largest size), a Secondary crown stripe and a dark wrap-round visor band, in the car's own paint
  (team livery or Gold Livery). Built by VehicleService on the server inside the character, so every
  player sees it; welded to the Head, Massless, no collisions, queries or touches. Hats, hair and
  glasses are hidden while it is on (their own transparency saved on the Handle and put back). It
  comes off when the seat empties (getting out, a death, a respawn) or the car is removed; a
  re-entry puts it back on. DriveCamera's cockpit view (its eye is inside the shell) now also
  hides character parts that arrive after it hid the driver, so the helmet that replicates a moment
  after the seat weld never shows from inside.
- Tests: `tools/test_seat_fit.luau` (new; fails on the old Hypercar seat), `tools/test_helmet.luau`
  (new), `tools/test_wheel_clearance.luau`, `sh tools/test_services.sh`, selene, check_compile.
- Studio checks: sit in the Hypercar and a GP-1 in a race and on the plot, from behind and above:
  the avatar on the centreline, the helmet on, no hair or hat through it; R6 and a scaled avatar;
  get out, die in the car and respawn: helmet gone, hair back; another player sees the helmet.
  Known look: the stock sit pose keeps the torso upright, so most of it is above a single-seater's
  rim, and the kart driver's thighs sit about 0.4 over the visible seat base (the seat height keeps
  the feet off the ground in the stock pose). A reclined driving pose is a separate job.

## Owner play-test asks 2026-12-03: shoes before bike, FIND NEXT button, Apex Hypercar, races
Branch `playtest/1203-pass` (local only, not pushed, not merged into master, not checked in
Studio). It is `playtest/1203-shoes-first` plus the lanes `playtest/1203-guide`,
`playtest/1203-hyper` and `playtest/1203-race`, merged in that order, and two integration fixes.
The lane sections below have the detail; this is the combined picture.

**What a player notices**
1. **Shoes before the bike.** Running Shoes are the first buy of every season ($25). The Rusty
   Roadster comes second ($40) and needs the shoes first.
2. **FIND NEXT.** The yellow trail, ring and arrow to the next buy pad no longer show by
   themselves. A new yellow FIND NEXT button (white down arrow) sits on the side menu after
   REWARDS; a click, a tap, DPadLeft or gamepad menu navigation turns the lead on and off. It ends
   when you walk onto the pad, press again, after 60 s, or enter a race. With too little cash it
   says "You need $x more for the next buy pad"; off your plot it says "Go back to your paddock to
   find the next buy pad"; during a Grand Prix it says "Finish the race first". Once a race lets you
   go at the leaderboards, FIND NEXT works again (integration). The BUILD YOUR PADDOCK how-to-play
   card ends "FIND NEXT shows the way."
3. **Apex Hypercar.** It turns tighter than the Rental Kart at walking pace (four-wheel steering:
   at low speed the rear wheels turn against the front, and they are straight by about 55 studs/s).
   It is the fastest car in the game: 320 km/h, 0-100 in 1.5 s, about 3 g of grip, and it laps
   every track quickest (Grand Prix circuit 48.3 s, GP-1 Champion 53.0 s). It can drive the Kart
   Circuit now. The Shop card says "The fastest car. Turns like a kart." It still earns what your
   best cash car would per second, never more (`Progress.lapMult`).
4. **Grand Prix.**
   - Every car, yours and the AI's, starts from a random grid box.
   - The AI rivals are better drivers. They react faster to the lights, launch harder, stay close
     to top speed on the straights and lose their time in the corners. Their pace is set around
     your circuit best, and it is harder than before for every GP-1 and Hypercar driver with a best.
   - The moment you take the chequered flag you are on foot on the infield plaza, facing the TOP
     EARNERS board with the other two leaderboards on either side. The menus, the shop, PADDOCK
     and taking a car out work again straight away. The results card, the prize and any trophies
     arrive when the race ends, as before.
   - In the Hypercar: rivals drive the GP-1 Champion or a Hypercar at a pace set around yours, so
     the race is still a race (integration fix below). A Heritage '76 driver never meets an AI
     Hypercar.

**Integration fixes on this branch**
- Hypercar lane and race lane: the Hypercar lane kept every Robux car off the AI ladder, so a
  Hypercar entrant only raced GP-1 Champions. With the race lane's AI (each rival drives the lap
  time drawn for your car, capped at its own car's ideal), Champions could not reach a decent
  Hypercar driver's pace. `tools/test_race_ai.luau` still passed because its model used the old
  ladder. With the model corrected, a decent driver on a good day won 100% of races and every
  Hypercar row failed its checks. Fix: `Races.aiVehicle` counts a Robux car as the rung above the
  top cash car. A rival one rung down drives the GP-1 Champion, the rest the entrant's own car.
  `RaceService` uses it, `test_race_ai` models the cash ladder, and `tools/services/race_entry.luau`
  checks the draw for every cash car, the Heritage '76 (never an AI Hypercar, never lapped at equal
  skill) and the Hypercar. Hypercar numbers now (old / new: win, podium, mean place): newcomer 100%
  / 6%, decent 16% / 10%, decent on a good day 42% / 33%, fast 34% / 18%. The DESIGN.md and race
  lane tables were updated to these figures; the race lane had measured the old Hypercar.
- FIND NEXT and the race's let-go: `Controllers/PadGuide` uses the race lane's `raceHeld()`
  (RaceEntered and not RaceFinished) for the lead's race end and for a press, so a finisher at the
  leaderboards is no longer told to finish the race. New case 13 in `tools/services/pad_guide.luau`
  (fails on the guide lane's code).
- Conflicts were only in docs (DESIGN.md grid paragraph, README test list, this file) and the
  PadGuide comment and race flag; both sides were kept.

**Declined**
- Race lane: making the Rental Kart's "decent on a good day" and "fast" rows no easier than the
  old rules. The old kart field put rivals in the Racing Kart, out of reach whatever the player
  did. Matching it would need a field that leaves a decent GP-1 driver with 0% wins. The reason is
  in `tools/test_race_ai.luau`, DESIGN.md and the race lane section below.
- Nothing else was declined (the guide and Hypercar lanes declined nothing).

**Owner decisions still open**
- The Hypercar's race advantage is mostly cancelled: AI pace is set around the entrant's lap, so in
  a Grand Prix it feels like any other car against its rivals. On the plot and the island it is
  far the fastest. If he wants it to dominate races too, `Races.aiVehicle` could give Hypercar
  entrants cash-ladder rivals only (the Hypercar lane's first rule). That makes it nearly unbeatable.
- Hypercar cash: it earns what your best cash car earns per second (one line in `Progress.lapMult`
  to let it out-earn).
- AI difficulty: to make it harder, set the top of `Races.AI_SKILL_SPREAD` to 0.01. A newcomer with
  no circuit best (a fresh Studio session) now meets a much harder field (GP-1: 94% wins before,
  about 1% now).
- FIND NEXT is yellow like the Robux 2X CASH button; DPadLeft has no on-screen hint; the lead
  times out after 60 s (`PadGuidePick.TIMEOUT`).

**Studio checks (none done yet)**
- Shoes: on a fresh season the Running Shoes pad ($25) is the first pad, and the Rusty Roadster
  ($40) appears only after the shoes are bought.
- FIND NEXT: join with a pad affordable and press nothing: no trail, ring or arrow on foot or in a
  car. Check the button's place, colour, arrow icon and caption: after REWARDS and before SHOP,
  not touching the next column or the 2X BOOST pill, at Kit.hudScale 1 and on a phone-size screen
  in the Device Simulator. A press shows the trail, ring and arrow at once, plus the white outline;
  a second press clears them. Walking onto the pad buys it and clears the lead, and the next pad
  stays dark. With too little cash (`/setcash 10`) you get one Info toast and no cash-pack nudge.
  Check the off-plot and in-race toasts, the 60 s timeout, and that the trail hides while HQ is
  open. Press right after a walk-on buy: it leads on to the next pad. DPadLeft works on foot and
  seated and does nothing while a panel, the cards or a menu selection has it; check no Roblox core
  gamepad feature reacts to it. Check the tutorial card's ring sits on FIND NEXT, and screenshot
  the arrow icon up close (no seams, tip not clipped).
- FIND NEXT after a race (integration): take the flag in `/race Shootout 0`; at the leaderboards
  press FIND NEXT and expect "Go back to your paddock to find the next buy pad"; press PADDOCK,
  then FIND NEXT leads.
- Hypercar driving: on the plot in Standard, check the rear wheels counter-steer at walking pace
  and are straight by about 55 studs/s (88 km/h on the HUD). A full-lock U-turn should take about a
  kart's circle. At full lock, screenshot from above, the front, the side and behind: no tyre
  through the fenders, the tub or the sidepods (inner front about 52 degrees, inner rear about 37).
  Watch from a second client: the rear wheels steer there too. Drive flat out through the island's
  fast bends and slaloms at a normal and a low frame rate: no spin, no wobble, no "Speed limit
  exceeded" at 200 studs/s, and streaming keeps up. On a Kart Circuit plot it spawns and gets round
  the hairpins. Check the Tablet and Shop card text is crisp and fits.
- Hypercar in a Grand Prix (integration): enter `/race GrandPrix 0` in the Hypercar. Expect some
  AI Hypercars and GP-1 Champions on the grid, close racing (not lapping the field), and the lap
  accepted by the leaderboard. Then enter in a Heritage '76: no AI Hypercar.
- Grand Prix: with StreamingEnabled on, over two or three `/race GrandPrix 0` races, fast and slow
  AI cars are mixed through the grid. At lights out they get away cleanly, hold near top speed on
  the main straight and lose time in the hairpins. Take the flag in `/race Shootout 0`: within a
  second or two you stand on the plaza facing TOP EARNERS (no fall, no slide, the camera on the
  character, QUIT RACE gone), the side menu, SHOP, REWARDS, PADDOCK and taking a car out work,
  and the results card later shows the place and prize, cash goes up by exactly that, and the
  celebration and trophy strip play once. A second player still running keeps racing and lands at
  the boards when the grace runs out. After cleanup nobody at the boards is sent home; QUIT RACE
  mid-race still sends you home. Screenshot the arrival spot by day and at night (`/time night`).
  Optionally watch the Output for [RaceService] warnings during the grid build.

**Suite:** the full offline suite passes on this branch (selene, services, generated, compile,
the luau tests, test_roam, test_island_build, the island-bundled tests, sim, check_island,
measure_island), and so does `tools/test_wheel_clearance.luau` (island-bundled; not yet in the
suite script).

## Pad guide on demand: lane `playtest/1203-guide` (2026-12-03, not yet checked in Studio)
The owner: the trail leading to the next affordable buy pad was too much; it should only come up
once a button is pressed. Branched from `playtest/1203-shoes-first`.
- **Review fixes (second commit).**
  - Pressing FIND NEXT right after buying a pad by walking onto it (before the server's updated
    pad list arrived) flickered the button and showed nothing: the first tick of the lead picked
    the just-bought pad under the player's feet again and ended the lead. The pad a press leaves
    out now stays out of every pick for that lead (`PadGuidePick.without`), so the trail leads on
    to the next pad, also after stepping off the bought pad.
  - DPadLeft no longer fires FIND NEXT while a panel (OpenPanel), the how-to-play cards
    (TutorialOpen) or the gamepad's menu selection (GuiService.SelectedObject) is up: it passes
    on, so it moves the selection as before and never starts a hidden lead or toasts over the
    shop (`PadGuidePick.padKey`). The button itself still works with the selection on it.
  - Tests: `tools/test_pad_guide.luau` (`without`, `padKey`) and `tools/services/pad_guide.luau`
    cases 11 (DPadLeft with a panel, the cards or a menu selection: Pass, no lead, no toast; works
    again once closed) and 12 (press on the pad just bought, before PadSpots: leads to the
    Roadster and stays on it). Both fail on the old code (23 failures in the service test).
  - Extra Studio checks: with a gamepad, open the Shop, Tablet and the race picker and press
    DPadLeft: the selection moves left, no toast, and the FIND NEXT outline stays off after closing;
    with no panel open and no selection, DPadLeft still starts the trail. Walk onto the Running
    Shoes with $65 or more, press FIND NEXT at once: the trail goes to the Rusty Roadster.
- **What a player notices.** No yellow trail, ring or arrow on their own any more. A new yellow
  **FIND NEXT** button (down arrow) sits on the side menu after REWARDS. Pressing it (click, tap,
  DPadLeft on a gamepad, or selecting it with the gamepad's menu navigation) lights the trail, ring
  and arrow to the next pad they can afford at once (same pick rules: a pad right beside them,
  else the cheapest) and gives the button its white outline. The lead ends once they walk onto
  that pad and it buys, on a second press, after 60 s, when nothing is affordable any more, or on
  entering a race; the next pad does not light up by itself. With nothing affordable a press
  draws nothing and one toast says "You need $15 more for the next buy pad" (Info, not the
  failed-buy wording, so no cash-pack nudge). Off the plot: "Go back to your paddock to find the
  next buy pad". The how-to-play BUILD YOUR PADDOCK card now ends "FIND NEXT shows the way." and
  rings the button.
- Code: `Controllers/PadGuide` (`PadGuide.find`, the button and the DPadLeft binding),
  `Controllers/PadGuidePick` (`press`, `pressText`, `keep`, `TIMEOUT`, `Gate.asked`), `UI/TopBar`
  (FIND NEXT's place, colour and arrow icon), `UI/TutorialSteps`.
- Tests: `tools/test_pad_guide.luau` (press, toasts, lead end, off by default) and the new
  `tools/services/pad_guide.luau`, which runs the real controller: no trail before a press, a press
  shows it at once, a second press, buying, the pad leaving the list, the timeout and a race end
  it, a panel hides it until closed, the short toast, DPadLeft. Both fail on the old code.
- `docs/TIME_TO_MAX.md`: the guide's assumed effect (`GUIDE_FACTOR`) was modelled always-on; it is
  now a ceiling (a press before every pad), the run without the guide the floor.
- Studio checks still to do: the button's look and place in the side menu (caption tag, yellow,
  the arrow icon reads, no overlap with the 2X BOOST pill or the column next to it, phone layout);
  a press shows the trail and ring at once and the button outline; a second press clears them;
  buying the pad clears them and the next pad stays dark; the toast with too little cash; DPadLeft
  on a gamepad on foot and seated (no clash with Roblox's own gamepad keys); the tutorial ring on
  FIND NEXT.

## Apex Hypercar overpowered (lane hyper, branch playtest/1203-hyper, 2026-12-03)
The owner: the Apex Hypercar turns too wide, and "they are paying for that car, it should be
ridiculously over powered". Not checked in Studio yet (main session).
- Why it turned badly: 26 degrees of front lock on a GP-length wheelbase (10.9 studs) gave a
  24.7-stud circle at a crawl (Rental Kart 9.5), and it was the heaviest top car (1250 kg) on the
  least grippy tyres (mu 1.5; its CoG capped the assisted grip), so it cornered like a Formula 2.
- **What a player notices**
  1. It turns tighter than the Rental Kart at walking pace: four-wheel steering (rear wheels turn
     against the front up to 20 studs/s, straight by 55), 40 degrees of front lock, every wheel on
     Ackermann. Circle 8.6 / 8.8 / 9.1 studs at 6 / 10 / 16 studs/s (kart 9.5 / 9.6 / 9.7, was
     24.7 / 25.1 / 25.8). The rear wheels visibly steer, on other players' screens too.
  2. It is the fastest car: 200 studs/s (320 km/h on the cards; the GP-1 Champion 185), 0-100 in
     1.50 s (was 2.25), 100-0 in 16.8 m (was 24.6), 3.0 g on the 60-stud pad (was 2.06, Champion
     2.47), 7.2 g at 196 studs/s on a 246-stud bend (was 2.66 g at 121, Champion 5.1 at 165).
     Every stability check passes (held lock flat out, slalom, hitch, 15-30 fps, drops).
  3. It may drive the Kart Circuit now (no more "Too big for the Kart Circuit"): the 6-DOF bot
     laps it in 23.2 s, 1.2 studs off the centreline at most. The Aero-Formula still sits it out.
  4. Lap tables regenerated: it laps every track quickest (Grand Prix 48.3 s, Champion 53.0). It
     earns what your best earned car would a second, never more (its lap pay is scaled down by
     the lap-time ratio; see the review fixes below).
  5. Shop copy: "The fastest car. Turns like a kart." (card), the long description
     and the Tablet blurb say four-wheel steering and 320 km/h (the old copy called the open-top
     body closed-cockpit).
- Code: `VehicleSpecs` `steering.rear` / `rearSteer` / `wheelSteer`; `VehiclePhysics` steers each
  wheel of a four-wheel-steered car on its own angle (every other car is bit-for-bit unchanged:
  the gate is `spec.steering.rear`); `VehicleFX` turns the rear wheels (local from telemetry,
  remote from the yaw rate).
- Tests: `test_physics` checks the Hypercar against its old numbers (`HYPER_WAS`), the Rental
  Kart's circle and the GP-1 Champion (`-a circle` prints every car's circles); `test_progress`
  allows it on every tier; the breakables and drive-camera service tests run at the fastest
  car's speed (200).
- Studio checks for the main session: drive it on the plot (all four wheels turn the right way,
  the rear against the front at low speed and straight by about 55 studs/s; a full-lock U-turn on
  the paddock road; no spin flat out through a fast bend; the inner front wheel at about 52
  degrees at full lock: look for the tyre poking through the fender or the centre tub), watch it
  from a second client (rear wheels steer), take it round the Kart Circuit hairpins, and drive
  the island at 200 studs/s (no "Speed limit exceeded", streaming keeps up).
- **Review fixes** (same lane, 2026-12-03):
  1. Grand Prix AI rivals never drive a Robux car (`RaceService` ladder skips `pass` cars). Before,
     a Cigar Classic (Heritage '76) entrant could draw AI Hypercars that, at 48.3 s a lap against
     63.6, lapped them in a 4-lap Feature Race. A Hypercar entrant's rivals now come from the top
     of the cash ladder (`aiRung`; without it a car off the ladder fell to the bicycles).
     `tools/services/race_entry` checks the ladder and both draws.
  2. No tyre in the body at full lock: the centre tub is narrower where it runs between each pair
     of wheels (front 1.40, rear 1.45 half-width there instead of 1.78; the cockpit keeps its
     width), computed in `BodyKit` from the inside wheels' full-lock angles. New offline test
     `tools/test_wheel_clearance.luau` (island-bundled; add it to the suite next to
     test_facility) builds the car on the mock runtime, turns every wheel to its full-lock angle
     both ways and samples tyre, rim and lugs against every body part: it failed on the narrow
     tub's old width (six wheel/lock cases) and passes now.
  3. Robux cars no longer out-earn the ladder: `Progress.lapMult` scales a pass car's lap pay by
     its lap time over the best earned car's on that track (never above 1), so the Hypercar earns
     the best earned car's cash a second (it was +40 % on the Dirt Track over the Rental Kart, +21
     to +27 % on the Kart Circuit). Laps pays at the lap's own track tier. The Tablet's Robux card
     shows the scaled multiplier (for example about x2.9 against the Rental Kart's x4 on the Dirt Track);
     its "earn like your best car" header stays true. `test_progress` checks every tier and every
     best car. **Owner decision:** he asked about how it drives, not about cash; the old rule
     "fun, not pay-to-win" is kept. If he wants it to out-earn too, revert `Progress.lapMult`'s
     scaling (one line).
  4. Docs and comments: the grand-prix spec (open-top, four-wheel steering, 200 studs/s), the
     test_physics Kart Circuit comment, the Breakables rate comment (200 studs/s, about 30 a
     window); `test_breakables` drives the hedge row at the fastest car's speed and 5 % over.
  - Studio checks added: a full-lock U-turn both ways, screenshotted from above, the front, the
    side and behind (no tyre through the tub or the fenders; the narrower tub between the wheels
    should read as a wheel well, not a gap); in a Grand Prix with a Cigar Classic, no AI rival in
    an Apex Hypercar; drive a lap in the Hypercar on the Dirt Track and check the lap cash is the
    Rental Kart's per second (lower per lap).
  - Noticed, not changed: the cash ladder itself has a pre-existing gap where a rival one rung up
    can lap a slow entrant at equal skill (Shifter Kart 86.8 s against an AI Formula 4 at 69.2 s
    over 4 laps); outside this lane.

## Race lane 2026-12-03 (branch playtest/1203-race, off playtest/1203-shoes-first)
The owner's words: "make the starting position in the races random as well as the other npcs better
drivers and as soon as I finish race boot me back to the hub. Like where the leaderboards are."
Not yet checked in Studio (the main session does the Studio check below, then merges).

**What a player notices**
1. Random grid: every car starts from a random box, every race and every event. Players already drew
   a random box (2026-11-23), but the AI rivals still filled the boxes left from the front back,
   slowest car first; now they draw too (`Races.gridSlots`). Over 3,000 grids drawn by the real
   `buildGrid` the slowest and fastest cars, entrants and AI, all average box 4.5 of 8 (the old rule:
   slowest AI 1.3, fastest AI 7.0) and box against car speed correlates at -0.006 (old 0.53).
2. Better AI rivals (`Races.AI_*`, `Races.aiSkill`, `SpeedProfile.build` with a skill under 1):
   - they carry speed down the straights: the time they lose against the ideal goes into the
     corners and braking. At skill 0.85 the fastest point of the lap is 91-94% of the ideal's top
     speed (was 85%, every frame was scaled).
   - better launches: lights reaction 0.12-0.3 s (was 0.18-0.45) and 97% of the car's acceleration
     off the line and out of the pit box (was their skill, 62-98%); the first 100 studs within 0.06 s of
     the ideal (old: 0.26-0.33 s behind).
   - closer pace: each rival drives the lap time drawn for the field in whatever car it has (a rival
     a rung up used to be out of reach, one a rung down a pushover). The field runs from 7% slower
     than the median entrant's best to 2% quicker (was 9% slower to 2% quicker), 0.86 for someone
     with no circuit best (was 0.8).
   - offline race model (`tools/test_race_ai.luau`, 3-lap Grand Prix, 8 cars, 400 races a row, no
     tyre wear), player's win / podium / mean place, old then new:
     | Player | GP-1 old | GP-1 new | Hypercar old | Hypercar new | Rental Kart old | Rental Kart new |
     |---|---|---|---|---|---|---|
     | newcomer, no best, racing at 0.84 | 94% / 100% / 1.05 | 1% / 31% / 4.14 | 100% / 100% / 1.00 | 6% / 66% / 3.10 | 5% / 55% / 3.34 | 2% / 35% / 4.08 |
     | decent, best 0.90, racing at 0.88 | 4% / 56% / 3.42 | 2% / 36% / 4.11 | 16% / 79% / 2.62 | 10% / 68% / 3.01 | 2% / 31% / 4.16 | 4% / 35% / 3.95 |
     | decent on a good day, racing at 0.90 | 24% / 88% / 2.28 | 12% / 77% / 2.76 | 42% / 96% / 1.81 | 33% / 92% / 2.10 | 2% / 44% / 3.77 | 16% / 82% / 2.57 |
     | fast, best 0.95, racing at 0.94 | 12% / 72% / 2.84 | 6% / 55% / 3.39 | 34% / 90% / 2.11 | 18% / 84% / 2.49 | 2% / 36% / 3.98 | 6% / 61% / 3.28 |
     Review fix: the first cut topped the window at the median entrant's best (`{ -0.06, 0.0 }`),
     which made the field easier for anyone with a circuit best (a decent GP-1 driver on a good day
     won 80%, was 24%). With `{ -0.07, 0.02 }` every GP-1 and Hypercar row with a best is harder
     than the old rules (the test checks it) and every driver still wins some. The Rental Kart's
     good-day and fast rows are easier than before: the old field put rivals in the Racing Kart
     (ideal lap 17% quicker) out of reach whatever the kart driver did (3.8-4.2th on average from
     0.88 to 0.94); matching that would take a field no GP-1 driver could beat.
   - There were no "mistake" or "wide moment" rates to lower: the AI never left its profile. A
     shaped profile costs about 22 ms to build on the server (the old scaled one rebuilt the ideal,
     about 24 ms), once per car and skill (cached).
3. Back to the hub at the flag: the moment you take the chequered flag the server streams the
   infield plaza in, removes your race car and puts you on foot in front of the three leaderboards
   (`Circuit.BoardsArrival`, (76, 0) within 6 studs, facing TOP EARNERS; `Lobby.boardsCFrame`,
   `RaceService` sendToBoards). You stay entered until the race ends, so the held finish moments
   and the results card work as before; prize, place, stats and trophies are
   paid at the results exactly as before. When the race closes, anyone still running in their race
   car is moved there too. Cleanup no longer sends anyone at the leaderboards home to their paddock
   (it did for every finisher on foot away from their plot). Quit, retired and disqualified drivers
   go home to their paddock as before. The board positions moved into `Circuit.PlazaBoards`
   (WorldHub builds from it, same places).
   Review fix: once at the boards the race lets you go (`RaceFinished` = the race's id,
   `Races.held` false): the side menu, the shop, the rewards panel, PADDOCK, the tablet and taking a
   car out work again while the others finish, instead of up to a minute (50 s grace + 10 s results)
   standing locked on the plaza. The timing tower and the FINISHED lap panel make way for the side
   menu (the LIVE lap chip shows, as for anyone watching). You stay entered for the held finish
   moments and the results card; a car you take out is yours and cleanup leaves it. The spec
   (`docs/specs/grand-prix.md` Finish / Results) and the `RESULTS_SECONDS` comment now describe
   the arrival and who still goes home.

**Tests:** `tools/test_grid.luau` (every car's box near even, first AI ahead of the second half the
time), `tools/services/race_cycle.luau` (slot 3: a driver still running at the close goes to the
boards; slot 4: a finisher goes at the flag, streamed first, car removed, velocity cleared, still
entered, paid / listed / counted the same, the runner at the results, the quitter home, cleanup
leaves the boards alone; slot 5: 3,000 real `buildGrid` draws, box against speed, AI pace window;
the test now uses a seeded random stream; slot 4 also: the finisher is let go at the boards, the
runner is not, a car taken out before the results is left alone, RaceFinished cleared after every
slot), `tools/test_race_ai.luau` (new, bundled, run by `tools/test_services.sh`; the Hypercar
added; no GP-1 or Hypercar row with a best easier than the old rules), `tools/test_race_launch.luau`
(new, bundled: RaceService's own `prepareAI` and `pitStep` on the real circuit: reactions inside
`AI_REACTION`, the launch and the pit exit on `AI_LAUNCH` x the envelope, the first 100 studs within
0.25 s of the ideal), `tools/test_roam.luau` (a driver let go may take a car out; a newer entry still
refuses), `tools/test_grid.luau` (`Races.held`), `tools/check_circuit.luau` (the arrival is on the paving, clear of the
flags, planters, kiosk and lamps, 25-50 studs in front of each board). All fail on the old code.

**Studio checks** (Play, StreamingEnabled on; `/race GrandPrix 0`, enter with a car):
- On the grid: watch the AI cars' boxes over two or three races: the fast and slow rival cars are
  mixed through the grid, not slowest at the front.
- Lights out: the AI cars get away cleanly with you; down the main straight they hold close to
  their top speed (the GP-1 rivals should not be visibly crawling); they lose time in the hairpins.
- Take the flag (drive a lap of a One-Lap Shootout, `/race Shootout 0`): within a second or two you
  are standing on the plaza facing TOP EARNERS with the other two boards either side; no fall, no
  slide, the camera behind you (not stuck on the car view), no QUIT RACE button. Straight away
  (before the results): the timing tower and the FINISHED panel go, the LIVE lap chip shows, the
  side menu slides back in with its buttons, SHOP and REWARDS open, PADDOCK takes you home, and a
  car can be taken out (on the plaza the usual circuit rules apply); no trophy or purchase popup
  plays until the results; the results card still arrives at the end and pays. When the race ends the results card shows your place and prize and the cash
  goes up by it; the win/podium celebration and any trophy strip play as before.
- With a second player still running when you finish: they keep racing undisturbed; when the
  grace runs out they land at the boards too.
- After the results (10 s): nobody at the boards is moved to their paddock; QUIT RACE mid-race
  still sends you home to your paddock.
- Night: the boards are lit and readable from the arrival spot.

## Open-world pass: Studio drive 2026-12-03 (merged into master)
The main session stopped the owner's Play session (owner's yes), synced `outdoor/1202-pass` plus a
road-following mode for the Studio autopilot (README, "Studio autopilot") and drove the GP-1 with
client and server drive logs (`tools/dev/drive_log.luau` blocks, plus a pause counter, a 1 s track
and a camera probe). Network shaping was set with `settings().Network` and put back to 0 after.
- Rubber banding did not show under any condition. Every jump, ownership change and pause in the
  logs was a test teleport. No speed strike, no server reset at speed, no loss of ownership:
  | Run | Network | Frame rate | Distance at 158-161 studs/s | Pauses / jumps while driving |
  |---|---|---|---|---|
  | Windward Bridge | none | 60 | 3.4 km | 0 / 0 |
  | Bayshore Road East | none | 60 | 6.7 km | 0 / 0 |
  | Bayshore Road West | 4G (125 ms ping) | 60 | 6.6 km | 0 / 0 |
  | Coast Road | 3G (408 ms ping, 0.5% loss) | 60 | 13 km | 0 / 0 |
  | Brightwater Road | 4G | about 25 (CPU burn) | 3.7 km | 0 / 0; car moves at most 2.8 px a frame on screen |
- Far reset: a car coasting into the sea off Brightwater Road's end at 61 studs/s got "Splash! Back
  on the road" and was handed back in 0.23 s; the reset log shows 61 studs/s.
- Paddock gate, Plot_1 west gate outbound: GP-1 at 42 studs/s lifts 0.1 studs, at most 1.4 deg pitch
  and 0.8 studs/s up; Grand Prix Motorbike at 45 studs/s at most 2.2 deg and 1.4 studs/s up. No launch.
- Race lobby: the motorbike driven onto the terrace is put back on the paddock road facing along it
  with "That's the race lobby: cars stay on the road".
- Paddock Bay Viaduct end: screenshot review, both guard rails sweep in to the parapet faces.
- Not checked in Studio (still owner checks): locked-paddock eject (needs a second player), Aero-Formula
  and Sky Shuttle edges, plot AI cars, the other viaduct ends, a real phone. The owner's own
  rubber-banding report could not be reproduced, so if it comes back, run the drive logs during it.
- Test-only gaps seen: the GP-1 Champion, GP-1 Evo and Apex Hypercar are not granted by DevHook
  `grant` (season-1 only), so the fastest car tested was the GP-1 at 160 studs/s.

