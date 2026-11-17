# Roblox terrain technology for the Paddock Tycoon island

Research and Studio benchmark for the "massive mountain island" world, 2026-11-16.
Scope: how to build a 8k to 16k stud island of smooth Terrain around the existing part-built
centre (plots, circuit, hub at Y = 0), what it costs, and how it behaves with StreamingEnabled
and the game's client-simulated cars.

Benchmark machine: Roblox Studio 0.747.0.7471481 on this Mac (Apple Silicon), Edit data model of
`PaddockTycoon.rbxlx` (id 33fd5b3e-...), all writes far from the world (x 23 900 .. 31 700,
z 25 900 .. 31 800). Every region written was cleared with `FillBlock(Air)` and verified empty
(see section 9). The place was never saved and Play was never started by me. Near the end someone
else put that Studio into Play mode; I ran nothing after that.

---------------------------------------------------------------------------------------------------

## 1. Headline numbers

| What | Measured |
|---|---|
| `WriteVoxels` raw speed | 1 048 576 voxels in 0.033 s (about 30 ns per voxel); 33.2 M voxels in 1.17 s |
| Building the Luau arrays for it | 0.153 s per 1 M voxels (about 130 ns per voxel). **The Luau side is 4x the engine side.** |
| `ReadVoxels` | 1 M voxels in 0.040 s |
| `FillBlock` | 16.4 to 17.1 microseconds per call (4x4 and 8x8 columns); one 2048x20x1600 water slab in 0.020 s |
| `FillBall` r 60 / `FillCylinder` h 120 r 60 / `FillWedge` 60x60x120 | 0.6 ms / 0.6 ms / 0.2 ms |
| 5-octave `math.noise` height, 262 144 columns | 0.116 s |
| 2048 x 2048 mountains (ridged, -12 .. 520), naive (512 chunks, solid columns written voxel by voxel) | 5.43 s, worst single step 0.36 s, a 0.35 s hitch afterwards (GC of 33 M table entries) |
| Same 2048 x 2048, optimised (128-stud chunks, base by one `FillBlock`, only the surface band through `WriteVoxels`, shared read-only rows) | **1.70 s**, 6.75 M voxels written, slices <= 58 ms at a 50 ms budget, worst frame afterwards 55 ms |
| Same, 256-stud chunks | 1.91 s, 10.7 M voxels, slices <= 86 ms |
| Place-file size of terrain (TerrainRegion serialised) | 2048 x 2048 mountains 1.00 MB; 1024 x 1024 mountains 248 KB (218 KB with one material per column, -12%); 512 x 512 gentle hills 49 KB; 512 x 512 flat slopes 5 KB; 2048 x 1600 water slab 1.0 KB |
| Server memory (`TerrainVoxels` tag, lags) | 0.9 MB empty to 43 MB with about 13.6 M stud^2 of mountains, about 3.2 MB per million stud^2 |
| Surface height accuracy | naive `occupancy = (h - yBottom)/4` puts the surface **2.0 studs too high**; the corrected formula is exact to 0.003 studs on flats (section 4) |
| Surface ripple on slopes (4-stud period) | 8% grade +-0.14 studs, 12% +-0.16, 30% +-0.27; hit-normal swings 2.3..8.5 deg on an 8% (true 4.6 deg), 11.4..23.8 deg on a 30% (true 16.7 deg) |
| Current boot (Studio log) | `[Main] server ready in 5.68 s` / `4.56 s` |

Studio on this Mac is not a Roblox game server. Roblox servers are shared x86 cores; I assume
they run Luau about 2x slower than this machine (an assumption, not measured). All server times
below use that factor.

---------------------------------------------------------------------------------------------------

## 2. Voxel API facts (current docs plus measurements)

- **Grid and resolution.** Voxels are 4x4x4 studs; `resolution` must be exactly 4 for
  `ReadVoxels`, `WriteVoxels`, `ReadVoxelChannels`, `WriteVoxelChannels`, `FillRegion` and
  `ReplaceMaterial`. Regions must be grid-aligned (`Region3:ExpandToGrid(4)`).
- **Size cap per call: 4 194 304 voxels (2^22)**, volume-based, so 1024x256x1024 studs and
  2048x64x2048 studs both fit. Staff confirmed it in 2023; the Terrain reference now states it for
  `WriteVoxels` and `WriteVoxelChannels`. Minimum region 4x4x4.
- **Arrays are `[x][y][z]`** and must match the region exactly.
- **Editable extent:** `Terrain.MaxExtents` is +-32 000 cells = **+-128 000 studs**
  (read in Studio: `-32000..32000`). Size is not the limit; float precision and memory are.
