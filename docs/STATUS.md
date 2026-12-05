# Development status

Updated 2026-12-05. Newest first. A new chat should read this, then `CLAUDE.md`.

## Grand Prix: no AI when two or more players race (2026-12-05, master)
Owner: "the racing GP should be only against AIs if there are no other racers racing on the
server. It should be against real people if they join". `Races.aiFill(entrants)`: one entrant
races AI filling the grid to 8 cars as before; two or more race each other only (RaceService
buildGrid). Decided when the grid is drawn: if a two-player grid loses one before the lights,
the other races alone. Tests: test_grid (aiFill), race_cycle slot 2 (three entrants, no AI) and
slot 5 (the draw still checked on an AI grid with the old fill put back for that slot).
- Studio checks: two players enter the next race: only their two cars on the grid; one player
  alone: seven AI rivals.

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

## Open-world pass 2026-12-02 (branch outdoor/1202-pass, merged into master 2026-12-03)
The outdoor audit's four lanes merged on `master` 5d2615a, one merge commit each:
`outdoor/1202-server`, `outdoor/1202-drive`, `outdoor/1202-roads`, `outdoor/1202-perf` (each lane
was built, reviewed and review-fixed on its own; the server, drive and roads lane entries below have
the detail, the perf lane is described here). The merges only conflicted in docs and in
`tools/test_services.sh` (both lanes' new tests kept). The whole suite passes on the merged tree,
plus `check_island`, `measure_island` and the island harnesses. Not yet checked in Studio: the main
session does the Studio drive, then merges into `master`.

**What a player notices**
- Server (VehicleService, Plots):
  1. Driving or flying low (under 120) into another team's locked paddock puts the car on the
     promenade road outside their fence in one clean move: right-hand lane, facing along the road,
     a flyer kept at its height and still flying, one "Owners only!" toast. Walking back in on foot
     again and again shows the toast at most once every 3 s.
  2. A long reset (off the map edge, into the sea far from a road) shows its reason the moment the
     car stops, and the car moves within 3 s instead of standing silent for up to 6.
  3. Driving onto the race lobby terrace says "That's the race lobby: cars stay on the road"; while
     a race is on, the circuit message says "closed during the race".
  4. No false "Speed limit exceeded" when the game switches an Aero-Formula's flight on over the
     circuit, or a Sky Shuttle's rotors on over the sea.
  5. The world ahead of a fast car loads from where the car really is (GP-1 Champion flat out: about
     515 studs ahead instead of 460 from 55 behind).
- Driving (VehiclePhysics, DriveController, DriveCamera):
  6. On a phone (15 to 30 fps) karts no longer hop, the Motorbike no longer porpoises and loses a
     fifth of its top speed, and the Grand Prix cars no longer scrape their floor flat out: every
     car reaches its 60 fps top speed at 15 fps.
  7. Driving off a 3 to 20-stud ledge settles the car on its springs at any frame rate from 15 to
     60 fps (it was thrown back up as much as 5 studs, and a Formula 4 could tip).
  8. Lifted out of a hole in the world, snapped while moving, or resumed after a streaming pause,
     the car keeps rolling in the right gear instead of dropping to first.
  9. While Roblox pauses the car for the world to load, it builds up no drive and carries on
     smoothly; the driver's own client also asks for the road ahead to load, so the pause comes less
     often at top speed.
  10. The Aero-Formula and the Sky Shuttle ease to a stop 20 studs inside the flying zone's edge and
      can fly along it; the snap back with "That's the edge of the flying zone" only comes 50 past
      the edge, and then faces the flyer straight back in.
  11. The chase camera follows the car exactly across the ground: no shimmer at full speed, the same
      distance at any frame rate, no jump after a frame hitch.
- Roads (Base, WorldHub, Roads):
  12. Driving out of (or into) the paddock gate at full speed no longer launches or flips a bike or
      kart: a gentle sill up to the promenade paving with sloping sides, and a flush, non-colliding
      apron outside the gate.
  13. No jolt where road pieces meet or at the flared corners where a side road joins (Ember Basin to
      Crater, frostcrown to harebell, Coast Road to Brightwater, the frostcrown hairpin).
  14. Running the kerb or verge into a bridge end no longer stops the car dead: at all 32 viaduct and
      Kestrel Gorge Arch end-sides the rail sweeps in to the parapet's (or pylon's) inner face.
  15. The Paddock Bay Viaduct's wing wall is out of Ember Basin Road's run-off, and both Lava Track
      mouths meet the kerb flush on a basalt apron, with no rail end in the trail's verge.
- Performance (IslandFar, GhostCars):
  16. No twice-a-second stutter on slower devices from the far view's terrain check (about 110 small
      reads a pass, 40 a frame, instead of about 400 big ones, 120 a frame); the far sea and the
      silhouettes still start at the edge of the loaded ground, hillsides included.
  17. No hitch as each plot's AI cars appear along the promenade: lap and pace are worked out a step
      a frame from 1,400 studs, the cars come in one a frame within 900, and are put away past 1,000
      and brought back as they were.

**Integration notes.** The server and client stream-ahead both run: the server's request (lead 2.5 s +
0.3 s + ping, at most 1,000 studs, every 0.75 s) is the backstop to the client's own (1.5 to 3 s ahead,
every 0.3 s). Both stay inside the far view's 1,536-stud probe range. A car the server moves (door
eject, far reset, flight clamp) still gets `ResetAt`, so the client does a full reset, not a resync.
`Config/Island` FarView.probeRange's comment now says IslandFar caps it at 1,536. DESIGN.md and README
follow the merged code (Streaming and far view, Phone frame rates, Resync, Chase camera follow, the
guard table's Circuit, Lobby and Door rows, the far reset, Flight, guard rails, junctions, the gate
sill, the far-view probe, plot AI cars).

**Declined, and why**
- Bollards or a collider across the race lobby opening (R5 physical): a build change that needs the
  owner's screenshot review; an invisible wall alone would read as a glitch. Until then a car gets a
  few studs onto the terrace (up to about 25 at 100 studs/s, the 4 Hz guard) before it is sent back.
- A "Resetting the car. One moment." toast, or a toast when R is pressed while the car is held
  (RB-4 client part), and making far water resets rarer with shore points (a design change to reset
  targets nobody asked for).
- A server-side ReplicationFocus lead part (RB-1): the client and server stream-ahead cover it; the
  root cause of a pause above 160 studs/s is not proven offline, so this pass is hardening.
- Auto upshift while sliding (H4 option): resync already picks the gear; it would change the
  owner-locked handling (super grip, no skid unless handbrake).
- Keeping a flyer's sideways speed on the server clamp, or pulling land further from the flight
  edge (R3): the clamp is now only a backstop 50 past an edge the client stops flyers 20 inside;
  the island layout was out of scope.
- The 120-stud flyover rule is kept as DESIGN decided; a low flyer is still sent out, now at its height.
- The far view's "+4" voxel offset and ring sweep (PERF-3 finding's own fix): the offset read above
  the ground and reported missing terrain; the sweep only adds staleness once the range is capped.
- Splitting one plot's SpeedProfile.build across frames (PERF-5): it is one 3 to 12 ms piece once per
  plot per session, never in a frame with the car clones, and lives in shared code.
- An IslandShape terrain fix for the Lava Track mouths: a part apron does it without a VERSION bump
  and re-bake.

**Studio checks** (Play with StreamingEnabled; watch the Output for `[VehicleService] reset`,
`[DriveController] gameplay paused` lines)
1. Locked paddock (2 players: Test > Clients and Servers; A owns a paddock with the Owner Door Locked):
   B drives a fast Roam car through A's gate (car out on the promenade's near lane facing along the
   road, still a moment, then drives on; one toast, one reset line); B flies the Aero-Formula about
   60 over it (out over the road at the same height, still flying; at 125 and above left alone);
   B walks in repeatedly (out each time, toast at most every 3 s); door Open: B drives in freely.
2. Far reset: drive off the map edge or into the sea far from a road: the message shows the moment
   the car stops, it moves within about 3 s onto loaded ground (must not fall through), the reset
   line shows the real speed.
3. Race lobby: from the south promenade near x -140 turn through the GRAND PRIX arch onto the lobby
   terrace: back on the road with the lobby message. Onto the circuit between races: "between
   races"; during a race (/race GrandPrix 0) with another player roaming: "during the race".
4. Speed strikes: an Aero-Formula on its wheels onto the circuit at full speed: flight comes on in
   place, no "Speed limit exceeded", no reset.
5. Streaming at speed: GP-1 Champion or Hypercar flat out on the Express and Coast roads (Incoming
   Replication Lag set if possible): no or fewer `GameplayPaused` lines; if one comes, the car holds
   still and carries on with no lurch and no lost gear.
6. Phone frame rates (Maximum Frame Rate 30, or the phone emulator, or capped at 15 to 24 fps): the
   Shifter Kart, Rental Kart and Motorbike flat out (no hop or porpoise, Motorbike about 150
   studs/s), a GP-1 flat out (no floor scraping, about 184 studs/s); handling still super grip with
   no skid unless handbrake. Drive an F4, a kart and the Motorbike off a 10 to 20-stud ledge (settles,
   no throw back up, no tip). A hard kerb strike at speed: the car must not drop onto its floor.
7. Safety net: fall into a hole in the world at speed: back rolling in the right gear.
8. Flight zone: fly the Aero-Formula and the Sky Shuttle at a side and at the south tip (z near
   -7000): ease to a stop about 20 inside, no message, can fly along the edge; forced 50 past the
   edge it snaps back facing in.
9. Chase camera: Chase and Far views at top speed (no shimmer), drop a frame by opening a menu (no
   jump), switch cockpit or bumper back to chase (smooth); corner look-ahead and height easing feel
   as before. The horizontal no longer lags the car: an owner look at the feel.
10. Paddock gate: on a north-row and a south-row plot, rusty gate and Owner Door, a bike and a kart
    at tier 0 (dirt) and tier 1+ (asphalt): out and back in at full speed, along the fence across the
    throat, and diagonally from the yard into each half of the gate: no hop or flip. Look at the sill
    wings (z-fighting with the yard ground, clipping with fence feet) and the flush apron.
11. Road joints and tee mouths: the kerb line through Ember Basin into Crater near (-415, -3441),
    frostcrown into harebell near (-3880, 27), Coast Road into Brightwater near (5292, -438), the
    frostcrown hairpin near (-3030, 3585): no thump, no ridge.
12. Bridge ends: drive the kerb and the verge into the ends of Paddock Bay, Sentinel Coast,
    Frostcrown Highlands, Stormhorn Ridge, Cinder Lands (both ends), the Frostcrown Summit and East
    Face viaducts and the Kestrel Gorge Arch (x 5310 and 5349, z 1938 and 2155): the rail sweeps in
    and the car glances off. Screenshot-review the rail ends from all angles (beam poking out of the
    parapet, z-fighting in the 4-stud overlap, posts on the kerb).
13. Ember Basin Road near (-1533, -2389): no concrete wedge at the kerb, the Paddock Bay embankment
    still looks finished. Lava Track mouths at (-2100, -3134) and (-3040, -4535): a flush basalt
    apron (no terrain poking through, no ugly side faces), drive across the full trail width; come
    down the Lava Track wide and turn early toward the Cinder Lands Viaduct: no rail end to hit.
14. Far view: from the hub out to (2500, 0), the Windward Ladder summit (-3584, 3328) and Driftwood
    Cove (-5480, -900), and on hillsides around (-4800, 800): distant hills and far sea look as
    before, no far mesh through loaded ground, no gap at the streamed edge, the far sea never close
    by, silhouettes not over loaded bridges (`IslandFar.hideRadius()` about 900 to 1,400 on
    desktop, never 0 on loaded ground). Script profiler: IslandFar a small blip on about 3 frames
    every 0.5 s. Fly high: the far view still fills in.
15. Plot AI cars: on a plot with AI drivers, cars appear within a few frames on their staggered lap;
    drive past 1,000 and back (no hitch, same cars in the right places, none at the world origin),
    past 1,800 and back (rebuilt one a frame), hire a driver (the set is rebuilt); no ghost engine
    sound from a plot out of range.

**Risks**
- Plots no longer moves seated drivers; VehicleService's 4 Hz guard does. A seated vehicle not in
  VehicleService's active table would not be sent out. A low flyer at the back of a deep paddock
  can be over 512 from the road target and get a far reset (held up to 3 s).
- The far-reset wait is 3 s, not 6: it relies on PauseOutsideLoadedArea if the ground has not
  loaded. Watch for a car dropping through unloaded ground.
- `streamAhead` assumes `GetNetworkPing()` is in seconds (pcall'd, clamped to 0.5).
- Suspension: `STAB_K` 1.6 to 1.0, the contact-normal compression rate, the downforce feed (assumes
  an even split per axle by aero balance; long high-g corners at 15 fps not measured for chassis
  contact) and the `LAND_RETURN` hard stop (a big kerb or fold strike at a low frame rate can give a
  brief floor touch). Handling tables are unchanged offline, but feel needs the owner.
- The flight-zone soft wall tuning (260 / 0.6 / 4 g / 40) and the client stream-ahead were tuned or
  checked offline only; RequestStreamAroundAsync behaviour can only be checked live.
- The chase camera's horizontal no longer lags the car: a small change in feel.
- Rails changed island-wide (`RAIL_TURN` 12 to 16, every end-side railed, the Cinder Lands deck-end
  rail turns at about 38 degrees, the steepest); about 150 more parts (island 65,484 of 75,000).
  Wing walls now stop at another road's verge (only Paddock Bay known affected).
- The Lava Track apron against the baked voxels can only be judged in Studio. No Island.VERSION bump.
- The Driveway layer signature is v4: every plot rebuilds that layer once (no save data touched).
  The gate sill wings collide and take queries near the fence; garage placement rays there not checked.
- The far view probe range is capped at 1,536 on the assumption that StreamOutBehavior stays
  Opportunistic and `Island.Streaming.targetRadius` matches StreamingTargetRadius (1,024); the hide
  radius now tops out at about 1,400. `PROBE_DEPTH` 9 covers hillsides that fall up to about 8.6
  across a column (the island's worst is 3.8).
- Plot AI cars arrive over about 5 frames instead of 1; up to 5 hidden models per nearby plot stay
  in memory between 1,000 and 1,800; a plot whose path or profile fails stays empty until its AI
  attributes change.

## Outdoor server fixes 2026-12-02/03 (branch outdoor/1202-server, local only, not pushed)
Five server fixes from the outdoor audit, on top of `master` 5d2615a (`VehicleService`, `Plots`).
DESIGN.md (Free roam's guard table and far reset, the owner door, the race lobby, Streaming and
far view, the speed sample) and README's test_roam line follow the code. The whole suite passes.
1. Speed sample: `lastPos` and `lastCheck` are always written as a pair (a guard tick that skips
   the check leaves both; a reset, a seat and a mode switch start a new sample), so a skipped
   tick never reads as double the speed. Before, a fast Aero-Formula whose flight came on over
   the circuit, or a Sky Shuttle whose rotors came back on over the sea, took a false strike.
2. Door rule for cars: `Plots` no longer moves a seated driver's car (it pivoted a car the
   driver's client owned 6 studs up, turned across the road, still rolling, and toasted every
   quarter second). VehicleService's guard (`paddockEject`, Roam and a Plot flyer while free roam
   is shut) sends a car in a paddock whose door refuses it, or a flyer no more than 120 over it,
   to the promenade road's right-hand lane facing along it (a flyer at its height) through
   `resetCar`: frozen and server-owned while it moves, one toast. A walker is still sent out by
   `Plots`, told at most once every 3 s.
3. Far reset: the reason shows at the freeze, not after the stream wait; the wait is at most 3 s
   (`ROAM_RESET_STREAM_WAIT`, was `Island.Streaming.requestTimeout`, 6); the reset log line has
   the speed from before the freeze (it printed 0).
4. Circuit and lobby: a car driven through the opening onto the race lobby terrace is told
   "That's the race lobby: cars stay on the road"; while a race is on (Grid to Finishing) the
   circuit message says "closed during the race" (between races otherwise, results included).
5. Stream ahead: the lead is 2.5 s + 0.3 s + the driver's ping (up to 0.5 s) from the server's
   view of the car, at most 1,000 studs (GP-1 Champion at 184 studs/s: about 515 ahead).
- Tests: `tools/test_roam.luau` (circuit and lobby messages by race state, far reset told once at
  the freeze with a wait of at most 3 s and the speed in the log, no false strike after flight
  comes on, stream-ahead lead and cap, cars and flyers out of a locked paddock, an open one left
  alone), `tools/services/door.luau` (walker toast once every 3 s, a seated driver left to the
  guard at any height, an open door).
- Not checked in Studio. What to look at in Play (another player, or a test plot, with its Owner
  Door Locked):
  1. Drive a car into the locked paddock through its door: one "Owners only!" toast, the car
     stops on the promenade road's right-hand lane outside the fence, facing along the road, and
     drives off normally after the hand-back. Fly an Aero-Formula in low (under 120): out over the
     road at the same height, still flying. At 125 and above: left alone.
  2. Walk into the locked paddock on foot again and again: put out each time, the toast at most
     once every 3 s.
  3. Drive off the south promenade road through the GRAND PRIX arch onto the lobby terrace:
     back on the road beside it with "That's the race lobby: cars stay on the road". During a
     race, a car onto the circuit is told "closed during the race".
  4. Drive off the map edge or into the sea far from a road: the car stops and the message shows
     at once, the move comes within 3 s, no second toast; the output's reset line shows the
     speed.
  5. Flat out on the long island roads in the GP-1 Champion: no streaming pause; an Aero-Formula
     onto the circuit at speed (flight comes on in place) gets no speeding reset.

## Driving outdoors 2026-12-02 (branch outdoor/1202-drive, local only, not pushed)
From the outdoor audit (harnesses in /tmp/claude-501/outdoor-audit/). The whole suite passes.
1. Phone frame rates (`VehiclePhysics`, DESIGN **Phone frame rates**): the dt cap rises toward
   1/15 s only while a low frame rate lasts, `STAB_K` 1.0, the compression rate along the contact
   normal, the 12 x cap before the damper, a bump stop that gives back 10 %. The karts no longer
   hop at 20 to 24 fps and the Motorbike no longer porpoises at 15 fps.
2. Review fixes to (1): the downforce the stability cap leaves the springs short of is fed
   straight in (`aeroShare`), so a Grand Prix car no longer sinks onto its chassis box flat out at
   15 to 30 fps (a GP-1 at 20 fps scraped 79 % of the time and lost about 2 % of its top speed;
   now 0.35 studs of clearance and 184 studs/s at every frame rate). A wheel that goes past its
   travel between frames lifts its corner out at no more than 1 m/s (`LAND_RETURN`), so a 10 to
   20-stud drop at 15 to 24 fps no longer rebounds 1.2 to 5.3 studs (now under 0.25 everywhere).
   `test_physics` now checks chassis contact and clearance flat out at 30 to 15 fps, a folded road
   and drops at 60, 30, 24, 20 and 15 fps; the new checks fail on the code before the fix.
3. `Sim.resync` (DESIGN **Resync**): the safety net, a moving snap and a resume after a streaming
   pause keep the speed and the right gear instead of first gear with the wheels stopped.
4. Streaming (DESIGN **Streaming and far view**): the client streams ahead of the car itself and
   holds the forces while `GameplayPaused`, resyncing on resume.
5. Flight zone sides (DESIGN **Flight**): the flyers ease to a stop 20 studs inside; the server
   backstop acts only past 7,050 and faces the flyer straight back in.
6. Chase camera (DESIGN **Chase camera follow**): exact horizontal follow, the look target as an
   offset from the car.
- Not checked in Studio. In Play on a phone (or with the Maximum Frame Rate setting at 30): drive a
  GP-1 flat out on the Express road (no scraping sound or sparks, full top speed); drive off a
  10 to 20-stud ledge (it settles, no throw back up); fly the Aero-Formula at a side of the
  flight zone (it eases to a stop, no message); the chase camera at full speed (the car still in
  the picture).

## Outdoor roads lane 2026-12-03 (branch outdoor/1202-roads, local only, not pushed)
From the outdoor driving audit. Four commits; the whole suite and `measure_island` pass.
1. Gate sill (`Build/Base` driveway, signature v4): the throat rises from the driveway's 0.08 to
   the promenade paving's 0.3 over its last 8 studs, with a sloping wing 4 wide over the yard on
   each side (review fix: the sill's bare sides stood 0.11 to 0.29 over the yard); the door apron
   outside every gate (`WorldHub`) is laid on like paint, no collision. Test:
   `tools/test_gate_threshold.luau` (lines out through every gate, and lines across the throat
   along the fence, every tier, stage, land level and door).
2. Road joints and tee mouths (`Island/Roads`): strips on straight joint edges; a flared tee's
   branch end and mouth corners take the through road's surface heights (lips of 0.06 to 0.11
   gone). `measure_island` walks every joint line and tee mouth.
3. Deck ends: every viaduct and arch end-side (32) has a rail turned in over 16 to the deck's own
   inner face; end-sides with no rail get one of their own. The Cinder Lands Viaduct's end beside
   the Lava Track's mouth gets a 7.25 rail (review fix: the first version let every rail stop 2
   short of a trail's mouth, leaving two rail ends in the Lava Track's verge; ordinary rails are
   back to 26 short, and only that deck-end rail comes nearer, its end held 16.25 from the trail's
   centre). The Paddock Bay Viaduct's far wing wall no longer stands in Ember Basin Road's run-off;
   both Lava Track mouths get a `TrailApron` up to the kerb. `measure_island` checks deck ends,
   stray abutments, trail mouths, and (new) no CarBarrier in a trail's verge by its mouth.
