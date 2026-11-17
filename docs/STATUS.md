# Development status

Updated 2026-11-17. Newest first. A new chat should read this, then `CLAUDE.md`.

## Final screenshot-review pass: committed (`1840779`), baked, not yet seen in Studio
Fixes for the island and stadium findings of the last screenshot review (island P1 to P12, stadium P1, P2,
P3, P7 and P9). Design: DESIGN.md "Emberfrost Island" (Terrain and generation, Mount Emberhold, Streaming
and far view, Bridges) and "Grand Prix stadium" (Night lighting, What each structure carries).
- Island ground, bake version 5 (`Island.VERSION`, `IslandRoads.VERSION` refitted):
  - P1 scarps: the mountain, volcano and mesa fields join the land continuously (the blend width fades in
    with the field, erosion from 0). A 4-stud scan of the natural ground found 293 jumps before and 1
    after, the designed headland cliff at (2,204, 3,584). The volcano gully seam (west), the lava delta and
    the islet rings ramp smoothly.
  - P3 grass on the volcano: no Grass within Mount Emberhold's base radius (Basalt where steep, high or
    near the shore, a Basalt and Ground mix elsewhere); the Anvil top is Sandstone and Ground. The green
    patch on the Beacon Point beach was not found: that beach samples as Sand.
  - P5 lava lake: `lakeFrac` 0.65 (radius 221, shelving from 187), CrackedLava crust patches and Basalt on
    the crater floor instead of Slate, the ten pools as soft rim-and-core glows. `lavaAt` follows (221).
  - P6 lagoon: the bed shelves over 36 studs at the edge.
  - P11 empty regions: Cinder Lands basalt and ash patches, Harebell Vale outcrops and meadows, farm fields
    on Brightwater Flats and Ember Basin, Saltback spurs (ridged wobble), mesa top roughness; the gate
    plazas get gatehouse kiosks, planters with shrubs and 6 unlit lamps each. Groves only where the forest
    noise is high (meadows and fields get lone trees).
  - P12 milky straits: Mud on the sea and harbour bed under -14, WaterTransparency 0.3.
- Island parts and look:
  - P2 bridges at a distance: bridge silhouettes (with the truss as two girders) show from 450 of the
    camera (`ShowBeyond`), not only past the streamed radius; coarser deck chords and merged cable segments
    took the bridges from 6,338 to 5,600 parts.
  - P4 plume: the built-in soft smoke texture on the plume and the heat haze, start transparency 0.55.
  - P7 wing walls: sloped tops that follow the ground behind (block plus wedge).
  - P9 summit haze: the client thins Density and Haze with camera height (`Island.HighAir`, Y 150 to 700,
    to 0.62 and 0.36), over `BaseDensity` and `BaseHaze` attributes from WorldHub and DayNight; far
    triangles take Snow, Rock or Basalt by height and slope.
  - P10 hub from afar: the stand-in slab in the plots' grass colour, the circuit and paving as strips
    inside the base slab, and the four grandstands as low-detail blocks (tagged silhouettes).
  - Measured: 74,049 parts (cap 75,000; Roads 57,845, Bridges 5,600, Landmarks 9,747, Silhouettes 857),
    Persistent 857 (900), lights 110, SurfaceGuis 137 (140), densest circle 12,736 (14,000). Sign boards
    are found up to 200 studs from a tee now (the refitted ground rejected 4 spots at the old 100).
- Stadium:
  - P1 garages at night: the slab fill cut to Range 18 and Brightness 0.35, a small PointLight per bay
    (Range 13, Brightness 0.55), darker garage walls (150, 154, 162) and floor (112, 114, 118). The circuit
    now has 75 lights (69 before).
  - P3 flood wash-out: grandstand roof banks at 4 (were 6), the Chicane bank at 3 (was 5).
  - P2 FIZZILO: `Decor.wrap` run mode shifts every lockup clear of the joints where the barrier run changes
    (`WrapRun.joints`, 0.3 studs, to the nearer side).
  - P9 tyre stack: tyres 0.8 thick on a 0.9 step, each with a lighter rim disc.