- **Occupancy** is 0..1 (stored at about 1/255 steps: 0.325 read back as 0.324). See section 4 for
  where the surface actually ends up.
- **`WriteVoxelChannels`** takes `SolidMaterial` (or `SolidMaterialIndex` for material slots),
  `SolidOccupancy` and `LiquidOccupancy`. **Water and solid can share a voxel** ("Shorelines"):
  verified here, a sloped sand beach written with `LiquidOccupancy = 1 - solid` below sea level
  gave 11 voxels holding both sand and water (for example sand 0.70 / water 0.30), and
  `FillBlock(Air)` cleared both channels. Use this on every beach so the water meets the sand with
  no dry gap and no water wall.
- **`FillBlock`** writes an oriented box (any CFrame) and overwrites what is there. It is the right
  tool for the deep base under each chunk, the open sea and clearing. The surface of a filled box
  that faces air also sits about 2 studs outside the box (section 4).
- **Async/beta APIs exist but are locked.** This Studio exposes `WriteVoxelsAsync_beta`,
  `ReadVoxelsAsync_beta`, `ModifyVoxelsAsync_beta`, `IterateVoxelsAsync_beta`,
  `ClearVoxelsAsync_beta` and `CreateVoxelBuffer_beta`. Calling one fails with "lacking capability
  RobloxScript". DevForum users in April 2026 still could not use them. Do not plan on them.
- **Parallel Luau:** terrain writes are not parallel-safe and `ReadVoxels` takes a mutex. Actors
  can build arrays in parallel, but handing big tables back costs about what it saves. Not worth it
  here.
- **Air writes:** a 2023 flag briefly made `WriteVoxels` ignore Air (rolled back the same day). For
  clearing, `FillBlock(Air)` is the dependable call.
- **Physics lag in Edit mode:** collision for freshly written terrain updates a frame or more later.
  Raycasts made immediately after a write hit the old geometry. Wait (`task.wait(0.5)`) before any
  raycast-based check.

### Expanded Terrain (new, per place, worth turning on before baking)
`Workspace` has an **Expanded Terrain** property (Studio Properties panel; not readable from
scripts). It swaps the terrain backend. Per the docs it "significantly reduce[s] terrain's
contribution to place file size and improve[s] terrain streaming and load times", and it unlocks
up to 62 custom terrain materials (`SetMaterialSlot`: a base material plus a colour tint; no
texture asset is needed, so it fits the "no external asset ids" rule). The place must be reopened
after the switch. Caveats from the docs: thin terrain under 16 voxels (64 studs) can disappear on
streaming clients at a small radius, and thinning terrain saves almost no memory. So keep landforms
solid, which this plan does anyway. I could not read the current setting (not scriptable). Rojo
7.7.1 is installed; whether its reflection database knows this property is unverified.

---------------------------------------------------------------------------------------------------

## 3. FillBlock columns versus WriteVoxels

For the same 512x512 area: 16 384 `FillBlock` columns took 0.269 s, against 0.19 s for the
heightmap through `WriteVoxels` (0.009 heights + 0.153 arrays + 0.033 write). `FillBlock` costs
the same per call at 4x4 or 8x8 (16-17 microseconds). Bigger columns are cheaper per area but
blockier, and they cannot write a fractional top per column as precisely. **Use `WriteVoxels`
(really `WriteVoxelChannels`, for the shorelines) for every surface, and `FillBlock` for big
uniform volumes** (bedrock base, open sea, clearing).

What makes generation fast is how many voxels Luau has to build, not the engine:
- 512-stud chunks that are solid from y = -16 to the peak: 33 M voxels, 5.4 s for 2048^2.
- 128-stud chunks, writing only from `floor((hmin - 20)/4)*4` up to the peak, with one `FillBlock`
  of rock below that, and with rows that are entirely solid or entirely air pointing at one shared
  read-only table: 6.75 M voxels, **1.70 s for 2048^2 (3.2x faster)**, and no GC hitch.

---------------------------------------------------------------------------------------------------

## 4. Where the terrain surface really is (matters for the clean join)

Measured with 1 700 downward rays per case on flat terrain written through `WriteVoxels`:

| Intended h | Occupancy formula | Surface found |
|---|---|---|
| 41.3 | `(h - yb)/4` (the common recipe) | 43.297 (**+2.0**) |
| 41.3 | `(h - 2 - yb)/4` | 41.297 |
| 42.9 | `(h - yb)/4` | 44.906 (**+2.0**) |
| 42.9 | `(h - 2 - yb)/4` | 42.906 |

