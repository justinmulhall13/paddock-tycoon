# World-coupling audit: small flat island -> massive mountain island

Read-only audit of /Users/jmulhall/Documents/paddock-tycoon (snapshot 2026-11-16). Every
reference is `file:line` in that repo. Offline numbers come from the mock runtime copied to
`scratchpad/island/understand/mock/` (`harness_count.luau`, `harness_plot.luau`,
`harness_harbour.luau`, bundled with `bundle.py`). Circuit numbers are a snapshot: the venue
workflow is rebuilding Circuit.luau right now.

## 0. The short list (what will break or block)

1. **`World.ISLAND_X / ISLAND_Z` must NOT change.** They size the central complex, not "the
   world": the lawn, the four quay walls, the promenade paving and wall cuts, every lamp, bench and
   planter loop and the QuayRail (`WorldHub.luau:25-26, 94-122, 401-454, 467-485, 776-787`).
   Changing them would move the central complex. Add new constants for the big island.
2. **`WorldHub.sea()` (`WorldHub.luau:765-789`) would destroy a terrain island.** It
   FillBlocks water (y -15..-3) and sand (y -19..-15) over every 512-stud chunk outside the
   centre, out to x -3000..3144 and z -2400..2720. Then it fills Air over |x| <= 1042,
   |z| <= 934, y -19..-3. It skips everything when its probe at (0..4, -12..-8, 972..976) reads
   Water, so land at that spot makes it re-run on every boot. It has to be rewritten together
   with the terrain generator.
3. **Each plot's Harbour item needs open water behind the plot rows.** `t_harbour`
   (`Trackside.luau:992-1032`, $60M, rebirth 3) builds a quay at |z| 934..944, y -15..0, across
   the plot's full 640-stud width. It moors three yachts at |z| 944.8..974.7 (hull bottoms at
   y -5.34) and puts firework spots at |z| 980, y 70. Terrain there would beach the yachts and
   bury the quay. Keep water over |x| <= 1042 (or at least the three plot spans) from |z| 934
   out to at least |z| ~1000, better ~1060, with the bed at -15 or lower.
4. **VehicleService only has the Plot and Race guard modes**
   (`VehicleService.luau:37, 1273-1348`). A ground car off its own plot is reset to the plot
   grid within 0.25 s, and `spawn()` refuses ground cars off-plot
   (`VehicleService.luau:1398`). Free roam needs a third mode (or an equivalent flag) on the
   server **and** on the client: R / flip-recovery teleports a non-Race car to the nearest frame
   of the *own plot track* (`DriveController.luau:297-334`), which can be thousands of studs
   away and not streamed in.
5. **The flying-car bounds and ceiling are absolute and small.** `WORLD_HALF_X` is 1160 and
   `WORLD_HALF_Z` is 1090 (`World.luau:43-44`). `FLIGHT_CEILING` is 420 *absolute Y*
   (`World.luau:45`, used at `DriveController.luau:670` and `VehicleService.luau:1178, 1183`).
   `clampedWorld` clamps Y to 10..420 (`VehicleService.luau:1183`), which buries a reset car in
   any mountain taller than 10 studs. Peaks above about 400 make the Aero-Formula reset itself
   ("Back on the circuit!") just by driving up a mountain road.
6. **PlotBuild requires every ModuleScript directly in `src/server/Build`** except the
   `NOT_LAYERS` list (`PlotBuild.luau:18-23`). `tools/dev/preview_plot.luau:10-13` does the same.
   A new `Build/Island.luau` (or `Terrain`, `Bridges`) gets required as a plot layer module.
   Either add the name to `NOT_LAYERS` or put the island code in a sub-Folder with **no**
   `init.luau`.
7. **Streaming is not in the project file.** `default.project.json` sets only `Gravity` under
   Workspace. StreamingEnabled, its radii and its integrity mode live in the Studio place (they
   are not scriptable, and Rojo serve cannot set them). The default MinRadius of 64 against a
   185 studs/s F1 means cars outrun streaming on long roads. Set
   `StreamingIntegrityMode = PauseOutsideLoadedArea` (or MinimumRadiusPause) and larger radii in
   Studio, and mirror them in `default.project.json` for `rojo build`.
8. **No minimap, compass or waypoint exists anywhere** (only a stale comment in
   `TrackPath.luau:4`). A massive island needs one: this is new UI, not a coupling.

## 1. How the centre is built today (exact parts; join the terrain to these)

All of it is in `workspace.World`, built and destroyed on every boot by `WorldHub.build`
(`WorldHub.luau:854-906`; the circuit is built into the same model at line 904). Plots live in
`workspace.Content.Plots.Plot_i` (`Plots.luau:208-235`). Vehicles are in `workspace.Vehicles`.

