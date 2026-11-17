# Development status

Updated 2026-11-17. Newest first. A new chat should read this, then `CLAUDE.md`.

## Committed
- Round 4 merged into master ("Merge round 4 fixes into master", on top of the island commit `73dac77`):
  two conflicts (DriveController's constants, VehicleService's exit), both sides kept. The exit spot also
  works on the island's terrain (the room box leaves terrain to the rays; a head-room ray finds
  overhangs); IslandFar waits for `ReplicatedStorage.IslandFar` without the Infinite-yield warning. The night
  look is round 4's light with the island's night atmosphere (they changed different fields). All checks
  and both island tests pass (`test_roam` 220 checks: 8 new for getting out on terrain). Not seen in Studio.
- `73dac77` Emberfrost Island (open-world island map, free roam, suspension bridges, volcano).
- `f67e3a1` admin chat commands also work on the legacy chat (server reads `Player.Chatted`).
- `62276e5` docs for round 4. `2b85db0` round 4: leftover fixes (full-width verge by the spawn, rounded
  berms, YOUR BAY board fade, camera-facing bay arrow, on-foot entrants sent home at race end, no re-entry
  hop, bikes never pit, garage rack prompt, showcase loft caps), moonlit brighter nights, 63 Grand Prix
  floodlights, Yard Lights ($120), free-look drive camera (karts 7.8 studs up), owner-only admin tools,
  TextChatService chat on the right.

## Round 4 Studio check (done 2026-11-16): full report in `docs/round4-studio-check.md`
30 items work. Problems to fix next, most severe first:
- [high] Bike on its first plot spawn: DriveController finds no wheel mounts and the bike sits sunk.
- [medium] The bay arrow is drawn behind the top-centre PitHud panel on a straight approach to the box.
- [medium] A 5-second jump-start penalty was given in a Grand Prix while the car never left its grid slot.
- [low] Lit night areas (Yard Lights, Dirt Track) come out brighter than noon; unlit night is about 18-23% of
  daytime, not the 40% the design comment says.
- [low] Hay-barrier colliders stand about 1.5 studs past the wider berm foot.
- [low] Getting off a bike beside a garage display drops the rider onto the display car.
- [low] The Grand Prix ends at once when the only human retires.
- [low] Admin `wear` accepts a bike. Startup console: three Infinite-yield warnings.
- [low] The place still runs legacy chat (set `TextChatService.ChatVersion` by hand).
Eight items were not checked (listed in the report).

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
  `src/shared/Config/Circuit.luau`, README.md, DESIGN.md, `docs/specs/venue.md` and this file. The other
  modified and untracked files (DriveController, VehicleService, Lobby, the Main scripts, Net, DayNight,
  WorldHub, default.project.json, the Island files and tools) are the island work, still uncommitted.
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

## Round 4 fixes: on branch `round4-fixes` (worktree `~/Documents/pt-round4-fixes`), merged into master
`cf6bf4d` fixes every round 4 problem except legacy chat: bike first-spawn sink (Mounts attribute + waits in
DriveController/VehicleFX), safe exit spot, pit arrow kept clear of the HUD, jump start judged against the grid box (moved only by a
server reset), Grand Prix continues when the only human retires, admin wear refuses bikes, night balance (DayNight,
YardLights), hay colliders on the berm foot, Infinite-yield warnings. Each was adversarially reviewed and
repaired; selene and all luau checks pass. Not yet checked in Studio.
- `11d70a5` leftovers on the same branch: Builder bend bands reach 2.7 further near the hairpins; solid Dirt
  Track props and rocks carry CanQuery = true (Roblox ignores CanQuery = false on colliding parts, so this
  only makes the code honest); DESIGN.md and README.md describe every round 4 fix.
- Still open: night values are modelled, not measured (tuning notes in the round 4 workflow output).
- `396c8ce` (on the branch) merges master's stadium commit `6352979` in: no conflicts; selene and all four luau
  checks pass on the combined code.