4. Docs: DESIGN guard rails, junctions, abutments, the yard's gate sill and the budgets
   (65,484 island parts, Roads 49,252); README tool lines. No terrain change (no
   Island.VERSION bump, no re-bake).
- Not checked in Studio (offline harnesses only). What to look at in Play: drive out of the gate
  at full speed and along the fence across the throat on a bike and a kart (no hop); drive the
  kerb into each viaduct end (the rail steers you off); come down the Lava Track onto Ember Basin
  Road wide of the edge and turn early toward the Cinder Lands Viaduct (no rail end to hit).

## Review fixes 2026-12-02 (branch playtest/1202-minors, local only, not pushed)
Two regressions the review found in the three minor fixes below. The whole suite passes.
1. Prompts through the team fence: the fence's visible parts are car barriers the character walks
   through and its FootWall takes no queries, so PromptSight's body rays never met it and the Apex
   Hypercar's "Buy with Robux" (and the plinth, the fence-side overflow rows) showed to an owner on
   the promenade sidewalk. PromptSight now also hides a prompt on a plot at once while the
   character's waist is outside that plot's fence (`PromptSightRule.insideFence`, plot-local, the
   owned land's `Land.rect` from `derived.land` on your own plot, the whole estate on another;
   the promenade line is the same at every level). Chosen over turning on CanQuery for FootWall,
   which would change Garage placement rays, mouse targets and the camera. Test:
   `tools/services/prompt_sight.luau` P4 (a CarBarrier mesh plus a FootWall with no queries).
2. Two trophy strips on a won first race: the 4 s quiet window sent the payout's Podium and Race
   Winner after the held strip had already played. `RewardService` now sends a race entrant's
   trophies at once (with any burst still waiting) while RaceEntered is this race's RaceId and the
   race is on the grid, racing or on its results, the client's own test: Celebrate holds and
   merges them, so the finish trophies join the held strip in the frame of RaceWin. Outside a
   race (and once retired) the quiet window stays. Test: `tools/services/trophies.luau` T5 (a model
   of Celebrate's hold and merge: one strip counting four, fails on the old code with two) and T6.
   `tools/lib/svcload.luau` takes `attrs` for workspace attributes.
- Not checked in Studio. In Play: stand on the promenade sidewalk against your fence opposite the
  Robux corner: no Hypercar or Aero-Formula prompt; step through the gate and walk up: it shows.
  Win a race on a fresh save: one trophy strip on the results ("RACE WINNER", "+3 MORE").

## Three minor fixes 2026-12-02 (branch playtest/1202-minors, local only, not pushed)
From the Studio play check on 2026-12-02. The whole suite passes after each one.
1. Garage prompts and glass: Roblox's prompt line of sight casts from the camera, so with the
   camera behind the HQ lobby's glass the bike rack's prompts never showed. Every gameplay prompt
   (garage displays, Team Office, Daily Reward kiosk) now has RequiresLineOfSight off and the
   "PromptSight" tag; new client `Controllers/PromptSight` (rule in `PromptSightRule`) hides one
   (MaxActivationDistance 0) while a ray from the character's head or waist to it meets a part the
   character collides with (floors, walls, glass walls, the roof), ignoring vehicles and the plot's
   displays. Chosen over making glass non-occluding (a CanCollide wall must keep CanQuery, and an
   invisible collider blocks the same way) and over a plain height guard (it would still show a
   car through a wall on the same floor). Enabled stays with GarageGate, Tablet and Rewards. The
   parked-vehicle "Reenter" prompts already had line of sight off and are left as they were.
   Test: `tools/services/prompt_sight.luau` (in test_services.sh).
2. Race Day button: on the car picker it was the same green as ENTER RACE. Every Robux button
   on the race screens (the picker's Race Day, the results card's Race Day buy) is now the neutral
   blue of a secondary Kit button (`Paint.ROBUX_BUTTON` in `UI/RaceHud`), still with the glyph and
   price; a Robux car's card lost its green outline (it read as SELECTED) and its price tag is a
   small Carbon well. Test: `tools/services/race_colours.luau`.
3. Trophy pile-up: `RewardService.check` sent a Celebrate and a "Trophy unlocked" toast per
   trophy, and ran again as each stat ticked. Trophies are still written, patched and their bonus
   refreshed at once, but each player's burst is told once it settles (4 s with no new trophy, at
   most 10 s after the first): ONE `Celebrate("Trophy", best, count)`, the highest tier leading;
   `UI/Celebrate.play` takes the count (merges add it). The toast is gone: the strip names the
   trophy, an entrant's strip plays on the results (Celebrate holds it through the race, where it
   also merges with later bursts), and the Rewards window lists it. Test:
   `tools/services/trophies.luau` (fails on the old code: 3 messages, 3 toasts).
- Not checked in Studio (code only). What to look at in Play:
  1. Stand at the bike rack beside the HQ lobby with your back to the glass (camera behind it):
     the Rusty Roadster's "Ride" prompt shows and E opens the drive chooser. Turn the camera all
     the way round: it stays. Also its neighbours on the rack, and the Team Office kiosk with the
     camera behind the hall glazing.
  2. Stand in a bay under the HQ bike stands: no Ride prompt from the bikes above; upstairs by the
     stands, no Drive prompt from the cars below. On the top floor under the helipad, no Fly.
     Walk round the outside of a garage wall with a car right behind it: no prompt.
  3. The Rental Kart and Shifter Kart in the stage-0 container from its open end: both prompts
     work (the nearer one wins). The Daily Reward kiosk on the plaza still opens with E.
  4. Open the race car picker: the small Race Day button on the left is blue with the Robux price,
     ENTER RACE stays the big green one; a Robux car's card has a dark price tag and a plain
     outline. After a race, the results card's Race Day buy button is blue.
  5. Enter a race with a fresh save (or `/reset`): on the first lap no "Trophy unlocked" toasts;
     on the results one trophy strip ("BRONZE TROPHY UNLOCKED", "+1 MORE" when more than one).
     Outside a race, buying the first bike shows the purchase strip and then, about 4 s later,
     one trophy strip.

## Drive chooser 2026-12-02 (branch playtest/1202-drive-choice, local only, not pushed)
The owner: "when you click e on a car it should prompt take to track of take outside for a drive."
- One prompt per owned display: "Drive" ("Ride" on a bike, "Fly" on the Sky Shuttle, "Buy with
  Robux" on a locked Robux car). The old F "Take to track" prompt is gone.
- E, a click, a tap or the gamepad's prompt button opens a small card in the middle of the screen
  (new `src/client/UI/DriveChoice.luau`): TAKE TO TRACK (start line) or DRIVE OUTSIDE (RIDE
  OUTSIDE on a bike). The server only offers it (GarageOffer); the pick comes back on GarageDrive
  and `Services/Garage` checks it again (own plot, display still there and unlocked, within reach,
  not seated or racing, rate limited) before it runs `VehicleService.spawn` or `driveOut`.
- Drive outside: a car in its bay starts on the garage lane in front of it, now nose west toward
  the gate (it used to face the track link); everything else (bike rack, stands, overflow rows,
  Robux corner, plinth) starts in the throat behind the gate, nose to the gate, on the first of
  three side-by-side spots with no vehicle in it (`Land.GATE_SPOTS`).
- The Sky Shuttle keeps one "Fly" (it only ever takes off from its roof helipad). No choice is
  remembered.
- Tests: `tools/services/garage.luau` S5 (E only offers; the picks; every refusal; the gate spot
  moving over when one is taken); `tools/test_progress.luau` (bay spots face the gate and the lane
  meets the driveway; every gate spot fits the Hypercar in the throat and the gate and stays clear
  of every pad and keep-out at every tier and stage). The whole suite passes.
- Not checked in Studio (code only, Studio was in use). What to try in Play:
  1. Walk up to the Rental Kart in its bay (the Rusty Roadster is a bike on the rack): the prompt reads "Drive". Press E: the card opens
     with the car's name. Press 2 (or click DRIVE OUTSIDE): you are on the lane in front of the bay
     facing west; drive to the gate and out; the "Free roam!" toast shows past the fence.
  2. E again, TAKE TO TRACK (or 1): you start on the start line as before.
  3. A bike on the rack: "Ride", RIDE OUTSIDE starts you just inside the gate facing out.
  4. With a second player's car standing just inside your gate, RIDE OUTSIDE starts you on the
     next spot over (your own parked car never blocks: it is removed when you take another out).
  5. Close the card each way: the X, Escape, gamepad B, walking away, opening the shop, getting
     into a car, dying. Arrow keys plus Return pick too; on a gamepad the first button is selected.
  6. Phone or tablet emulator: the card fits, the buttons are easy to tap and clear of the
     thumbstick and jump.
  7. The Sky Shuttle on the roof: "Fly" takes off with no card. A locked Hypercar or Aero-Formula
     still opens its Robux pass and never the card.

## Racing theme, round 3 Studio review 2026-12-02 (same branch, local only, not pushed)
Played as a new player (no grant first), then granted. Shots in the session scratchpad
(`f1theme/studio-round-3/`).
- Pad guide: the trail to the $25 Rusty Roadster, the ring, the walk there and the buy all work;
  the guide then moves to the next pad you can afford, hides with nothing affordable, in a race
  (off the plot) and while a window is open. A far pad upstairs (Glass Facade, stage 3) is led to
  in through the garages and up the stairs, and walking there buys it.
- Fixed: the bouncing arrow never showed (an always-on-top BillboardGui does not draw in Studio's
  screenshots, and the critic could not see it either). It is now a screen overlay placed over
  the pad every frame, and it sits clear above the card: before, its tip covered the pad's name.
- Fixed: on the HQ stairs the trail's lights sank into the treads (the path follows the invisible
  ramp under them), and the first lights hung at the player's waist; each light now sits on the
  surface under it.
- Fixed: the registration banner's top showed as a dark sliver above the Shop and Rewards headers;
  it steps out under a big window like the NEXT RACE chip.
- Looked right: the how-to-play cards (STEP n OF 5 white), the claim windows, the registration
  banner (RACE OPEN and YOU'RE IN), the car picker before and after entering (free ENTER RACE /
  READY big, the small Race Day button on the left), the side menu folding its Robux buttons away
  in the picker and the race, the grid name tags, the race HUD and timing tower, the HQ tablet
  cash pill with a long income line, Rewards day tiles, the shop pass cards.
- Not seen: the results card (Studio stopped drawing mid-race, so the finish was missed), name
  tags mid-race among moving cars, and the banner and stair-light fixes in a screenshot (checked
  by code and tests only).

## Racing theme, round 3 fixes 2026-12-02 (same branch, local only, not pushed)
The pacing branch (playtest/1202-pacing) is merged in. From the critic's round 2 (7.5/10):
- Robux out of the race screens: the car picker's big button is now the free ENTER RACE (READY
  once entered), with the Race Day offer a small green button on the left before you enter; the
  results card's Race Day strip is a small right-aligned box under CLOSE; while you are entered or
  the results show, the side menu folds away 2X BOOST and the Robux buttons.
- Rivals' name tags rebuilt in the chunky Kit look (solid team plate, outline, white FredokaOne)
  and decluttered every frame: a farther tag steps up a row or hides, never crossing another.
- One retire toast, not two; the results toast and podium band say "3rd place" / "2ND PLACE",
  never "P3". Toasts sit 20 px in from the edge with 12 px between them.
- Registration banner: RACE OPEN on a raked plate with a white slash, a kerb tape on its bottom.
- Rewards: day tiles with a lip, a DAY n pill and room-filling height; no "midnight UTC".
  Everyday celebration strips wait while a window is open instead of sitting over its header.
- HQ cash pill hugs its numbers; 2X in capitals everywhere; shop card chequers are 5 × 2 strips;
  STEP n OF 5 is white FredokaOne; the pad guide's arrow hides while it would overlap the side menu.
- Not checked in Studio (this round was code only): every item above needs a Play look, the
  name tags on a full grid and mid-race especially, and the picker footer on a phone.

## Racing theme, round 2 fixes 2026-12-02 (same branch, local only, not pushed)
From the critic's review of round 1:
- Side menu: the green Robux price pills (2X CASH, VIP, FLY CAR) hang under the caption tag
  instead of across the icon's top edge, which hid half of each icon.
- HQ tablet: the BEST VALUE and EXCLUSIVE ribbons perch above the pass strip inside the card's
  right end, clear of the price pills (the strip starts 28 px down for them).
- The Shop, HQ and Rewards sit right of the side menu when there is room; the NEXT RACE chip
  hides while one of them is open, so no cut-off caption, lamps or buttons peek out.
- CHOOSE YOUR TEAM (and every window title) is white FredokaOne with its stroke again, as the
  owner's own screenshot had it.
- Small grey caps cut or brightened: no TOP SPEED caption on the car picker (km/h says it), the
  class in white; the results card drops PLACE and DRIVER heads, TIME / BEST LAP / PLACE / PRIZE
  are white FredokaOne; LAST, BEST, LAP, CLOSES IN and ASSISTS are white and heavy.
- Race HUD: the tower header no longer repeats LAP n/n (the lap panel has it); it shows FINAL
  LAP and CHEQUERED FLAG only. Tower gaps never count down the order and never read +0.000.