| Part (Name) | Built at | Size (x, y, z) | World extent | Top | Material |
|---|---|---|---|---|---|
| IslandLawn (2, split at x = 10) | WorldHub.luau:94-101 | 1051 x 4 x 1866 / 1031 x 4 x 1866 | x -1041..10 / 10..1041, z -933..933, y -4.2..-0.2 | **-0.2** | Grass, GrassDark |
| QuayCap N/S (4, split at x = 0) | :103-113 | 1042 x 1 x 2 | x -1042..0 / 0..1042, z ±(932..934) | **0.0** | Limestone, white |
| QuayWall N/S (4) | :104-113 | 1042 x 14 x 2 | same x/z, y -15..-1 | -1 | Slate |
| QuayCap E/W (2) | :114-115 | 2 x 1 x 1864 | x ±(1040..1042), z -932..932 | **0.0** | Limestone |
| QuayWall E/W (2) | :114-115 | 2 x 14 x 1864 | x ±(1040..1042), y -15..-1 | -1 | Slate |
| Bollard (48) | :117-121 | cyl 1.2 x 1.3 | x ±1041.2, z every 40 for |z| > 434 (south -462..-902, north 458..898) | 1.25 | Metal |
| Promenade paving (4, split at x = 40) | :401-403 | 1080 / 1000 x 1 x 50 | x -1040..40 / 40..1040, z ±(380..430), y -0.7..0.3 | **0.3** | Pavement |
| PromenadeWall + coping (5 runs) | :409-427 | 1.2 high + 0.25 coping | z ±(380..381) (coping 379.8..381.2), x to ±1040, cuts at footbridges and lobby | 1.75 | Concrete / Slate |
| QuayRail (rails, glass, 22 posts per side) | :468-480 | top rail 0.4 x 0.3 x 860; glass 0.12 x 3.05 x 859.6; posts 0.5 x 4.05 x 0.5 | x ±1041, **z -430..430 only** (promenades + circuit band); y -0.3..3.75 | 3.75 | Metal / Glass (CanCollide off) |
| Quay benches | :481-484 | | x ±1035, z ±405 | | |
| Turf (Circuit, 2, split at x = -20) | Circuit.luau:342-356 | 1020 / 1060 x 1 x 760 | x -1040..-20 / -20..1040, z -380..380, y -0.7..0.3 | **0.3** | Grass, attribute Grip 0.55 |
| Plot ground slabs (per plot) | Base.luau:36-41, 52-86 | 4 thick | plot box: centre (±680 or 0, ±680), local x -320..320, z -250..250 (world |z| 430..930), y -4..0 | **0.0** | Ground / Grass / Concrete |
| LobbySpawn | WorldHub.luau:876-892 | 16 x 1 x 16, invisible | (-140, 0.6..1.6, -404) | | |

Seams to keep staggered (new parts must not line up with them): lawn at x = 10, quay at x = 0,
promenade at x = 40, turf at x = -20 (`WorldHub.luau:92-94, 399-401`, `Circuit.luau:343-345`).

Below the centre: nothing. The lawn bottom is -4.2 and the quay walls go down to -15. `sea()`
cleared y -19..-3 inside |x| <= 1042, |z| <= 934, so there is no terrain under the central
parts. The FillBlock region is not voxel-aligned (1042/4 = 260.5), so partly filled water
voxels sit right against the quay faces.

### Plan view of the perimeter (north half; the south half is a mirror)

```
 z=1000+ |                    [water needed: Harbour yachts 944.8..974.7, fireworks 980]
 z=944   |   +--Harbour quay (per plot, only if t_harbour owned) top 0, y -15..0---+
 z=934   |===+====== QuayCap top 0 / QuayWall y -15..-1  (x -1042..1042) =========+=== outer face
 z=933   |   lawn -0.2 strip (930..933)
 z=930   |   [plot back edge: wasteland slab top 0 / team fence at 929.5 at level 6]
         |  lawn |  PLOT 1  |gap|  PLOT 2  |gap|  PLOT 3  | lawn
         |  -0.2 |x-1000..-360| 40|x-320..320| 40|x 360..1000| -0.2  (gaps |x| 320..360)
 z=430   |   plot front fences + owner doors (local x -95)
 z=380   |   PROMENADE paving top 0.3 (x -1040..1040), wall/coping at 380..381
 z<380   |   circuit TURF top 0.3 to |x| 1040; circuit content only inside |x| <= 960
         x=-1042 (E/W quay outer face)                      x=+1042
           QuayRail glass at x ±1041 for |z| <= 430 only; bollards for |z| > 434
```

## 2. Where the centre meets the outside

**Plot back fences (north row |z| = 930, south row mirrored).**
- The plot box ends at local z = +250 (world |z| 930), and the slabs go to the edge (top 0).
- The team fence's back run sits at `own.z1 - 0.5` (`Base.luau:211-225`), so it moves with the
  land level:

  | Land level | Back fence local z | Back fence world \|z\| |
  |---|---|---|
  | 0 | -10.5 | 669.5 |
  | 1-3 | 74.5 | 754.5 |
  | 4 | 169.5 | 849.5 |
  | 5 | 204.5 | 884.5 |
  | 6 | 249.5 | 929.5 |

- Fence parts are all CollisionGroup CarBarrier: posts 0.6 x 7.5, wrap y 0.3..3.5, mesh
  3.5..7.0, rail at 7.0.
- Behind a fence below level 6 there is wasteland. "Old boundary" posts stand at local z 248.5
  where the edge crosses wasteland (`Base.luau:255-270`). They are random gappy CarBarrier
  posts, not a wall.
- Past the plot edge: lawn at -0.2 from 930 to 933, then the quay cap (top 0) from 932 to 934,
  then either the Harbour quay (934..944, top 0) or sea at y -3.
- Nothing physical stops a car at the plot edge. The 4 Hz guard resets it once it is 4 studs
  outside the box (`VehicleService.luau:1303`, `Plots.contains(plot, pos, -4)`).
- The Trackside comment "world z 592..594" (`Trackside.luau:994`) is stale. The real island quay
  is at 932..934.

**Circuit east/west ends.**
- Circuit content stays inside |x| <= 960 (`World.luau:14`).
- Turf (top 0.3, Grip 0.55) runs on to |x| = 1040. There it meets the E/W quay cap (top 0.0, so
  a 0.3 step down) with the QuayRail glass railing on it at x = ±1041 for |z| <= 430.
- Outside x = ±1042 there is sea. No vehicle or foot path leaves here today.

**Plot gaps and outer strips.**
- Lawn at -0.2 fills |x| 320..360 (between plots) and |x| 1000..1040 (outside plots 1, 3, 4 and
  6), from |z| 430 to 933.
