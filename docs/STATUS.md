# Development status

Updated 2026-11-17. Newest first. A new chat should read this, then `CLAUDE.md`.

## Committed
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
  and 829 Persistent silhouettes.
- Free roam: the ROAM button (CLOSED if the build gave up), gate spawns, resets, flight to 1,200, the
  Aero-Formula handover, PADDOCK home. A terrain bake with its stamp (`IslandVersion` 3, `IslandRoadsVersion`
  3, `IslandChecksum`), a runtime fallback, streaming settings and a far view.
- Code: `src/shared/Config/Island.luau`, `IslandRoads.luau`, `src/shared/Island/`, `src/server/Island/`,
  `src/client/UI/Roam.luau`, `Controllers/IslandFX.luau` and `IslandFar.luau`. Tools: `check_island`,
  `test_roam`, `test_island_build`, `measure_island`, `tools/dev/bake_island.luau`.

**Offline checks** (all pass on `0fb088b`): `selene src` 0/0; the four luau checks;
`luau --codegen tools/check_island.luau` (design warnings only); `test_roam` 220 checks and
`test_island_build` 47 checks, 0 failures. The two tests take the module source as an argument:
`luau tools/test_roam.luau -a "$(cat src/server/Services/VehicleService.luau)"` and
`luau tools/test_island_build.luau -a "$(cat src/server/Island/IslandBuild.luau)"`.

**Studio check** (2026-11-17, on `21556ca`, numbers only because the screen was locked)
- Pass: the bake (41 s for 11,751 chunks, verify clean, saved with the stamp and streaming settings); the
  build (parts in 10.1 s, far view in 1.0 s, baked path, IslandReady, no IslandError, 0 errors); seams (0
  terrain through roads, 0 gaps under road edges, quays, plazas and bridge ends join cleanly); a Roam spawn
  through the ROAM call; road, bridge and hairpin pushes with 0 resets; the water reset; the reset path; the
  Aero-Formula handover both ways.
- Fail, fix next:
  1. The far view hides nothing. `src/client/Controllers/IslandFar.luau` line 183: `probeVertex` loops over
     the whole `ReadVoxels` result, which also holds a `Size` key, and errors. All 4,816 land cells stay
     shown and no sea tiles are made. Loop `for p = 1, #occ`, or use `ReadVoxelChannels`. Streamed-out
     terrain does read as empty on the client, so the design holds.
  2. The water is 2 studs low (-5.02 against WATER_Y -3). `src/server/Island/Terrain.luau` line 161:
     `seaFill` fills to `W - LIFT`, but water gets no 2-stud rise. Fill to `W` and bake again. Until then the
     quays show 2 studs more wall, the Glasswater causeway sides are dry and the Driftwood boat floats high.
  3. [minor] An idle Roam car rolls down a gate plaza (60 studs in 40 s): the plaza's 1.55% grade is under
     `HILL_SLOPE` 0.02 (DriveController line 113). Lower it to about 0.01, or hold the brake at rest.

**Still open**
- Screenshot review of every region, bridge, pad and the seam with the centre, from all angles, by day and
  by night. Needs the Mac screen unlocked. It also has to show whether the z-scan's coplanar pairs flicker
  (Kerb and Skirt sides, Road and Kerb tops, CribWall and Coping, FootbridgeDeck and GlassRail, the AnvilBrink
  platform at (2592, 396.6, 970 and 1050), the viaduct marking ends), and the skirt wedges, lights,
  headlights, silhouettes, IslandFX and the far view's look.
- A real keyboard drive test of every road class (bike, kart, F4, GP-1), the R key, the Grand Prix refusal
  while in Roam, and flight. Never while the owner is playing.
- Phones: the busiest circle holds about 12,700 parts, where a phone holds about 10,000; the far view adds
  about 5,000 local parts; the 256 streaming radius, the ROAM picker on touch, `IslandShape.init` time,
  memory and place size are not measured.
- Server frame spikes as the build starts: worst 189.5 ms, 2 frames over 100 ms (IslandBuild's module
  requires and each builder's setup before its first yield). Check the MicroProfiler, also during a Grand Prix.
- Water reset margin (VehicleService `ROAM_WATER_OVER` / `ROAM_WATER_UNDER`): it fires under -1 over water,
  so a car that floats higher never resets. Look again once the water level is fixed.
- `0fb088b` and the merges after `21556ca` were not run in Studio. No island file changed in them.
- Roads built 57,562 parts, 19 more than expected; not looked into. The plan's 4 to 5 minute bake is out of
  date (41 s).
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
1. Fix the far view probe and the water level, bake again, and re-check both in Studio.
2. Hold idle cars on the gate plazas; look again at the water reset.
3. With the screen unlocked: the screenshot review (`docs/specs/island.md` section 13).
4. The keyboard drive test, then phones.
5. The owner's call on the switchback stacks.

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