- NEXT RACE chip: unlit lamps are a lighter dim red so five dark lamps read as off.
- Start gantry: the rivals' in-world name tags hide while they would sit right under it.
- Checked in Studio Play (1271 x 623, hudScale 1): screenshots in
  `scratchpad/f1theme/studio-round-2` (claim, confirmation, tutorial, toast, shop, HQ, Rewards,
  Daily celebration, banner, car picker, grid before and after the tag fix, race HUD on lap 1,
  Pit HUD traction, results card with toasts, idle chip, plot lap panel). The results toasts stay
  whole on screen (round 1's cut-off toast was mid-slide).
- Not checked: the lap panel after a best lap (needs a full driven lap), phone width, hudScale 2,
  a 0.88 fit scale and the narrow-screen shop (Studio's device emulator was not driven).

## Racing theme ("Pit Wall") 2026-12-02 (branch playtest/1202-f1-theme, local only, not pushed)
The owner: "change the themes again to more of a racing vibe. Like still the same roblox vibe but
more F1 tech." Built from the Pit Wall mock-ups in four lanes (lobby, topbar, shop, race), merged.
- What changed: Kit's pit header on every window (raked team or yellow plate, speed slashes, a
  carbon end-cap with a chequer and the red X, a kerb under it; bodies start 13 px lower), team
  livery slashes and ">>>" chevrons on the claim cards, grid-slot plates under them; livery slashes
  and a kerb tape on the cash panel (192 px); team-colour shop header with raked title bands on
  every card; raked card heads on the Tablet; the NEXT RACE chip with five start lamps; a 272 px
  timing tower with gold, silver and bronze plates and raked team bands; a raked lap plate and
  green, yellow or purple delta pills; a yellow gantry with kerb and toy-bulb lamps; trim on the
  results card, car picker, Pit HUD, Drive HUD, Notify toasts and Celebrate bands.
- Robux surfaces unchanged: green pills with the glyph, no trim, no motion.
- Found in Studio and fixed: RaceHud failed to load ("Out of local registers": a module's
  top-level locals share Luau's 200-register limit). Derived offsets, the picker state and the
  trim helpers now live in tables (about 12 registers spare). `tools/check_compile.sh` runs
  luau-compile on every source file, since selene and the luau tests do not catch it. Also: the
  cash panel's livery clip widened to 46 px (36 cut the first slash), the empty BEST pill is
  dark until there is a best lap, and the results card's fastest lap reads white on the blue rows.
- Checked in Studio Play (1271 x 623 viewport, hudScale 1): claim screen, claim confirmation,
  how-to-play cards, top bar, shop (both tabs), HQ tablet, toasts, NEXT RACE chip (idle and
  counting), car picker, grid and start lights, timing tower, lap panel, Pit and Drive HUD,
  results card. No text under 14 px, no rotated text. Screenshots in
  `scratchpad/f1theme/studio-round-1`.
- Not yet checked: phone width, hudScale 2, and the Lobby or Shop at a 0.88 fit scale (Studio's
  device emulator was not driven); the Starter Pack popup, Rewards window and Celebrate bands
  were not opened in Play.

## Pacing pass 2026-12-02 (branch playtest/1202-pacing, local only, not pushed)
The owner said "Yes, apply fixes" to `docs/TIME_TO_MAX.md`'s top five. Merged from two lanes,
pacing-prices (fixes 1, 2, 3 and 5) and pacing-guide (fix 4); the lane branches are kept.
- **Try in Play:**
  - A fresh save: the first thing you can buy is the **Rusty Roadster for $25** at the bike rack
    by the start line, before Clear the Junk ($50).
  - The **pad guide**: when you can afford a pad, a trail of yellow lights on the ground leads to
    it, with a chasing light, a pulsing yellow ring on the pad and a bouncing yellow arrow over its
    card. It hides in a Grand Prix, with a panel open, off your plot, when nothing is affordable
    and once walking onto the pad buys it. Drive onto a pad and hop out: the ring stays round your
    feet until you step off and back on (that is when it buys). Check it on foot, in a car, in a
    flying car over the plot, up the HQ stairs and on a phone
    (the arrow draws through walls). Not yet screenshot-reviewed: the arrow shape, the ring under
    the pad's rim, lights on stairs and floors, the arrow's height over the card.
  - The **first driver at $4,000** (Hire Reserve Driver) comes right after the Kart Circuit
    ($3,000, after the $600 East Lot) and the $1,200 Rental Kart, its two requirements, and
    before the Shifter Kart. The greedy sim hires it at 9:03 (was 19:32).
- Prices: Rusty Roadster $90 to $25, East Lot $1,200 to $600, Hand-Painted Sponsor Sign $1,500 to
  $800, Carbon Spikes $2,000 to $1,000, Rental Kart $2,200 to $1,200, Kart Circuit $5,500 to
  $3,000, Reserve Driver $11,000 to $4,000 (same requirements), Shifter Kart $20,000 to $12,000,
  Cigar Classic $60,000 to $35,000. Hand-set: `tools/calibrate.luau` would undo them.
  `tools/test_progress.luau` checks the Rusty Roadster is the first buy in every season and the
  Reserve Driver costs less than the Shifter Kart.
- Pad guide: `Controllers/PadGuide` (client-only neon parts, PathfindingService route, straight
  ground line as a fallback) and `Controllers/PadGuidePick` (pure: target, show gate, route maths;
  `tools/test_pad_guide.luau`, 60 checks). The server sends the owner's unlocked item pads as
  `PadSpots` (`Services/BuyPads`, 7 new checks in `tools/services/buypads.luau`).
- Numbers (`tools/sim_players.luau -a 120 1000 guide`, the guide modelled as half the time to
  notice and walk to a pad) match the report's fix-6 prediction exactly: casual kid first driver
  0:20 / day 3 (was 0:45 / day 7), Season 4 complete 2:58 / day 26 (4:07 / day 37), Season 10
  5:56 / day 52 (8:09 / day 76); 34% of casual kids hire a driver (4.5%). Greedy sim 3.19 h to
  Season 4 complete (3.62 h). Details in `docs/TIME_TO_MAX.md` "Applied 2026-12-02".
- Open: the guide's real effect is an assumption until play-test or live data; the default
  `sim_players` run still leaves it out. UI files of the theme branch (playtest/1202-f1-theme) were
  not touched.

## Motorbike mesh body 2026-12-02 (branch playtest/1201-moto-polish, local only, not pushed)
The owner: "Try a mesh body". Mesh round 1.
- What changed: `Shared/Vehicle/MeshKit` (lofts, lathes, extrusions, NACA wings, an EditableMesh
  bake through `CreateDataModelContentAsync`, cached per server and cloned per bike) and
  `Shared/Vehicle/MotoMesh` (the bike's fairing, tail, bubble, winglets, ducts, louvres, exhaust,
  slicks, rims, discs and carriers). `BodyKit.moto` uses the mesh body when the bake works and the
  round-7 part body otherwise, with one warning. Forks, clip-ons, swingarm, hub, sprocket and the
  rider stay parts. Physics, wheel positions, wheelbase, seat, grips, pegs and footprint unchanged
  (6.665 x 1.932 x 3.171 studs). 21 MeshParts plus 117 parts a bike (was 898 parts).
- **Before publishing, the owner turns on Experience Settings > Security > Allow Mesh / Image APIs.**
  Without it live servers build the part body (log: `[BodyKit] Moto mesh body unavailable`).
- Checked in Studio Edit and Play: the camera set for red, black, white and the six teams plus
  Gold, with and without the rider; in Play from the client data model: the parked bike on its
  stand, a see-through ghost copy, the bike being ridden, a template clone in a ViewportFrame
  (navy livery) and the five plot AI drivers on motorbikes with riders, all showing the meshes.
  Screenshots in `scratchpad/motogp/mesh-round-1`.
- Found and fixed in Studio: a baked MeshPart draws its mesh about the mesh's own origin, so the
  vertices are now stored about their bounding-box centre (the first build drew every channel at
  twice its offset).
- Known: a fresh client clone in a ViewportFrame can draw its meshes a frame or so late (the
  Shop's hero shows the Aero-Formula, not this bike). The shop has no motorbike preview.

## Motorbike polish 2026-12-01 (branch playtest/1201-moto-polish, local only, not pushed)
Round 7, against the round-6 critic (still "a sci-fi or anime cyber-bike"), made bold.
- What changed: the fairing is lofted from planar panels (fixed face angles and a shared rake per
  station), so it reads smooth instead of a faceted egg; the nose is a narrow, tall, pointed beak
  raked forward over a crisp carbon chin with a slot inside a sharp surround (no V notch); the wing
  boxes are three tapered, cambered carbon aerofoils with a thicker leading edge tied by an end
  plate (no gold Gurney tabs, no lower box); slim two-part brake scoops tucked against the
  calipers; no tape decals (trim underline, shut line, void diagonal, knee insert, tank knee pads
  and airbox cover gone); no pinstripes or accent pins; rim pinlines in the team's "Light" colour;
  the tail Primary with a Secondary flash over a carbon underside (the blue bike's tail is no
  longer solid salmon); carbon lifted only to (42, 44, 50) under a dark body (no grey primer); front
  discs three parts each; levers inside the fairing's outline; the rider rebuilt from smooth matte
  ellipsoids in a Secondary suit with Primary shoulder blocks and helmet, apart from the bike's
  colour. 898 parts (895 visible), 922 with the rider (was 926 visible plus 44). Physics, wheel
  positions, wheelbase, seat, grips, pegs and footprint unchanged (6.665 x 1.932; height 3.24).
- Checked in Studio Edit: the round-4 camera set (red and blue, with the rider, on its MotoStand)
  in `scratchpad/motogp/studio-round-7`, side by side with round 4.

Round 6, against the round-5 critic's ten points (7/10), made bold.
- What changed: wings about a third narrower, swept, drooped and raked into a stacked cascade with
  open gaps, no end plates and no LEDs (the glowing plates read as handles and eyes); a sharper,
  forward-raked beak over a narrower carbon chin with a tall narrow mouth (the splitter and pitot,
  the grey pin under the mouth, are gone; nothing sticks out ahead of the stand); the rider flatter
  and lower (a box-section back, the helmet tucked behind the screen, satin not glossy); thin
  bright steel disc rings and a big black brake duct on each fork foot; a body-colour swingarm
  cover with carbon weave ribs, the spoon showing side-on and a brighter rear disc; the tail fins
  lie along the lower flanks inside the outline from above; the gold wireframe lines (top-edge
  piping, belly split lines, frame and seat-cover pins, fin pins, pod fins) are gone. 926 visible
  parts (was 956; the rider 44 more). Physics, wheel positions, wheelbase, seat, grips, pegs and
  footprint unchanged; the screen's crown raises the height to 3.42.
- Checked in Studio Edit: the round-4 camera set (both sides, front, rear, top, three-quarters,
  nose and tail close up, red and blue, with the rider, on its MotoStand), side by side with
  round 4.

Round 4, against the round-3 critic's list (6.2/10: "a sci-fi or Tron-style sport bike, not a
MotoGP prototype").
- What changed: a big dark ram-air mouth right under the screen (the head-on MotoGP cue); wing
  boxes that hug the flanks (three stacked carbon elements by the nose, a second two-element box
  on the side fairing, carbon end plates with an LED foot, no Primary badge that read as a camera);
  side fairing layering (a carbon shut line under the crease, a bigger outlet with four louvres, a
  row of gills); three swept "stegosaurus" fins on each tail shoulder; a thin 7 mm rim stripe
  instead of the thick yellow ring; the same split-spoke rims front and rear; 355 mm front discs
  floating on bobbins round a big gold carrier (the bone-shaped arms are gone), bigger gold
  calipers, the gold fork tubes down to the axle clamps; the "spoon" mounted under the swingarm
  (it was the floating light plate), a deep carbon swingarm cover with a winglet, the rear caliper
  on a hanger; a 28 cm can out of a carbon shroud under the tail (nothing hanging in mid-air, a
  carbon end cap instead of the bronze tip); the tank eases down to the seat (no V notch); carbon
  is a dark neutral grey with almost no reflectance (it went sky-blue in Studio), apart from a
  navy body; the AI rider is avatar-sized (thick limbs, a broad torso, a helmet with a fused chin
  bar, a wraparound visor band and a stripe, rounded gloves and boots, slider pucks that just
  touch the ground at a ghost's 62-degree lean). 881 visible parts (DESIGN budgets about 880).
  Physics, wheel positions, wheelbase, seat, grips, pegs and the bike's footprint unchanged
  (length 6.665, width 1.931, height 3.344).
- Checked in Studio Edit: both sides, front, rear, top, front three-quarter low, rear three-quarter
  high, nose and tail close up, red and blue liveries, with and without the rider, and the bike on
  its MotoStand in front of an HQ.
- Not checked this round: the player's own avatar on it in Play (the saddle, grip and peg points
  are unchanged, so RiderRig's tuck is as before).

Round 3 of the redesign, against the critic's list (round 2 scored 6.2/10).
- What changed: the nose is a longer, finer beak with a slim dark slot and a carbon divider,
  splitter and pitot (no octagon, no LED "eyes": the nose LEDs are strips set back along the
  crease); the shell stations were re-tuned so every face folds by only a few degrees and reads as
  a crisp facet; one continuous side fairing runs from the beak to a raked trailing edge behind
  the knees with a carbon belly pan, so the engine cube, its covers and the red subframe triangle
  are gone (dark frame plates with pivot bolts and a carbon subframe cover show instead); the tail
  is a longer, lower wedge to a sharp tip, so the bike reads long and low (visible height 3.34
  against 3.43); the winglets are two thick carbon aerofoils per side out to a carbon end plate
  (no prongs); both wheels share the rounded slick (crown, shoulder, sidewall) and the front discs
  read as dark rings round an open centre on a small gold carrier (no hubcap); carbon is a dark
  SmoothPlastic (Fabric read as granite); the yellow LED dashes are gone, LEDs only run as strips
  along panel lines; the can is short and fat under the tail with a burnt tip and a dark bore (no
  purple caps); the screen has fewer, flatter facets; the mudguard hugs the tyre on stays; the rider
  wears Secondary leathers against the Primary body, a rounded torso, a Primary hump, a helmet with
  a chin bar, elbows tucked in, knees outside the fairing (no limbs through it). The rear disc and
  sprocket moved between the spokes' and hub's faces; no chain run (it could not clear the planes);
  `tools/dev/zscan2.luau` finds no coplanar faces on the bike. The MotoStand name plate is raised
  to Y 3.6 on taller posts, so the nose no longer hides it. 807 visible parts; DESIGN now budgets
  about 810 (why is there). Physics, wheel positions, wheelbase, seat, grips, pegs and footprint
  unchanged (length 6.665, width 1.931).
- Checked in Studio Edit: both sides, front, rear, top, front three-quarter low, rear three-quarter
  high, nose and tail close up, red and blue liveries, with and without the rider, all six team
  liveries side by side, and the bike on its MotoStand in front of an HQ (sign readable over the
  screen).
- Not checked this round: the player's own avatar on it in Play (RiderRig reads the same saddle,
  grip and peg points as before, so its 55-degree tuck should hold).

Round 2 (round 1 scored 6/10):
- What changed: the nose rakes to a pointed beak with a slim mouth (a dark grille of three alloy
  vanes behind an Accent lip, LED eye slits, splitter, pitot) instead of a box face and a giant
  black octagon; the screen is a see-through smoked bubble with the dash behind it and a tank hump
  of its own; the side fairing is layered (upper panel, a raised side pod, a recessed outlet with
  louvres, a ground-effect shelf with three swept fins, a carbon belly pan split under it) and the
  plan shape flares at the winglets and pods and pinches at the knees; LEDs cut back to sparse
  accents; the stripes are straight bands now (round 1's read as a 7); twin front discs on gold
  carriers with bobbins, chunky gold fork uppers over black lowers and a visible top clamp; the
  swingarm under a Primary aero cover; the can sits high under the tail on a carbon hanger; the
  tail has a camera pod, a sensor fin, three outlets, a GPS dome and a flush red light; the nose
  winglet end plates are Primary with an LED edge, the side wing plates carbon. The display rider
  is slimmer and sits on the seat pad in a real tuck (helmet low behind the screen, bent elbows,
  knee sliders, boots on the rearsets), using a new `GripHalf` attribute. 773 visible parts; the
  budget moved to about 775 in DESIGN (why is there). Physics, wheel positions, seat, grips, pegs
  and footprint unchanged (bounds exactly as before: 1.931 x 3.427 x 6.665).
- Checked in Studio Edit: both sides, front, rear, top, both three-quarters, nose and tail close
  up, red and blue liveries, with and without the rider, and the bike parked on its MotoStand in
  front of a factory-stage HQ (fits between the posts, axles on the uprights, nose clear of the
  glazing). The stray white lines in round 1's shots came from two overlapping review baseplates,
  not the bike; one baseplate shows none.
- Not checked this round: the player's own avatar on it in Play (RiderRig reads the same saddle,
  grip and peg points as before, so its 55-degree tuck should hold). Carbon is Fabric, which reads
  a little like forged carbon up close.

Round 1:
Concept B of the Grand Prix Motorbike merged, with the judge's grafts from concepts A and C.
- What changed: cylinder slicks on seven split-spoke rims with an Accent rim line; Neon LEDs
  on a new "Light" paint channel (the accent, or the secondary when the accent is too dark);
  gold radial calipers, disc carriers and a ride-height actuator; fender winglets; a dark
  radiator with alloy fins in the mouth; a side-fairing wing box and nose winglets with carbon
  end plates and LED edges; a pitot, a GPS dome, a tail camera pod and air outlets; a short
  titanium can with the header hidden. The livery is now a Primary body with a Secondary chin
  chevron, knee flash, shoulder band and tail flash, no dark mid-section; carbon is near-black
  (it read blue in Studio). The display rider gets a hump and helmet spoiler. 706 visible parts
  (805 before); the budget is in DESIGN. Physics, wheel positions, seat and footprint unchanged
  (bounds 1.931 x 3.428 x 6.665 against 1.931 x 3.429 x 6.668).
- Checked in Studio Edit: both sides, front, rear, top, both three-quarters, nose and tail close
  up, red and blue liveries, with and without the rider. The owner's own R15 avatar on it
  through RiderRig was measured in Play (torso pitched 55 degrees, hands on the grips, feet on
  the pegs, head about 2 studs above the saddle): a tuck, no fix needed. The parked bike on its
  MotoStand in front of the HQ was built in Play (Plot_1) but could not be screenshotted: Studio's
  viewport rendered white in Play and, after that, in Edit too.
- Still to look at in Studio: the bike parked on its stand in front of the HQ, the rider on it in
  Play from behind and the side, and the six team liveries side by side in daylight.

## Owner play-test 2026-12-01 (branch playtest/1201-garage-drivers-cigar, offline only)
Your asks from Studio: the GP-1 parked off to the side, more AI drivers earlier, the Cigar Classic
on the Kart Circuit, and race motorbikes before the GP-1. Nothing is synced to Studio or pushed;
the details are in the next section.
- What changed: the GP-1 (and every owned car) parks in its own garage bay again, and nothing but
  the Robux cars stands in the Robux corner. Up to five AI drivers, the first with the Shifter
  Kart on the Kart Circuit, each next one's pad on the same HQ spot. The Cigar Classic is on sale
  with the Kart Circuit and the Shifter Kart and laps the Kart Circuit. The Grand Prix Motorbike
  ($1,800,000) sits between the Formula 2 and the GP-1, which now needs it; it wears its tyres and
  pits in a Grand Prix like the cars, so the GP-1 is still the faster race car. Old saves: a save
  past the GP-1 gets the motorbike free, and a plot that was complete gets the Third, Fourth and
  Fifth Drivers free, so its New Season stays open.
- Try in Play: `/grant` and check the GP-1 sits on its lift in its bay; hire drivers from the Kart
  Circuit on and watch five ghost cars spread round the lap; drive the Cigar Classic round the
  Kart Circuit hairpins by hand (the bot runs up to 6.6 studs off the centreline, clean up to 12);
  ride the motorbike on the plot track and in a 4-lap Feature (`/race Feature 0`, then `/wear 35` for BOX BOX
  and a stop on its stand); load an old complete save and check NEW SEASON is open.
- Screenshot-review (not done, you were playing):
  1. the motorbike body from every angle with team colours; a rider's tuck at rest, at full lean
     both ways and under hard braking, no limb through the fairing
  2. its paddock stand and plate in front of the HQ at the camp, workshop and factory, with the
     ghost and buy pad, then the owned bike parked between the stands
  3. an AI or race ghost motorbike leaning through bends, and a motorbike pit stop: up on its stand
     in the box, the crew at two wheels
  4. the motorbike's purchase celebration and tablet card; its engine and upshift pops
  5. the GP-1 on its lift in its garage bay after the grant (Plot_2), and the east overflow row
     clear of the Robux corner
  6. the taller AI DRIVERS card on phone and desktop, and five ghost cars on a plot
  7. an owned Cigar Classic under the camp carport on a tier-1 plot

## Play-test 2026-12-01 (branch playtest/1201-garage-drivers-cigar, offline only)
The owner asked, playing in Studio: "why tf is the GP-1 over here off to the side. It needs to be in
a garage", "the ai drivers should be available earlier and more of them
make 5 max. Make them available after the shifter cart is available on the cart track." Not yet
synced to Studio or play-tested; needs a Studio screenshot review of the Team Office card.
- Grand Prix Motorbike before the GP-1 (owner: "I want at the end as well moto bikes, add it
  before GP-1"). New vehicle `Moto` (class Motorbike, seat Bike, order 8; the GP-1 family and the
  Heritage '76 moved up one): a modern prototype racer, $1,800,000, on sale with the Formula 2 and
  the National Circuit; the GP-1 now needs it. Saves that own a GP-1 or later get it free on load
  (`SaveMigrate.grantMotorbike`, no cash, no VERSION bump). Leaderboard lap codes are now a fixed
  table (`Vehicles.LAP_CODE`) so stored laps keep their car; The Pinnacle trophy's goal is the
  GP-1's new order (9). Physics: an inline four with a quickshifter, slicks, winglet downforce and
  62 degrees of lean; 151 studs/s, 0-100 2.48 s, laps between the Formula 2 and the GP-1 on the
  National and Championship Circuits (6-DOF 36.12 / 38.97 s) and the GP table (58.35 s).
  Bicycles unchanged to the bit (test_physics). LapTimes and TyrePace regenerated. In a Grand
  Prix it wears its tyres and pits like a single-seater (it used to share the bicycles' no-wear
  rule through its Bike seat and beat the GP-1 over 3 and 4 laps; the rule now keys on the
  Bicycle class), on its paddock stand in the box. HUD: tacho,
  gears and rev lights (the bicycle panel is for pedal bikes only), GAS on the touch button;
  voice a screaming four; ghost and AI motorbikes lean to 62 degrees; celebration "NEW MOTORBIKE IN
  THE GARAGE", an orange class tag on the tablet. Parked on its own paddock stand in front of the
  HQ (X 48, east of the bicycles' stands, `GarageSlots.STANDS_MOTO`) at every tier and stage, pad
  under it, Land keep-out at every tier, MotoStand layer in Build/Facility. Sim: motorbike 58:41,
  GP-1 61:15 (was 60:55), season 1 81:46 (was 81:27), plot maxed 3.60 h (was 3.59). Checks: every
  check in CLAUDE.md passes (test_progress, test_engine_sound, test_physics, garage service test
  and test_trackside_pads have new motorbike checks). Offline renders of the body (my own
  orthographic projection of the BodyKit parts, not Studio) looked right from the side, front,
  three-quarter and rear three-quarter. **Screenshot-review in Studio (not done; the owner was
  playing):**
  1. the motorbike body from every angle (side, front, top, both three-quarters, underneath):
     fairing loft with no gaps or z-fighting, screen, winglets and end plates, gold fork tubes,
     twin discs and calipers, slicks and cast wheels, swingarm and chain, silencer, tail hump and
     roundels, footpegs; team colours on the primary, secondary band and accents
  2. a player riding it: the rider's tuck (torso down to the clip-ons, feet on the pegs, knees by
     the tank) at rest, at full lean both ways and under hard braking; no limb through the fairing
  3. the paddock stand and its plate in front of the HQ at the camp, the workshop and the factory
     (stages 0, 1, 2+), with the ghost and the buy pad (tiers 3 and 4), then the owned bike parked
     between the stands; the plate's text whole and readable from the promenade
  4. an AI or race ghost motorbike (the BodyKit driver figure: tucked, feet on the pegs) leaning
     through bends on the plot track and the Grand Prix
  5. the purchase celebration card and the tablet card (orange Motorbike tag)
  6. the engine voice on the throttle and the quickshifter pops, next to the Formula 2 and GP-1
- AI drivers: up to five (`Economy.MAX_AI_DRIVERS`, read by every cap: AIDrivers pay and offline
  pay, Progress.aiRate / incomeRate, GhostCars, the Team Office). The Reserve Driver's pad comes
  up with the Shifter Kart's (Rental Kart + Kart Circuit); Second, Third, Fourth and Fifth each
  need only the one before, so the next driver's pad stands on the same HQ spot as soon as the
  last is hired. Ids a_driver1 / a_driver2 kept (a_driver2 now $60,000, was $380,000 and needed
  the Formula 3; a save that paid $380,000 is not refunded), a_driver3..5 new. Save version 5: a
  save from before them whose plot is complete once they are counted (any season, the final
  season's maxed plot too) is given them free on load (`SaveMigrate.grantDrivers`, after the
  motorbike grant, no cash), so its New Season stays open; a save still short of other items
  hires them like anyone else. Prices 11K / 60K / 400K / 3M / 20M (the first 4K since the
  2026-12-02 pacing pass).
- Five ghost cars per plot, a fifth of a lap apart on the same lap clock as the pay
  (`Economy.aiStagger`); closest pair over a lap 54 / 139 / 216 / 253 / 303 studs on tiers 0..4.
- Team Office AI DRIVERS card: five rows ("0 / 5"), the card 338 px tall (was 222; the Grand Prix
  card beside it matches in the two-column layout); hints "All five seats filled. They race your
  best car." / "Each new driver earns as much as the first. The next pad is in your HQ."
- Sim (greedy): GP-1 60:55 (was 65:31), season 1 done 81:27 (was 89:41, the Fifth Driver is now
  its last buy), plot maxed 215:19 = 3.59 h (was 251:14 = 4.19 h, 14.3% sooner). A player who
  buys each driver as soon as it costs no more than 4x the cheapest other item: plot maxed 213:49
  (14.9% sooner than the greedy baseline). Season-1 end income $95.3K a second (was $54.6K); its
  split plot laps 18% / AI 41% / races 42% (was 31 / 28 / 41). Re-run the sim after the Cigar
  Classic and motorbike changes land: they change the best car and so the drivers' pay.
- GP-1 back in its garage bay (owner: "why tf is the GP-1 over here off to the side. It needs to be
  in a garage"). Root cause: Garage kept every parked car clear (PAD_CLEAR 4.75, x and z only) of
  every buy pad not owned yet, including the next storey's pad (Land NEXT_PAD, X 42 Z -190, up on
  the top floor at y 16.9+). The GP-1's bay (X 35, footprint X 31.7..38.3) comes 3.7 studs from it,
  so from the moment the GP-1 was bought at HQ stage 4 (and with the admin grant, where Floor 4 is
  a Season 2 item and its pad stays up) the bay failed and the car went to the overflow east row
  at X 122, beside the Robux pads, with "Take to track" and no warning (the overflow placement
  succeeded). Same for the GP-1 Champion against the Sky Lounge's pad in Season 3. Not a race:
  the garage row's layer Signature already carries which cars are owned. Fixes: pads at y 16 and
  up (upper storeys, roof, helipad) no longer count against ground slots; a car in an overflow row
  goes home on the first layout its own spot passes (it was kept in the row while the built plot
  stayed the same); the east row starts at X 134 (`GarageSlots.ROBUX_CORNER` X 70..118: nothing but
  the Robux cars stands there, and Garage refuses any overflow rect in it); Garage warns once per
  built plot when a car with a spot of its own is in an overflow row, saying which check its spot
  failed; Builder marks a layer whose build raised (`Signature .. "|failed"`) so the next apply
  retries it. Test: tools/services/garage.luau (in test_services.sh) runs the real Garage
  relayout: the grant from mid-game with a half-built plot, four seasons bought one item at a time
  (every owned car in its bay after every layout), a stray part in the GP-1's bay and then gone,
  and no overflow slot in the Robux corner; it failed on all four before the fix. In Studio, not
  done while the owner plays: sync and check Plot_2's GP-1 sits on its lift after the grant.
- Cigar Classic on the Kart Circuit (owner: "let the cigar car be available on the cart track").
  Its pad in the garage bay lights up once you have the Kart Circuit and the Shifter Kart (was:
  the Club Circuit), it laps the Kart Circuit (Vehicles F4 `minTrackTier = 1`; 6-DOF bot 27.60 s,
  6.6 studs off the centreline at most against a half width of 9) and, owned there, it is the best
  car the AI drivers race. The Formula 3 now also requires the Club Circuit, so it is never for
  sale before it can drive. Greedy sim, calibrate and race_share unchanged; a car-first player has
  the Cigar Classic 8.4 min sooner and maxes the plot 0.06 h sooner (DESIGN economy notes). Checks:
  selene, test_progress (new: buyable means drivable, the Cigar Classic's unlock, its income on the
  Kart Circuit), test_physics (new: no allowed car's centre past the track edge), test_services,
  check_generated (no regeneration), test_lap_cash, check_tracks, check_circuit, bundled
  test_facility / test_trackside_pads / test_wrap, test_roam. In Studio, not done while the owner
  plays: drive the Cigar Classic round the Kart Circuit hairpins by hand, and screenshot-review an
  owned Cigar Classic under the camp carport on a tier-1 plot.

## Owner play-test 2026-12-01 (tutorial, pit lane)
The owner, playing in Studio: "When I first log in as well It should give a brief tutorial on how
to play. tell that the paddock button teleports back to shi and races occur every 15 min. ALso
the pit lane back into the main race track is fucking tiny fix box sides entrance and exit larger
please". Branch playtest/1201-tutorial-pitlane, offline only: not synced to Studio, not seen in
Play, not pushed. The two sections below have the detail.
What changed:
- How-to-play cards after the team claim, once per save: EARN CASH, BUILD YOUR PADDOCK, GET HOME
  FAST (PADDOCK teleports you home), GRAND PRIX (one every 15 minutes, read from
  `Races.INTERVAL`), HQ AND SHOP. NEXT / SKIP, Return or gamepad Y, gamepad B. Final pass: while
  a prompt on gamepad Y is on screen (the bike's Ride, the garage's Take to track), Y is left to
  the prompt and the Y picture leaves NEXT, so one press never mounts the bike and turns or
  finishes the guide.
- Pit lane (National and Championship Circuit, Pit Lane & Pit Wall owned): entry and exit taper
  over 66 studs instead of 18, out to X 176; the full-depth lane and pit wall run X -110..110 and
  the wall ends in a pointed team-colour nose. Final pass: the outer white line is mitred where
  the slanted taper line meets the straight one (it had a half-stud notch at both corners).
What to try in Play (only when the owner is not playing):
- **In unpublished Studio Play nothing is saved, so the cards show on every Play. That is by
  design; SKIP closes them in one press.** Then: the card's look and rings on desktop, a phone in
  Device Simulator (card above the thumbstick, text 14 px or more), a controller (Y and B
  pictures, walking with a card up, B still closing panels, and with a card up walk to a parked
  bike and a garage bay: Y must ride / take to track and leave the card where it was), the
  hand-off from TEAM ... IS YOURS, the card stepping aside under the HQ tablet and in a drive,
  RESET MY SAVE bringing it back, any body text cut off.
- Drive a Grand Prix car in and out of the pit lane at speed at both ends, on both tiers.
What to screenshot-review: the pit-lane list (a) to (i) in the section below, including the
outer line's mitre at both lane corners (no notch, no z-fighting with `tools/dev/zscan2.luau`).
Suite at the final pass: selene src (0/0), tools/test_services.sh (tutorial_flow 64 checks),
tools/check_generated.sh, test_roam, test_physics, test_progress, test_tutorial, check_tracks,
check_circuit, and the island-bundled test_facility, test_wrap, test_trackside_pads (only the 4
known entries).

## Play-test 2026-12-01: how-to-play cards on first join (branch playtest/1201-tutorial-pitlane, offline only)
The owner, playing in Studio: "When I first log in as well It should give a brief tutorial on how
to play. tell that the paddock button teleports back to shi and races occur every 15 min."
Offline only: not synced to Studio and never seen in Play (Studio was in use).
What a player sees:
- After the CHOOSE YOUR TEAM panel and its TEAM ... IS YOURS confirmation have closed (never over
  them) and 1.5 s of quiet: five small cards in the team colour, one at a time, each beside what
  it talks about with a soft yellow ring round the real HUD element. EARN CASH (laps pay cash,
  clean laps in a row more; rings the cash panel), BUILD YOUR PADDOCK (the glowing buy pads build
  it and unlock vehicles), GET HOME FAST (PADDOCK teleports you home from anywhere; rings
  PADDOCK), GRAND PRIX ("A Grand Prix starts every 15 minutes", from `Races.INTERVAL`; NEXT RACE
  counts down top right; GO TO RACE, then pick a car; rings the pill), HQ AND SHOP (one sentence
  each; rings both). NEXT / SKIP, the red X is SKIP, LET'S GO on the last. Return or gamepad Y is
  NEXT, gamepad B is SKIP; the button pictures show after controller input. While a prompt on
  the same key is on screen (the bike's Ride and the garage's Take to track are gamepad Y), the
  key is left to the prompt and its picture leaves the button. Nothing dims, nothing
  takes the gamepad selection: you can walk and jump with a card up. On a phone the card stays
  above the bottom 40% (thumbstick and jump) and draws at 0.88.
- A panel (HQ, SHOP, REWARDS, the car picker), a drive, a race you are entered in, the results
  card or a celebration hides the card; it comes back on the same card afterwards.
- Saved once finished or skipped (`tutorialSeen`, `TutorialDone` remote). Existing saves see it
  once too (decided: the game is not launched, the saves are the owner's and testers', the owner
  asked to be told exactly this, SKIP is one press, and no VERSION bump so older servers never
  kick). A player who leaves mid-way sees it again. An admin reset shows it again; the admin
  panel's SHOW TUTORIAL and `/tutorial` (new chat only) replay it on your screen without touching
  the save.
- The Starter Pack popup and the NOT ENOUGH CASH card wait while the cards are due (LocalPlayer
  attribute `TutorialOpen`). Rewards never opens by itself, so nothing else stacks with it.
- **In unpublished Studio Play nothing is saved, so the cards show on every Play there.** SKIP
  closes them in one press. That is not a bug.
- Code: `UI/TutorialSteps` (pure: words, the show / wait / never gate, card placement),
  `UI/Tutorial` (the card, rings, keys, flow), `TopBar.button(name)`, Offers' two checks, the
  `Tutorial` entry in Main's LATER list, AdminPanel's SHOW TUTORIAL, PlayerData `tutorialSeen`.
- Tests: `luau tools/test_tutorial.luau` (126 checks: 4 to 6 steps, whole words, the interval read
  not written, the content asked for, the gate, placement), `tools/services/tutorial_flow.luau`
  (64 checks on the real module with a fake card: claim first, step aside and come back, keys
  bound only while shown, one TutorialDone, admin reset and replay, an older server never shows
  it; mutation-checked), `migrate.luau` (the save field, the Sync, one Patch), `hud_words` (now
  scans Tutorial and TutorialSteps).
- Still to do in Play (only when the owner is not playing): (a) desktop: the card's look, the
  ring round the cash panel, PADDOCK, NEXT RACE (the top-right chat window can push the pill
  down), HQ and SHOP, and that the card sits clear of the side menu, the registration banner and
  toasts; (b) a phone (Device Simulator): the card above the thumbstick, text at 14 px or more;
  (c) a gamepad: Y and B pictures, walking with a card up, B closing panels as before; (d) the
  hand-off from TEAM ... IS YOURS and the teleport home; (e) step aside under the HQ tablet and
  in a drive; (f) RESET MY SAVE then the cards again. The text sizes come from TextService with
  Gotham Bold (as Lobby), so a body that wraps one line short would show clipped: look for it.
- Not done: the NEXT RACE pill is found by instance names (RaceHud.ChipHolder.NextRace); a
  rename there drops its ring silently (the words still say where to look).

## Play-test 2026-12-01: wider pit lane entry and exit (branch playtest/1201-tutorial-pitlane, offline only)
The owner, driving the Championship Circuit on their plot: "the pit lane back into the main race
track is fucking tiny fix box sides entrance and exit larger please". Their spot (plot-local -144,
-155) was in the old lane's west end. Offline only: not synced to Studio, not play-tested.
What a player sees, on the National and the Championship Circuit once the Pit Lane & Pit Wall is
bought (the Grand Prix circuit's pit lane is separate code and already gentle; unchanged):
- The entry and exit taper over 66 studs instead of 18 (their outer edge at 11.1 degrees to the
  lap, was 35.8), out to plot-local X 176 (was 168). A car in the fast lane rejoins the track
  turning about 8 degrees with 3 studs or more of asphalt outboard, instead of a 25-degree swerve.
- The full-depth lane and the pit wall are shorter: X -110..110 (was -150..150). The pit boxes,
  crews, engineers' stand, spawn and track link do not move. The wall ends in a 6-stud pointed
  nose in team colour at each end (a frictionless collider a little wider), so a late car glances
  off instead of hitting a square end. The lane's outer white line follows each slanted edge.
- The armco and corner barriers leave a gap over the whole lane and both tapers. The verge beside
  the tapers, the kerbs, run-off and gravel at the bends' ends follow the new shape (layer
  signatures bumped: PitLane e2, Kerbs k3, Verge p3, Runoff and Gravel v3, Barriers w4, so built
  plots rebuild). No buy pad, yard light pole or structure spot moves (checked offline); boards,
  banners, floodlights and the arch keep their old keep-out zones (174 and 190), which still
  cover the new lane. The Championship Circuit's footbridge tower now stands on the lawn beside
  the exit taper instead of the lane's verge.
- Pit-lane timing is unaffected: plot laps project onto the centreline, plot AI does not use the
  lane, and the pit limiter, pit triggers and pit stops are Grand Prix only.
- Plans from the real track geometry, before above after, with zooms of both ends:
  [National Circuit](research/pitlane-1201/pitlane_tier3.png),
  [Championship Circuit](research/pitlane-1201/pitlane_tier4.png).
- Limits: one shape for both tiers, so the National Circuit's west taper tip is 8 studs from the
  end of its straight (`tools/check_tracks.luau` asserts 4 or more). Longer tapers on the
  Championship Circuit only (room to about X 213) would need per-tier values in TrackEdge,
  Builder, Trackside, Land and check_tracks. A painted blend line from each nose to the track
  edge was not added (owner's call).
- Studio screenshot review still to do (only when the owner is not playing): (a) both wall noses
  from track height and from above: no gap to the wall's end, the cap's overhang, no z-fighting
  (`tools/dev/zscan2.luau`); (b) the taper edges and verge from all sides on both tiers, and the
  slanted lines' mitre onto the straight outer line at the lane's corner (no notch, no
  z-fighting; the slanted piece is 0.01 higher); (c) the armco and corner barrier ends near X
  176 with Armco Guardrail or Foam Barrier Blocks owned; (d) the catch fence runs and posts on the
  wall ending at X 110 with Debris Fencing owned; (e) the Championship Circuit footbridge tower on the lawn beside the exit
  taper; (f) the National Circuit's west taper tip against the last bend's kerbs, run-off and
  gravel; (g) the National Circuit view from the spawn and the track link; (h) a Grand Prix car
  driven in and out at speed at both ends; (i) compare with the plans above.
- Offline checks at the commit: selene src (0 errors, 0 warnings), tools/test_services.sh,
  tools/check_generated.sh (LapTimes and TyrePace current), check_tracks (all layouts OK, with
  the new pit lane entry and exit line), check_circuit, test_trackside_pads (only the 4 known
  entries, same as before), test_progress, test_physics, test_roam, test_facility, test_wrap.

## QA pass 2, 2026-11-26 (branch qa/pass-1126, merged to master 2026-11-30, offline only)
A second full QA pass (50 commits, 3b77673..c582384, each commit message says what changed and how
it is tested). Offline only: not synced to Studio and not play-tested by the owner. What a player
will notice:
- Grand Prix: a short network stall no longer costs ground, the lap or the fastest lap; QUIT RACE
  while your grid car is arriving no longer leaves you in a frozen race car; a winner who leaves in
  the finish grace is paid their place and keeps the fastest-lap bonus unless a car still running
  can really beat it, and nobody is paid a second win or bonus; racing before you have a paddock
  puts you in a free team's colours, crew and pit box (never Red, never another driver's), with a
  car painted to match; the countdown shows when entries close (CLOSES IN); lap timing on your
  plot comes back straight after you retire or quit.
- Plot laps: a lap hidden by a network hiccup at the line still pays; stopping just after the line
  keeps the CLEAN STREAK, a botched lap given up resets it (on the HUD too); speed-hacked foot laps
  and flyer laps earn nothing and set no record; the Aero-Formula earns no lap cash in flight;
  running or driving the wrong way says so ("Wrong way! Laps count the other way round").
- Flying: the Sky Shuttle and the Aero-Formula land on the harbour quays, the car bridges and the
  footbridges; they are never left parked on the sea, the lava lake or the Grand Prix circuit;
  STOP ROTORS over the sea or the lava is refused instead of stalling you there (also while you
  are entered in a race); the Sky Shuttle's controls card and touch button follow the rotors
  (START ROTORS / STOP ROTORS); calling the Aero-Formula away from the plot sets it on the road.
- Vehicles and the world: island boulders no longer stop or flip a car by catching the driver; a
  vehicle got out of above a steep slope no longer hangs in mid-air; walkers can no longer step
  off the gate plaza quays into the channel, and walkers in the lava go back to the causeway;
  Gold Livery bought while driving turns the car gold at once.
- Buy pads and trackside: Dirt Track hay bales, the broken picket fence, the folding chairs, the
  bleachers, the sponsor sign and the camp toolbox pad no longer stand on pads, in the pit lane or
  in the corner barriers; the Yard Lights generator stays on the National Circuit; snapped yard
  pole bulbs no longer hang glowing.
- Money and saves: Heritage '76 now pays x88 a lap (was x80), so buying it no longer lowers AI
  pay and income; a slow first load or an old server's late final save can no longer overwrite a
  newer session; an admin reset turns test passes back off; street props break only for a car you
  are really driving, close by and level with the prop (no more smashing them from afar or from
  the sky).
- Controls and UI: phones get a full-size QUIT RACE and a bigger timing tower; touch pedals hide
  on touchscreen laptops and tablets while you use a keyboard or controller and stay put after
  switching apps or typing; an open chat no longer covers GAS and GEAR +; get-out hints show your
  controller's own buttons and say to hold the button; the car picker and the New Season confirm
  dialog work on a controller; the Starter Pack popup that opens by itself no longer sits on BUY;
  someone else's Grand Prix no longer hides your cash and menu; toasts no longer cover QUIT RACE;
  the Running Shoes tip names the right control for your device; New Season warns that the Sky
  Shuttle goes too; Robux car tags and cards no longer shine or bob hard.
- Words: no abbreviations left in the HUD and celebrations: THROTTLE, BRAKE, TRACTION, ANTI-LOCK,
  AUTOMATIC / MANUAL, CADENCE, SECTOR 1, RETIRED / OUT, 3RD, Grand Prix, Hypercar, Flying Car,
  "+$12 a second", "5 seconds", an overtaking wing instead of DRS, airflow screens instead of CFD.
- Tests: new offline service tests for race entry, the race cycle, AI drivers' pay (online and
  offline), buy pads, collision groups, breakables (server and client), daily gifts, drive input,
  the flight floor, the sprint hint and HUD words; check_circuit and check_tracks now exit with an
  error when a layout is broken.
- Skipped or left as known: the HQ bike pads' rims sit 0.4 studs under the factory glazing (recorded
  as known in test_trackside_pads, nothing stands on the pads). The auditors' rejected and skipped
  findings for this pass were not written into the repo (only build/qa_pass1.json exists for pass 1).
- Offline suite at the merge: selene (0 errors, 0 warnings), every tools/test_* and check_*
  (test_physics included), the four bundled / source-argument tests and test_trackside_pads,
  tools/test_services.sh (23 services), tools/check_generated.sh (LapTimes and TyrePace current, no
  regeneration needed) and the sim (plot maxed 4.19 h) pass.

## QA pass, 2026-11-24 (branch qa/pass-1124, merged to master 2026-11-25, offline only)
A full QA pass over the game. Every fix below has its own section further down. Synced to Studio
and saved 2026-11-25 (clean Play smoke test); not yet play-tested by the owner. Follow-up 2026-11-25:
a driver who retired in the race car and then lost it (re-entry window ran out) is now off the
entry list on the next race tick, so QUIT RACE, free roam and the shop work again before the results. What a player will notice:
- New soundtrack: rotating paddock and race playlists (7 bright pop / funk tracks round the
  paddock, 6 driving rock / electro / dance tracks in a race), shuffled with no back-to-back
  repeats and cross-faded track to track, instead of one loop each.
- Saves and money: a slow save can no longer overwrite newer progress on leave or shutdown; an
  out-of-date server no longer deletes items bought on a newer version; offline driver pay is no
  longer lost by leaving right after joining and counts 2x Cash and VIP even when the pass check is
  slow; game passes are no longer lost for a session when the join check fails, and unlock only
  once Roblox confirms you own them; the Season Fee never banks a credit you cannot use.
- Races: QUIT RACE, a disqualification or losing the race car never leaves you locked out or stuck;
  pressing QUIT RACE twice no longer says the race has started; shortcut laps no longer set lap
  records and the CLEAN STREAK resets straight away; Grand Prix AI rivals fade on old tyres as the
  physics does.
- Flying and vehicles: vehicles never stay frozen in the sky when you get out; flyers land, park
  and skim the sea cleanly; flying high over a closed paddock no longer drags you down to its door,
  and flyers cannot land in one; flying over a free paddock no longer claims it; cars can no longer
  drive onto the footbridges from the hub end.
- World: Club Circuit buy pads are no longer covered by the armco, folding chairs or a banner pole;
  hedges and lamps along the promenade break for everyone at full speed; knocked-down lamps light
  up again at night; no haze flashes at dusk and dawn and no bridge gaps on low-memory devices.
- Sound and effects: parked cars switch their engines off, AI cars have engine sound, other
  players' tyres squeal where yours do; Neon Trails switch off while you sit in a vehicle.
- UI: calmer Robux tiles and buttons (no pulse or shine), spelled-out times and dates, chat top
  right, gamepad B closes the garage cleanly; the Sky Shuttle pad shows its $100B price and your
  progress; the plaza Daily Reward kiosk opens your daily reward, and the daily claim follows the
  server clock.
- Admin test cash and unlocks no longer land on the global Top Earners and Most Seasons boards.
- Performance: Grand Prix rivals far from you leave the scene until you come back near them.
- Offline suite at the merge: selene, every tools/test_* and check_* (test_physics included), the
  four bundled / source-argument tests, test_trackside_pads, tools/test_services.sh,
  tools/check_generated.sh (LapTimes and TyrePace current) and the sim (plot maxed 4.20 h) pass.

## Meta: admin tests off the global boards, the daily kiosk, the daily clock (2026-11-25, branch qa/pass-1124, offline only)
- Admin cash, setcash, next, grant and passes on (AdminService and the Studio DevHook) mark the
  save `adminTested` (new saved field, default false; player attribute AdminTested). Leaderboards
  `collect` skips MOST SEASONS and TOP EARNERS for it, so owner test cash can't sit at the top of
  every server's board for good; GP laps still count; `/reset` clears the mark. Entries written
  before this change stay in the stores. DevHook grant and upto now patch "owned" before the
  refresh (client lists and the Owner Door). New offline test `tools/services/admin_boards.luau`.
- The plaza DAILY REWARD kiosk has a client "Daily Reward / Open" prompt (E, 8 studs, on foot) that
  opens the DAILY tab (Rewards). Not seen in Play.
- The daily claim state, its dot and the NEXT REWARD IN countdown use the server clock only, so a
  device clock a minute off no longer lights CLAIM early or holds it back after UTC midnight.
- The Rewards panel's abbreviated times were already spelled out in 6e8f8f7.

## Performance: Grand Prix rivals far from the camera leave the scene (2026-11-25, branch qa/pass-1124, offline only)
- GhostCars takes a race rival's model out of workspace.GhostCars (unparented, not posed) when it
  is more than 1200 studs from the camera, and puts it back within 1100 (`cullRace`, every half
  second with the plot scan). Its race state keeps running, so it reappears in place; PitCrew
  already copes with a missing ghost model, and VehicleFX skips unparented ones. Out on the island
  a player no longer carries up to 12 race-car clones in the scene for the whole 15 minutes; from
  the plots (370-400 studs from the circuit) only the rivals on the far side of the lap drop out.
  No offline harness for client controllers; not seen in Play.

## Security: game passes, race entry, flying over a free paddock (2026-11-25, branch qa/pass-1124, offline only)
- A game pass is granted from PromptGamePassPurchaseFinished only after
  `UserOwnsGamePassAsync` confirms it (Monetization `confirmPurchase`: up to 8 asks over about a
  minute, one at a time per pass; Studio still takes the signal's word, as test purchases never
  show as owned). A faked "purchased" signal grants nothing; an unconfirmed real one shows on the
  next join's check. receipts.luau covers a forged signal, a spammed one and a lagging answer.
- `clearEntry` also takes the player off RaceService's own `entered` list, so a second QUIT RACE
  after retiring answers "You're not entered" instead of "The race has started" (race_exit.luau).
- A player with no paddock flying high over a free one (the fly-over rule) is no longer given it;
  landing in it still claims it (door.luau).

## World: flyers and closed paddocks, footbridges, haze, bridge silhouettes (2026-11-25, branch qa/pass-1124, offline only)
- Landing, rotors off and getting out over another team's paddock whose door keeps you out are
  refused at any height ("You can't land in that paddock", VehicleService `overClosedPaddock`).
  Flying over stays free (the 120-stud fly-over rule in Plots was already in). New offline test
  `tools/services/door.luau` (in `tools/test_services.sh`) runs the real door loop; test_roam
  checks the refusals.
- Every footbridge has bollards and CarBarriers across its hub mouth too (`Footbridges.mouthInset`
  2.5), so cars can no longer drive onto one from the quay strip. +28 island parts (65,309);
  `tools/lib/island_cal.luau` refreshed from `measure_island` (its hub counts had drifted too).
  **Not screenshot-reviewed in Studio yet.**
- IslandFX puts its high-air and indoor haze back the same frame DayNight's Density and Haze
  replicate (no dusk flashes); bridge silhouettes with ShowBeyond hide only where the real bridge
  has streamed in as well (no gap on phones). Not seen in Play.
- The infield plaza / race lobby landing loop was already fixed in 7238661.

## Club Circuit pads clear of the armco, chairs and banners (2026-11-24, branch qa/pass-1124, offline only)
- The track upgrade pad by the start line (Kart Circuit, Club Circuit) moved 3 studs back toward
  the paddock (Z edge - 11, `Land.trackUpZ`): its rim stays 2 studs short of the armco line, so
  the Armco Guardrail's rails no longer run across the Start-Light Gantry / National Circuit pad.
- The Yard Lights pad on the Kart and Club Circuits moved from (32, -153) to (32, -158), by the
  paddock's edge kerb: the Folding Chairs' spot reaches down to Z -153, so the chairs and fans
  were built on the pad when the lights were skipped.
- Trackside's boards, banners and floodlights keep off the pads by the start line
  (`Land.frontPads`: the track upgrade's, the bikes' and the shoe pad): no banner pole on the
  Rusty Roadster's pad, no banner over the shoe or bike pads.
- New `tools/test_trackside_pads.luau` (bundled): every fixed pad home against the real Builder
  spots, and the track layers built for every pad that can show (the item and what needs it not
  owned). It lists older overlaps it does not fail on yet (KNOWN): Dirt Track hay by the start line
  and Rusty Roadster pads, the picket fence by the West Lot pad, barriers beside the sponsor
  sign's pad on its spot, the chairs' pad on the pit lane edge at the National Circuit.
  test_progress checks the track upgrade pad against the armco line. Not seen in Play.

## Races: leaving early never locks you out (2026-11-24, branch qa/pass-1124, offline only)
- QUIT RACE, a disqualification and the race car being removed now take the driver off the entry
  list at once (RaceEntered cleared): free roam, the shop, the rewards, the HQ and the CHOOSE YOUR
  TEAM panel open again straight away instead of after the results. The results still pay them.
- A disqualified driver is taken out of the race car and sent home (they were left in an untracked
  car with E refused and no QUIT RACE). Every retirement now stamps RaceDone, LeaveRace takes out a
  retired driver still in a held race car, and RaceHud shows QUIT RACE whenever you sit in a race
  car without RaceDone.
- QUIT RACE on the grid before your car was placed: the grid retry no longer puts you back in a
  race car, and you are dropped from the grid without counting as a start or the "couldn't make the
  grid" toast.
- The "No entries" toast says "Next race in 14 minutes" instead of "14m 3s".
- Checked in the new `tools/services/race_exit.luau` (in `tools/test_services.sh`); not seen in Play.

## Robux: pass checks, replayed packs, celebrations, calmer shop (2026-11-24, branch qa/pass-1124, offline only)
- Monetization: a pass check that fails twice on join no longer switches the pass off for the
  session; it stays unknown and is retried (10 s, doubling to 60 s) until it answers, and
  passesChecked (which the offline pay waits for) only turns true then. An income pack, Starter
  Pack or Season Fee cash replayed on join waits up to 30 s for the check so 2x Cash and VIP
  count. Bought passes and products now fire the Purchase celebration (PASS UNLOCKED / PURCHASE
  COMPLETE) besides the toast.
- Shop and Offers: no pulse, shine or bouncing ribbons on Robux buttons (the Aero-Formula hero,
  Starter banner and popup, every buy card, the NEED MORE card, the STARTER side button);
  `Kit.robuxButton` no longer shines by default. Still moving and not touched here: the Tablet
  Robux pills and cards, RaceHud's boost tag and race-day button, the Rewards LAST CHANCE ribbon.
- No abbreviations in the shop: the boost cards read "15" / "60" with "Minutes of double cash",
  the Starter chip "2X 30 MINUTES" (the narrow banner drops the word CASH from the cash chip to
  keep both on the row), the product "2x Boost (15 minutes)".
- Checked in `tools/services/receipts.luau` (new pass cases); the UI is not seen in Play.
- QA pass 2026-11-25 (UI): the HQ garage and Team Office Robux tiles, the Robux car BUY buttons and
  EXCLUSIVE ribbons and the Rewards LAST CHANCE ribbon stay still too (no pulse, hop or shine);
  RaceHud's boost tag and race-day button were not in that pass. Time readouts are clocks
  (`Format.clock`: Rewards next reward and session time, the Shop boost chip, the 2X pill as
  "1:05:00"); gifts and daily tiles say "minutes"; trophy dates spell the month; the gearbox reads
  AUTOMATIC, the gamepad hint "right and left bumpers to shift", the Aero-Formula tagline "THE GRAND
  PRIX CAR THAT FLIES". The legacy chat sits top right (the race pill drops below it too), and
  gamepad B that closes the garage in a parked car no longer also starts the hold-B get-out.
  Checked in `tools/test_format.luau`; not seen in Play.

## Saves: four data-loss fixes (2026-11-24, branch qa/pass-1124, offline only)
- SaveStore: every write carries its session and a rising sequence number (`writer` on the
  entry, `session` on the lock). A save still retrying that lands after the final write is
  skipped and never relocks a released save; a rejoin's session is safe from the old session's
  slow save. On shutdown the final write no longer waits behind a save in flight, and requests
  stop retrying after 20 s (BindToClose has 30 s).
- PlayerData: a save written by a newer build is left untouched by the migration, and the player
  is kicked with "This server is out of date. Please rejoin to play on the latest version." so
  an old server never drops items it does not know. Publish with Migrate to Latest Update.
- Offline driver pay: saves keep the loaded lastOnline until AIDrivers has settled the time
  away (`Session.offlinePaid`), so leaving (or a shutdown) within the first seconds no longer
  loses it.
- Checked in `tools/services/savestore.luau` and `migrate.luau`; not seen in Play.

## Offline tests for money and saves; TyrePace regenerated (2026-11-24, branch qa/pass-1124)
- `Config/TyrePace` was stale for every ground vehicle, so AI rivals on old tyres faded more (or
  less) than a player in the same car: a Racing Kart AI at 40 % grip ran 22.7 % off its fresh lap
  where the physics gives 15.3 %. Regenerated with `tools/gen_tyres.luau` (karts, bikes and the
  Heritage 76 fade less; the F-cars move by under 0.5 %). Not raced in Play yet.
- `tools/check_generated.sh` fails when `Config/LapTimes` or `Config/TyrePace` no longer match
  their generators (each generator, given the committed table, compares instead of printing).
- `tools/test_services.sh` runs new offline tests of the services that handle money and saves,
  each on the REAL source with a mocked Roblox (`tools/lib/svcload.luau`, tests in
  `tools/services/`): Robux receipts (idempotent, saved before acknowledging, the Season Fee),
  SaveStore session locks and rejoin handover, the plot lap validator, Purchases.buy and the New
  Season, the Grand Prix payout, PlayerData's save migration and the daily streak. No game code
  changed for them (test hooks are pasted onto the source by the tests).

## Music: rotating playlists (2026-11-24, branch qa/pass-1124)
- Owner hated the soundtrack (one lo-fi loop round the paddock, one race loop). Now two
  playlists in `Config/Sounds`, all Roblox-licensed library music (APM Music, one Monstercat),
  ids confirmed as audio with GetProductInfo: `MusicPaddock` (7 bright, bouncy pop / funk tracks)
  and `MusicRace` (6 driving rock / electro / dance tracks); names in comments there.
- `Controllers/Ambience`: each zone plays its playlist shuffled (`Util/Playlist`, a shuffle bag:
  every track once per pass, never the same track twice running), cross-fading track to track
  over 4 s as each ends. The zone cross-fade, settings.music and the driving duck are unchanged.
  A track not loaded after 12 s is skipped for the session. A zone that goes quiet pauses; back
  within 25 s it resumes, after longer (a whole race, say) it moves on to its next track.
- `tools/test_playlist.luau` checks the rotation and the configured lists.
- Not yet heard in Play (code not synced to Studio).

## Foot laps: a step-off buffer (2026-11-24, master)
- Owner: "if I step off while running even slightly it doesn't count the lap. Make it have a
  slight buffer." On foot round the Dirt Track a lap was void the moment the runner was 0.8 stud
  into a bend's infield or 3.5 studs off anywhere. Now that is "off the track", and the lap is
  void only when one step off lasts over 1 s, the steps off add up to over 3 s in a lap, or the
  runner goes past 3 studs into the infield / 8 studs anywhere (FootPace GRACE, GRACE_LAP,
  INSIDE_HARD, VOID_HARD). The clean-lap streak rule (1 stud) is unchanged. test_sprint checks it.

## Flying vehicles: Space gets out, helicopter climb, GP circuit (2026-11-24, master)
- Owner: "make jump or space get out of the helicopter and flying car"; "the flying car is also
  still rubber banding and glitching really bad".
- **Space / gamepad A** get out of the Aero-Formula and the Sky Shuttle, in the air too: the server
  sets the vehicle down on the ground under it first (`VehicleService` `setDownForExit`; refused
  over water or steep ground). The controls card has a SPACE GET OUT row. They lose the Space
  handbrake (gamepad X still works).
- **Helicopter glitch found**: above 80 studs its height readout cast a 1,500-stud Spherecast;
  Roblox refuses any over 1,024, so every step there errored and DriveController dropped all
  forces for that frame (the owner's last session logged "Attempt to shapecast with distance
  1500"). The Sky Shuttle fell, caught itself and climbed again. Now cast in pieces of 1,000
  (`CAST_MAX`). `tools/lib/rbxshim` refuses casts over 1,024 like Roblox, so test_heli fails on
  the old code.
- Owner, later: "the helocopter cannot fly upwards it keeps rubber banding down during climb".
  That is the cast above exactly: under 80 studs it climbs, over 80 every step failed and it
  dropped. test_heli now flies its altitude checks with the 1,024 limit enforced.
- **GP circuit** (owner: "fly over the GP circuit, but not drive on it"): flight over it at any
  height with no server keep-out (the old 60-stud lift was a snap, felt as rubber banding over the
  circuit), a 12-stud flight floor over it (`VehiclePhysics.floor`, set by DriveController), and
  landing, rotors off or getting out over it refused. A flyer on its wheels there gets flight on
  in place. Shop and catalog text no longer promise "land on any track". New checks: test_heli
  and test_physics (the floor holds a full descent / nose-down dive; the helicopter rises off its
  skids to it), test_roam (no move flying low over it, landing and exit refused, flight on in place).
- **Aero-Formula**: besides the circuit lift, no cause found offline. Its flight is smooth in the harness at 60 fps, 30 fps
  and with 1/15 s hitches (at most 0.16 rad/s wobble per frame, 1.3 studs of altitude bob),
  only the helicopter cast a probe over 1,024, the driver owns it (`keepOwner`), the wheel fold
  is client-side Motor6D.Transform only, and its 152 studs/s cruise is well under the 236 studs/s
  server limit. New output lines catch it next time: `[VehicleService] reset ...` (server: every
  reset with vehicle, mode, flying, speed, reason) and `[DriveController] gameplay paused ...`
  (client: streaming pauses with the vehicle and speed). If neither shows while it glitches, it
  is the frame rate (Studio Play has run at 15 fps here).

## After the play-test, 2026-11-23 (master)
- `TextChatService.ChatVersion` switched to TextChatService in Properties; place saved.
- **Chat in the top-right corner** (owner: centred on the right looked odd). RaceHud drops the
  next-race pill, QUIT RACE and the podium toast below the open chat window on desktop screens.
- **Flight controls card** left of the tacho for the Aero-Formula and the Sky Shuttle: the keys
  that fly / land, climb, dive or descend, pitch, and start or stop the rotors, by mode and by
  device (gamepad button pictures; hidden on touch). `DriveController.canFly()` added.
- Not yet seen in Play: both (code synced only once Play stops).

## Play-test list, 2026-11-23 (branch playtest/1123, merged to master)
1. **Bike rims/fenders broken** (the Rusty Roadster with the basket): BodyKit `bar()` built its
   CFrame from a left-handed matrix; mirrored parts render on the server but scramble when they
   replicate to a client. Right-handed now; every vehicle has 0 mirrored parts.
2. **Road link to the track** joined just past the start/finish line (X 2..13, the race runs +X
   from X 0), so the first lap was wasted. `Land.trackLink` is now X -26..-15, west of the spawn:
   cars join 15 to 26 studs before the line heading +X at every tier (onto the pit lane from the
   National Circuit). The bike rack moved west to X -33 / -44 (`GarageSlots.STANDS_FRONT/CLUB`),
   the west paddock light pole to X -52, the pit crews to the east boxes (X 17, 51); the
   Formula 3's bay now faces the link on Drive out. test_progress checks the link ends before the
   line.
3. **Formula Junior** is now the **Cigar Classic**: a sixties single-seater (cigar body, exposed
   driver, round mirrors, roll hoop, three-pane wrap-round windscreen, intake stacks, swept
   exhausts, wishbones, skinny tyres on chrome 24-spoke wire wheels with knock-off spinners, no
   wings; BodyKit `classic`). Physics `clA` 5.6 -> 3.4 (no wings).
4. **Lap records not saved**: Services/Laps clocks laps on its 10 Hz tick and compared raw floats,
   so a lap a fraction of a millisecond quicker showed TRACK RECORD while the shown and saved best
   stayed the same. `Util/LapRecord` judges, stores and sends laps in the whole milliseconds the
   HUD shows; `tools/test_lap_record.luau` reproduces the old phantom records and checks the HUD
   and save agree. (In Studio the unpublished place runs without saves anyway: "[SaveStore] place
   is not published", so nothing persists between Play sessions there.)
5. **Paddock fence**: 9 studs to the rail (was 7) and an invisible FootBarrier wall to the post
   tops on every run (the fence parts are car barriers, which characters walk through). Builder
   signature bumped (Fence v2).
6. **F3 vs F2**: F3 has a high nose with a dark cone, small rounded sidepods, a one-flap front wing
   and a single low rear wing on dark endplates, no shark fin; F2 a droop nose, three-flap front
   wing, dark sidepods with accent lips, accent shark fin and endplates, beam wing. Physics:
   F3 mu 1.52 / clA 4.5, F2 1.62 / 4.3 (LapTimes regenerated; GP ideal F4 69.2 s, F3 62.3, F2
   58.7; test_physics passes).
7. **Grand Prix fences**: every catch fence (walls, armco, tyre walls, the pit wall) has an
   invisible FootBarrier wall from the ground to its rail; cars still stop at the barrier
   colliders.
8. **Grid**: `Races.gridSlots` gives every entrant a random box; the AI fill the rest front to back
   (`tools/test_grid.luau`).
9. **End of the Grand Prix**: results show 10 s (`RESULTS_SECONDS`, was 14), then every entrant is
   sent home: in their race car, on foot at the circuit or the pits, and every classified driver on
   foot anywhere away from their plot.
10. **Buy pads on the wrong floor**: `Land.buildingHome`: Floor 2's pad stays in the hall's pocket;
    the Glass Facade's and each next storey's stand in the top storey's lobby (X 42, Z -190),
    the Hospitality Suite's and Helipad's beside it (X 53, Z -190), so each is on the floor
    directly under what it builds. test_facility checks each stands on a real floor at the top
    storey, clear of anything that collides; test_progress compares pads per floor.
11. **Sky Shuttle** costs $100B (was $999T); test_heli updated.
12. **Chat over the HUD**: the place still runs the legacy chat (ChatVersion cannot be set by
    MCP), so the client also moves the legacy chat window to the right edge, centred, and keeps it
    there; the TextChatService window is set right/centre too.

Checks: selene 0/0; every `tools/*.luau` test, bundled test_facility and test_wrap,
test_roam -a, test_island_build -a, check_tracks, check_circuit, check_island and the sim pass.
Studio (Edit mode, preview plots): the link at the Kart Circuit (gravel strip west of the spawn
to the straight) and at the top tier (onto the pit lane in front of the Formula 3's bay, crews on
the east boxes), the rack west of it, the 9-stud fence (foot walls meet the door pillars), pad
markers on floor 3's lobby. The cars were reviewed from all sides before (zscan: Cigar Classic,
F3, F2, Rusty Roadster 0 pairs).

Follow-ups:
- Not seen in Play: the bike on a client (the mirrored-matrix cause is removed), the chat at
  phone and laptop sizes, the end-of-race teleport and a random grid box in a live race.
- `Config/TyrePace` was stale for every vehicle: regenerated 2026-11-24 (see the top).
- The Carbon Sprint's chainring touches a bar at 0.004 (at the z-fight scanner's threshold).

## Pad cards hide behind walls; ghosts only for the next buys (2026-11-22, synced and saved)
- Owner, on the Kart Circuit at the workshop stage: the workshop pads' cards ($18K Team Emblem,
  $1K Reserve Driver) showed through the open garage fronts, half cut by the bay pillars; and
  the empty bays looked messy (a ghost and a glowing pad in every one).
- PadFX: every pad card now hides while a solid part stands between the camera and it (the
  show-whole kart cards keep their own rule): a 5 x 3 ray grid (LabelSight.decide's new grid
  arguments), at most 6 cards per 0.05 s, only cards in reach and on screen, least recently
  checked first; vehicles never hide a card. test_label_sight covers the coarser grid.
- Garage: a ghost only for a vehicle the owner can buy next (Progress.available). BuyPads: a
  locked vehicle's pad is a plain grey disc (rim height, no neon, no price painted); its card
  still shows within 22 studs and the bay name boards stay.
- DevHook `upto <price>` owns every season-1 item up to a price (a mid-game plot for reviews).
- Studio review (Play, plot claimed, `upto 10000`: Kart Circuit, workshop): from the paddock
  the workshop cards hide; inside the workshop they show (the emblem's hides only under the side
  menu, the old rule); the Shifter Kart bay has its ghost, red pad and card, the locked bays
  only grey discs (Formula Junior's card up close). No script errors.

## Smaller pad cards (2026-11-22, synced to Studio and saved)
- Owner: "icons are too big" (screenshot at the Dirt Track start); asked which, they chose the pad
  cards (the side menu and the pad discs are unchanged).
- BuyPads cards reflowed, not scaled: every line 14 px, the price 16 px on a 20 px pill, a
  vehicle's VEHICLE tag moved beside the price (one row fewer), outlines 2 px, and each card only
  as wide as its words (TextService on the server, 90 to 140 px of text; long names and needs
  wrap). Measured in Play: Rusty Roadster 204 x 106 -> 136 x 69, Running Shoes 160 x 72 -> 118 x
  53, locked vehicles about 140 x 101 (was 204 x 142), Robux pads 162 x 84 -> 108..144 x 75. The
  Garage showcase card on a locked Robux car uses the same compact layout. PadFX unchanged (it
  still shrinks far cards; up close they draw at full size, so text stays 14 px).
- Studio review (Play, plot claimed): the start (Rusty Roadster, Running Shoes), the locked kart
  cards in the bays and the Robux corner; crisp, no clipping, no script errors.
- Checks: selene 0/0; test_progress, test_label_sight, check_tracks and the other tests pass.

## Play-test list, 2026-11-22 (five parallel branches + the helicopter, merged, synced to Studio and saved)
Owner's play-test list, done on branches playtest/{economy,driving,tracks,layout,buildings,heli}, each
reviewed adversarially and fixed, then merged (merge fixes in d44bc69, 9587ab1).
- Money and HUD: the +$x/s under the cash is now the AI drivers' real rate (Progress.aiRate,
  `passiveRate`) and hidden until one is hired (it used to show a theoretical lapping rate). A new lap
  record is a small strip (2.4 s, quiet chime, two small fireworks). Plot lap records are per track
  (`bestLaps[trackId]` + `bestLapCars`; save v4 merges the old per-car keys). The vault is gone: AI
  laps and offline pay go straight into cash (save v4 pays any vault balance once). Upgrade pads show
  "+$x PER LAP"; the Team Office has a LAP CASH card. Bonus values unchanged (sim: maxed 4.18 h).
- Driving: E gets out of every car (parked like a bike; touch GET OUT; not in a race before the flag;
  in flight E/Q still climb/dive). Bikes turn about 9% tighter. Every vehicle has its own engine
  voice (Vehicle/EngineVoice: karts a buzzy single / two-stroke). Sprint flicker: the cornering cap
  fought WalkSpeed writes; the cap is now one attribute and Shift sprints steadily (test_sprint).
- Track edges: every plot tier and the Grand Prix meet the grass flush or over verges (no step over
  0.06, no slope over 9.5 degrees, pit lane's paddock edge included; Build/TrackEdge, CircuitEdge;
  check_tracks / check_circuit sample every edge).
- Paddock: Robux pads and the Robux cars in one corner by the Aero-Formula plinth; a shoe cart with
  the Running Shoes pad by the start; the bike rack by the start; a paddock road from the gate along
  every garage mouth with a link onto the track or pit lane ("Drive out" from a bay); every car has its
  pad in its own bay from the start with a see-through ghost and a VEHICLE card (top speed, what it
  needs); locked cards show within 22 studs only (Studio review: they made a wall from the spawn).
- HQ: every stair rebuilt (8 wide, 10 headroom, landings, camera-safe soffits; test_facility), every
  structural part collides, every floor furnished (reception, desks, sofas, trophy cabinet, warm
  lights; indoor haze thinned), helipad with H, edge lights and a HelicopterSpot.
- Sky Shuttle helicopter (`v_Helicopter`, $999,999,999,999,999 cash, requires the helipad, kept out of
  laps, races, AI, sims and plot completion): procedural body, rotor flight model (VehiclePhysics
  heliStep; test_heli), own voice, parks on the helipad. Keys: F rotors on/off, E/Q climb/descend,
  W/S pitch, A/D turn, E out once landed with rotors off.
- Studio review (Play, plot claimed, grant): starter paddock (shoe cart, bays, ghosts, cards, bike
  rack, Robux corner), HQ office floor, stairs with the default camera, helipad and the parked
  helicopter (two angles); no script errors.
- Not seen yet: actually flying the helicopter, engine voices by ear, E exit in a car, driving off and
  back onto a track, the paddock road link ramp, pads at tiers 1-3.
- Checks: selene 0/0; every tools/test_* and check_*, test_roam, test_island_build, test_wrap,
  test_facility and sim pass.

## Smoother driving at speed: hitch-safe suspension (2026-11-20, verified in Studio)
- Owner: "less rubber bandy, it glitches when I drive fast"; what they see is the picture
  stuttering, not the car jumping back.
- Measured in Studio Play (Plot, Roam over the West car bridge, a Grand Prix lap): the client
  always owns its car (ReceiveAge 0), streaming never pauses gameplay, the server never moves or
  re-owns the car, the safety net never fires, and the physics clock matches wall time. So it is
  not network rubber banding. The owner's own drive ran 54.6 fps mean with 182 of 5,499 frames
  over 25 ms (worst 246 ms); a long frame advances physics by at most 1/15 s.
- Cause: on those long frames the suspension stability cap (`STAB_K`) scaled the whole spring,
  so at speed, where downforce holds the springs well compressed, the car lost its support for a
  few frames, sank and bounced: the jolt on top of each stutter.
- Fix (`VehiclePhysics`): the cap now applies only to the spring's swing about a slowly tracked
  compression (`XREF_TAU` 0.25 s); the static part uses the cap of a slowly tracked frame time
  (`DT_SLOW_TAU` 1 s). Steady frame rates behave exactly as before; a lasting low frame rate is
  still capped. New `test_physics` check: four 1/15 s frames at 75 % of top speed.
- Studio A/B (GP-1 at 146 studs/s on the promenade road, four 70 ms frames injected): old code
  bounced at 2.48 studs/s and rocked 0.56 rad/s; new code 0.77 and 0.05. The owner's later
  drive held a steady 60 fps ("Smooth this time"), so the stutter itself varies with Studio load.
- Left: the long frames themselves come from rendering (Heartbeat scripts 1-2 ms); this Mac was
  swapping hard during the session (7.2 of 8 GB swap used, disk 96% full), a likely source; if stutter
  remains on weaker machines, profile render cost along the promenade (IslandFar tile rebuilds).
  Logger for future checks: `tools/dev/drive_log.luau`.

## Tier 0 is a 300-stud dirt oval; frictionless car barriers (2026-11-20, reviewed in Studio)
- Owner: the first track was too long; since you start out running and biking it should be an
  oval like an Olympic running track that "gets funkier as they progress"; "make sure that the cars
  can actually do it"; the tyre barriers' hit boxes were too big: "when I touch it slowly it
  spins me out". Owner's picks: about 300 studs, a janky dirt oval (worn dirt, chalk lane lines
  half rubbed out, tyre and hay markers, start line by the spawn).