- These strips are walkable from the promenade. At |x| 1000..1040 a walker reaches the E/W quay
  cap, which is open (bollards only) for |z| > 434: the only foot route to the island edge today.

**Lobby.**
- `World.Lobby` is at (-140, -404) on the south promenade (`World.luau:50-62`;
  `WorldHub.luau:276-375`; `Lobby.luau:25-34`). It does not touch the outside: it is 528 studs
  from the south quay and 900 studs from the west quay.
- Its "in the lobby" box is x -200..-80, z -430..-344, Y < 60 (`Lobby.luau:32-34`).

## 3. Coupling inventory

### 3.1 `src/shared/Config/World.luau`: constants and every user

| Constant | Value | Users | What it assumes / what to do |
|---|---|---|---|
| PLOT_SIZE_X/Z | 640 / 500 | Base:19-20, Trackside:22-23, 996; TrackLayers:86; Plots:36-37; client Lobby:134-135; RaceHud:1530 | Plot box. **Keep.** |
| PLOT_GAP | 40 | World:19, 29, 43 | Keep. |
| ROW_EDGE | 430 | WorldHub:23 (hedges, lamps, trucks, rails length 2*430); check_circuit:183 | Keep. |
| PROMENADE_INNER | 380 | WorldHub:24; check_circuit:183 | Keep. |
| CIRCUIT_HALF_X/Z | 960 / 375 | Circuit:1832 (off limits), Ambience:119 (race music zone, no Y check), check_circuit:57 | Keep. |
| ISLAND_X / ISLAND_Z | 1040 / 932 | WorldHub:25-26, 33-34 and everything listed in section 1 | **Keep: they mean "central quays" now.** Rename only in comments. |
| BOULEVARD_HALF_WIDTH | 410 | none | Dead; can stay. |
| GROUND_Y | 0 | Plots:221, client Lobby:271 | Plot origin height. Keep. |
| Plots / PLOT_COUNT | 6 spots | Plots:212, WorldHub:69-72, client Lobby:261, tools/dev | Keep. |
| WORLD_HALF_X/Z | 1160 / 1090 | VehicleService:1175-1176, 1182 | **Change.** Replace with new big-island/sea bounds (new constant, e.g. `World.MAP_HALF_X/Z`). |
| FLIGHT_CEILING | 420 (absolute Y, despite the "above ground" comment) | VehicleService:1178, 1183; DriveController:670 -> VehiclePhysics:760, 973, 1041-1047 | **Raise** above the highest peak plus about 150. Keep `VehiclePhysics.DEFAULT_CEILING = 420` (`VehiclePhysics.luau:196`): `tools/test_physics.luau:1122` asserts the default ceiling of 420 because it builds the sim without opts (line 112). |
| Lobby | box and spawn | WorldHub:276-375, 442, 450, 879; Lobby:16-34; Circuit:1837 | Keep. |
| DOOR_LOCAL_X / DOOR_WIDTH | -95 / 28 | Base:21-22; Plots:84; WorldHub:71 | Keep. |

New constants the island will want (suggested): `World.WATER_Y = -3` (today duplicated as
`WorldHub.WATER_Y` at `WorldHub.luau:32` and hard-coded at `Trackside.luau:1000-1003`),
`World.MAP_HALF_X/Z` (terrain island), `World.SEA_HALF_X/Z` (water extent),
`World.HARBOUR_Z1` (open-water edge behind the plot rows), `World.Depots`, and the road network
(spline control points) in a new `Config/Island.luau`.

### 3.2 `src/server/Build/WorldHub.luau`

Only the sea (`:763-789`) and lighting (`:791-849`) sections may be edited.

- `ground()` (`:89-123`): lawn, quays, bollards. Off limits, so the terrain must join these
  parts as they are.
- `promenades()` (`:377-486`): paving to ±1040, wall cuts, lamps and benches looped over
  `-ISLAND_X + 30 .. ISLAND_X - 30`, food trucks (`:387, 457-466`, possibly being edited by the
  venue workflow), and the QuayRail (`:467-485`). Off limits: the sea railing cannot be opened
  for a road or path now.
- `sea()` (`:765-789`):
  - The probe at `:767-771` (water at (0..4, -12..-8, 972..976)) decides whether to skip.
  - The chunk loop at `:772-784` fills **111 chunks**, about **5.46 M water voxels and 1.82 M
    sand voxels**, with a `task.wait()` per chunk: at least 1.85 s of boot at 60 Hz plus the fill
    time.
  - The air clear is at `:786-787`.
  - The sea is asymmetric (x to 3144, z to 2720) because of the 512 stride.
  - **Rewrite needed:**
    1. Version the terrain with an attribute on `workspace.Terrain`, for example
       `IslandVersion`. On a mismatch, run `Terrain:Clear()` and regenerate. The old water probe
       cannot tell a stale saved sea from the new island, and a Studio place saved earlier may
       already hold the old sea.
    2. Write water only where the island is below WATER_Y.
    3. Keep the air or water band around the quays and harbours (section 4).
    4. Never write voxels at y > -4.2 inside |x| <= 1042, |z| <= 934, nor at y > -15 inside the
       Harbour quay footprint.