- Merged into master after the island commit (see Committed). Main.server, DayNight and WorldHub merged
  by themselves; DriveController and VehicleService needed a hand. Next: delete the worktree
  (`git worktree remove ~/Documents/pt-round4-fixes`) once the owner is happy with the merge.
- Numeric Studio check of the branch (2026-11-17, screen locked: no render, no real keyboard driving):
  8 of 10 pass. Bike first spawn (5 spawns, mounts found, normal height), jump start (still car no
  penalty, a 4-stud jump gets 5 s), Grand Prix runs out the AI when the only human retires, admin wear
  refuses bikes, hay colliders 2.4-6 studs inside the berm foot, exit spot lands on the floor clear of
  the display, no Infinite-yield warnings, stadium text measured (canary 1.010; wordmarks fill 0.96-1.0).
  - Pit arrow: clear of the panels from 75 to 4.9 studs, but inside the last 3.4 studs it sits at
    ARROW_FLOOR and its shaft rises behind the PIT LANE chip (up to 44.6 px) for about 29 frames before
    the stop; the chevron stays below. `src/client/UI/PitHud.luau` (ARROW_FLOOR 5.5, PIT LANE never
    steps aside inside ASIDE_FAR on desktop). Accepted: the chip is drawn over the 3D shaft for about
    half a second as the car stops, the chevron stays in view, and the cap's comment intends this case.
  - Night is an estimate from the round 4 shots: lit Yard Lights ground about 0.42-0.60 of noon (was
    1.23-1.65), unlit night about 5-12% of noon, still far from DayNight's 40% comment. Needs a render.
  - 66 one-line stadium labels reported TextFits false by 0.5-1.5 px: fixed on master after the check
    (1 px slack round one-line boxes in Decor `text`), not re-checked in Studio.
  - Not checked: real driving input, item 2 through a live render, the ResetAt jump-start branch, touch
    layouts, two players.

## Emberfrost Island: built, offline-checked, not yet in Studio
Owner's ask: a massive mountainous island for open driving for ever up mountains, over volcanoes and over huge
Golden-Gate-style suspension bridges across large water, with sea all round and the plots, circuit and hub
unchanged in the centre. Design: DESIGN.md "Emberfrost Island". Build spec, with the Studio check plan in its
section 13: `docs/specs/island.md`. Research and the map previews: `docs/research/island/` (`previews/map.png`).
Nothing has been baked, seen, driven or flown in Studio. Every number below comes from the offline mock.

**Built**
- The island: a C-shaped island round Paddock Bay, 80.3 million square studs of land, 22 regions, the
  Frostcrown Highlands (986), Mount Emberhold (a volcano with a lava lake and a causeway across it), The Anvil
  mesa, six islets, sea to ±8,192.
- 16 roads, 108 km paved, all as parts on the terrain, plus the Lava Track trail; 52 hairpins in 8 switchback
  stacks; 7 pads; two gate plazas with 16 spawn bays; four footbridges for walkers from the hub quays.
- The Windward and Emberline suspension bridges, the Kestrel Gorge Arch, 7 viaducts, the Glasswater Causeway.
- Landmarks: two lookouts, Driftwood Pier, the Beacon Lighthouse, a wind farm, the plume and lava glow, 9,000
  parts of trees and rocks, 829 Persistent silhouettes.
- Free roam: the ROAM button and picker (CLOSED if the build gave up), Roam mode with gate spawns, parked cars,
  resets, the hub box, water, lava and map rules, Roam flight to 1,200, the Aero-Formula handover between the
  plots and the island, PADDOCK home; client resets, the safety net, hill-hold (every mode), the region banner.
- Terrain: the generator, the Edit bake with its stamp (`IslandVersion` 3, `IslandRoadsVersion` 3,
  `IslandChecksum`), the runtime fallback. Streaming settings and the far view. Night: glowing centre lines
  and chevrons, local headlights. A thinner atmosphere (WorldHub lighting and DayNight dusk and night).