- `Config/Tracks` tier 0: id `DirtOval` (fresh best laps), 300 studs, two 56-stud straights and
  two r30 semicircles, start at X 0 on z -125 as before (spawn and plaza unchanged); lapBase 62
  (`tools/sim.luau` milestones within about 15 s of before: Rusty 2:20, Carbon 6:08, Kart Circuit
  12:12). r30 lets the Hypercar and Aero-Formula pass cars lap it at full pace (6-DOF). LapTimes
  regenerated.
- Kart ladder: on a short oval the bikes' launches beat the Rental Kart, so the bikes' lateral
  grip was trimmed (Rusty mu 1.85 -> 1.62, Carbon 1.8 -> 1.66; longitudinal peaks kept by
  `longGrip`). 6-DOF tier-0 laps: Rental Kart 9.15 s, Carbon 9.35, Rusty 9.63; best sprint 10.74.
  The R29 dirt-bend floor in test_physics went from 33 to 30 studs/s.
- Yard re-sited for the oval (`Config/Land`): sign, announcer, puddle, marshal posts, two junk
  piles, all seven Dirt Track Yard Lights poles, the Clear the Junk and cones/hay pad homes.
  New check in `tools/test_progress.luau`: every prop, junk pile, pole and pad home is clear of
  the lap. Dead-grass infield box re-centred. New dressing: chalk lane lines (`chalkLines`).