Rule: the surface is at `yb + 4*o + 2`, where `yb` is the bottom of the topmost non-empty voxel
and the voxel below it is full. **Write `o = clamp((h - 2 - yb) / 4, 0, 1)`.** A full voxel next
to an empty one puts its surface 2 studs into the empty one. A `FillBlock` box's side came out
about 2 studs outside its nominal face (side hit at x = 31 126 for a face at 31 128). A
`FillBlock` top at 41.3 read as about 43.2 in a run whose physics may not have settled, so recheck
the FillBlock side and top with settled raycasts before relying on them.

Consequences for the hub join (part ground at Y = 0; the `IslandLawn` slab spans y -4.2..-0.2
and reaches 1 stud into the quay walls at |x| = 1040 and |z| = 932; quay walls go down to -15):
- 1040 and 932 are both multiples of 4, so the hub footprint boundary falls on voxel faces.
- **Inside the footprint, write only Air** (the current `sea()` already clears it). Do not put
  terrain under part ground: there is nothing to gain, and any voxel within one voxel of a part's
  top risks bulging 2 studs through it.
- Outside, aim the first ring of terrain (the first 8-16 studs) at h = -0.6 .. -1.0 with the
  corrected formula, then ramp up. Part ground (quay cap, a kerb, a road apron) should overhang the
  terrain edge by at least 4 studs. Terrain then sits 0.4-1 stud under the part top: never
  coplanar, no visible gap, nothing to fall into.
- Keep solid voxels at least 1 voxel + 2 studs back from any part face they must not poke through,
  and check it with settled raycasts in the preview tool.
- Water does **not** get the +2 (settled raycasts in Studio, 2026-11-17): a water `FillBlock`
  topped at 0 reads 0.00, and liquid 0.25 / 0.5 / 0.75 over a full voxel reads yb + 1 / 2 / 3
  (less 0.02). The water surface is yb + 4 (solid + liquid) of the topmost wet voxel; a sand voxel
  half full with water 0.5 counts as full under the water above it. So water fills to `WATER_Y`
  itself (`Island/Terrain`: liquid clamp((WATER_Y - yb) / 4, 0, 1)); island bakes up to version 3
  filled to `WATER_Y - 2` and their sea read -5.02.
- **Plot harbours:** `Trackside.harbour` moors superyachts on the sea just outside each plot's back
  fence (waterline -3, local z about 254..300, so world |z| about 934..1 010). The island must keep
  open water behind both plot rows (a bay or channel), or the harbours sit on dry land.

Slope ripple (corrected formula, 4-stud period):

| Surface | Height ripple | Hit-normal range (true) |
|---|---|---|
| 8% grade | +-0.14 studs | 2.33..8.45 deg (4.57) |
| 12% grade | +-0.16 | 4.24..11.23 (6.84) |
| 8% + 5% cross-fall | +-0.08 | 3.44..7.51 (5.39) |
| 30% mountain face | +-0.27 | 11.36..23.78 (16.70) |

For the drive code (`DriveController` spherecasts and uses `RaycastResult.Normal` and `.Material`):
terrain roads are smooth in height but their normals wobble +-3..7 deg every 4 studs. At F1 speed
(185 studs/s) that is a 46 Hz normal flutter. **Roads should be part-built** (wedge or segment
strips, `Grip`/`Drag` attributes as today), with the terrain bed 0.5-1 stud under the road part
top. Terrain can carry slow dirt tracks and off-road.

---------------------------------------------------------------------------------------------------

## 5. Generation at server start or baked into the place

### Measured rate and projected times
Optimised pipeline: 1.70 s per 4.19 M stud^2 of fully mountainous terrain on this Mac, so
**0.41 s per million stud^2** as an upper bound. A real island is part plains and low hills, so a
typical case is about half that. Open sea costs almost nothing (about 6 ms per million stud^2 with
big `FillBlock`s).

Assumptions: the land covers 70% of the D x D square (a blobby island), and a server is 2x slower
than this Mac.

| Island across | Land area | Mac, all mountains | **Server, upper / typical** | Place file (0.20-0.24 MB per M stud^2) | Server voxel memory (3.2 MB per M stud^2 measured; up to 6 per community reports) |
|---|---|---|---|---|---|
| 8 000 | 45 M stud^2 | 18 s | **36 s / 18 s** | 9-11 MB | 145-280 MB |
| 12 000 | 101 M stud^2 | 41 s | **82 s / 41 s** | 20-24 MB | 320-630 MB |
| 16 000 | 179 M stud^2 | 73 s | **145 s / 73 s** | 36-43 MB | 570 MB-1.1 GB |