- `lighting()` (`:793-849`):
  - Atmosphere is Density 0.3, Offset 0.2, Haze 1.4, Glare 0.25.
  - Sky, Bloom, Grade and SunRays are set here, along with Clouds (Cover 0.55) on
    `workspace.Terrain`.
  - Water is WaterColor (22, 112, 132), Reflectance 0.7, Transparency 0.45, WaveSize 0.12,
    WaveSpeed 8.
  - Re-tune the Atmosphere so the haze is total at about the streaming target radius, which
    hides the streaming edge and the sea edge. **Also re-tune the server DayNight blend tables**:
    `DayNight.luau:170-190` (dusk: atmDensity 0.36, atmOffset 0.14, atmHaze 2.2) and
    `:197-216` (night: 0.26, 0.1, 0.8). Their comment at `:194` says "so the far side of the map
    stays in view", which a big island changes. `DAY_LOOK` (`:147-167`) is re-read from the live
    Atmosphere at init (`:288-306`), so only dusk and night are hard-coded.
- `build()` (`:854-906`) destroys and rebuilds `workspace.World` on every boot. Put the island in
  its own model (for example `workspace.Island`), built by a new module called from Main, not
  under World.

### 3.3 `src/server/Services/VehicleService.luau`

| Line(s) | Code | Assumption | Change for free roam |
|---|---|---|---|
| 9-16, 37 | Modes, `export type Mode = "Plot" \| "Race"` | Only two places to drive | Add `"Roam"` (or keep Plot plus a `Roam` attribute; a separate mode is clearer). |
| 45, 935-972 | `EXIT_GRACE 0.3`: an empty non-race, non-bike car is destroyed | Fine on a plot | Roam: park like a bike (prompt) or keep destroying, but the player is then on foot far from home. The PADDOCK button still works (3.6). |
| 54, 913-933 | `standBike` ray 3 up / 17 down | Ground close under the bike | Fine on roads. On a cliff edge it does nothing (stays as is). |
| 55-56, 1052-1060 | Streams the target first if it is more than 150 studs from the character | Good | Depot spawns reuse it. |
| 57-58, 1260-1270 | `CIRCUIT_KEEP_OUT 6`, lift to `SURFACE_Y + 60` | Circuit is central | Fine. |
| 621-622 | Car `PersistentPerPlayer` for its driver | Good | Keep. |
| 814 | Re-entry prompt only for `mode == "Race" or bike` | | Add Roam if roam cars park. |
| 1147-1155 | `plotGrid()` | Reset or spawn on the own track | Roam needs `roadReset()` (nearest road frame) and `depotSpot()`. |
| 1174-1179 | `insideWorld`: \|x\| <= 1160, \|z\| <= 1090, Y >= -20, Y <= 440 | Small flat island | New map bounds. The ceiling must clear the peaks. The Y floor should relate to WATER_Y, plus an underwater test (wheel casts IgnoreWater, so a car drives along the sea bed at y -15). |
| 1181-1189 | `clampedWorld` Y clamp 10..420 | Flat ground at 0 | Terrain-aware: raycast down from the ceiling at (x, z) and place above the hit. |
| 1194-1215 | `resetCFrame`: Race -> circuit, flyer -> clamp, else -> plot grid | | Roam -> nearest road frame, else depot. |
| 1286-1307 | Guard "inside" per mode: flying/Aero -> insideWorld and not on the circuit; plot -> `Plots.contains(plot, pos, -4)` and Y > -20; race -> `CircuitPath.contains(pos, 8)` | | Add a Roam branch: inside map, not `CircuitPath.contains(pos, 6)`, not inside the central-complex box (\|x\| <= 1042, \|z\| <= ~1000 including harbours) except depot pads, not in a foreign plot, not submerged. |
| 1311 | Reset message "Back to the track!" / "Back on the circuit!" | | Add "Back on the road!". Today a grounded Aero on a mountain above y 440 would read "Back on the circuit!". |
| 1244-1256 | `speedLimit = vmax*1.35+20` | Flat | Fine on 12% grades (section 5). Steep drops trip strikes: a kart's limit is 87.5 studs/s, reached after about a 170-stud fall. |
| 1352-1404 | `spawn()`: in own plot -> grid; Aero -> 8 studs ahead (ray 6 up / 60 down, fallback -3); else "Go to your own track to drive" (1398) | | Roam entry point (3.10). Also needed: DRIVE from a stopped roam car must swap in place. The Tablet allows DRIVE in a stopped car (`Tablet.luau:1184-1195`), but spawn() would refuse off-plot. |
| 1407-1416 | `spawnAt` only for `"Race"` | | Leave alone, or allow `"Roam"` for depots. |
| 1483 | Exit: Race or bike unseat, else destroy | | Roam rule (as for 45). |
| 1515 | Flight refused unless `car.mode == "Plot"` | | Allow `"Roam"` for the Aero-Formula. |
| 1593 | Season change removes the car only for `mode == "Plot"` | | Include Roam. |

Note: the Aero-Formula already roams on the ground. In Plot mode a `vehicle.flying` car is
bounded by `insideWorld` even when not flying (`:1295-1301`), and it can spawn anywhere off-plot
(`:1384-1396`). So the only roam-capable vehicle today is the Robux flyer.

### 3.4 `src/server/Services/Plots.luau`

- `contains` (`:55-59`) and `at` (`:61-68`) have **no Y bound**. The owner-door loop (4 Hz,
  `:276-293`) ejects any non-allowed character whose position is over a plot footprint at any
  height, and claims a free plot for a plotless player who enters it (`:284-286`). Rule for the
  island: **no road, bridge or flight path the game routes players over may cross a plot
  footprint** (|x| <= 1000, 430 <= |z| <= 930). Do not add a Y bound: "the flying car is still
  blocked by owner doors" depends on it.
- `eject` (`:126-151`) pivots a seated vehicle to `doorOutsideCFrame` plus 6 up on the promenade
  (`:83-85`). A Roam car ejected there is off-road, so the Roam guard must reset it to the road
  rather than leave it on the promenade.