- Files: `src/shared/Config/Island.luau`, `Config/IslandRoads.luau` (generated), `src/shared/Island/`
  (IslandShape, RoadPath, FarView), `src/server/Island/` (IslandBuild, Terrain, Roads, Bridges, Landmarks),
  `src/client/UI/Roam.luau`, `Controllers/IslandFX.luau` and `IslandFar.luau`; edits to VehicleService,
  DriveController, Lobby, both Main scripts, Net, WorldHub (sea and lighting only), DayNight (dusk and night
  atmosphere only) and `default.project.json` (streaming); tools `check_island`, `island_fit`, `dump_island`,
  `measure_island`, `test_roam`, `test_island_build`, `tools/lib/island_cal.luau`, `islandbundle.py`,
  `rbxmock.luau`, `tools/dev/bake_island.luau`.

**Checks** (all pass, 2026-11-17)
- `selene src` 0/0; `test_physics`, `test_progress`, `check_tracks` and `check_circuit` pass.
- `luau --codegen tools/check_island.luau`: island check passed with 6 design warnings (listed under Open).
  Plain `luau` passes too (timing budgets × 4.5).
- `measure_island`: 74,444 parts against 75,000 and matching its calibration; densest 1,024-stud circle 12,696
  of 14,000; gate circles 6,018 and 5,238; lights 110 of 170; SurfaceGuis 134 of 140; Persistent 829 of 900;
  3 skirt wedges left out as buried, each at least 0.296 under the ground.
- `test_roam`: 220 checks, 0 failures, 3 known gaps (the server refusal text, under Open); 8 of the checks
  (added with the round 4 merge) get out of a Roam car on flat terrain, a hillside, under an overhang and
  in the air.
  `test_island_build`: 47 checks, 0 failures.
- Earlier full offline world builds (integration and fix pass): 0 task errors; terrain under the quays and
  plazas within 0.008 of the plan and no terrain through any road slab; joins between builders step 0.007 or
  less; the only unsupported parts are the moored boat, which floats on purpose.

**Open** (most important first)
- Nothing is checked in Studio: no bake, no screenshots, no drive or flight test.
- [design question for the owner] The mountain climbs are stacks of near-identical hairpin legs: zig-zag
  stacks of 60 legs of 400 to 540 studs, joined by radius-45 hairpins. They may feel repetitive next to the
  sweeping mountain roads of other open-world games. Sweeping contour roads (radius 150 to 300 for half of each
  climb) were deferred: they realign 4 roads and 5 stack faces, then need a refit, a new bake and new budget
  numbers. Keep the stacks, or add sweepers?
- After a failed build the server still refuses with "The island is still forming: N %" (the ROAM button
  already reads CLOSED). Fix in VehicleService `roamClosed`: return `Island.RoamText.closed` when `IslandError`
  is set, and format `Island.RoamText.forming` for the progress. A tested 5-line patch was left in the
  session's scratch (`fix2/roamClosed.patch`); with it `test_roam` has 0 known gaps (it was made against
  the 212-check test, before the round 4 merge added 8).
- Water reset margin (VehicleService `ROAM_WATER_OVER` / `ROAM_WATER_UNDER`): it fires under -1 over water. In
  the driving audit a floating F2 sat at about -1.2, only 0.2 under the trigger; a car that floats higher never
  resets (the -7 backup never fires). Consider "no wheel contact over water for 1 s". Test in Studio.