Place-file sizes are for the legacy backend; Expanded Terrain should be smaller. The official place
limit is 100 MB, and publishing is in practice also limited by upload time (a DevForum report
mentions about a 2-minute timeout). Horizontal layers compress best (Roblox docs), which is why the
bedrock base is one horizontal `FillBlock`. One material per column saved 12% against "rock below
16 studs"; nobody sees the subsurface unless tunnels are carved, and tunnels should be part-built.

Clients only hold what streams to them. A 1 024-stud target radius is about 3.3 M stud^2, so about
10-20 MB of voxels plus meshes, whatever the island size.

### Recommendation: deterministic code, baked into the saved place, with runtime as the fallback
1. **One pure, shared heightmap module** (for example `src/shared/World/IslandHeight.luau` plus
   `src/shared/Config/Island.luau` holding `VERSION`, seed, size, sea level, corridors and
   landmarks). It contains `height(x, z)` and `material(x, z, slope)` built from `math.noise` plus
   analytic shapes: island mask, ridges, volcano cone and crater, road corridors flattened to the
   road grade, the hub plateau at Y = 0, and the harbour bays. `math.noise` runs in the plain
   `luau` CLI (for example `math.noise(1.3, 2.7, 3.7) = -0.031748515`), so offline previews and
   checks in `tools/` can use the same code. I did not cross-check the CLI values against Studio
   because Studio was in Play by then; both come from the same Luau math library.
2. **Server generator** (`src/server/Build/IslandTerrain.luau`, replacing `WorldHub.sea()`;
   `sea()` belongs to the section that may be edited):
   - On boot: if `workspace.Terrain:GetAttribute("IslandVersion") == Island.VERSION`, do nothing
     (0 s). Otherwise `Terrain:Clear()` (the hub has no terrain) and generate. Set the attribute
     only after the last chunk, so a crash part-way regenerates next time. Generation is
     deterministic, so rerunning is safe.
   - Chunks: **128 x 128 studs** (32 x 32 columns). Each `WriteVoxelChannels` call is 20 k-80 k
     voxels, far under the 4.19 M cap. Order them **centre-outward** (rings or a spiral from the
     hub), so the land next to the hub is ready first.
   - Per chunk: sample `height` at the column centres; work out hmin and hmax. If the whole chunk
     is under the sea bed, skip it (open sea is filled afterwards with large `FillBlock`s). Else
     write one `FillBlock` of rock from bedrock (for example y = -24) up to
     `floor((hmin - 20)/4)*4`. Then write the band with `SolidMaterial`, `SolidOccupancy`
     (`clamp((h - 2 - yb)/4, 0, 1)`) and `LiquidOccupancy` (`1 - solid` where the voxel is under
     sea level). Rows that are entirely solid or entirely air point at shared read-only tables.
     Inside the hub footprint, write Air only.
   - Yield on a clock budget, not per chunk: `if os.clock() - sliceStart > BUDGET then
     task.wait() end`. Use BUDGET = 50 ms before the first player joins and 8-10 ms after (about
     one or two 128-chunks per frame, still about 1 M stud^2 per second).
   - Publish progress as attributes (`IslandRadius` finished so far, then `IslandReady`), so
     `VehicleService` can keep cars inside the finished radius and the HUD can say the island is
     still loading.
   - Generate in a thread after `WorldHub.build`, so the hub and lobby (today about 5 s) are not
     delayed.
3. **Bake** by running the same generator in Studio Edit (a DevHook-style command or the Studio
   MCP), turning on Expanded Terrain first, then saving and publishing. The saved place carries the
   terrain and `IslandVersion`, so live servers skip generation. A `rojo build` from scratch has no
   terrain and falls back to runtime generation, which is the reason for the fallback. `rojo serve`
   into the saved place keeps the baked terrain (Rojo does not touch Terrain).
4. Optional and untested: store a `CopyRegion` `TerrainRegion` as a model in the repo and
   `PasteRegion` it at boot. `CopyRegion` of 2048 x 576 x 2048 mountains took 0.32 s, so pasting
   is likely about 10x faster than generating. It is worth a test only if a from-scratch build
   must start quickly; whether Rojo round-trips TerrainRegion data is unverified.