- Respawn (`:244-252`) pivots home without `RequestStreamAroundAsync`. A death far out on the
  island respawns at home, as today. Optionally stream first, as `Lobby.teleport` does.
- `spawnCFrame` (`:73-80`) and the plot origin (`:221`, Y = GROUND_Y 0) are plot-local. No change.

### 3.5 `src/server/Services/Lobby.luau`

`WALK_Y 0.3` (`:17`), `spawnCFrame` (`:25-30`), `contains` with Y < 60 (`:32-34`).
`teleport` (`:38-81`) despawns any non-race car, streams the target in and moves the player.
**This is already the "come back from anywhere" path**: GoToPlot (`:84-94`) is the PADDOCK
button and works from any distance. No change needed.

### 3.6 Races, AI and laps

- `RaceService.luau:1854-1868` (`goToRace`) teleports to the lobby from anywhere and despawns a
  roam car. `:261-268` (`sendHome`) and `:1657-1680` (`cleanup`) only send home players still at
  the circuit. `:1629-1651` (`inPitComplex`, `onFootAtCircuit`) use |Y - SURFACE_Y| < 40. The
  grid spawn goes through `place()`, which destroys the roam car and streams the grid. No change
  needed.
- `Laps.luau:101` counts only `Mode == "Plot"` vehicles, so Roam is automatically excluded. If a
  back gate lets a roam car re-enter its plot, switch it back to Plot so laps count.
- `AIDrivers.luau` and `GhostCars.luau` are plot-local or circuit-only. No change.
- `Garage.luau:1191` (`parkedBike`) returns a parked bike to its slot only when
  `Mode == "Plot"`; include Roam. `PARK_REACH 40` / `PARK_RETURN 20` (`:83-84`) then send a roam
  bike home 20 s after its rider walks 40 studs away.
- `RaceHud.luau:1601-1616`: a non-Race vehicle runs the plot lap clock only inside the own plot
  box. No change.

### 3.7 Client controllers

- **DriveController.luau**
  - `:116-120`: wheel casts use `IgnoreWater = true` and CollisionGroup Car. Cars drive under
    the sea on the sand bed, so the server must reset submerged roam cars.
  - `:182-184`: a cast that hits a CarBarrier part returns nil, so invisible containment walls
    are not road. Bridge side walls can use CarBarrier.
  - `:297-334` (`resetTarget`, used by R and by flip-recovery at `:484-492`): Race -> circuit;
    **anything else -> nearest frame of the own plot track** (`ownPlotPath` `:267-286`); the
    flyer stays in place when it is more than 150 studs from that track (`:331`). Roam needs a
    road-frame branch.
  - `:670`: `flightCeiling = World.FLIGHT_CEILING`.
  - `:373-394` (`settle`): ray of rest + 2. Fine.
- **DriveCamera.luau**
  - `:95-99`: occlusion casts use group Character, `RespectCanCollide`, `IgnoreWater`. The
    boom snaps in on any CanCollide part. **Bridge cables, hangers and tower lattice must be
    CanCollide = false and CanQuery = false** or the chase camera clips in on every bridge.
    Terrain occludes correctly.
  - The "Far" view is just a higher, further chase rig (`:52-62, 150-184`). It has no draw
    distance, so there is nothing to change.
- **DayNight.luau (client)**
  - `:186, 219, 270`: position-hash stagger, which is world-agnostic.
  - `:471-485`: a whole-workspace `GetDescendants` pass at init plus `DescendantAdded` checks.
    The cost grows with streamed instances. Keep island lights tagged and few (shadows off).
- **WorldFX.luau**
  - Fireworks: `:58, 1218` launch from `max(spot.Y - 58, 2)`, which assumes ground near 0.
    `:1256-1277` falls back to y 85 over the stands. `:1280-1308` falls back to plot local
    (x, 70, 300), over the harbour water.
  - Palms: any BasePart whose name contains "Frond" sways within 250 studs (`:66, 1394-1397`).
    Name island foliage differently unless it should sway; there is a per-frame cost.
  - `:1628-1632`: a whole-workspace scan at init.
- **Ambience.luau** `:118-120, 249`: race music by the circuit box with no Y; lo-fi everywhere
  else. Optional: an open-road ambience bed for the island.
- **PadFX.luau**: distance-scaled pad labels. No world coupling.
- **client Lobby.luau** `:259-274`: own-plot box check for the PADDOCK and claim flow. No change.
- **Tablet.luau** `:1184-1200, 1246-1283, 1298, 1392`: garage DRIVE, KEEP DRIVING and the
  `trackOk` gate (`minTrackTier`). This is where a ROAM button goes (3.10).
- **VehicleFX.luau** `:76-90`: loose-surface FX by material name. It already covers the terrain
  materials (Grass, Ground, Sand, Mud, Snow, Sandstone). No change.

### 3.8 Shared physics and surfaces

- `VehicleSpecs.luau:155-191`: SURFACE_GRIP by material name. Asphalt 1.0, Concrete 0.97,
  Pavement 0.95, Slate/Basalt 0.93, Rock 0.8, CrackedLava 0.8, Ground 0.9, Grass 0.6, Sand 0.45,
  Mud 0.4, Snow 0.35, Glacier 0.2, Water 0.3.
- `:195-208`: SURFACE_DRAG. Grass 1.6, LeafyGrass 1.7, Ground 1.3, Rock 1.3, Pebble 2.5,
  Snow 2.2, Sand 3.0, Mud 3.0.
- `OFFROAD_RESISTANCE 0.12` (`:118`): the rolling coefficient on Sand is about 0.285, the same
  as a 28% climb.
- Terrain materials map straight in, so no code change is needed. Use Asphalt, Pavement or Slate
  for road surfaces, and keep Sand and Mud off any road that must be passable.