- Left, with why:
  - [owner's call] Island P8, the stacked crib walls: tied to the switchback layout (see the owner's call on
    the stacks under Emberfrost Island).
  - [owner's call] Stadium P7, "KM/H" on the showroom plaque: the game uses km/h as its unit everywhere;
    the owner decides whether it counts as an abbreviation.
  - P2 not done in full: the truss, dash and lamp post parts are not merged (only the coarse runs and the
    cables), and the 15 fps at Automatic quality is not re-measured.
  - P11 not done in full: boulders come only from the material-driven dressing (rocks on Rock, Slate and
    Basalt); no farm buildings or other new buildings (the part budget has 951 to spare).
  - `check_island`'s height-function timing is load-sensitive: it read 10.7 microseconds per land column
    (8.5 island average) under a load average of 4 to 7 from another job, and failed once at 11.5 under a
    load of 16 to 34 (HEAD timed the same under that load). The VERSION 5 ground benchmarks at most 7 %
    slower than before.
- Studio (2026-11-17, committed code synced): the terrain is baked at version 5 in the Edit data model
  (11,751 chunks in 119 s) and `_G.islandBake.verify()` passed every line (block worst 0.016, hub footprint
  empty, quay beds at -14, water at `WATER_Y` within 0.020, 0 road slabs with terrain near the top,
  `isBaked` true); `workspace.World` and `workspace.Island` were absent and the place was saved. About a
  minute after Play started, Play was stopped and Studio was closed from outside this session (the log
  shows StopPlaySolo, then the place and the main window closing normally; the Mac was in use). Studio was
  not reopened, so none of these fixes has been screenshot-reviewed and nothing was measured in Play.
- Next: in Studio, the screenshot review of this pass (volcano flanks, crater and pools, plume, the bridges
  from 650 and more at Automatic quality, the Frostcrown Summit view by day and at dusk, the hub from
  afar, the wing walls at sentinel_57, the lagoon edge, the gate plazas, the farm fields, Cinder Lands,
  Harebell Vale, Saltback, the deep straits, the pit garages at dusk and night, the Chicane wall, the tyre
  stack), and the client frame rate at Automatic quality.

## Committed
- `50f11da` Emberfrost Island fixes from the Studio check: the sea fills to `WATER_Y` (bake version 4), the far
  view probe walks the occupancy array by index, idle cars hold on grades over 0.5 %, the real z-fight pairs
  are offset, and a frame between the builder requires. The commit after it records the Studio check of
  those fixes (below), corrects comments and docs, and bakes nothing new.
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
  server measures text, the night look, and the open text items.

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

## Emberfrost Island: committed, checked in Studio by numbers
Owner's ask: a massive mountainous island for open driving up mountains, over volcanoes and over huge
Golden-Gate-style suspension bridges, with sea all round and the plots, circuit and hub unchanged in the
centre. Design: DESIGN.md "Emberfrost Island". Spec, with the Studio plan in section 13: `docs/specs/island.md`.
Research and map previews: `docs/research/island/`.

**What it is**
- A C-shaped island round Paddock Bay: 80.3 million square studs, 22 regions, the Frostcrown Highlands,
  Mount Emberhold (a volcano with a lava lake and a causeway), The Anvil mesa, six islets, sea to ±8,192.
- 16 roads (108 km) plus the Lava Track; 52 hairpins; two gate plazas with 16 spawn bays; the Windward and
  Emberline suspension bridges, the Kestrel Gorge Arch, 7 viaducts and the Glasswater Causeway; landmarks
  and 857 Persistent silhouettes.
- Free roam: the ROAM button (CLOSED if the build gave up), gate spawns, resets, flight to 1,200, the
  Aero-Formula handover, PADDOCK home. A terrain bake with its stamp (`IslandVersion` 5, `IslandRoadsVersion`
  5, `IslandChecksum`), a runtime fallback, streaming settings and a far view.
- Code: `src/shared/Config/Island.luau`, `IslandRoads.luau`, `src/shared/Island/`, `src/server/Island/`,
  `src/client/UI/Roam.luau`, `Controllers/IslandFX.luau` and `IslandFar.luau`. Tools: `check_island`,
  `test_roam`, `test_island_build`, `measure_island`, `tools/dev/bake_island.luau`.

**Offline checks** (all pass on `50f11da` and the follow-up after it): `selene src` 0/0; the five luau
checks; `luau --codegen tools/check_island.luau` (design warnings only); `test_roam` 221 checks and
`test_island_build` 47 checks, 0 failures; `measure_island` matches `tools/lib/island_cal.luau` (74,444
parts). The two tests take the module source as an argument:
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
- Screenshot review of every region, bridge, pad and the seam with the centre, from all angles, by day and
  by night. Needs the Mac screen unlocked. Also the skirt wedges, lights, headlights, silhouettes, IslandFX,
  the far view's look, the raised water at the quays and yachts, and a look at the 0.02 kerb step and the
  crib wall copings after `50f11da`.
- A real keyboard drive test of every road class (bike, kart, F4, GP-1), the R key, the Grand Prix refusal
  while in Roam, and flight. Never while the owner is playing.
- Phones: the busiest circle holds about 12,700 parts, where a phone holds about 10,000; the far view adds
  about 5,000 local parts; the 256 streaming radius, the ROAM picker on touch, `IslandShape.init` time,
  memory and place size are not measured.
- Server frames at the build start: two frames over 100 ms in Studio, neither mostly island work (see the
  Studio check). Check a live server with the MicroProfiler, also during a Grand Prix; the Roads module's
  75 ms native compile is the one island cost left on a single frame.
- Roads built 57,562 parts in Studio against 57,540 offline (the calibration); not looked into. The plan's 4
  to 5 minute bake is out of date (41 s).
- [owner's call] The mountain climbs are stacks of near-identical hairpin legs. Keep them, or add sweeping
  contour roads (radius 150 to 300 for half of each climb; needs a refit, a new bake and new budgets)?
- The part budget is full (about 75,000) and the island looks empty: about 2,100 trees, 7 points of interest,
  no buildings. Merging skirt and kerb strips on straights could free 10,000 to 15,000 parts.
- One direction sign is missing (Ember Basin Road at the Lava Track turnoff) and no sign names a bridge.
  Mount Emberhold's flank reads as a perfect brown disc with a hard edge at radius 1,450.
- No map, minimap or waypoints; no island sounds; a character on foot can stand in the lava lake.
- Small: `check_island` design warnings (a radius-89 tee, warped through grades at three tees, the Crown and
  Ladder faces); a stale bake with matching versions but a new checksum leaves the hub harbours dry for about
  25 s; footbridge ends step 2.9 onto quay bollards; not tried with more than one player; a stale comment in
  `src/server/Build/Trackside.luau` line 1015 (the island quay is at z 932..934, not 592..594).

**Next**
1. With the screen unlocked: the screenshot review (`docs/specs/island.md` section 13).
2. The keyboard drive test, then phones.
3. The owner's call on the switchback stacks.

## Known open items
- Garage container car slots now clear the bench legs and take the Rental Kart (back) and the
  Shifter Kart (front, past the tyres once the toolbox is in): checked offline against the camp
  as built, not yet looked at in Studio.
- Touch drag-look and the touch button routing (GET OFF, pedal slides, the grab margin round the
  pedals) are checked only offline (`tools/test_touch_look.luau`), not on a device or in Studio's
  device emulation. Still to check there: that touch positions and button AbsolutePositions share
  one space on notched phones, what Roblox sends when a finger slides onto a button, the look
  sensitivity and the 8 px look slop, the Roblox menu and focus loss releasing held buttons, and a
  real GET OFF tap and Ride tap.
- Yard Lights: TrackLayers dressing reshuffled without a signature bump; price hand-set.
- Big screens and showroom plaques (WorldFX) now fit whole text sizes with `Kit.fitText` and carry the
  dark text stroke at 18 px and up; not yet seen in Studio.