**Size recommendation: about 12 000 studs across** (land within about +-6 000 of the origin). At
8 000, an F1 crosses in under 2 minutes. At 16 000, corners reach 11 300 studs from the origin
(float jitter, section 8), server voxel memory approaches 1 GB, and a runtime fallback takes 1-2.5
minutes.

---------------------------------------------------------------------------------------------------

## 6. Streaming: terrain, phones and fast cars

Current settings (read in Studio): StreamingEnabled true, StreamingMinRadius 64, StreamingTarget
Radius 1024, StreamingIntegrityMode Default, StreamOutBehavior Default, PredictiveStreamingMode
Default.

How terrain streams:
- Terrain streams by region like parts. Inside the target radius the client gets full-resolution
  voxels with collision. **Beyond it the client renders low-resolution LOD terrain** (staff, Jan
  2025), so distant mountains and the volcano silhouette stay visible but are not collidable. Staff
  advice: do not use a small target radius (64 caused permanently "deformed" LOD terrain); use
  512-1 024.
- Regions inside StreamingMinRadius never stream out. On low-memory devices (phones) the engine
  streams out beyond the minimum radius. `Opportunistic` stream-out drops content beyond the
  target radius even without memory pressure (the docs recommend it to avoid out-of-memory
  crashes).
- Occlusion culling now covers terrain (mid-2025), except water and decoration grass. Big
  mountains therefore also save rendering on the far side.
- Known weak spot: staff call terrain streaming at very high speed "a known architectural
  limitation" (July 2025, a report about fast cars in a popular driving game); a terrain overhaul
  is in progress. A July 2026 report shows `RequestStreamAroundAsync` + `PivotTo` can still drop a
  character through terrain under PauseOutsideLoadedArea when the server or client is slow.
- Older reports: terrain spikes or "deformed triangles" with StreamingMinRadius below 96 (2023);
  about 4 s to load terrain after a teleport (2023); terrain voxel traffic at joins is heavy with
  many players.

Recommended `Workspace` settings. These are not writable by game scripts (capability
PluginOrOpenCloud), so set them in `default.project.json` Workspace `$properties` or in Studio,
then save:

| Property | Value | Why |
|---|---|---|
| StreamingEnabled | true | already |
| StreamingMinRadius | **128** | about 0.7 s of travel at 185 studs/s always loaded; avoids the sub-96 terrain artefacts; doubling from 64 roughly quadruples the guaranteed area, which is acceptable |
| StreamingTargetRadius | **1024** | default and staff-recommended; about 5.5 s of look-ahead at top speed; LOD terrain covers the horizon |
| StreamOutBehavior | **Opportunistic** | docs-recommended for memory on phones |
| StreamingIntegrityMode | **PauseOutsideLoadedArea** | docs-recommended; pauses the focus (the driver, welded to the car) instead of letting it fall. Hide the default modal with `GuiService:SetGameplayPausedNotificationEnabled(false)` and show a styled "loading road" panel from `Player.GameplayPaused` |
| PredictiveStreamingMode | **Enabled** | the enum docs describe velocity and heading pre-fetch, and the guide lists spawn and CFrame-return pre-fetch; additive, and skipped on weak devices |

Safety net for client-owned cars (the project's own advantage: the ground is a function the
client can evaluate without streaming):
- In `DriveController`, when all wheel casts miss but `IslandHeight.height(x, z)` says there is
  land within suspension reach, treat it as "not loaded": hold the car (brake, zero vertical
  velocity) instead of letting it fall. If the car is ever below `height(x, z) - 3` on land, lift it
  back to `height + clearance`. This covers the known high-speed gap.
- Teleports and spawns already call `RequestStreamAroundAsync(cf.Position, 6)`. After it returns,
  also have the client confirm a raycast hit at the destination before the car simulates (see the
  2026 report).
- The Aero-Formula: `insideWorld()`, the off-circuit rule and `FLIGHT_CEILING` ("420 above
  ground") need the new bounds, and the ceiling should be measured above `height(x, z)` (the
  heightmap function on the server) so mountains do not eat the flight envelope. Fast flight
  outruns full-resolution terrain more easily than driving, and the LOD terrain it sees has no
  collision. With PauseOutsideLoadedArea the pause covers it.
- Deep water under bridges: the car casts use `IgnoreWater = true` (cars sink to the bed, and Water
  grip is 0.3, drag 3.0). Under a deep strait there is a long way to sink, so `VehicleService`
  needs a "car in deep water, reset to the last road point" rule.

---------------------------------------------------------------------------------------------------

## 7. Look: water, materials, grass