- `Physics.luau:12-28`: Car collides with Default (terrain) and CarBarrier. Characters ignore
  CarBarrier. Ghosts ignore everything.

### 3.9 Boot order, streaming, tooling

- `Main.server.luau:59-63`: `WorldHub.build` -> `lighting` -> `DayNight.init` -> `sea`, then
  plots and services. **`PlayerData.init` is last (`:88`)**, so every second spent on terrain
  before it delays every profile load and the claim screen shows "Still loading".
  - Option A: run the island build in `task.spawn` and set `workspace.IslandReady`; ROAM is
    refused until then.
  - Option B: bake the terrain into the Studio place. The repo place file
    `build/PaddockTycoon.rbxlx` has **no Terrain at all** (0 `class="Terrain"`), so today's
    terrain only exists at runtime or in the saved Studio place.
  - Print the island build time next to the `[Main] server ready in` line.
- `Main.client.luau`: there is no world-dependent order. DayNight, WorldFX and Ambience start in
  LATER (`:47-49`).
- `default.project.json` Workspace: only Gravity 196.2.
  - Recommended settings in Studio: StreamingEnabled true; StreamingMinRadius about 128-256
    (fast cars); StreamingTargetRadius about 1024-2048 (memory-bound on phones);
    StreamingIntegrityMode PauseOutsideLoadedArea; StreamOutBehavior Opportunistic;
    ModelStreamingBehavior Improved. These match `docs/research/visuals.md:225-233`.
  - Mirror them in `default.project.json` so `rojo build` keeps them.
  - **Unverified**: whether distant terrain or landmark models render beyond the target radius.
    Check in Studio on a phone emulator. If they don't, the far volcano and bridges will not be
    seen from the centre. Consider `Model.LevelOfDetail = StreamingMesh` on landmark models.
- `PlotBuild.luau:18-23` and `tools/dev/preview_plot.luau:10-13`: the auto-require trap
  (section 0, item 6).
- `tools/dev/preview_world.luau:8-11` calls `WorldHub.sea()` behind `_G.pwSea`. Update it if
  sea() changes meaning.
- `tools/check_circuit.luau:57, 183`, `test_physics` (ceiling 420), `test_progress` and
  `check_tracks` only touch the constants that stay. They keep passing as long as the existing
  World constants and the `VehiclePhysics.DEFAULT_CEILING` stay unchanged.

### 3.10 Everything that hard-codes a sea-level ground height (Y about 0)

| Where | What |
|---|---|
| VehicleService.luau:1177, 1303, 1306 | Y >= -20 floor |
| VehicleService.luau:1183 | Y clamp 10..420 |
| VehicleService.luau:1178 | Ceiling 440 |
| VehicleService.luau:1264 | SURFACE_Y + 60 |
| VehicleService.luau:1394 | 60-stud downward ray for the flyer spawn |
| Lobby.luau:17 | WALK_Y 0.3 |
| Lobby.luau:33 | Y < 60 |
| CircuitPath.luau:219 | \|Y - SURFACE_Y\| <= 40 |
| RaceService.luau:1637 | \|Y - SURFACE_Y\| < 40 |
| WorldFX.luau:1218, 1270-1272, 1292 | Firework launch floor and fallback heights |
| Trackside.luau:1000-1003 | Yacht waterline -3 |
| WorldHub.luau:32 | WATER_Y -3 |
| World.luau:45 | FLIGHT_CEILING |
| VehiclePhysics.luau:196 | DEFAULT_CEILING 420 |

None raycast for "y = 0" explicitly. The rays (standBike, flyer spawn, settle, wheel casts,
camera, VehicleFX `:916`, Garage `:481, 518, 749`) all work over terrain.

## 4. Joining the terrain to the centre cleanly (constraints for the terrain agent)

1. Terrain must be absent at y > -4.2 inside x -1042..1042, z -934..934. The lawn's bottom is
   at -4.2 and the quay walls run to -15, so keep terrain below about -16 under the quay walls
   or leave it empty there.
2. Behind each plot row, keep **open water** over the full plot x-range, |z| 934..>=1000 (1060
   recommended), bed <= -15, so the Harbour quay (934..944, y -15..0), the yachts (to 974.7,
   draft to -5.34) and the fireworks (|z| 980) stay right. The firework spots in each plot are at
   plot-local x -240, -80, 80 and 240, z 300, y 70.
3. Against the E/W quay outer faces (|x| = 1042):
   - Either keep water (a channel, zero seam work),
   - or let the terrain rise toward the quay with its surface at least 0.5 below the quay cap
     (cap top 0, so terrain top <= -0.5 within 4 studs of the wall).
   - Never put a flat terrain top at y 0, 0.3 or -0.2 touching or under the parts: those are the
     cap, paving/turf and lawn tops, and that is z-fighting.
   - The QuayRail glass at x ±1041 (|z| <= 430) stays a railing over a drop.
4. Terrain heights next to the centre should stay low (sea level to a few tens of studs) for a
   few hundred studs, so the plot, circuit and promenade sightlines stay open. Mountains and the
   volcano go further out.
5. Anything the game routes players over must keep off the plot footprints
   (|x| <= 1000, 430 <= |z| <= 930), because the door rules have no Y bound (3.4).
6. Seams: keep new part seams off x = 0, 10, -20 and 40 near the centre.

## 5. Driving limits for roads and bridges (from the real specs)

From `VehicleSpecs` (dumped offline; studs; g_eff = 9.81 m/s^2 / 0.448 = **21.9 studs/s^2**,
because cars feel real gravity through the counter-force):