- Road seam check (scratch `seams.luau`, run before the integration's road changes, never re-run): 2 road-kerb
  gaps of 1.0 at the Anvil Viaduct end (4288, 1164) and the Anvil Descent Viaduct end (4265, 422); hairline holes
  in the Frostcrown Road surface at (-3781, 135), (-3804, 205), (-3005, 2334) and (-2972 to -3008, 2389 to
  2421); 86 creases above the class fold, mostly in tee warps (up to 0.082 rad at both Crater Road tees, 0.044 on
  Brightwater Road at its Coast Road tee, where the spec allows 0.025); ±0.9 skirt steps at the four plaza
  end-wall corners (±1517, ±560). Re-check, then fix or accept each.
- Skirt wedges: 4 tiny hairpin wedges (frostcrown_79, crater_117, harebell_43, crater_138) and ladder_96 lie
  close to the terrain and may flicker. Positions in the spec's Studio plan, step 8.
- Part budget is full: 556 parts and 6 SurfaceGuis to spare. Skirt and kerb strips are about 41 % of the island's
  parts; merging them into longer strips on straights could free 10,000 to 15,000. The island needs that room,
  because it looks empty: about 2,100 trees on 80 million square studs, 7 points of interest, no buildings,
  villages or fuel stops.
- Phones: the busiest circle holds 12,696 parts, where a phone holds about 10,000. Client memory, server memory
  and the baked place file size are not measured. The far view adds about 5,000 local parts and needs a
  frame-time check on a phone. The Persistent lava plume (particles 40 to 160 in size) renders on every client.
  The far view assumes the client's `Terrain:ReadVoxels` reads 0 for streamed-out terrain (unverified; the worst
  case is a hole in the far view). The ROAM picker layout, the missing touch drag-look, MinimumRadiusPause stalls
  at GP-1 speed on the bridges and `IslandShape.init` (2 to 4 s on a phone) are unchecked on touch.
- Server frame time: in the mock, 85 frames of the parts build had over 10 ms of island work (worst 16.5 ms),
  and the terrain fallback and the far view had a few long resumes (put down to the mock's garbage collection).
  Check the MicroProfiler, especially while a Grand Prix runs.
- Night: no free-roam ambient brightening; off the lit spots the roads rely on the glowing lines and the
  headlights. Check that it reads well.
- A stale bake whose versions match but whose checksum differs makes the fallback clear all terrain first, so
  the hub harbours (and the yachts) stand dry until the ±2,048 square is rewritten, about 25 s.
- Signs: 41 of 42 direction signs are built (one is missing on Ember Basin Road at the Lava Track turnoff), and
  no direction sign names either bridge.
- Mount Emberhold's flank reads as a perfect brown disc, with a hard circular material edge at radius 1,450
  (`previews/map.png`).
- No map, minimap or waypoints for 108 km of roads; no island sounds (waves, wind, a rumble at the crater); a
  character on foot can stand in the lava lake.
- Design warnings in `check_island`: the Frostcrown Road tee sits on a radius-89 curve (look at its mouth); through
  grades of -7.8 % (Brightwater on the Coast Road), -5.0 % and -5.7 % (the Lava Track tees) are warped; the
  Crown and Ladder faces move the ground by more than 160.
- Small: each footbridge's centre line ends on a quay bollard (a 2.9 step, for walkers); one tree canopy reaches
  11.2 past a verge at (3673, 4461); if the island module fails to load on a client, its flight ceiling stays at
  420 while the server allows 1,200 (nothing traps).
- Not checked with more than one player: two players taking bays at once, other players' cars streaming in and
  out, a parked Roam car's 120 s removal.
- Stale comment, pre-existing: `src/server/Build/Trackside.luau` line 1015 says the island quay is at world z
  592..594; it is at 932..934 now.

**Next**
1. Done: the island is committed and `round4-fixes` is merged (see Committed). Round 4 re-tuned the night's
   light, not its atmosphere, so the island's scaled dusk and night atmosphere still apply as built. In
   Studio, check a bike's first spawn at a gate bay and getting out on island ground and on a bridge deck.
2. Apply the `roamClosed` fix in VehicleService and look again at the water reset.
3. Studio, following the plan in `docs/specs/island.md` section 13, once the owner says Studio is free: sync,
   bake in Edit (`tools/dev/bake_island.luau`, about 4 to 5 minutes), verify, save; Play and check the build
   line; then the screenshot review of every region, bridge, pad and the seam with the centre from all angles,
   by day and by night (needs the Mac screen unlocked); `zscan2` on `workspace.Island`; the far view at the
   summit and at a phone radius.
4. Drive test every road class (bike, kart, F4, GP-1), the resets and the Aero-Formula handover, never while
   the owner is playing.
5. Owner's call on the switchback stacks against sweeping contour roads.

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