Water (global properties; set in `WorldHub.lighting()`, which may be edited). Ranges come from the
docs. Today's values: colour (22,112,132), reflectance 0.7, transparency 0.45, wave size 0.12,
wave speed 8.
- `WaterWaveSize` 0..1 stud (max height): **0.18-0.25** gives an open-ocean feel and is still calm
  at the harbours.
- `WaterWaveSpeed` 0..100 per minute: **10-12**.
- `WaterTransparency` 0..1: **0.4-0.5**, so the sand shows through in the shallows on beaches.
- `WaterReflectance` 0..1: **0.6-0.8** (higher looks glassy on PC; phones reduce it anyway).
- `WaterColor`: a brighter tropical teal, for example **(20, 130, 160)**; the current
  (22, 112, 132) is fine. Some water properties only show in Studio at the highest editor quality
  level.

Materials. `SetMaterialColor` is global per material. With Expanded Terrain, material slots give
extra tints of the same base material. The table lists defaults (read in Studio), the game's grip
and drag (`VehicleSpecs.SURFACE_GRIP`/`SURFACE_DRAG`, which the drive code reads from
`RaycastResult.Material`), and suggested bright colours:

| Role | Material | Default colour | Grip / drag in game | Suggested colour |
|---|---|---|---|---|
| Lowland meadow | Grass | 106,127,63 | 0.60 / 1.6 | 96,168,64 |
| Forest floor, upper slopes | LeafyGrass | 115,132,74 | 0.60 / 1.7 | 70,140,60 |
| Dirt tracks, shoulders, ash slope | Ground | 102,92,59 | 0.90 / 1.3 | 140,110,72 |
| Beaches | Sand | 143,126,95 | 0.45 / 3.0 | 236,214,160 |
| Coastal cliffs, arches | Sandstone | 137,90,71 | 0.85 / 1 | 214,150,98 |
| Mountain faces | Rock | 102,108,111 | 0.80 / 1.3 | 124,126,136 |
| Alpine scree | Slate | 63,127,107 | 0.93 / 1 | 98,104,116 |
| Snow caps | Snow | 195,199,218 | 0.35 / 2.2 | 240,244,255 |
| Volcano flanks | Basalt | 30,30,37 | 0.93 / 1 | 52,48,54 |
| Crater, lava flows | CrackedLava | 232,156,74 | 0.80 / 1 | 255,120,40 |
| Ice fall (no roads) | Glacier | 101,176,234 | 0.20 / 1.2 | 170,220,245 |

Allocation rules that look good and drive sensibly:
- By altitude and slope: Sand within about 6 studs of sea level on gentle slopes (Sandstone where
  it is steep), then Grass, LeafyGrass above about 35% of peak height, Rock on any slope over about
  35 deg, Slate in the scree bands, and Snow only above about 70% of peak height on slopes under
  35 deg.
- Volcano: Basalt flanks, CrackedLava in the crater and the flow channels.
- Terrain does not emit light. For the lava's night glow, add a few Neon parts and PointLights
  tagged `NightNeon`/`NightLight` (`Services/DayNight` already handles those tags).
- Mud (0.4 / 3.0), Snow and Glacier never on a driveable line. Sand is slow by design (drag 3.0).

Grass decoration:
- `Terrain.Decoration` (scriptable, currently false) adds animated blades on **Grass only**, not
  LeafyGrass. `GrassLength` ranges 0.1-1.
- Roblox's 2019 announcement claims blades cannot hurt performance. 2025 community measurements
  say blades roughly double terrain triangles, are not occlusion-culled, and smooth terrain already
  uses about half of a phone's draw-call budget.
- Recommendation: Decoration on, GrassLength about 0.5, Grass (with blades) only on the lowland
  meadows near the hub and the coast roads, LeafyGrass (no blades) for the big mountain slopes.

---------------------------------------------------------------------------------------------------

## 8. Scale and float precision

- **Reference scale:** the best-known open-world cops-and-robbers driving game's map is about
  5 000 studs long (its developer, quoted on the DevForum in 2021). Community advice for "GTA-like"
  maps ranges from 10k to 30k; 50k is "way too large".
- **This game's speeds** (`Config/Vehicles`, studs/s): bikes 41-47, karts 50-66, Formula Junior 90,
  F3 112, F2 135, GP-1 160-185, Apex Hypercar 175, Aero-Formula 160.
- Time per 1 000 studs at a sustained 70% of top speed: Rusty bike 35 s, Shifter Kart 22 s, F3
  13 s, GP-1 9 s, GP-1 Champion 8 s.