| Vehicle | vmax | chassis bottom above road | wheelbase | susp. travel |
|---|---|---|---|---|
| RustyBike / RoadBike | 41 / 47 | 1.97 / 1.95 | 3.15 / 2.99 | 0.09 |
| Rental / Racing Kart | 50 / 66 | 0.61 / 0.62 | 3.91 / 4.22 | 0.09-0.10 |
| F4 / F3 / F2 | 90 / 112 / 135 | 0.61 / 0.53 / 0.54 | 8.75-9.61 | 0.15 |
| F1 / F1Evo / F1Champion / Aero-Formula | 160 / 172 / 185 / 160 (flight 152) | **0.50** | **10.93** | 0.15 |
| Heritage76 / Hypercar | 165 / 175 | 0.78 / 0.83 | 8.52 / 10.93 | 0.27 / 0.24 |

- **Crests (no launches):** the vertical curve radius needs R_v >= v^2 / g_eff. That is 164
  studs at 60 st/s, 457 at 100 and **1563 at 185**. Downforce helps the F1s but do not rely on
  it. Design crests with R_v >= 600 where fast cars are expected, and limit the approach speed
  elsewhere with bends.
- **Sags and lips:** an F1 bottoms when the sag over its wheelbase,
  wb^2 / (8 R_v), exceeds about 0.35 (clearance 0.5 minus travel). So R_v >= 45 is the absolute
  minimum; use >= 150. Deck and road segment joins must be step-free (< 0.05) because the
  chassis is the car's only collider (`VehicleService.luau:635-646`).
- **Bends:** r = v^2 / (a * g_eff). At 1.2 g: r = 137 at 60 st/s, 380 at 100. The tightest
  GP-circuit corner is r40 at width 44 (`Config/Circuit.luau:25-38`). The F1 lock is 25 degrees,
  a turning radius of about 23. Mountain switchbacks should be r >= 40 at width >= 30.
- **Grades:** power is not the limit. RustyBike (4 kW, 95 kg) holds about 49 st/s on a 20%
  grade on asphalt, and the Rental Kart (9.5 kW, 165 kg) about 30 m/s. Use <= 10-12% for flow
  and <= 15% for short pitches, so descents stay under the speed guard.
- **Surfaces:** roads should be Asphalt, Pavement or Slate parts or terrain. Sand or Mud on a
  slope costs as much as a 28% climb.
- **Part budget for roads:** `Geometry.quad` (`Geometry.luau:175-201`) makes 1 Part per
  rectangle, 3 per trapezoid and 4 wedges otherwise. A graded and banked curve falls into the
  4-wedge case: about 4 parts per segment per strip.

## 6. Performance baseline (numbers)

- **Central world today: 10,398 parts, 138 lights.**
  - Circuit: 8,060 parts and 63 lights. The biggest sections are Barriers 2,347, Surface 1,760,
    Grandstands 1,404, Kerbs 672 and PitLane 479.
  - Promenades: 1,809 parts and 64 lights. Hub: 441 and 10. RaceLobby: 25 and 1. Lawn and quays:
    62 parts including bollards.
- **Plot:** about 3,707 parts empty. A maxed Season-4 plot is at least 8,822 parts and 14 lights
  (five layers failed in the mock, so the real count is a little higher).
- **Six plots:** about 22 k parts empty, up to about 53 k+ maxed. The server therefore holds
  **about 33-64 k parts before the island**.
- **Sea today:** 111 FillBlock chunk pairs, about 7.3 M voxels, at least 111 frames of boot
  (about 1.9 s plus fill).
- **Island terrain sizing:** columns = (side / 4)^2, and voxels written ≈ columns x the shell
  depth in voxels.
  - A 6,000-stud square is 2.25 M columns; 8,000 is 4 M; 10,000 is 6.25 M.
  - Writing only a crust 5 voxels (20 studs) thick plus the water layer, a 6 k island is about
    11 M voxels and a 10 k island about 31 M. Solid columns down to the bed are about 5x that.
  - WriteVoxels throughput was not measured offline. Time one 512 x 512 tile on the server and
    extrapolate. If the full build is more than about 10 s, bake the terrain into the place or
    run it async (3.9).
- **Suggested island part budget:** <= 25-30 k parts total for roads, two big suspension
  bridges, depots and dressing. Keep dressing on CanCollide = false, CanQuery = false,
  CastShadow = false where possible, and use terrain for the landform. Budget island lights at
  about 40-80, all tagged, shadows off.

## 7. Getting a vehicle out to roam and back: options and exact hooks

### Option A (recommended): ROAM in the HQ garage -> spawn at a road depot

No change to the plot builds, land, pads or tracks. "Come back" already exists: PADDOCK
(GoToPlot -> `Lobby.teleport` despawns the car and streams home) and GO TO RACE.

- `src/shared/Config/Island.luau` (new): `Depots = { {name, cframe, bays = {CFrame...}}, ... }`.
  Put them outside the central box (|x| > 1042 or |z| > ~1060), for example a bridgehead plaza
  outside each E/W quay, plus the road spline control points (3D) and the map bounds.
- `src/shared/Track/RoadPath.luau` (new): frames along the road splines plus `nearest()`.
  `Spline.frames` (`Spline.luau:63`) only does closed loops, so open roads need an open variant
  or a loop network. Used by the server reset and the client R.
- `src/shared/Net/Net.luau:10-24`: add `"RoamVehicle"` (vehicleId: string, depot: number?) to
  `Net.Functions`, or give `SpawnVehicle` a second argument.