- Barriers: every CarBarrier is frictionless and dead (`Geometry.carBarrier`, used by
  Geometry.part's props and by Base and Bridges). The tier-0 tyre markers' per-stack square boxes
  became one smooth chord strip per run, its face 0.15 behind the rubber. Cones never collide.
  Armco-to-tyre wedge 4 -> 8 studs. Layer signatures bumped (TrackLayers tier-0 layers, Cones
  and Barriers on every tier, YardLights v3, tier-0 Trackside items).
- Studio review (plot 2 preview, every stage): the marker strip faces sit 0.76-0.94 studs past
  the dirt edge, behind the tyre fronts; all 238 CarBarrier parts frictionless; no solid cone.
  Fixes from it: the Folding Chairs and sponsor sign built nothing on the oval (no structure spot
  fit 6-8 studs off its short straights), so on tier 0 they ask for 16 (`Builder` `TIER0_GAP`;
  spots on all 6 plots); the chalk read like road paint, so it is sparser, faded into the dirt
  and partly see-through; the east lap pole moved to X 86. Chairs face the main straight, the
  sign and announcer face the oval, no floating or clipping seen.
- Checks: selene 0/0; test_physics (all pass), test_progress, check_tracks, check_circuit,
  test_touch_look, test_label_sight, test_roam, sim pass.
- Not done / open:
  - A slow drive along the markers and a tyre wall (the owner's feel check; Studio was not
    driven by script).
  - The pass cars (Hypercar, Aero-Formula) cannot make the Kart Circuit's r12-r18 hairpins
    (6-DOF: lost the track even with them opened to r24; r28 doesn't fit the layout). Owner's
    pick: keep them off it. `Vehicles.offTracks = { 1 }` and `Vehicles.allowedOn` (VehicleService
    canUse, Tablet garage); while the plot is at the Kart Circuit they show "Too big for the Kart
    Circuit" and a car out on the plot or island goes away as with any track gate. New checks in
    test_physics (every allowed car laps tiers 0 and 1) and test_progress.
  - Not touched (another session owns them): DriveController's wheel casts drop CarBarrier hits
    (a wheel next to a wall loses ground for a step), and below 4 m/s nothing damps a yaw kick.

## Breakable props: benches splinter, lamp posts topple, hedges flatten (2026-11-20, reviewed in Studio)
- Owner: "if you crash into something like a bench... you break the bench... if you lamp post hit
  it should fall, bushes should fall etc." Owner's picks: benches and cafe sets, lamp posts,
  hedges and bushes, and paddock props break; slowdown by the prop's weight; debris 30 s, prop back
  after 3 min; everyone sees it. DESIGN "Breakable props" (under World) has the table and rules.
- New: `Config/Breakables` (kinds, weights, timings, the server's pure checks), `Build/Breakable`
  (wrap helper: Atomic model, tag, Stay / Pole / Linked), `Services/Breakables` (HitProp remote,
  checks, respawn), `Controllers/Breakables` (hit test against the streamed-in props, local debris,
  hide and restore), collision group `Debris`; DayNight keeps a smashed lamp dark.
- Builders: WorldHub lamps, benches, cafe sets and hedges (now 6-stud sections); island Roads lamps;
  Landmarks benches, lamp posts and the wild shrubs; plot cones, empty chairs and crates, the cool
  box, junk piles, marshal posts and Yard Lights poles (with their bulb strings). Trees, palms,
  rocks, rails, barriers, tyre stacks, hay, food trucks, seated fans' chairs and both circuits stay
  solid. The Dirt Track racing line is untouched.
- Checks: selene 0/0; test_breakables (new, 35 checks), test_physics, test_progress, check_tracks,
  check_circuit, test_touch_look, test_roam, test_label_sight, check_island, test_island_build and
  measure_island pass (`island_cal` gate hub counts refit: West 3629, East 3303, from the hedge
  sections).
- Studio review (Play, kart driven by script on the owner's go): promenade hedge (flattened mat,
  leaves), promenade lamp (31.0 -> 26.3 studs/s, pole and banner on the sidewalk, base and stub
  stand, light out), promenade benches (31.3 -> 29.8, planks and legs scattered, three in a row),
  cafe set (table, stools, parasol), island gate-plaza lamp, wild shrub, plot yard pole (pole down,
  sandbags stand, bulb string drops), plot chairs (two empties knocked flat, seated fans' chairs
  stay solid), Plot 6 junk pile. All server-confirmed; a broken shrub stood again after 3 min.
  No script errors.
- Fixes from the review: the server compared the claimed speed with its own view of the car, which
  still read 0 when a launched car hit a lamp 0.3 s later, so real hits were refused; the claim is
  now held to the car's speed-guard cap. A flattened shrub read as a tall green puck: now a thin,
  darker mat with clumps and leaf scraps around it.
- Not seen in Studio: cones (only on a plot that bought cones without kerbs) and crates (only when a
  stand's roll gives one); they use the Scatter and Splinter code the chairs, junk and benches
  showed. The last shrub look was checked with the same shapes built in Play, not a fresh sync:
  the working tree held another session's uncommitted oval work. Studio's Edit place is not synced
  to this commit.

## Aero-Formula: wheels turn into ducted-fan rotors (2026-11-20, reviewed in Studio)
- Owner: the flying car "doesn't even work"; it should be a car/plane hybrid that drives as a car
  and whose wheels flip sideways into propellers. Checked in Studio Play first: flight works (F on,
  E climbs, W flies, A turns, F lands); the owner confirmed the complaint was the look ("the
  wheels don't change"). No flight code changed. Owner picks: ducted fan, swing out and up,
  manual climb.
- `BodyKit` gives each Aero-Formula wheel hidden fan parts (duct, hub, five blades);
  `VehicleFX` swings the wheels flat on a hinge at the inner top edge over 0.8 s from the
  model's `Flying` attribute, swaps the tyre for the fan past 0.6, spins the rotors, and shows a
  local arm and spindle under each rotor. DESIGN "Aero-Formula transform".
- Studio review (Play, my two scripts only on top of the synced code): wheels down, mid-swing,
  folded from the front, side, top and below, and landed. No console errors. Not saved to the
  place (the other session owns the saves); the next sync carries it.
- Checks: selene 0/0, test_physics, test_progress, check_tracks, check_circuit, test_touch_look,
  test_roam pass.

## One connected world: drive out of the paddock onto the island, no ROAM button (2026-11-20, offline)
- Owner: "I want to be able to get in my car on the paddock drive out of the area I own and drive
  forever it shouldn't be a button for free roam the map should just connect". Design agreed with
  the owner (notes: side-session-notes `seamless-world-design.md`); DESIGN "Free roam" rewritten.
- `VehicleService`: a Plot car turns into a Roam car by itself when it leaves its owner's plot box
  (and back when it comes home), keeping its speed, driver and network owner; no gate bays, no
  `RoamVehicle` remote, no `UI/Roam`. Calling a car off your plot builds it on the nearest road
  within 200 (paddock roads included). Ground cars on the circuit zone go to the promenade road;
  the channel beside a car bridge resets onto the bridge. While free roam is shut (island
  forming, failed build, Grand Prix) a ground car is sent back to its track with the reason.
- Flight: one 1,200 ceiling everywhere (own plot included) while roam is open; 420 otherwise.
  `DriveController` checks it at 10 Hz; hub resets go to the paddock road's right-hand lane.
- World: `WorldHub` promenades now carry a two-lane road (|z| 393..421, `World.PaddockRoad`) with
  lines and zebra crossings; palms and food trucks moved to the quay strips; the lobby pad onto
  the viewing terrace (z -365). `Roads` builds four **car bridges** (`Island.CarBridges`) from the
  promenade ends to the gate plazas, opens the plaza rail at their mouths and paints the lane on
  to the Bayshore; the gate sign reads "The island roads start here".
- Paddock: the **Owner Door** is a purchase now (Facility, $400). Before it a rusty open gate
  (`Base.rustyGate`), open to everyone; after, visitors' cars follow Locked / Friends / Open.
  Saves that own anything get it free (PlayerData version 3). A `Driveway` layer
  (`Land.driveway`) runs from the gate to the apron; the factory now needs the West Lot (the
  tyre store closes the eastern route). The Dirt Track's broken picket fence moved off it.
- Checks: selene 0/0; test_roam rewritten (220 checks, 0 failures); test_progress, check_tracks,
  check_circuit, test_physics, test_touch_look, test_label_sight, test_island_build, sim pass.
  measure_island passes with the new counts (65,281 parts, cap 75,000; `island_cal` refit:
  plazas 1.242, car bridges 52 parts each), and check_island models the car bridges.
- Studio review (2026-11-20, on the owner's go): the promenade road, crossings, terrace pad,
  quay strips (palms, food trucks, cafe tables) and the Owner Door are clean; the driveway reaches
  the apron at the camp, workshop and factory stages, clear of props. In Play the island built in
  9.8 s with no errors; the car bridges join the promenade road and the plaza flush, with the lane
  paint carried across. Drive test: an F4 drove out of plot 1's gate (Plot to Roam at the road, no
  reset), then down the promenade road, over the West car bridge (deck 0.3 to 5.0) and the plaza
  onto the Bayshore at 91 studs/s with no reset. A car called by the bridge was built on its
  right-hand lane. Fix from the review: the rusty gate's leaf swung out over the sidewalk; it now
  lies open inside the yard. Synced and saved.
- Proposed separately (running): the flying car as a drive/fly hybrid (wheels turn into rotors).

## Super grip, rubber banding, small QUIT RACE, calmer menu (2026-11-19, offline; Play was running)
- Owner: "skidding too much still... just make it super grippy, no skidding unless I press the
  handbrake"; "camera glitching, rubber banding when I drive fast"; QUIT RACE top right and
  smaller; tycoon buttons too big and the Robux too in your face.
- Grip (DESIGN "Assisted grip"): Full and Standard cars get 1.3x lateral tyre force, capped under
  the rollover limit (karts keep real tyres: 1.3x tipped them). The lock now clamps instead of
  scaling (a part-way stick steered less than asked) and holds the front at 0.85 of peak slip;
  TC holds the driven tyres' combined slip under 0.85 (the inside rear spun up). Held full lock
  flat out: skid 0.00 on GP-1/F4/Hypercar, GP-1 2.0-3.3 g, Champion up to 4.2 g. Handbrake still
  slides. New test: no skid at held lock. Lap times regenerated (formula cars about 9 % faster);
  `tools/sim` plot maxed 4.47 h to 4.21 h (not retuned).
- Rubber banding: in Studio Play the client ran at 15 fps (67 ms frames, 120k instances, 6 GB;
  Studio may have been in the background) and streaming was MinimumRadiusPause, which pauses a
  car at the edge of the loaded area. Now PauseOutsideLoadedArea (default.project.json and
  `tools/dev/bake_island.luau`; set it on the saved place too) plus server `streamAhead` for fast
  cars. Not confirmed in Play: a pause logger (`_G.pauseLog`) was put on the client but no drive
  happened while it ran.
- QUIT RACE: 140 x 32, top right under the next-race pill, CONFIRM QUIT on the first tap.
- Menu (`UI/TopBar`): 44 px buttons (were 56), free buttons first, no pulse or shine on the Robux
  buttons, Starter Pack popup after 10 minutes (was 90 s), no pulsing buy buttons in Offers.
- Split off: the tycoon buildings (interiors, stairs, real cars on the lifts, a fixed garage bay
  or bike stand per vehicle) run in their own session (see below).
- Synced to Studio (7 scripts changed), StreamingIntegrityMode set to PauseOutsideLoadedArea on the place, saved. Next: the owner drives (new grip, no rubber banding); `_G.pauseLog` on the client shows any gameplay pauses.

## Tycoon buildings: fixed garage bays, real interiors, stairs (2026-11-19, reviewed in Studio 2026-11-20, saved)
- Owner: "nothing inside the buildings and no stairs. Make the lifts have real cars and make
  garages and bike stands for every car that stays in the same place even as you upgrade."
- `Config/GarageSlots`: one fixed spot per vehicle at every stage (ten bays in a garage row
  along the track side, two bike stands, the Aero-Formula's plinth); `Land.vehicleHome` puts each
  vehicle's buy pad in its own spot. `Services/Garage` parks each vehicle in its spot (overflow
  row if the built plot can't take it); both Robux cars stand locked in their spots with their
  own cards and pass prompts.
- `Build/Facility`: GarageRow layer (container and carports at the camp, scissor lifts in the
  workshop and lean-tos, pit garages in the factory, a lift only with its car), BikeStands,
  AeroPlinth. Workshop rebuilt over the middle four bays with a back room and a mezzanine office
  up a stair; factory hall with all ten garages and furnishings; real upper floors (Design
  Office, Trophy Hall, Esports Lounge) up a stair core to the roof; tyre store; walk-in sim room
  and museum; helipad moved clear of the stair bulkhead.
- Offline checks pass (selene 0/0, test_progress, test_physics, check_tracks, check_circuit,
  test_touch_look, test_label_sight).
- Studio review (2026-11-20): every stage previewed in Edit from all angles with zscan2, then in
  Play with everything granted. Every vehicle stands in its fixed spot (karts and cars on their
  lifts, bikes on their stands, both Robux cars locked with their cards); the walk test climbs
  hall, floor 1, floor 2 and the roof bulkhead. Fixes from the review:
  - lift and pallet decks 11 x 20 (`GarageSlots.DECK_W/L`): the unscaled Hypercar (10.1 x 19) was
    too long for an 18 deck and never showed; its bay kit moved clear
  - the factory's toolbox and tyres moved east of the garage row (X 74, Z -166.5, keep-out in
    `Land`), off the Hypercar's bay mouth and the Robux pads
  - the LED ribbon is four edge strips per storey (non-collidable): its full plate was a solid
    lid across the stairwell between floors 1 and 2
  - a glass rail on the roof across the well's front band (no flight leaves it there)
  - a white hall ceiling (the fascia's team colour showed from inside); fascia, bay lines, tool
    chests, carport tyres, lift control posts and mezzanine tyres fixed for z-fighting and
    clipping; workshop partitions stop 0.05 short of the tie beams; container in plain Metal
  - the locked showcase card sits as high as an owned car's name card (it clipped into the hall
    ceiling over the Hypercar's lift); `Garage` warns when a locked showcase doesn't fit
  - Known and left: buried coplanar faces (workshop Stripe and Sign, older than this work), tyre
    rims 0.02 into the floor. Museum plinths are still empty.

## Steering wobble fixed, QUIT RACE (2026-11-19, synced to Studio and saved)
- Owner: "impossible to drive still, there's negative handling". Cause: Standard's grip-limited
  lock was fed from the tyres' lagged slip, so with W and full lock at speed the lock collapsed
  to 2 degrees and came back, over and over (F1 at 190 km/h: yaw rate swinging 0.84 to 0.15 rad/s).
  Now the lock points the front tyres a slip allowance past the front axle's actual direction of
  travel (no lag), plus Standard stability control that damps only oversteer (not karts), and
  friction-circle traction control on Full and Standard. Slack refitted (1.35 to 2.1). F1 front
  tyres now hold their peak through a held bend; the car straightens cleanly on release.
  New check in `test_physics` (flat-out held lock, yaw steadiness at least 70 %: old 37 %); all
  physics tests pass, lap-time tables unchanged.
- QUIT RACE: a red button under the lap panel on the grid and in the race (tap twice); the server
  (`LeaveRace`) retires you, removes the race car and sends you home.
- Synced (5 scripts changed) and saved; the Edit datamodel reads the new slack (GP-1 1.51,
  Champion 1.35, F4 1.83, Rental Kart 2.07). Next: the owner drives it. Not checked in Play: the
  button's look, the pit gauge sitting under it, and the new steering on the keyboard.

## Studio pass of the merge (2026-11-19, the owner said go)
- Baked `Island.VERSION` 6 in Edit (11,751 chunks in 42 s); `_G.islandBake.verify()` clean (surface
  worst 0.016, dry hub, quays and water on WATER_Y, no terrain under road slabs). Saved with no World,
  Island or DevClock. In Play the island built 65,037 parts in 9.1 s with a clean console.
- Seen in Play (screenshots, Studio at quality 10): the Ember Basin fields now show; the crater lava
  stops 150-170 either side of the causeway, matching the reset; a Frostcrown hairpin by day and at
  night (dark, road and markings readable); the stadium at night (floodlights carry it).
- Found and fixed: at high quality a silhouette truss girder (hundreds of studs long, hidden by its
  centre distance) showed as a solid red plate beside the real lattice. IslandFX now hides truss
  girders by their nearest point, and Bridges builds them in pieces of at most 300 studs so a far span
  keeps its stand-in (Silhouettes 885, Persistent 885 of 900; `island_cal` refitted). Re-shot: lattice
  clean, no plate.
- Live check: the client loads the new grip (F1 slack 1.01, rearBias 0.08) and tyre values. Not done:
  a keyboard drive (left for the owner), Automatic-quality shots, sentinel_57's wing walls, P13 (the
  far mesh's straight edge still shows over the sea at the horizon).
- Low, noticed: the Sand crop in farm fields reads as pale snow-white patches from the air.

## Roads merged, driving grip, island follow-ups, darker nights (2026-11-19, offline only)
- **Merged** `island-roads` into master (`23f8b7e`, after `d4b7fdf` brought master's last two garage
  and podium commits in). The worktree `~/Documents/pt-island-roads` is removed; the branch is kept.
  The roads are `Island.VERSION` 6 (64,981 parts), so **the place needs a new terrain bake**.
  Re-verified offline first: `selene` 0/0, the five luau checks, `test_label_sight`, `check_island`
  (design warnings only), `test_roam` 221 and `test_island_build` 47 with 0 failures, `measure_island`
  matching the calibration.
- **Driving** (`e2582c6`, the owner: an F1 car should take corners hard, a worse car may skid a little;
  the traction went down too fast). Standard gets a grip-limited steering lock that counts downforce
  and eases off while the front washes out or the rear steps out; Full's cap and stability assist count
  downforce too; open-wheelers get 8 % more rear lateral grip and karts 20 %. Held full lock in
  Standard: GP-1 1.8-2.4 g from 90 to 190 km/h (was 0.9-1.6 g sliding wide), Champion 2.1-3.3 g, karts
  slide but no longer spin (`test_physics` checks it). Tyre wear is 0.4 of the old rate (about
  10-13 % a lap), grip floor 60 %, stops called only in the 4-lap Feature. Detail: DESIGN.md
  "Grip-limited lock" and "Tyres and traction". Not driven on a keyboard yet.
- **Island follow-ups**: Ember Basin farm fields moved onto flat land at (1,100, -3,780), radius 480,
  so they now appear (bare-crop share in the circle 0.27 to 0.55); the lava reset stops where the lava
  surface does (about radius 195, was 221; `check_island` checks the shelf at 200 and 210); the bridge
  silhouette's solid truss girders show only past 560 at Automatic quality and past the streamed radius
  at manual quality 8 and up, so no plate shows through the real lattice. `island_cal` refitted
  (dressing moved with the fields).
- **Darker nights** (owner's call, island P15): `DayNight` NIGHT_LOOK outdoor (84, 92, 128), moon 1.1,
  darker ambient and atmosphere, exposure unchanged so lamps are as bright; aim about 20 % of noon
  unlit. Not seen in Studio.
- **Not done**: the Studio bake of version 6 and a screenshot review (owner said "not now" for Studio);
  sentinel_57's wing-wall step (R4) and island lows P13-P23 need eyes in Studio; the CLAUDE.md km/h
  note (units like km/h are allowed, owner's call) was not written: that edit was blocked by a
  permission check.
- The older lists below predate this: the Chicane lockups were fixed on master in `0e954bb`; the
  `island-roads` call is settled (merged); stadium P7 (km/h) is settled (allowed).

## Winding mountain roads (2026-11-19): repair round 3 done, checked offline, ready to merge
Branch `island-roads` (worktree `~/Documents/pt-island-roads`), `Island.VERSION` and
`IslandRoads.VERSION` 6 (master is 5). Design: DESIGN.md "Roads"; build reference:
`docs/specs/island.md` section 3.
- **What it is.** The six mountain roads are hand-designed curved traverses with 8 hairpins in all
  (Frostcrown Road r 47.7, 41.5 and 43.7; Windward Ladder r 42.8, 42.6, 42.8, 42.7 and 45.0), widened
  to 36 with 24-stud tapers, hairpin cores designed at 4.5 % (they hold 4.6 to 4.7; the check allows
  5), every other mountain curve radius 60 or more. 16 roads, 101 km paved (101,047 studs) plus the
  Lava Track. Frostcrown Road 11,390 (West Gate tee on Bayshore Road West at s 3,845 to the summit pad;
  Frostcrown East Face Viaduct s 7,792..9,264 and Frostcrown Summit Viaduct s 9,800..10,224), Harebell
  Pass Road 3,775 (Frostcrown Road s 5,106 to the Coast Road s 1,900), Windward Ladder 8,464 (summit pad
  to the Sentinel Coast Road s 6,800), Anvil Road 3,630 (Bayshore Road East s 1,801 to the Coast Road
  s 17,580), Anvil Climb 3,263 (Anvil Road s 1,965 to Anvil Brink), Crater Road 10,691 (Ember Basin
  Road s 2,931 to the Coast Road s 8,173). The ten roads fitted from control points (the two bridges,
  Bayshore Road West and East, Ember Basin Road, the Sentinel Coast Road, the Coast Road, Brightwater
  Road, Sunrise Road and the Lava Track) are master's VERSION 5 fit, entry for entry. The switchback
  stack faces are gone except the FrostcrownTop terrace.
- **Merges.** `c305b12` merged master's bake 5 ground (`1840779`): a clean union, with the continuous
  ground, region materials, bridge and hub far views and high-air haze all kept (rechecked this
  round: outside the island road files the branch differs from master only by master's newest commit,
  and `IslandShape` only adds `designed` and `fillAt` and reshapes the cut cones past 120 out: the
  extra rise starts at 140 instead of 120 and grows faster), and
  the roads sitting on that ground (cuts, fills, cliffs, skirts, tees and crib walls all checked).
  `cf2b113` merged `ab0cea6` (STATUS) and `54fc952` merged `0e954bb` and `ef31116`. The merge after
  `1cda38a` brings in master's `2d0bf37` (garage tag, podium backdrop): it touches no island file, and
  the gate circles are unchanged by it (6,371 and 5,327, the hub's share 3,519 and 3,121), so no refit
  was needed for it.
- **Repair round 3** (this commit), the review of `1cda38a`:
  - [medium, G1] every turn arrow on the tee direction signs pointed the wrong way, and most boards
    stood on the driver's left (master had the same fault). The roads' lateral +1, (-tz, tx), is
    heading x Up, the right of a driver going +s (the tools call it the plan's left, with +z drawn
    up); `teeSigns` took it as the left. Now a through road's board stands on side `travel` and its
    turn arrow is 90 when the branch is on that side, else -90; a branch's board stands on side
    `travel` and the through road's +s end is a right turn when the through tangent points to the
    right of the branch's heading. Region signs ("Now entering") had the same fault: they now stand
    on the right too, with no fallback to the left (47 stand, one more than before; a fallback would
    add 9 and take the SurfaceGuis to 136 of 140). `measure_island` now checks every sign on the
    boards as built (reader heading -LookVector, right = heading x Up; the turn arrow against the side
    the branch leaves on, or the side the through road runs to each named end): 28 through-road and 11
    branch signs, 0 wrong arrows (on `1cda38a` it finds all 50 arrows wrong and 77 boards on the
    left); 4 direction signs stand on the left where the right has no clear spot (Ember Basin Road
    s 3,001 and the Sentinel Coast Road s 6,870 from the east, the Frostcrown Road s 5,036 going up,
    the Anvil Road s 30), and it fails more than 4. The check is in `measure_island`, not
    `test_island_build`, which runs stub builders and builds no signs.
  - [low, G2] the rail run on to a viaduct's abutment now turns in over its last 12 (`RAIL_TURN`),
    beam and CarBarrier together, from 4.5 beyond the kerb edge to the parapet's outer face (inner
    faces 0.02 outside it; the CarBarrier overlaps the parapet's own by 0.58), then runs 4 along the
    parapet as before. A probe driving every lateral offset from the parapet to 6 out past each
    railed viaduct end finds all 13 closed (all 14 open on `1cda38a`); the 14th, the Cinder Lands
    Viaduct's east end on the right, opens into the Lava Track's mouth.
  - [low, G7] pad edges the ground falls away from get the roads' rail by the roads' rule (`pad` in
    `Roads.luau`: beam, CarBarrier and posts round the outside corners, none across a mouth or where
    a landmarks rectangle holds the edge): the Frostcrown Summit's south and east edges with the
    corners into its west and north edges (261 studs; the ground falls 18 to 26 within 10 and 64 to
    139 at 40 to 100 out), and Anvil Brink's south west corner beside the lookout platform (22 studs).
  - [low, I5] README claimed `check_island` checks "rails over falls"; it only counts them in the
    part model. `measure_island` now checks a CarBarrier over every fall beside a road (every 8, both
    sides) or a pad edge (every 4) on the parts as built: 849 road stations and 56 pad-edge samples,
    0 uncovered (the 56 summit samples were uncovered on `1cda38a`). README says so. On the way it
    found hairline cracks in `IslandShape.height` (master's code): on the station line of a piece end
    beside a lifted span, a point that projects exactly onto it can be claimed by neither piece and
    gets the cones' ground (about 20 lower, under 0.01 wide). No terrain column centre lies in one
    (scanned within 160 of every lifted end), so the bake is unaffected; the checks sample as the
    builders do.
  - [low, G9] the Anvil Road's new tee on the Coast Road at s 17,580 stays on the 6.9 % climb (the
    joint is flush; moving it would move the Anvil Road): the spec says so beside the warning.
  - [low, I3] the Studio look list (spec section 11, item 6, and below) now has the ground beside the
    fitted roads that VERSION 6 moved: the ground, not the roads (they are VERSION 5's), moved beside
    the Coast Road's north side at s 6,976..7,896 (the old Crater South stack face, up to 41 higher
    40 out), Ember Basin Road's south side at s 2,480..3,376 (the old Crater North face, up to 37
    higher), the Sentinel Coast Road at s 6,080..6,856 (the new Windward Ladder tee, up to 44 lower 80
    out), Bayshore Road West at s 192..312 (the old Ladder tee, gone, up to 27 higher) and Bayshore
    Road East at s 1,760..1,840 (the Anvil Road tee); and the newer builder rules' extra parts on
    those Studio-checked roads (the Sentinel Coast Road's 356 more studs of rail, Brightwater Road's
    split strips).
  - [low, I1] master's `2d0bf37` is merged in (`97f93fd`), with STATUS saying so.
  - Comments: the lateral convention is spelled out where it misled (`Roads.luau` `at`, `column`).
  - Calibration refit: `pads` 1.810 (the pad rails), the road scales of Bayshore Road East, Ember
    Basin Road, the Frostcrown Road and the Sentinel Coast Road and the class scales a little (the
    rail turns), signs 284; DESIGN.md, `docs/specs/island.md` and README.md brought to this round.
  - Carried, no change (G10): the three VERSION 5 departures kept on the fitted roads, the Kestrel
    Gorge Arch's rail gaps, the GP-1's inner rear tyre at about 20.5 from the hairpin centre against
    the kerb's inner edge at 22.0 at r 41.5 (within lock), and the map previews, which still show the
    first build (they were rendered by a script that is not in the repo, and no image library is
    installed here).
- **Repair round 2** (`1cda38a`), the review of `83b55ff`:
  - [medium, R1] `83b55ff` had refitted the roads fitted from control points under the new rules
    (fill over the designed ground at the kerbs, the longer level and straight ends), which moved them
    off the fit baked and checked in Studio at VERSION 5, and did not say so. They are pinned back:
    `tools/island_fit.luau` fits them by VERSION 5's rules again (fill at the centreline over the
    island with no roads, VERSION 5's stubs), and its output is master's entry for every one of them.
    The new rules stay on the mountain alignments, which meet them by design. Figures back at master's
    (the `83b55ff` figure in brackets): Bayshore Road West's first point (-1785, 3150, r 600), 6,625
    long (6,624), 6.3 % (6.9), crest 1,600 (1,576), Paddock Bay Viaduct s 5,392..6,488 (5,832..6,480);
    Bayshore Road East 6,705 (6,706), fill 35 (32), Stormhorn Ridge Viaduct s 104..776 (a "Windward
    Strait Viaduct" s 104..648); Ember Basin Road fill 38 (11), Cinder Lands Viaduct s 136..1,104
    (136..896) and no Emberline Narrows Viaduct (s 6,080..6,472); Brightwater Road 3.4 % (3.9),
    smallest radius 1,593 (1,514), sag 1,780 (1,800); Sunrise Road 1,733 (1,734), 6.0 % (6.4), radius
    265 (249); the Lava Track's start at y 24.2 (14.4); viaducts 6,488 in all (6,096); 54 fast crests
    (56); the Frostcrown Road's tee on Bayshore Road West at s 3,845 (3,844). `check_island` fails the
    strict rules on the mountain roads only and reports what the VERSION 5 fits keep: 14 ends shorter
    than `Island.RoadEnds` (the shortest: Bayshore Road West's end level for 1.3, Brightwater Road's
    start level for 0 and straight for 8), Bayshore Road East's 0.02 rad heading jump at s 40, and an
    80-stud run of kerb fill over 40 over the designed ground on Bayshore Road West (s 348..428; the
    VERSION 5 measure, at the centre over the island with no roads, finds no run over 40 there).
    Deepest fill left: 38.2 at the centre of Ember Basin Road (s 6,428) on the fitted roads, 32.0 at a
    kerb of the Frostcrown Road (s 10,740) on the mountain roads. Their rows in `check_island`'s road
    table (length, grade, radii, cut, fill, heights) are the same as master's own `check_island` run;
    master's spec table had three stale cells (Sentinel Coast Road cut 43 and lowest point 9, Coast
    Road cut 25, Brightwater Road fill 24), which this spec does not copy.
  - [low, R3] a guard rail that stops 64 or less short of a viaduct's deck, with no tee mouth or pad
    between, now runs on to the abutment line and 4 along the parapet, its posts stopping at the line
    (`Roads.luau`: `ABUT_REACH`, `RAIL_OVERLAP`, `RailRun` p0..p1). Checked offline on the built
    parts at all 28 viaduct end sides: 13 railed approaches now meet the deck; the Cinder Lands
    Viaduct's east end on the right stops at the Lava Track's mouth (58 short, by design); the other
    14 have no rail because the ground 10 out falls less than 4 there (one sample of 4.2, 14 past the
    Sentinel Coast Viaduct's start). The Kestrel Gorge Arch (the bridges builder's) is not covered:
    the Coast Road's rails stop 8 short of its south end and 24 short of its north end, where the
    ground 10 out falls less than 4. The part model does not count the overlap; the road scales carry
    it.
  - [low, b] the made ridge on the Frostcrown Road's top hairpin (s 10,848..10,864, near (-3,713,
    2,898)) is reported, not softened: the cliff rule now also reports made ground that falls away
    steeper than 70 degrees within 40 of a verge. Four stretches, all on the Frostcrown Road: s 10,844
    on the left (-3,735, 2,881), where its cut bank rises about 28 to a ridge 30 out and the Windward
    Ladder's cut cone falls about 52 at 70 to 75 degrees beyond it toward that road's third hairpin
    243 below; s 9,324 and 9,348 on the left in hairpin 2 (-2,994, 3,569), a step about 5 high; s 11,380
    on the right beside the summit pad (-3,165, 2,974), about 28 high. All four are on the Studio look
    list; softening would change the VERSION 6 ground and need a refit, so it waits for the look.
  - Calibration refit (`tools/lib/island_cal.luau`) to the measured build, and the docs (DESIGN.md,
    `docs/specs/island.md`, README.md, this section) brought to these roads.
- **The repair of the second review** (`83b55ff`), as it stands after this round:
  - fill over 40 for 40 studs or more becomes a structure: on the mountain roads measured over the
    designed ground (natural ground with the faces graded in) at the centreline and both kerbs
    (`IslandShape.fillAt`), so the Frostcrown Road carries its fills on the East Face and Summit
    viaducts; on the fitted roads at the centreline over the island with no roads (VERSION 5).
  - a guard rail also stands where the ground beyond the verge falls more than 25 at 40 out or more
    than 80 at 100 out (`RoadBuild.railFalls`): 26,359 studs of rail, 6,275 of them on tight-curve and
    hairpin outsides (16,414 at the review).
  - joints in vertical curves use the inner kerb edge's vertical radius and stay under fold / twist
    across tee warps; `measure_island` fails a road over twice its class fold. Largest fold 0.047
    (Frostcrown Road, hairpin 2); 941 of 32,207 edges over their class fold.
  - Harebell Pass Road is level from its tee round the pass bend to s 120; every mountain road end is
    level and straight for 40 at a tee and 30 at a pad (`Island.RoadEnds`).
  - the plan kinks on the mountain roads are gone (the Crater Road's bend after the sag on its stub
    line, the Anvil Road's end vertex in line with its tee stub) and `check_island` fails a mountain
    road heading jump over 0.002 rad.
  - the Anvil col's two crests stand apart (s 1,855 and 2,075, R 1,600 over the Anvil Climb mouth),
    and `TeeCurve` applies at every mouth.
  - the Windward Ladder's second hairpin moved 8 west; the Frostcrown Road's hairpin 2 clears it by
    48.4 verge to verge, and `check_island` fails two roads within 10 in height under 40 apart.
  - the hairpin radius stays 41.5 by decision: a GP-1 follows the inside kerb at 23.6 of its 25
    degrees of lock (checked from `VehicleSpecs`); mountain `minR` is 60 outside the hairpins.
  - Harebell's turnoffs name places (`Island.SignDestinations` takes a name per end): Driftwood Cove
    on the Frostcrown Road (the sign for drivers coming down stands at s 5,336), Harebell Pass on the
    Coast Road.
  - the made-ground cliff rule looks 40 out and fails a step from made ground onto natural ground
    (steepest 58 and 54 degrees), and now reports falls as well (above).
  - night: 4,236 centre-line dashes and 614 chevron bars are tagged NightNeon.
- **Checks at this commit:** `selene src` 0/0; `test_physics`, `test_progress`, `check_tracks`,
  `check_circuit`, `test_touch_look` and `test_wrap` (bundled, 66,994 checks) pass; `check_island`
  passes with warnings only (warped tees anvil and brightwater on the Coast Road and the Lava Track on
  both its tees; FrostcrownTop moves the ground by more than 160; the 4 falling stretches; the three
  kept VERSION 5 departures; 6.7 microseconds per column island average, 8.4 on land chunks at a
  load of about 7 (at 17 it measured 10.4 and failed: load-sensitive; the cap is 10, and a quiet
  machine measured 3.8 and 4.8);
  `test_roam` 221 and `test_island_build` 47 with 0 failures; `island_fit` is at its fixed point (its
  output is `IslandRoads.luau` byte for byte); `measure_island` passes: 64,981 parts (cap 75,000:
  Roads 48,777, Bridges 5,600, Landmarks 9,747, Silhouettes 857), densest circle 10,417 + 857 = 11,274
  (14,000), gate circles 6,371 and 5,327, SurfaceGuis 127 (140), lights 110 (170), crib walls 1,544
  studs (256 parts), signs and rails as above, matching `island_cal`.
- **Not done:** nothing at VERSION 6 has been baked, seen or driven in Studio; the map previews still
  show the first build. No "Now entering Harebell Pass" region sign: on the sidehill roads the right
  of travel has no clear spot (cut bank or fall); the Harebell Pass name board stands by the saddle
  and the Coast Road turnoff names the pass. Six of the 45 direction signs (3 at each of 15 tees)
  have no clear spot on either side (a cut bank or a fall, a structure or another road) and are not
  built, as before this round: on the through road, the Anvil Road toward Bayshore Road East at
  the Anvil Climb turnoff and Ember Basin Road eastbound at the Lava Track turnoff; on the branch,
  the Anvil Road at its Coast Road end, the Anvil Climb at its start, the Crater Road at its Ember
  Basin Road start and the Windward Ladder at its Sentinel Coast Road end.
- **Owner's decisions** (2026-11-19): merge the winding roads into master once they pass (they pass
  offline; the merge needs a bake at version 6); keep km/h (the plaque now reads km/h, `ef31116`);
  darker island nights (not done: master work, not part of this branch). Island P8, the stacked crib
  walls, is settled by the roads: 1,544 studs of crib wall remain, none on a stack.
- **To look at in Studio after the bake** (spec section 11): the four falling made-ground stretches on
  the Frostcrown Road (the top hairpin's left at (-3,735, 2,881) above all); the rails that now run
  on to a viaduct's abutment, turned in to the parapet, and along it (the turn, the beam end against
  the parapet, the last post on the abutment line); every direction sign's arrows and side, the 4
  boards still on the left and the region signs on their new side; the pad rails on the Frostcrown
  Summit and at Anvil Brink's corner; the ground beside the fitted roads that VERSION 6 moved (the
  Coast Road north of s 6,976..7,896, Ember Basin Road south of s 2,480..3,376, the Sentinel Coast Road
  at the new Ladder tee, Bayshore Road West at the old one, Bayshore Road East at the Anvil Road tee); the Kestrel Gorge Arch's rail gaps (8 at the south end, 24 at the north); the
  VERSION 5 fits kept as baked (Bayshore Road East's heading jump at s 40, Bayshore Road West's kerb
  fill at s 348..428); the East Face Viaduct ending 35 into hairpin 2 (deck, parapets and abutment in
  the widening, the chevron and rail after it); the rails over steep falls (the summit traverse
  beyond its viaduct); the Harebell signs; the folds at hairpin tangent points (0.047 by hairpin 2,
  0.039 on the Ladder); the summit traverse and the FrostcrownTop terrace; the buried skirt wedge at
  `ladder_17`.

**Next**
1. Merge `island-roads` into master (master is in it to `2d0bf37`), bake version 6 in Edit, and run the Studio
   check plan in `docs/specs/island.md` section 11.
2. Darker island nights; the rest of the final Studio pass below.

## Final Studio pass (2026-11-17): reviewed, fixed, the fixes not yet seen in Studio
Four steps on master. Design: DESIGN.md "Emberfrost Island" and "Grand Prix stadium".
1. Studio check of `50f11da` (sea at `WATER_Y`, far view, idle hold, z-fight fixes): all five pass and
   nothing else needed changing in the builders. `8556e4b` records it and changes only comments and docs.
   The numbers are under Emberfrost Island, "Studio check of the fixes".
2. Screenshot review at `8556e4b`, committed code: 62 island shots (every region, both suspension bridges,
   the Kestrel arch, the volcano, the hub seams, the far views, a night pass) and a stadium and UI pass.
   Close up the two red bridges are the highlight, but the island as a whole did not yet read as a
   massive mountainous open world. Findings: island P1 to P23, stadium P1 to P9.
3. Repair `1840779` (STATUS in `c4f2578`): island P1 to P7 and P9 to P12, stadium P1, P2, P3 and P9 (list
   below). The terrain is baked at version 5 in Edit (11,751 chunks in 119 s), `_G.islandBake.verify()`
   passed and the place was saved. About a minute into Play, Studio was closed from outside the session,
   so none of the repair has been screenshot-reviewed.
4. Recheck: no Studio was running and the Mac was in use, so Studio was not reopened (no Play, no
   screenshots). Checked offline in copies of `c4f2578` and `8556e4b` with the real height, material and
   builder code. The ground fixes hold: no scarps, no grass on Mount Emberhold, the wider lava lake, the
   shelving lagoon, Mud under the straits, no wing-wall staircase, furnished gate plazas. The saved place
   is in order: bake version 5, checksum matching HEAD, HEAD's scripts, no World, Island or DevClock. It
   found one regression and one fix that does nothing (below).
- Checks on `c4f2578` (this commit is docs only): `selene src` 0/0, the five luau checks, `check_island`
  (design warnings only; 8.9 microseconds per land column at load 6), `test_roam` 221 and
  `test_island_build` 47 with 0 failures, `measure_island` 74,049 parts matching `island_cal`.

**To fix next** (found by the recheck, offline only)
- [high, regression from stadium P2] The Chicane wall's 13 FIZZLO lockups collapse onto 5 spots (0.33,
  60.27, 69.69, 79.40 and 139.34 along the 146.5 run, three deep at four of them), and both curved
  stretches (about x -511 to -461 and -436 to -387) have none. `Decor.wrap` shifts every lockup that
  would cross a joint between faces that are not flush, and round the curve the angled chords meet every
  7.8 studs. The TurnOne wall (one joint) is fine. `docs/specs/venue.md` section 10 still describes the old 11-stud cadence.
- [medium] The Ember Basin farm fields never appear: no column in the field circle (radius 700 round
  (0, -3,000)) reaches the field rule (56 % outside the natural-land zone, 29 % beach, the rest on or by
  the volcano). Brightwater's fields do appear (up to 72 % of its circle).
- [low] At the original fault (x -436.6) and the first curve joint (x -511.6) a moved lockup still
  reaches 0.10 onto the next piece.
- [low] sentinel_57: a 5 to 6 stud step where each wing wall meets the abutment's skirt block (x -5,396
  and -5,339). It may be the intended step from the body to the wall.
- [risk] The bridge silhouette's truss (two solid 12.9-tall girders) shows from 450 even where the real
  truss renders (to about 540 at Automatic quality, the whole streamed radius at high quality), so a
  solid plate may show through the lattice.
- [low, older] The lava reset (radius 221) reaches past the lava surface (about 190): at radius 200 a
  car resets on Basalt at 459.3. Before the repair it did the same at 150 on Slate.

**Open from the review, not worked on** (low)
- Island: P13 the tone seam where the far mesh takes over at about 1 km, and the straight FarSea edge
  at night (the far mesh now takes Snow, Rock and Basalt colours; not seen); P14 thin dark lines on the
  grass along 256-stud boundaries; P15 bright nights [owner's call]; P16 no visible lighthouse beam; P17
  white heaps under the bridge towers; P18 the hairpin skirt edge 0.5 proud on snow; P19 dirt heaps at
  the Kestrel arch abutments and a gorge only 70 deep; P20 a grey Asphalt-terrain fringe beyond the
  kerbs; P21 the Windward main cable enters the anchorage's side face; P22 a white fringe along the top
  of cut faces; P23 a checkerboard of shading on the gate plaza slabs.
- Stadium: P4 from the pit lane the steps hide the podium backdrop's second row; P5 the podium deck hides
  the top of the BLUE garage header from the main stand; P6 the RACE LOBBY gate posts cut the ends of the
  main stand back banners; P8 the two karts' name tags stack when seen from the container mouth.
- Island P2 in part: the truss, dash and lamp post parts are not merged, and the 15 fps at Automatic
  quality (where the bridges were culled from about 540) is not re-measured. P11 in part: no boulders
  beyond the material dressing and no buildings (951 parts to spare).
- `check_island`'s timing budget is load-sensitive: 10.1 to 17.1 microseconds per column at load 7 to
  14 on both `c4f2578` and `8556e4b`, so it is the machine, not the repair.

**Owner's calls** (decided 2026-11-19, see the winding mountain roads above)
- The winding mountain roads: merge once they pass (they now pass offline at VERSION 6).
- Island P8, the stacked crib walls: settled by the winding roads.
- Stadium P7: the APEX HYPERCAR plaque reads km/h (`ef31116` on master).

**What the repair changed** (`1840779`; the detail is in DESIGN.md and the commit message)
- Island, bake version 5: continuous mountain, volcano and mesa ground (a 4-stud scan found 293 jumps
  before, and after only the designed headland cliff at (2,204, 3,584)); no Grass on Mount Emberhold; a
  lava lake of radius 221 with crust patches and soft pools; the soft smoke plume; a shelving lagoon
  bed; sloped wing walls; bridge silhouettes from 450 (bridges 6,338 to 5,600 parts); thinner haze with
  camera height (`Island.HighAir`); far triangles in Snow, Rock and Basalt; a hub stand-in with circuit
  strips and grandstands; region materials, farm fields, Saltback spurs and furnished gate plazas; Mud
  under -14 and WaterTransparency 0.3.
- Stadium: a faint slab fill and a small light per garage bay with darker garage greys (75 circuit
  lights), roof banks at 4 and the Chicane at 3, lockups shifted off wall joints, tyres with seams and
  rims.
- Measured: 74,049 parts (cap 75,000; Roads 57,845, Bridges 5,600, Landmarks 9,747, Silhouettes 857),
  Persistent 857 (900), lights 110, SurfaceGuis 137 (140), densest circle 12,736 (14,000).

**Studio now**: closed. The saved place holds bake version 5 and HEAD's scripts, with no World, Island
or DevClock.

**Next**
1. Fix the Chicane lockups so they keep about an 11-stud cadence round the curve, and the Ember Basin
   fields (move the circle onto natural land, or drop it).
2. In Studio: the screenshot review of the repair (volcano flanks, crater, pools and plume, the bridges
   from 650 and more at Automatic quality, the Frostcrown Summit view by day and at dusk, the hub from
   afar, sentinel_57's wing walls, the lagoon edge, the gate plazas, the farm fields, Cinder Lands,
   Harebell Vale, Saltback, the deep straits, the pit garages at dusk and night, the Chicane wall, the
   tyre stack) and the client frame rate at Automatic quality.
3. The owner's calls above.

## Committed
- "Docs: STATUS after the final Studio pass" (this file, and DESIGN.md and README.md where the pass made
  them wrong).
- `c4f2578` STATUS after the repair. `1840779` the repair of the screenshot review (see the final Studio
  pass above).
- `8556e4b` the Studio check of `50f11da`: comments and docs only (the `ROAM_WATER_OVER` comment, the
  require timings, the Roads compile time, the 0.5 % hill-hold threshold in the spec).
- `50f11da` Emberfrost Island fixes from the Studio check: the sea fills to `WATER_Y` (bake version 4), the far
  view probe walks the occupancy array by index, idle cars hold on grades over 0.5 %, the real z-fight pairs
  are offset, and a frame between the builder requires.
- `0fb088b` free roam says it is closed after a failed island build (VehicleService `roamClosed` answers
  `Island.RoamText.closed`; `test_roam` has no known gaps left).
- `89418ec`, `8ea4022`, `688d15b`, `b8318ad` merge the stadium polish (`528ff44`), Kit text fitting
  (`ab3e912`), the garage container slots (`4ad9879`) and the touch buttons (`36cd42c`). Their open items
  are under Known open items.
- `21556ca` round 4 merged into master (see Round 4 fixes).
- `73dac77` Emberfrost Island (open-world island map, free roam, suspension bridges, volcano).
- `f67e3a1` admin chat commands also work on the legacy chat (server reads `Player.Chatted`).
- `62276e5` docs for round 4. `2b85db0` round 4: leftover fixes (full-width verge by the spawn, rounded
  berms, YOUR BAY board fade, camera-facing bay arrow, on-foot entrants sent home at race end, no re-entry
  hop, bikes never pit, garage rack prompt, showcase loft caps), moonlit brighter nights, 63 Grand Prix
  floodlights, Yard Lights ($120), free-look drive camera (karts 7.8 studs up), owner-only admin tools,
  TextChatService chat on the right.

## Grand Prix stadium rework: committed
The owner said the stadium's sponsors "look like ass" (the track itself is fine). Design summary: DESIGN.md
"Grand Prix stadium"; spec with the as-built changes: `docs/specs/venue.md` (section 10).
- Built: 12 invented sponsors in 11 sponsor zones (the race is the SOLVANTA PADDOCK GRAND PRIX), branded walls,
  tyre walls, pit wall, pit building, gantry, grandstands and footbridges, a podium balcony at x 31, six team
  motorhomes, two giant screens, six camera towers, roof flags and roof panels, raised hoardings. Every label
  has an explicit whole-pixel TextSize; brand canvases take LightInfluence 0.1 by day and blend to a night
  look; 69 lights (every bank at Angle 180, the TurnOne roof bank split in four, three masts outside Turn One).
- Checked: a Studio preview, a fix pass and two Studio review rounds (13 problems, then 10, then the list
  below). Offline: 9,242 parts, 520 SurfaceGuis, 5,929 GUI instances, 8.82 million pixels, 69 lights; no
  z-fighting, nothing unsupported; selene clean on the four files; check_circuit, test_physics,
  test_progress and check_tracks pass; the Decor contract matches the stub.
- The commit holds `src/server/Build/Decor.luau`, `Circuit.luau`, `Trackside.luau`,
  `src/shared/Config/Circuit.luau`, README.md, DESIGN.md, `docs/specs/venue.md` and this file. The island
  files were committed later, in `73dac77`.
- Fixed after the round 3 numeric recheck (2026-11-17): the per-font `scale` values in Decor `METRICS` had
  been fitted to stale TextBounds (a Studio client with the screen locked keeps fallback-font widths until a
  re-layout) and drew text 9-24% small. They are now the TextService-measured ratios (TitilliumWeb and Roboto
  0.91, Oswald and Bangers 1), which also lets the server's measurement canary pass, so wordmarks are
  measured. The garage-side pit lane edge lines sit 0.02 higher (no shared top with the GarageFloor).
  Not yet seen in Studio.
- Still open:
  - [low] Through dusk 4 of the 27 reshades are double steps (4.6% of the day value) when Daylight drops
    0.04-0.07 between its once-a-second updates. The night values are fitted and not yet seen in a render.
  - [low] The podium step-and-repeat cuts tiles at its edges (VOLTRIX, ZEPHYRA, STRATOVA, HALCYRA).
  - [low] Podium sightlines: from grid slot 3 the gantry leg hides step 1's number; from the far west of the
    grid (-100, 4, -310) the pit wall lamp bank hides all three numbers, from (60, 4, -310) step 2.
  - [low, accepted] From the TurnOne stand's back row the screen's VOLTRIX header is hidden by the stand's
    roof fascia and glow; the panel shows whole.
  - [low, art call kept] The roof panels read upright from the promenade side, so upside down from the camera
    towers and the Turn One end.
  - [low, not rendered] From the air the roof panels are mostly bare field (TurnOne: two 47-stud VOLTRIX
    lockups on a 350-stud roof).
  - Found outside the stadium files, pre-existing: WorldHub's six hub flags stand 0.05 off their poles
    (`flagpole()`: flag offset 3.8 to 3.65); the WorldHub ShowroomFascia canvas is 1,176 px (over the 1,024
    cap; use 12 pixels per stud); on plots, Trackside's BackBand, RoofFascia and PitWall label canvases run to
    1,922-2,396 px.
- Next: Studio-check (with the screen unlocked) that wordmarks fill 0.95-1.0 of their boxes and that the
  server measures text, and the open text items. The night look was reviewed at `8556e4b` and fixed in
  `1840779` (see the final Studio pass); the fix is not yet seen.

## Round 4 fixes: merged into master
- `21556ca` "Merge round 4 fixes into master". Parents: `73dac77` (the island) and `b9473f1` (the tip of
  `round4-fixes`). It brings in the fixes for every problem in the round 4 Studio check
  (`docs/round4-studio-check.md`) except legacy chat: the bike's first-spawn sink, a safe exit spot, the pit
  arrow kept clear of the HUD, the jump start judged against the grid box, the Grand Prix runs on when the
  only human retires, admin `wear` refuses bikes, the night balance, hay colliders on the berm foot and the
  Infinite-yield warnings. Also the `11d70a5` leftovers (bend bands near the hairpins, CanQuery on solid props).
- Two conflicts, both sides kept: DriveController's constants, and VehicleService's exit (round 4's exit
  spot plus the island's rule that Roam cars and bikes are parked). The merge also fixed three things it
  exposed: the exit spot works on island terrain (a head-room ray finds overhangs), IslandFar waits for
  `ReplicatedStorage.IslandFar` without the Infinite-yield warning, and `test_roam` gained 8 checks for
  getting out on terrain. The night look is round 4's light with the island's night atmosphere.
- Studio, numbers only (screen locked): the branch passed 8 of 10 checks, and the merged `21556ca` passed
  the spot checks (bike first spawn finds both mounts; getting out lands 3.10 above the plot floor and
  3.10 above island Grass; 0 Infinite-yield warnings on client and server).
- The worktree `~/Documents/pt-round4-fixes` is removed. The branch `round4-fixes` is kept.
- Still open:
  - Night brightness is an estimate from screenshots (lit Yard Lights about 0.42-0.60 of noon, unlit night
    5-12%, against DayNight's 40% comment). Needs a render.
  - [accepted] Inside the last 3.4 studs of the pit box the arrow's shaft rises behind the PIT LANE chip for
    about half a second (`src/client/UI/PitHud.luau`, ARROW_FLOOR 5.5).
  - 66 one-line stadium labels were fixed on master after the check (1 px slack), not re-checked in Studio.
  - The place still runs legacy chat: set `TextChatService.ChatVersion` by hand.
  - Not checked: real keyboard driving, the pit arrow in a live render, the ResetAt jump-start branch,
    touch layouts, two players.

## Emberfrost Island: committed, checked in Studio by numbers and one screenshot review
Owner's ask: a massive mountainous island for open driving up mountains, over volcanoes and over huge
Golden-Gate-style suspension bridges, with sea all round and the plots, circuit and hub unchanged in the
centre. Design: DESIGN.md "Emberfrost Island". Spec, with the Studio plan in section 13: `docs/specs/island.md`.
Research and map previews: `docs/research/island/`.

**What it is**
- A C-shaped island round Paddock Bay: 80.3 million square studs, 22 regions, the Frostcrown Highlands,
  Mount Emberhold (a volcano with a lava lake and a causeway), The Anvil mesa, six islets, sea to ±8,192.
- 16 roads (101 km) plus the Lava Track; 8 hairpins on the winding mountain roads (VERSION 6, branch
  `island-roads`); two gate plazas with 16 spawn bays; the Windward and Emberline suspension bridges,
  the Kestrel Gorge Arch, 8 viaducts and the Glasswater Causeway; landmarks and 857 Persistent
  silhouettes.
- Free roam: the ROAM button (CLOSED if the build gave up), gate spawns, resets, flight to 1,200, the
  Aero-Formula handover, PADDOCK home. A terrain bake with its stamp (`IslandVersion`, `IslandRoadsVersion`,
  `IslandChecksum`; the place holds bake 5, and VERSION 6 needs a new bake), a runtime fallback,
  streaming settings and a far view.
- Code: `src/shared/Config/Island.luau`, `IslandRoads.luau`, `src/shared/Island/`, `src/server/Island/`,
  `src/client/UI/Roam.luau`, `Controllers/IslandFX.luau` and `IslandFar.luau`. Tools: `check_island`,
  `test_roam`, `test_island_build`, `measure_island`, `tools/dev/bake_island.luau`.

**Offline checks** (all pass on `c4f2578`): `selene src` 0/0; the five luau checks;
`luau --codegen tools/check_island.luau` (design warnings only; its timing budget fails under heavy load);
`test_roam` 221 checks and `test_island_build` 47 checks, 0 failures; `measure_island` matches
`tools/lib/island_cal.luau` (74,049 parts). The two tests take the module source as an argument:
`luau tools/test_roam.luau -a "$(cat src/server/Services/VehicleService.luau)"` and
`luau tools/test_island_build.luau -a "$(cat src/server/Island/IslandBuild.luau)"`.

**Studio check of the fixes** (2026-11-17, on `50f11da`, bake version 4 saved in the place; the screen was
unlocked for the first shots, then locked, so the rest is numbers)
- `50f11da` fixed the four failures of the first check (on `21556ca`): the far view probe, the water level
  (2 low), the idle creep on the gate plazas, and the z-scan pairs that were real.
- Water: raycasts read -3.02 at the open sea, a gate channel, Paddock Bay, Glasswater Lagoon, Kestrel Gorge,
  the hub harbours on all four sides (3 under the quay caps), the plot harbours' yacht line (z about 960) and Driftwood
  Pier (boat hulls -3.8 to -1.2). A Studio fill test far from the map agrees: a water FillBlock topped at 0
  reads 0.00, a sand one 2.00. A Roam car dropped into the sea at (-1440, -1220) is put back on a road after
  1.1 s. Bridge clearances drop by 2 (Windward 88.6, Emberline 75.6, Kestrel 67.8). The lowest road top is 6.
- Far view: with the character at (-2951, 35, -4616), 156 FarLand parts hid and 182 FarSea tiles showed;
  no FarLand part shows within 768 of the character (the client's terrain reaches about 1,100 there) and
  they show from about 1,000 out; the nearest far sea tile starts 848 away.
- Idle hold: a Roam car on the West Gate plaza bay (slope 0.0155 under it) moved 0.000 in 40 s, and drove
  off at once on the throttle.
- z-scan of the built island on the server (pairs closer than 0.005, a point 0.03 in front of the shared
  face tested against every part and the terrain): Road and Kerb tops, CribWall and Coping, FootbridgeDeck
  and GlassRail, and the viaduct Parapet and Road undersides are gone (the parapets now sit 0.06 apart).
  Left: Kerb and Skirt end faces, 4,156 pairs, of which 4,100 lie inside the next kerb and 10 in the
  ground; the other 56 are at kerb joints in 13 road pieces (the one examined, on the Frostcrown Road, sits
  in the hundredths-wide wedge between two kerb strips, 0.03 over the terrain; a close-up of the Crater Road
  cluster showed a clean join); 3 Road and Kerb slivers of 0.005 to 0.013 square studs; the AnvilBrink
  Platform and Skirt pair is covered by the parts beside it.
- Server frames at the build start (Play, frame times with step marks): the 190 ms frame right after
  `IslandBuild.start` is `Main` booting the other services (Plots, PlotBuild, BodyKit and the rest; the
  island's share is about 10 ms); the 130 ms frame after it holds about 7 ms of island work
  (`isBaked`); the Roads module's native compile is about 75 ms on a frame of its own. In Studio the
  client joins in the same process, so these frames also carry client work: measure a live server with the
  MicroProfiler before splitting anything further.

**Still open**
- Screenshot review: done at `8556e4b`, fixed in `1840779`, and the fixes need their own review (see the
  final Studio pass). Not in that review: headlights, and close-ups of the 0.02 kerb step and the crib
  wall copings.
- A real keyboard drive test of every road class (bike, kart, F4, GP-1), the R key, the Grand Prix refusal
  while in Roam, and flight. Never while the owner is playing.
- Phones: the busiest circle holds about 11,200 parts at VERSION 6 (12,700 at VERSION 5), where a phone holds about 10,000; the far view adds
  about 5,000 local parts; the 256 streaming radius, the ROAM picker on touch, `IslandShape.init` time,
  memory and place size are not measured.
- Server frames at the build start: two frames over 100 ms in Studio, neither mostly island work (see the
  Studio check). Check a live server with the MicroProfiler, also during a Grand Prix; the Roads module's
  75 ms native compile is the one island cost left on a single frame.
- Roads built 57,562 parts in Studio against 57,540 offline (the calibration); not looked into. The plan's 4
  to 5 minute bake is out of date (41 s).
- Settled 2026-11-19: the winding mountain roads replace the switchback stacks (see the top section).
- Parts: 65,287 of 75,000 at VERSION 6 (74,049 at master's VERSION 5), and the island looks empty:
  about 2,100 trees, 7 points of interest, no buildings. Merging skirt and kerb strips on straights
  could free 10,000 to 15,000 parts.
- One direction sign is missing (Ember Basin Road at the Lava Track turnoff) and no sign names a bridge.
  Mount Emberhold's flank read as a perfect brown disc with a hard edge at radius 1,450 (before the
  repair's Basalt flanks; not seen since).
- No map, minimap or waypoints; no island sounds; a character on foot can stand in the lava lake.
- Small: `check_island` design warnings (warped through grades at three tees on the Coast Road, the
  FrostcrownTop face); a stale bake with matching versions but a new checksum leaves the hub harbours dry for about
  25 s; footbridge ends step 2.9 onto quay bollards; not tried with more than one player; a stale comment in
  `src/server/Build/Trackside.luau` line 1015 (the island quay is at z 932..934, not 592..594).

**Next**
1. The fixes and the Studio review listed under the final Studio pass.
2. The keyboard drive test, then phones.
3. Merge `island-roads` and bake version 6 (see the top section).

## Known open items
- Garage container car slots: seen in Studio at `8556e4b`. The Rental Kart (back) and the Shifter
  Kart (front, 6 studs further forward once the tyres arrive) clear the bench legs, walls, tool chest
  and tyre stack before and after the toolbox. Left: their name tags stack from the container mouth
  (stadium P8).
- Touch drag-look and the touch button routing (GET OFF, pedal slides, the grab margin round the
  pedals) are checked offline (`tools/test_touch_look.luau`); at `8556e4b` a live check of FreeLook in
  the Play client confirmed drag-look, the ease back and the left-half exclusion. Studio's device
  emulation could not be reached. Still to check on a device: that touch positions and button AbsolutePositions share
  one space on notched phones, what Roblox sends when a finger slides onto a button, the look
  sensitivity and the 8 px look slop, the Roblox menu and focus loss releasing held buttons, and a
  real GET OFF tap and Ride tap.
- Yard Lights: TrackLayers dressing reshuffled without a signature bump; price hand-set.
- Big screens and showroom plaques (WorldFX) fit whole text sizes with `Kit.fitText` and carry the
  dark text stroke at 18 px and up. Seen in Studio at `8556e4b`: never TextScaled, at least 14 px, and
  whole at realistic worst cases (20-character names, the longest event lines); only an artificial
  all-W 20-character name falls back to 14 px with an end ellipsis.