- Road distance is about 1.4x the straight line on mountain roads; the coast loop is about
  pi x 0.85 x D.

| Island | Crossing by road: bike / kart / F3 / GP-1 | Coast loop, GP-1 |
|---|---|---|
| 8 000 | 6.5 / 4.1 / 2.4 / 1.7 min | 3.2 min |
| 12 000 | 9.8 / 6.1 / 3.6 / 2.5 min | 4.8 min |
| 16 000 | 13 / 8.1 / 4.8 / 3.3 min | 6.4 min |

  12 000 is about 2.4x the reference map's length (5.8x its area). An F1 never runs out of road,
  and a starter bike still reaches the first mountain in about a minute.
- **Float precision:** positions are 32-bit floats. The step is 0.00049 studs at 4 096-8 192 and
  0.00098 at 8 192-16 384 from the origin, which is harmless for car physics. Visual jitter is
  reported "around 10 000 studs" (2018) and, with first-person close-ups, from about 3 000 (2024;
  staff: expected when zoomed in that close). With a third-person driving camera, keeping all land
  within +-6 000 (12k island, corners 8 500) is safe. At 16k the corners pass 11 000.

---------------------------------------------------------------------------------------------------

## 9. Benchmark log and clean-up proof

Regions written (all far from the world):
- A 512x256x512 heightmap (x 29 696..30 208, z 29 696..30 208)
- B1/B2 FillBlock columns (x 30 208..31 232)
- B3 water slab (x 28 672..30 720, z 30 200..31 800, y -20..0)
- B4 ball, cylinder, wedge (about x 31 500)
- C, D1, D2: three 2048x2048 mountain tiles (x 23 900..28 048, z 26 000..30 148, y -16..about 560)
- surface-accuracy strips (x 31 000..31 512, z 31 100..31 612)
- size test 1024x1024 (x 26 000..27 024)
- shoreline test 64x48x16 (x 30 000, y -32)

Each was cleared with `FillBlock(Air)`. Then:
- **`ReadVoxels` scans of every written region:** 0 non-Air voxels in 9 155 520 (A+B1+B2),
  3 394 560 (B3), 616 000 (B4), 3 144 320 (strips), 42 723 200 each for C, D1 and D2, and
  12 066 432 for the size-test region. That is about 157 M voxels scanned.
- **Shoreline test:** `ReadVoxelChannels` found 0 voxels with any solid or liquid left.
- **Whole bounding box** (x 23 800..32 000, z 25 900..32 000, y -64..704): `CopyRegion` serialises
  to 674 bytes, the same as an untouched control box of the same size at (-31 900, -31 900).
- `workspace` BasePart count was 1 before and 1 after.
- No `SetMaterialColor`, water or Workspace property was changed.
- Studio still holds undo history for the writes. The net state is unchanged, so even an accidental
  save would add nothing.

Scratch: downloaded docs and DevForum raw threads are in
`/private/tmp/claude-501/-Users-jmulhall--claude-spares-spare-vLq9Zl/3c941854-5ec0-49c0-8b7d-ae98caed6b02/scratchpad/island/understand/terraintech-dl/`;
the noise check script is
`/private/tmp/claude-501/-Users-jmulhall--claude-spares-spare-vLq9Zl/3c941854-5ec0-49c0-8b7d-ae98caed6b02/scratchpad/island/understand/terraintech/noise_check.luau`.

---------------------------------------------------------------------------------------------------

## 10. Doc notes (for README / DESIGN, not edited by me)

- DESIGN "Streaming": list the new Workspace streaming settings (MinRadius 128, Target 1024,
  Opportunistic, PauseOutsideLoadedArea, Predictive Enabled) and the heightmap fallback in the
  drive controller.
- DESIGN "World": the island terrain is generated from `IslandHeight` (deterministic), baked into
  the saved place with `Terrain` attribute `IslandVersion`; bump `Island.VERSION` whenever the
  heightmap changes. A from-scratch `rojo build` generates at boot (about 40-80 s on a server for
  12k) while the hub is already playable.
- README "Build and run": how to bake (turn on Expanded Terrain, run the generator command in
  Studio, save, publish), and that `rojo serve` keeps baked terrain.
- Terrain gotcha: the surface sits at `yb + 4*o + 2`; use `o = clamp((h - 2 - yb)/4, 0, 1)`.

---------------------------------------------------------------------------------------------------

## Sources