- `VehicleService.luau`:
  - `Mode` (`:37`): add `"Roam"`.
  - New `VehicleService.roam(player, id, depot)`, modelled on `spawn()` (`:1352-1404`). It runs
    `canUse(player, v, false)` (decide whether `minTrackTier` applies on the island), refuses
    `current.mode == "Race"`, refuses when not `workspace:GetAttribute("IslandReady")`, picks a
    free bay (check `workspace:GetPartBoundsInBox` against `workspace.Vehicles`), then calls
    `place(player, v, bayCF, "Roam")`. place() already streams far targets (`:1052-1060`).
  - Prompt for parked roam cars (`:814`).
  - `onVacant` (`:940, 959`) and `exitRemote` (`:1483`): park Roam like a bike, or destroy.
  - `guardCar` (`:1286-1307`): Roam bounds as in 3.3.
  - `resetCFrame` (`:1194-1215`): Roam -> `RoadPath` nearest frame plus 2, else the depot.
  - Message (`:1311`): add the road message.
  - `flightRemote` (`:1515`): allow Roam.
  - `PlayerData.Changed` (`:1593`): include Roam.
  - `spawn()`: a player seated in a stopped Roam car gets the new car at the current car's
    CFrame (DRIVE from the tablet).
  - `insideWorld` / `clampedWorld` (`:1174-1189`): new bounds and terrain-aware Y.
- `World.luau:43-45`: new map bounds and a higher `FLIGHT_CEILING`.
- `DriveController.luau:297-334`: Roam branch (RoadPath nearest frame; when more than about 200
  studs from any road, upright in place). `:670`: ceiling.
- `Tablet.luau`:
  - A ROAM button beside DRIVE on owned cards (`:1298`), or a TRACK / ISLAND segmented control
    at the top of the garage.
  - It calls `request("RoamVehicle", cb, e.v.id)` with the same busy and close handling as
    `driveVehicle` (`:1246-1262`).
  - Respect the `trackOk` decision (`:1392`).
  - UI copy: plain words, no abbreviations. Follow the Kit style.
- `Garage.luau:1191`: `parkedBike` treats `"Roam"` like `"Plot"`.
- `Laps.luau:101`: no change (Roam laps are excluded).
- `Main.server.luau:63`: replace or extend `sea` with `call(Build, "Island", "build")` (or start
  it async). Add `Island` (and any sibling module) to `PlotBuild.luau:18` `NOT_LAYERS`.
- Optional: a "Back to my paddock" ProximityPrompt at each depot that calls the same
  `Lobby.teleport(player, Plots.spawnCFrame(plot))`. Option B's walk-up depot is also possible
  later: a pedestrian path from the |x| 1000..1040 lawn strip over the open E/W quay cap at
  |z| > 434.

### Option B: a back gate in each plot's rear fence

This violates or risks the hard rules, so it is not recommended now. Hooks, for the record:

- `Base.luau:211-225` (`fence`): split the back run around `GATE_X`, plus gate posts and sign.
  The run's z moves with the land level (section 2), so the gate moves too.
- `Base.luau:255-270`: a gap in the old boundary fence.
- `Land.luau`: a keep-out lane from the gate to local z 250 so pads, structure spots, yard lights
  and garage overflow rows avoid it. **This changes buy-pad placement** (test_progress) and must
  be checked against every track tier in `Config/Tracks.luau`. The Championship Circuit runs
  nearer the edge than `Land.MARGIN` 30.
- `Trackside.luau:992-1032`: the Harbour quay spans the whole rear (local z 254..264). The yachts
  occupy local x -250..-172, -23..33 and 167..224 (north row; mirrored south), so a gate at
  local x about ±100 clears them. Each gate then needs a causeway or bridge across the harbour
  water: six crossings.
- `VehicleService.guardCar` (`:1294-1304`): a Plot car crossing local z > 250 inside the gate
  corridor switches to `car.mode = "Roam"` and `model:SetAttribute("Mode", "Roam")`, and back to
  Plot when it re-enters its own box. Foreign plots stay closed by `Plots` eject (`:287-289`).
- All the Option A server, client and Tablet hooks except the depot spawn.

### Option C: an Aero-Formula-only roam (works today)

It is already allowed off-plot (3.3, note). It needs only the new bounds, a terrain-aware clamp
and a higher ceiling. Not a solution for the non-Robux cars, but it should be right on day one.

## 8. Doc notes (for README.md / DESIGN.md; not edited)

- DESIGN "World": the centre now sits in the middle of a large mountainous island. Describe the
  harbour water band kept behind the plot rows, the depots, ROAM, and the island bounds and
  ceiling.
- DESIGN "Driving physics":
  - Server guard: add the Roam mode, its bounds and its resets.
  - Streaming: add the Studio streaming settings and IntegrityMode.
  - Free-look and R: R on the island goes to the nearest road.
- DESIGN "Locked decisions":
  - Driving: cars can now leave the plot via ROAM, so the owner must approve, since this changes
    the lock "cars are driven on the owner's own track".
  - Flying car: "anywhere on the map" still holds, with the new ceiling.
- README: the ROAM button in the HQ garage, how to get home (PADDOCK), and the island build time
  in the boot log.
- Fix the stale comment at `Trackside.luau:994` (world z 592..594 -> 932..934).

## 9. Open questions

1. Does `minTrackTier` gate ROAM? Today an F1 needs the tier-4 track to drive at all.
2. Should roam cars park with a "Get in" prompt, or vanish on exit?
3. Baked or runtime terrain? This decides the boot time against repo-as-source-of-truth.
4. Which streaming settings can the owner set in Studio? Does terrain render beyond the target
   radius on phones? (Unverified.)
5. Should the harbour water band behind the plots double as the "large water" the bridges cross?
   For example, the central complex could be an island-in-a-bay ringed by the mountain island,
   with the big suspension bridges spanning the bay.
