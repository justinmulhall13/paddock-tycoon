# Development status

Updated 2026-11-17 (early morning). Newest first. A new chat should read this, then `CLAUDE.md`.

## Committed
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

## Round 4 fixes: committed on branch `round4-fixes` (worktree `~/Documents/pt-round4-fixes`), not merged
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
- Not merged into master yet: the uncommitted island work edits five of the same files (DriveController,
  VehicleService, Main.server, DayNight, WorldHub), so git refuses. Next: once the island work is
  committed, `git merge refs/heads/round4-fixes` in master and resolve those five, rerun the checks, delete
  the worktree (`git worktree remove ~/Documents/pt-round4-fixes`).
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

## In progress: island map (nothing in `src/` yet except possibly `src/shared/Config/Island.luau`)
Owner's ask: finalize the map as a massive mountainous island, Jailbreak-like open driving for ever up
mountains, over volcanoes, over huge Golden-Gate-style suspension bridges across large water, sea all
round, the main stuff (plots, circuit, hub) unchanged in the centre.
- Done, in `docs/research/island/`: world-coupling audit (everything that assumes the small flat island),
  driving-on-terrain audit, Roblox terrain tech research (with a Studio benchmark), bridge proportions and
  open-world map research, and two complete island designs with map previews (driver-first and
  landmark-first).
- Key driving rules from the audit: roads must be PARTS on the terrain, not voxel terrain; sustained grade
  10-12% (short pitches 15-18%); crest radius >= 2v^2/21.9, sag >= v^2/21.9; road-part folds <= 0.025 rad;
  hairpins >= 30 studs radius; 12-stud lanes; cars float in water with no reset (add a water reset to the
  nearest road point); FLIGHT_CEILING 420 is too low; no hill-hold; R reset goes to the plot path.
- Stopped at the usage limit after the architect and critic finished and while the revision ran. On disk,
  uncommitted: `src/shared/Config/Island.luau`, `Config/IslandRoads.luau`, `src/shared/Island/` (IslandShape,
  RoadPath), `tools/check_island.luau`, `dump_island.luau`, `island_fit.luau`. The spec and previews are in the
  old session's scratch `island/` folder; the results are in workflow wf_58370c72-b03's journal.
- Plan from there: an architect merging the two designs into one exact spec plus the data
  module `src/shared/Config/Island.luau`, then a critic and revision, six parallel builders (terrain,
  roads, bridges, landmarks, gameplay-server for free roam/bounds/resets, gameplay-client), integration with
  offline checks and map previews, a completeness critic and a fix pass. Then: generate the terrain in
  Studio, screenshot-review every region, bridge and the seam with the centre, drive-test, docs, commit.
- Constraints: the central complex at Y = 0 (|x| <= 1040, |z| <= 932 quays) must not change; no terrain
  inside it; Circuit.luau / Decor.luau / Config/Circuit.luau belong to the stadium work.

## Known open items
- Touch drag-look and the touch button routing (GET OFF, pedal slides, the grab margin round the
  pedals) are checked only offline (`tools/test_touch_look.luau`), not on a device or in Studio's
  device emulation. Still to check there: that touch positions and button AbsolutePositions share
  one space on notched phones, what Roblox sends when a finger slides onto a button, the look
  sensitivity and the 8 px look slop, the Roblox menu and focus loss releasing held buttons, and a
  real GET OFF tap and Ride tap.
- Garage container slot maxWidth 6 is smaller than the RentalKart (6.097).
- Yard Lights: TrackLayers dressing reshuffled without a signature bump; price hand-set.
- `src/client/UI/Kit.luau:434-435` sets TextWrapped = false after TextScaled = true, which clears TextScaled
  (the same Roblox bug Decor had): a Kit label with Scaled but not Wrapped renders at its TextSize.