- Roblox Creator Docs, Terrain class reference (WriteVoxels/WriteVoxelChannels 4 194 304 cap,
  resolution 4, MaxExtents, water property ranges, SetMaterialSlot):
  https://create.roblox.com/docs/reference/engine/classes/Terrain (source:
  https://github.com/Roblox/creator-docs/blob/main/content/en-us/reference/engine/classes/Terrain.yaml)
- Custom terrain materials and Expanded Terrain: https://create.roblox.com/docs/parts/custom-terrain-materials
- Environmental terrain guide (materials, water, grass): https://create.roblox.com/docs/parts/terrain
- Instance streaming guide: https://create.roblox.com/docs/workspace/streaming
- Streaming techniques (pre-fetch before teleports): https://create.roblox.com/docs/workspace/streaming/techniques
- Workspace reference (streaming properties, PluginOrOpenCloud):
  https://create.roblox.com/docs/reference/engine/classes/Workspace
- Enums StreamingIntegrityMode, StreamOutBehavior, PredictiveStreamingMode:
  https://create.roblox.com/docs/reference/engine/enums/StreamingIntegrityMode ,
  https://create.roblox.com/docs/reference/engine/enums/StreamOutBehavior ,
  https://create.roblox.com/docs/reference/engine/enums/PredictiveStreamingMode
- Player:RequestStreamAroundAsync: https://create.roblox.com/docs/reference/engine/classes/Player#RequestStreamAroundAsync
- Place files (100 MB limit, terrain compression tips): https://create.roblox.com/docs/projects/place-files
- DevForum, ReadVoxels max region (staff: 4 194 304): https://devforum.roblox.com/t/terrainreadvoxels-should-specify-the-max-region3-size-allowed/2344490
- DevForum, New Voxel API to work with Shorelines (2^22 cap, channels): https://devforum.roblox.com/t/new-voxel-api-to-work-with-shorelines/2828798
- DevForum, async terrain request (WriteVoxelsAsync_beta not enabled, 2026): https://devforum.roblox.com/t/optimizations-and-asynchronous-methods-for-terrain/3964467
- DevForum, fast cars outrun terrain streaming (staff: known architectural limitation): https://devforum.roblox.com/t/when-traveling-fast-terrain-seems-to-bug-out/3791210
- DevForum, fall through terrain after RequestStreamAroundAsync (2026): https://devforum.roblox.com/t/players-fall-through-terrain-when-teleported-with-streaming-enabled/4762912
- DevForum, low-res LOD terrain beyond target radius (staff, 2025): https://devforum.roblox.com/t/terrain-is-deformed-in-places-using-streamingenabled/3317228
- DevForum, Updates to Streaming Enabled (terrain LOD, MinRadius below 96 artefacts, 4 s teleport loads): https://devforum.roblox.com/t/updates-to-streaming-enabled/2391960
- DevForum, terrain streaming holes (2024 regression): https://devforum.roblox.com/t/terrain-streaming-issues-invisible-holes-walking-through-terrain/2950901
- DevForum, WriteVoxels Air regression (2023): https://devforum.roblox.com/t/terrain-writevoxel-ignores-air-material-voxels/2224940
- DevForum, ReadVoxels parallel mutex: https://devforum.roblox.com/t/terrainreadvoxels-should-not-mutex-lock-in-parallel-luau/2391391
- DevForum, Optimize Smooth Terrain Better (triangles, draw calls, terrain occlusion culling): https://devforum.roblox.com/t/optimize-smooth-terrain-better/3781706
- DevForum, Occlusion culling live: https://devforum.roblox.com/t/occlusion-culling-now-live-in-roblox-client/3300953
- DevForum, Introducing Grass (2019): https://devforum.roblox.com/t/introducing-grass/386129
- DevForum, map size discussion (reference map about 5 000 studs long): https://devforum.roblox.com/t/is-a-50k-studs-x-50k-studs-map-too-big/1454280
- DevForum, max place file size and terrain memory (8k map, 400 MB terrain): https://devforum.roblox.com/t/max-place-memory-size-max-studio-place-file-size/1251337
- DevForum, cannot publish large terrain (upload timeout): https://devforum.roblox.com/t/cant-publish-to-roblox-if-file-contains-a-large-amount-of-terrain/1682787
- DevForum, 16k x 9k terrain load times (2018): https://devforum.roblox.com/t/maximum-region-info-for-terrain-readvoxels-and-writevoxels/178723
- DevForum, float precision far from origin: https://devforum.roblox.com/t/loss-of-precision-causes-game-breaking-issues-at-distances-far-from-origin/202782 ,
  https://devforum.roblox.com/t/floating-point-reaching-very-early-under-10k-studs/2879723
