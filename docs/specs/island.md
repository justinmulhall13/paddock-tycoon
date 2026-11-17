# Emberfrost Island: final build spec (revision 2)

Architect's spec for the open-world island around the central complex. Six builders work from this file and from four shared modules. Those modules are already written and pass the island check.

> **As built (2026-11-17).** This is the spec the six builders worked from. The island was then built, integrated and fixed offline, then checked and fixed in Studio (`docs/STATUS.md`). Where the build differs from this file, the code and the "Emberfrost Island" section of `DESIGN.md` are right. The main differences:
> - `Island.VERSION` and `IslandRoads.VERSION` are 5 (3: the tee-flare verge change; 4: the sea at `WATER_Y`; 5: the landforms join the ground with no scarps, the lagoon bed shelves, the lava lake is wider, and the materials have region character: see DESIGN.md "Terrain and generation").
> - Parts are measured, not modelled: 74,049 against the 75,000 cap (spec estimate 62,455). `tools/measure_island.luau` builds them offline with the real builders; `check_island` §9 is calibrated to it (`tools/lib/island_cal.luau`).
> - The Aero-Formula crosses between the paddocks and the island in the air (§6.5 said Plot mode keeps the world box).
> - A far-view mesh (`Island/FarView`, `Controllers/IslandFar`) fills the view past the streamed terrain; silhouettes hide by the measured streamed radius, not a fixed 800.
> - Night: road centre-line dashes and chevron bars glow, and nearby cars get local headlights.
> - ROAM reads CLOSED when the build gave up (`IslandError`). Both refusal texts live in `Island.RoamText`.
> - The Crater Road turnoff signs read Mount Emberhold (`Island.SignDestinations`).
> - Skirt wedges that the terrain buries by at least 0.25 are left out (3 of them).
> - `check_island` runs under plain `luau` too (timing budgets × `Budget.interpreterScale` 4.5); `--codegen` uses the native budgets.
>
> Map and previews of the final offline build: `docs/research/island/previews/`.

| What | Where |
|---|---|
| Authored data (outline, mountains, pads, road control points, bridges, regions, points of interest, pad layouts, budgets) | `src/shared/Config/Island.luau` (`VERSION` 2) |
| Fitted roads (plans, profiles with fast-crest radii, structures, stack faces, junctions); generated, never hand-edited | `src/shared/Config/IslandRoads.luau` (`VERSION` 2) |
| Height, zone and material function | `src/shared/Island/IslandShape.luau` |
| Road centrelines, surfaces and queries | `src/shared/Island/RoadPath.luau` |
| Fitter (writes IslandRoads) | `tools/island_fit.luau` |
| Acceptance check | `tools/check_island.luau` |
| Dumps for previews | `tools/dump_island.luau` |
| Map, rendered from the final offline build | `docs/research/island/previews/map.png` |
| Elevation profile of every road | `docs/research/island/previews/profiles.png` |

To regenerate and verify, from the repo root:

```
luau --codegen tools/island_fit.luau > IslandRoads.gen.luau   # then copy over src/shared/Config/IslandRoads.luau
luau --codegen tools/check_island.luau                        # must print "island check passed"
luau --codegen tools/dump_island.luau -a grid final 16 | meta | roads   # preview inputs
```

**State when this spec was written.**
- `check_island` prints "island check passed" (6 warnings, all listed in §3.6 and §3.4).
- Selene reports 0 errors and 0 warnings on every island file.
- `test_physics`, `test_progress`, `check_tracks` and `check_circuit` still pass.
- No protected file was touched: `Circuit.luau`, `Decor.luau`, `Config/Circuit.luau`, `WorldHub.luau`, `Trackside.luau`, README, DESIGN and docs are unchanged.

Coordinates are studs, with x east, z north and y up. Headings are degrees, with 0 = +x and 90 = +z. The central complex is untouched at Y = 0.

---

## Revision: what changed since the first spec

Every blocking issue from the review is fixed in the modules and covered by a check in `tools/check_island.luau`. Every improvement is done except contour sweepers, which are deferred (reason below).

### Blocking issues

1. **Hub quay seam.**
   - The harbour bed is now a floor as well as a ceiling. It is exactly -14 within 14 of every hub quay face (`Hub.bedTop`, `bedFlat`), so the hub walls and every plot harbour quay (bottom -15) sink 1 into sand.
   - Beyond that it falls to -24 by 74 out (smoothstep). After that it takes the natural bed if that is deeper, blended over 120.
   - Columns stay Air only where the centre has |x| < 1,040 and |z| < 932 (`Hub.airX/airZ`, on voxel faces). The first column outside (centre 1,042 or 934) gets water and bed hidden half inside the wall parts, so the 2-stud air slot is gone.
   - **Checked:** over the full hub perimeter (a 700 × 670 column grid), the bed is exactly -14 and water is present where the hub walls stand. Plot harbour quays at |z| 934..944 are also checked.
2. **Plaza ledge and box steps.**
   - The plaza quay face moved to |x| 1,328, a voxel face. The quay wall is now 8 thick (|x| 1,328..1,336) and goes down to -26. Terrain columns inside the wall take the bed in front of it, so every step renders inside the wall.
   - The plaza ends get 8-thick end walls at |z| 560..568, out to `END_WALL_X` 1,516.5. Beyond them is a 6-stud shelf at deck - 0.7, then a pad-style cut cone, so the shore never stands over the end-wall tops.
   - The water-box clamp now fades over 60 studs (`Hub.boxBlend`), measured to the open box edges and to the corner at (1,328, 568).
   - **Checked:**
     - the steepest step between neighbouring columns in the seam zone is 1.98 per 4 studs;
     - ground outside the end walls stays at least 0.3 under the deck;
     - the walls reach 1 under the lowest ground they stand on.
3. **Bridges could not be built without clipping.** Re-dimensioned (§4):
   - Legs are 24 along the deck and 15 to 16 across it. In the deck section the leg inner faces are at 34.5, and the roadway slab (|z| ≤ 33) passes between them.
   - The truss, service strip and walkway stop at the legs' x faces. The walkway goes round the outside of each leg (bump-out to |z| 57.5).
   - Piers are 40 × 110 and cover both legs.
   - Anchorages stand wholly outside the barrier line (|z| 34..62), and the walkway passes through a portal in them. The road is level over each anchorage.
   - Struts are listed per section and span exactly between the leg inner faces: 68 to 72 long.
   - **Checked:** the leg inner face against the slab, deck band inside one section, struts inside a section and at least 25 clear of the road, the pier covering the legs, the anchorage outside the barrier, the cable landing above the portal, side-span cable monotone, and every suspender at least 6 long.
4. **CarBarrier convention.** It is a collision group, not a name or tag. The rule now reads: `CollisionGroup = "CarBarrier"`, `Name = "Collider"`, Transparency 1, CanQuery false, CanCollide true, anchored (§3.7, §8 tags table). This group does not collide with Character, so walkers pass through barriers and footbridge gaps.
5. **Water reset.** A non-flying Roam chassis with y < `WATER_Y` + 2 = -1 over `IslandShape.isWater(x, z)` for 1.0 s is reset. Nothing drivable is lower than 4 (the pier deck): plazas are at 5 to 8 and the lowest road is at 6. The old trigger (y < -7 for 1 s, anywhere outside the hub) stays as a backup (§6.4).
6. **Client flight ceiling.** gameplay-client now owns the change: `DriveController` line 670 passes `flightCeiling = Island.FLIGHT_CEILING` (1,200) when the vehicle model's `Mode` attribute is `"Roam"`, and `World.FLIGHT_CEILING` otherwise (§6.5, §9).
7. **Terrain ignored the tee warps.**
   - New `RoadPath.surfaceY(path, s, q)` includes the twist, and `RoadPath.warpSlope(path, s)` gives the cross slope.
   - `pieceNearest` returns the surface at the kerb-clamped lateral offset (its 7th return is the signed offset q).
   - `IslandShape.sample` uses it for slabs, verges, cones and the trail.
   - A through road's vertical curve that covers a tee mouth now has R ≥ 1,600 (`Island.TeeCurve`), so the level branch end meets the kerb line within 0.1 at both corners.
   - **Checked:** at the kerb corners (lip ≤ 0.1), along the warp (cross slope ≤ 0.08), and under the slab at 5 lateral offsets (hairpin-widened edges, warps included) and along the verge. The trail ends meet the through road's surface within 0.25.
8. **Mountain crests launched F1 and F2 cars.**
   - The fitter now gives every crest with a straight run-up over 400 studs (no plan curve under r 150 and no hairpin) a radius of at least 1,100 (`Island.FastCrest`). It writes that radius into the PVI as {s, y, R}.
   - A fast crest whose curve would reach a hairpin's core (14 inside its ends, `Island.HairpinCore`) takes the largest radius that stays out of it, never under the class crest. A car that must make an r 45 hairpin within 100 studs is braking far below lift-off speed there.
   - 38 crests are fast. All five crests the review named now have R ≥ 1,100.

### Improvements

- **Part budget model.** `check_island` §9 now models the roads builder's rules exactly:
  - chords from `Island.RoadBuild` (sagitta 0.18, so 8.05-stud chords in r 45 hairpins);
  - the class fold rule in vertical curves;
  - 5 strips per segment, with wedges on curves;
  - dashes;
  - rails wherever the fall is over 4 within 10, on hairpin outsides and on tight-curve outsides;
  - viaducts, crib walls, flares, pads, plazas, footbridges and signs.

  Result: 62,455 parts against a cap of 75,000, and a worst 1,024-stud circle of 9,987 against 14,000 (§10). The gate circles hold the hub too. The island adds about 3,000 parts there (996 road and wall parts, about 260 plaza parts and dressing) to what a hub client already streams.
- **Generation timing.**
  - Measured on whole 128-stud chunks: 7.5 µs per column island average, about 53 s on the CLI with codegen, about 105 s on a server. The worst chunk is 40.3 ms and the worst 33-column row 1.12 ms.
  - The runtime fallback now:
    - runs in 8 ms slices with row-level yields;
    - does the ±2,048 square first;
    - runs `Terrain:Clear()` first;
    - stamps an `IslandChecksum` of `sample()` at 64 fixed points.
  - The bake is 4 to 5 minutes, because Edit has no native code (§7).
- **Stack walls.**
  - Cut and fill cones are capped at a slope of 1.35 (53.5°) near the road, and steepen again past 120 out so every cone meets the ground before `CONE_REACH`.
  - Where another road's cut takes the ground below a road's own fill line, an 8-stud retaining band either ramps the difference (up to 2) or steps it inside a Slate crib wall. The rule is shared by the terrain and the roads builder through `IslandShape.wallAt` (§2.2, §3.7).
  - The check now covers steepness: within 12 of any verge, outside wall runs, the steepest graded fall is 56°. That covers 14,248 studs of crib wall, about 1,517 parts. Two natural faces over 60° (not made by any road) start within 12 of a verge. Faces rising away from a verge (cuts up to the next leg) reach 84°. They are reported, not failed, because they rise away from the car and are Rock.
  - Cone ends were also checked: no step remains where a cone ends.
- **Contour sweepers: deferred.** They would replace half of each climb on Crown, Ladder, Anvil Descent and the crater stacks with r 150 to 300 sweepers.
  - That realigns 4 roads and 5 faces, and moves every junction, wall run, POI rectangle and budget number downstream, just when six builders need a frozen layout.
  - The stacks are what the owner's "drive forever up mountains" asks for, they pass every driving check, and the crib walls now hide the steepest terrace steps.
  - A later version can add sweepers by editing `Island.Roads` and refitting. No builder hard-codes a station except through `RoadPath`.
- **Hill-hold.** gameplay-client, in `DriveController`, through the existing `input.hold` (§6.7).
- **Fold rule.** Each class now carries `fold` (0.015 for ring, coast, express and bridge; 0.025 otherwise). Inside a vertical curve the chord is at most max(8, fold·R). The check uses the same rule.
- **Skirt and verge.** The verge terrain now follows the skirt: 0.3 under it for 3 studs (`vergeDepth`), rising to bury the skirt's tip by 4 out, then top - 0.7 (`VERGE_UNDER`) to the verge edge. The check requires terrain at least 0.2 under the skirt line.
- **Client init cost.** `IslandShape.init(yield?)` builds the coast grids with a yield between rows. Clients call it from a task and gate every query on `IslandShape.ready()`. The safety net runs at most at 10 Hz and calls `RoadPath.nearest` only when every wheel cast misses (§6.7).
- **`lavaAt`.** It now uses y < lake + 5 (463). The causeway road is level at 470 for |z + 4,650| ≤ 210 (locked anchors), so nothing on it counts.
- **Driftwood Pier.** It now starts on the beach at x -5,636 (deck 4, ground 2.0 to 2.7) and runs 200 west to a 30 × 36 end platform over at least 8 of water (`Island.Pier`). The check verifies the root, abutment and platform depth.
- **Plume.** It moved to (-490, -4,610), 90 off the causeway and at least 40 clear of it. The emitter part is CanCollide false and CanQuery false. It uses only a built-in `Smoke` and a `ParticleEmitter` with its default texture, with no asset ids (§5.1). As built: the emitter uses the built-in soft smoke texture `rbxasset://textures/particles/smoke_main.dds` (still no uploaded asset); the default particle is a hard sparkle star.
- **Footbridges.** Fully specified: a 1.2 WoodPlanks deck, two steel girders, 5 pile bents (6 spans of 47.67), Concrete piles to the bed - 4, glass rails and bollards (`Island.Footbridges`). The check verifies the bents. A rail and CarBarrier run along the plaza quay and the end walls, with gaps only at the footbridge mouths, which have bollards and CarBarriers (§1.4).
- **Ownership overlaps.**
  - Each structure builder owns its own name plaques.
  - bridges owns the whole bridge roads and the Kestrel arch, deck included.
  - roads owns the crater causeway road, its rails and its lamps (`Island.CausewayLamps`).
  - landmarks owns the POIs, the plume and the lava lights (`Island.LavaLights`).
  - Shared pads are split into owned rectangles (`Island.PadLayouts`).
  - Each builder makes its own Persistent silhouettes.
  - `Roads.pieceModel` is gone, so no builder depends on another's build.
- **Design speeds against radii.** `design` is now stated as the vertical design speed (crest and sag). Plan curves tighter than design²/21.9 (ring 657, coast 552, basin 370, express 895, mountain 224) get an outside guard rail with a CarBarrier and chevron boards every 24. That is 11,893 studs, hairpin outsides included. The stated design speeds stay, because the barrier catches a car that overcooks a curve.
- **Trees.** Dressing is now 9,000 parts, with at most 1,500 in any 1,024 circle (§5.2).
- **Silhouettes.**
  - Each cell is built from 4 wedges (2 triangles) between vertex heights. A vertex is the final ground minus 12, and the check pushes vertices down until every triangle interior stays at least 2 under the ground.
  - Runtime-built models cannot use `ModelLevelOfDetail` StreamingMesh, since that mesh is generated at publish time, so towers keep hand-built silhouettes (§5.3).
- **Art-deco towers.** Specified: fluted legs (pilasters and 1-deep flutes), setback bands at every section step, stepped strut fascias and saddle housings (§4).
- **Small items:**
  - `Streaming.requestRadius` is renamed `requestTimeout` (6 s).
  - `MAP_FLOOR` is -60, below the -46 bed.
  - Viaduct clearance is 15, so terrain stays 6 under the girder bottom at deck - 9.
  - `isWater` is false in the hub.
  - Server resets that stream run in their own task.
  - When all bays are taken, the player's own gate is tried first, then the other, then the spawn is refused with "All spawn bays are busy. Try again in a few seconds."
  - The Kestrel arch springing (`Island.KestrelArch`) and the causeway lamp positions are given.
  - Tee mouths get r 20 corner flares (`RoadPath.flares`).

### Other changes made while fixing

- **Hairpin widening tapers.** It tapers over 24 studs (`RoadPath.halfAt`) instead of stepping, so the kerb line has no jog.
- **Lava Track.** Its start moved up with the Ember Basin Road's refitted profile: y 24..57 (was 14..58).
- **Cinder Lands Viaduct.** The refit lengthened it to s 136..1,104 (968). The fitter lifts any stretch with fill over 40.
- **Version bump.** `Island.VERSION` and `IslandRoads.VERSION` are now both 2, so any old bake is regenerated.

---

## 0. Base design and what was grafted

The two source designs are in `docs/research/island/`: design-vista is `design-landmark-first.md` and design-drive is `design-driver-first.md`.

### 0.1 Base: design-vista (landmark-first)

It is the better island to look at and to drive to:
- One C-shaped island wraps **Paddock Bay**, so the hub is surrounded by water and every horizon has a landmark.
- **North:** the bay opens through the **Windward Strait**, under the flagship **Windward Bridge**.
- **South:** it narrows to the **Emberline Narrows**, under the **Emberline Bridge**, with **Mount Emberhold** (volcano) right behind it.
- **West:** the **Frostcrown Highlands** rise to about 986.
- **East:** a sandstone mesa, **The Anvil**, sits under **Stormhorn Ridge**.
- 52 hairpins in 8 switchback stacks give the "drive forever up the mountain" feel. Each hairpin has a centreline radius of 45, with the inside edge at 27, above the GP-1 lock radius of 23.4.

### 0.2 Grafted from design-drive, and why

1. **Every road is part-built.**
   - The driving audit measured terrain ripple of ±0.14 to ±0.27, which throws bikes and karts into the air 30 to 46 % of the time and bottoms out F-cars.
   - 108,158 studs are paved parts. Only the 1,771-stud Lava Track is a terrain trail, and it is slow by design.
2. **Cars never enter the hub.** Roam starts on two part-built **gate plazas** on the channel shores. Walkers cross to them on four footbridges between the existing quay bollards.
3. **Free-roam rules:**
   - a `Roam` vehicle mode;
   - nearest-road resets from `RoadPath`;
   - a water reset;
   - a hub reset box;
   - ROAM waits for `IslandReady`;
   - `RequestStreamAroundAsync` before spawns and far resets.
4. **Bake plus runtime fallback.** Terrain is baked into the place and stamped. If the stamp does not match, the server regenerates it in time slices.
5. **An outer ring with no dead ends:** Sentinel Coast Road + Windward Bridge + Coast Road make 37,779 studs. Every minor road joins a parent at the parent's surface height on its kerb edge.
6. **Guard-rail discipline and vertical-curve limits:**
   - CarBarrier colliders behind every rail;
   - crest R ≥ 2v²/21.9 and sag R ≥ v²/21.9;
   - fast crests R ≥ 1,100.

### 0.3 Not grafted

- **Drive's tunnel.** It risks z-fighting and streaming holes, and the passes already cross every ridge.
- **Drive's 125-radius U-bends.** They need a huge face per climb. Contour sweepers are deferred (see Revision).
- **Drive's ring-plus-fjord outline.** Vista's C-shape puts the main stuff in the centre with water all round, as asked.

### 0.4 Changes against vista's numbers (first spec, kept)

- The Larkspur pass pad was removed. The pass road is one road, and the Frostcrown Road tees off it.
- The summit pad is rotated 18.8° to line up with the Crown stack's last leg. The Ladder starts 110 off its north edge.
- Stack heights come from the arc length actually driven.
- The Anvil Descent exit is at (5,000, -60).
- The gate plazas end at |z| ≤ 560. The Bayshore is straight at |x| 1,540 and level at 8.0 for |z| ≤ 580.
- Names are invented: "Larkspur" became **Harebell** and "Whitehorn" became **Palehorn**. There are no real places, brands or abbreviations.

---

## 1. The island

### 1.1 Size, outline and sea

- **Outline.** `Island.Land` is a 78-point clockwise polygon.
  - It is Chaikin-smoothed 3 times, then given ±60 of coast noise (fbm, scale 900).
  - The noise is pinned to zero within 400 to 700 of the bridge headlands and the Driftwood pad, and within 900 of the hub water box.
- **Extent.** Main island x -5,800..5,750, z -6,100..5,100. Islets reach x ±6,760 and z -6,870.
- **Land.** 80.3 M stud² above the water.

| Height band | Area (M stud²) |
|---|---|
| 0–50 | 38.4 |
| 50–200 | 23.7 |
| 200–400 | 12.7 |
| 400–600 | 4.3 |
| 600–986 | 1.3 |

- **Sea.**
  - Water surface `WATER_Y` -3. Water fills |x|, |z| ≤ `SEA_HALF` 8,192.
  - The bed is -3 at the shore, -24 within 220 and -46 by 1,400 out, flat beyond. `MAP_FLOOR` is -60.
  - Six islets: Gull Rock (in the bay, 34 high), Sentinel Stack (150), Little Sentinel (95), Petrel Isle (120), Cinder Skerry (70), Northwind Rock (80).
- **Water cuts.**
  - **Kestrel Gorge:** a sheer-walled inlet, 28-wide walls, bed -9..-27. Crossed by the Kestrel Gorge Arch.
  - **Glasswater Lagoon:** shallow, bed -9. Crossed by the Glasswater Causeway at y 6.

### 1.2 Regions

There are 22 named regions. The nearest seed wins, with distance divided by the region's scale. "Open Sea" is returned more than 400 off the coast and more than 1,500 (scaled) from every seed. Use `IslandShape.regionAt(x, z)`.

- **Bay waters:** Paddock Bay, Windward Strait, Emberline Narrows, Ember Basin.
- **West:** Frostcrown Highlands, Palehorn Wilds, Harebell Vale, Harebell Pass, Driftwood Cove, Sentinel Coast, Cinder Lands.
- **South:** Mount Emberhold, Lava Coast.
- **East:** The Anvil, Stormhorn Ridge, Northwind Coast, Kestrel Downs, Brightwater Flats, Saltback Hills, Sunrise Hill, Glasswater Lagoon, Beacon Point.

### 1.3 Mountains and landforms

**Peaks.** Each follows h·(1 - d/r)^p. The two tallest fields merge by a smooth max (k 40 to 60). Measured summits:

| Peak | Summit | Peak | Summit |
|---|---|---|---|
| Frostcrown | 986 | Stormhorn | 728 |
| Palehorn | 767 | Cairn Ridge | 515 |
| Glimmer Peak | 562 | Gale Point | 415 |
| Hollow Top | 399 | Saltback | 359 |
| Larch Knoll | 316 | Harrier Bluff | 302 |
| Sunrise Hill | 192 | Kestrel Downs | 189 |
| Ash Cone | 167 | Smoke Cone | 117 |

**Ridges.** Eight spines of {x, z, h} with flank exponents link the peaks into massifs:
- Frostcrown to Palehorn, and Frostcrown to Glimmer Peak;
- Frostcrown South Ridge, down to Harebell Pass;
- Harebell Pass to Cairn Ridge;
- Palehorn South;
- Windward Spur;
- Stormhorn to Gale Point;
- Stormhorn South-East.

**Erosion.** Ridged noise (scale 1,100, 5 octaves, depth 0.35) carves gullies below 1,000.

**Table lands.**
- Four bridge headlands: the Windward pair at 88 and the Emberline pair at 77.
- Harebell Hollow: top 120, with a 200 limestone cliff.

**Mount Emberhold (volcano).**
- Centre (-400, -4,650), rim 560 at radius 340, base radius 1,450, 13 gullies.
- Crater floor 462. A CrackedLava lake at 458 fills the inner half (radius 170). As built (VERSION 5): the inner 65 % (radius 221), flat to about 187 and shelving up to the floor.
- Notches: north at 478 and the south breach at 474.
- The Crater Road crosses the lake level at 470 for |z + 4,650| ≤ 210, on a basalt embankment 26 wide each side with 1:2 sides.
- A plume vent sits at (-490, -4,610). Its smoke rises to about 1,150.

**The Anvil (mesa).** Centre (3,400, 1,050), semi-axes 900 × 620, rotated -10°. Top 400 with a slight dish, sandstone cliffs 130 tall, a 170 apron.

### 1.4 The seam with the central complex (hard rule: nothing there changes)

**Air.**
- Column centres with |x| < 1,040 and |z| < 932 (`Island.Hub.airX/airZ`, the quay walls' inner faces, both on voxel faces) are Air (`IslandShape.inHub`, zone Hub).
- Terrain is never written there. The generator's `Terrain:Clear()` removes the old WorldHub sea.
- The quay walls, lawn, plots, buy pads, tracks and circuit are not touched.

**Harbour bed** (`IslandShape.boxBed`):
- It is exactly -14 within 14 of the hub quay faces (|x| 1,042 or |z| 934, rounded at the corners). That is both a floor and a ceiling, so the hub's quay walls (bottom -15) and every owned plot's Harbour quay (|z| 934..944, bottom -15) sink 1 into sand.
- The first column outside the Air (centre 1,042 or 934) gets water from -3 down to -14 and sand under it, half inside the wall part. No air slot opens at the quay face.
- From 14 out the bed falls to -24 by 74 out (smoothstep), then blends to the natural bed if that is deeper over 120.
- The harbours behind the plot rows (|z| 934..1,000) are water from -3 to -14 at the quay, deepening outward. The yachts (bottoms -5.34) and fireworks are unaffected.

**Water box** (|x| < 1,328, |z| < 1,300): the ground is clamped to the harbour bed.
- The clamp fades out over the last 60 studs inside the box's open edges: |z| = 1,300, and |x| = 1,328 beyond the plaza end walls, measured to the corner at (1,328, 568).
- No step in the bed is steeper than 2 per 4 studs (measured 1.98).

**Gate plazas (West Gate and East Gate),** `Island.Gates`.
- **Deck.** Part-built at |x| 1,328..1,522, |z| ≤ 560.
  - The top is 5.0 at the quay edge and 8.0 at the Bayshore edge (a 1.55 % cross-fall).
  - The slab is 3 thick, built as 64 × 64 Concrete tiles (colour 150,150,156) with a darker 2-wide border.
  - Terrain sits 1.5 under the deck top.
- **Quay wall.** Slate, 8 thick, at |x| 1,328..1,336 under the deck edge, from the deck top down to -26.
- **End walls.** At |z| 560..568, from |x| 1,328 to `END_WALL_X` 1,516.5, where the Bayshore's kerb and skirt begin. Same top and bottom.
  - Terrain columns inside a wall footprint take the ground in front of the wall, capped at deck - 1.5. Every step to the deck therefore renders inside a wall.
- **Beyond the end walls.** A 6-stud shelf with its cap at deck - 0.7, then a cut cone (`cutRise`). The ground there never rises over the end-wall top. The check measures at least 0.3 under the deck.
- **Quay rail.** A steel guard rail runs on the wall top along the whole quay edge (|x| 1,328.5..1,330.1) and along both end walls (|z| 561..562.6). Posts are every 16 with a beam, and a CarBarrier stands behind it (1.6 × 5).
  - The rail stops only at the two footbridge mouths (z 470..486 and -490..-474).
  - Each mouth has 3 Concrete bollards with 3-wide gaps and a CarBarrier in each gap. Walkers pass; vehicles do not.
- **Bayshore seam.** The plaza meets the Bayshore's inner surfaced edge at |x| 1,522 in a butt joint. The Bayshore's kerb on that side is omitted for |z| ≤ 560. The Bayshore is straight at |x| 1,540 and level at 8.0 for |z| ≤ 580 (checked within 0.01).
- **Spawn bays.** Eight per gate at |x| 1,470, z ±20, ±60, ±100, ±140. Each is 60 long with a painted outline (flush decal parts 0.05 proud, never coplanar), and faces the Bayshore.
- **Gate assignment.** Plots 1 and 4 use West Gate, plots 3 and 6 use East Gate. Plots 2 and 5 (`MIDDLE_PLOTS`) take the first free bay, West Gate first.
- **Exits.** The Harebell Pass Road leaves the West Gate straight inland at z = 0, and the Brightwater Road leaves the East Gate.

**Footbridges (walkers only),** `Island.Footbridges`. Four spans, at (sign, z) = (-1, 478), (-1, -482), (1, 478), (1, -482).

| Element | Spec |
|---|---|
| Length and ramp | From x ±1,042 (a butt joint to the hub quay cap's outer face, deck 0.0) to ±1,328 (a butt joint to the plaza quay face, deck 5.0): 286 long, a 1.75 % ramp |
| Deck | 16 wide, WoodPlanks 1.2 thick (top on the deck line) |
| Girders | Two steel girders, 1.6 × 2.4, at dz ±6.4 under the deck |
| Bents | 5 pile bents at equal spacing (6 spans of 47.67). Each has a 1.6 cap and two Concrete cylinder piles (diameter 2.4) at dz ±6.4, down to the bed - 4 (`IslandShape.height` at the pile) |
| Rails | Glass, 4 tall, CanCollide true |
| Landings | Between the existing quay bollards at z 458/498 and -462/-502. Nothing at the hub end is modified |

**Unchanged:** `WorldHub.sea` is replaced by the island sea (§7). Plot land, buy pads, tracks, the circuit, `World.Lobby` and every promenade object are untouched.

---

## 2. Height function and material rules

### 2.1 `IslandShape.natural(x, z)`: the land before roads

Returns h, zone and landSD. Layers, in order:

1. **Coast signed distance.**
   - A polygon SDF on a 32-stud grid, capped at 1,600, plus the pinned coast noise.
   - The gorge and lagoon have their own 8- and 16-stud grids.
   - Beyond 1,400 out it returns only the sea bed and islets.
2. **Sea bed.** -3, then -24 by 220 and -46 by 1,400.
3. **Lowland** (inland of -300):
   - a beach rising 0..9 over 150;
   - hinterland at 30 ± 26 (fbm, scale 1,400), phased in from 90 to 1,100 inland;
   - cliff coasts (+55 where low-frequency noise is over 0.15, within 70 of the shore).
4. **Mountains:** peaks and ridges by smooth max, then erosion. Faded out at the coast.
5. **Volcano** and **mesa**, each merged by smooth max (k 40), then the **table lands**.
6. **Shoreline blend** over the last 90.
7. **Gorge** and **lagoon**.
8. **Islets.**

Zones: Land, Sea, Headland, Volcano, Crater, Lava, MesaTop, MesaCliff, Gorge, Lagoon, Islet.

Noise is `math.noise` scaled by `NOISE_K` 0.78, seeded from `Island.SEED` 7341. It is deterministic everywhere, the CLI included.

### 2.2 `IslandShape.sample(x, z, pieces?)`: the final ground the generator writes

Returns h, zone and landSD. Layers, in order:

1. **Hub Air** (zone Hub), §1.4.
2. `natural()`.
3. **Water box:** `boxBed` (zone Harbour where under -3.5).
4. **Gate plaza** (a deck column returns at once):
   - **deck:** top - 1.5 (zone Plaza);
   - **quay wall footprint:** min(the bed 2 in front of the quay, top - 1.5);
   - **end-wall footprint:** min(the ground 2 outside the end wall, top - 1.5).
5. **Stack faces** (`IslandRoads.Faces`). Inside a stack's rectangle plus a 24 margin, the ground is the stack's planar face. The blend outside widens with |face - ground|: max(150, 1.2·gap), capped at 300.
6. **Plaza-end shelf:** a cut cap at deck - 0.7 for 6 studs beyond each end wall, then deck - 0.7 + cutRise(e - 6).
7. **Pads**, honouring rotation:
   - inside, top - 1.5 (zone Plaza);
   - in the 6-stud verge, top - vergeDepth(e);
   - beyond, cut and fill cones from top - 0.7.
8. **Roads**, for every 64-stud piece whose box is within `CUT_REACH` + 40 (220). Only the nearest station of each piece counts, and only if the point is not past the piece's road end. The surface y at each point is `RoadPath.pieceNearest`'s y: the road top at the kerb-clamped lateral offset, tee warps included.
   - **Lifted structures** (suspension, viaduct, arch) only cut. The ground stays under y - clearance (bridges 25, viaducts and the arch 15, causeway 0), opening by 0.8 per stud past half + 20, plus 0.01·q² past half + 60.
   - **Paved roads.**
     - Inside the kerb edge (`RoadPath.halfAt`: width/2 + kerb, widened to the hairpin half with 24-stud tapers), the ground is y - 1.5 (zone Road).
     - In the 6-stud verge, y - vergeDepth(e) (zone Verge).
     - Beyond, cones from y - 0.7.
   - **The trail** is terrain at the trail surface itself (zone Trail), with its verge at the same height.
9. **Cones.**
   - cutRise(e) = e + 0.01·clamp(e-20, 0, 17.5)² + 0.35·max(0, e-37.5) + 0.02·max(0, e-120)²
   - fillDrop(e) = 0.5·e + 0.02·clamp(e-20, 0, 21.25)² + 0.85·max(0, e-41.25) + 0.03·max(0, e-120)²
   - Near the road both are capped at a slope of 1.35 (53.5°). Cut is 1:1 to 20 out, reaching 1.35 at 37.5. Fill is 1:2 to 20 out, reaching 1.35 at 41.25. Past 120 out both steepen again, so every cone meets the ground before `CONE_REACH` 205. That is inside every piece search, so no cone switches off at a search or chunk boundary (checked: 0 steps).
   - Cut caps at t + cutRise(e); fill floors at t - fillDrop(e). Here t is the verge terrain (y - 0.7) and e the distance past the verge edge.
10. **Resolution.**
    - A hard constraint wins, nearest centreline first (a pad interior beats any road). Zones Road, Verge, Trail, Plaza.
    - Otherwise the fill floor, then the cut cap. Zones Fill or Cut (more than 2 off natural), or Bridge under a lifted deck.
11. **Retaining-wall band** (`Island.Walls` = {band 8, ramp 2, capAbove 0.6, footBelow 2}).
    - It applies within 8 outside a paved road's verge edge (u = 0..8), where the ground left by other roads' cuts is below this road's own fill line F = t - fillDrop(u).
    - The decision is `IslandShape.wallAt(path, s, side)` at the column's own station: step = t - fillDrop(6) - ground at u = 6 (sampled without the band). A wall is needed if step > 2.
    - **Wall:** h = F for u ≤ 4, and the ground beyond stays low. The step renders inside the crib wall the roads builder puts in the band (zone Wall, Slate).
    - **No wall:** h += (F - h)·(1 - u/8), a ramp of at most 2 over 8 (zone Verge).

### 2.3 Voxel rule

- Voxels are 4 studs. Column centres sit at 4k + 2, voxel faces at 4k.
- Occupancy is clamp((h - 2 - yBottom) / 4, 0, 1), so the smooth surface lands on h.
- Solid from `BEDROCK_Y` -64. Water from the surface to -3 wherever h < -3, outside the Air.
- Under every part slab, terrain sits 1.5 under the slab top (mid-slab). It is never coplanar with a part face and never above one. Under kerbs and skirts, terrain stays at least 0.2 under the skirt line. Worst-case voxel error is ±0.3.

### 2.4 Materials: `IslandShape.material(zone, h, slopeDeg, x, z, landSD)`

| Zone or rule | Material |
|---|---|
| Road, Plaza (under parts) | Asphalt |
| Wall (in and at the foot of crib walls) | Slate |
| Trail | Basalt within 2,400 of the volcano, else Ground |
| Lava | CrackedLava |
| Crater | Basalt above 30°, else Slate |
| Volcano | Basalt above 34° or above 250, else Ground |
| MesaCliff / MesaTop | Sandstone / Sandstone above 30°, else Ground |
| Headland | Limestone above 36°, else Grass |
| Sea, Harbour, Lagoon | Sand |
| Gorge | Rock above 45°, else Sand |
| Fill above 33° | Rock above 540, else Ground |
| Islet | Rock above 30°, else Grass |
| Natural land, cuts, verges | Rock (Basalt within 1,600 of the volcano) above 42°, or cuts above 30° |
| | Snow above 720 ± 40 (noise) below 38° |
| | Slate above 540 |
| | Sand (Basalt near the volcano) within 170 of the coast, below 6 and under 20° |
| | Ground near the volcano below 60 |
| | LeafyGrass where forest noise > 0.12 |
| | Grass otherwise |

Land share at a 16-stud sample: Grass 50.7 %, LeafyGrass 20.3 %, Ground 10.2 %, Rock 6.5 %, Asphalt (hidden) 5.2 %, Sand 3.4 %, Basalt 1.7 %, Slate 0.9 %, Sandstone 0.7 %, Limestone 0.3 %, Snow 0.2 %, CrackedLava 0.1 %.

The terrain builder computes slope from the 4 neighbouring column heights at ±4.

### 2.5 What the check guarantees (`tools/check_island.luau`)

1. **Geometry:** grade, plan radius, crest and sag R at every PVI, fast crests, hairpin grades, folds, no water without a structure, map edge.
2. **Junctions:**
   - heights agree;
   - tee kerb corners within 0.1;
   - warp slope ≤ 0.08;
   - no junction on a hairpin.
3. **Terrain:**
   - against road slabs at 5 lateral offsets via `surfaceY` and `halfAt`: 0 pokes above top - 0.3 and 0 gaps below top - 3;
   - verges at least 0.2 under the skirt line;
   - tee flares: terrain ≤ the through surface - 0.2.
4. **Hub seam:**
   - Air in the footprint, the bed exactly -14 at the quay faces;
   - harbours;
   - plaza quay and end-wall columns, and the ground outside the end walls;
   - wall bottoms below the lowest ground;
   - steps ≤ 6 (worst 1.98);
   - the Bayshore edge;
   - footbridge bents.
5. **Bridges:**
   - piers in at least 8 of water and covering the legs;
   - clearance, the cable over the road, the deck band in one section, leg inner faces, the truss and bump-out;
   - struts inside a section and at least 25 off the road;
   - housing, anchorage, portal and cable landing, a level road under the anchorage, the side cable monotone, suspenders ≥ 6.
6. **Faces:** reports how far each stack face moves the ground.
7. **Retaining walls and edges:**
   - crib wall runs cover every Wall column, and no graded fall over 60° lies within 12 of a verge outside a run;
   - cone ends have no step;
   - trail ends meet the through roads within 0.25;
   - lava causeway checks.
8. **POIs:**
   - pad rectangles inside their pads, not overlapping, and non-roads rectangles 12 clear of road mouths;
   - signs at least 8 clear of the verge;
   - the plume in Lava and at least 40 clear of the road;
   - the lighthouse plinth rim, the pier depths, turbines on the mesa top and the arch springing.
9. **Budgets:** the part model and per-circle count, and chunk timing. It fails if the average exceeds `heightMicros` or one row of the worst chunk exceeds half a slice.

---

## 3. Roads

### 3.1 Classes (`Island.RoadClasses`)

| Class | Surfaced width | Lanes | Kerb | Verge | Design (vertical) | Max grade | Crest R | Sag R | Min plan R | Fold |
|---|---|---|---|---|---|---|---|---|---|---|
| ring (Bayshore) | 36 | 2 × 12 + shoulders | 1.5 | 6 | 120 | 7 % | 1,600 | 700 | 250 | 0.015 |
| express (Brightwater) | 32 | 2 × 12 | 1.5 | 6 | 140 | 4 % | 4,000 | 1,800 | 1,500 | 0.015 |
| coast | 32 | 2 × 12 | 1.5 | 6 | 110 | 8 % | 1,600 | 600 | 500 | 0.015 |
| basin | 32 | 2 × 12 | 1.5 | 6 | 90 | 7 % | 800 | 400 | 250 | 0.025 |
| mountain | 28 (36 in hairpins) | 2 × 12 | 1.5 | 6 | 70 | 10 % legs, 4.5 % hairpins | 450 | 240 | 45 | 0.025 |
| trail (Lava Track) | 20, terrain | 1 | 0 | 4 | 45 | 12 % | 250 | 150 | 200 | 0.025 |
| bridge deck | 63 roadway | 4 × 12 + shoulders | 0 (barriers) | 0 | 140 | 3 % | 50,000 | 1,600 | straight | 0.015 |

Rules, from the driving model (g_eff 21.9):
- **Crest R** ≥ 2v²/21.9, and ≥ 1,600 where v ≥ 100.
- **Fast crests** (`Island.FastCrest`):
  - R ≥ 1,100 wherever the run-up on either side is over 400 studs with no plan curve under r 150 and no hairpin;
  - capped to stay out of hairpin cores (`HairpinCore` 14), never under the class crest.
- **Sag R** ≥ v²/21.9.
- **Tee mouths:** a vertical curve covering a mouth has R ≥ 1,600 (`TeeCurve`).
- **Plan curves:** `design` is the vertical design speed. A plan curve tighter than design²/21.9 gets an outside guard rail with a CarBarrier and chevron boards every 24.
- **Hairpins:** centreline 45, inside edge 27 > the GP-1 lock radius of 23.4.
- **Folds:** chord ≤ max(8, fold·R) inside vertical curves.

### 3.2 How a road is made (fitter, then RoadPath)

**Plan.** Straight legs between authored vertices, each rounded by a circular fillet of radius r.
- A stack expands to legs and hairpins. A hairpin is two 90° fillets of radius spacing/2.
- Fillets too big for their legs shrink in proportion, and the fitter reports them.

**Ends.**
- **Pad end:** the road leaves perpendicular to the pad edge. The first and last 30 studs are level at the pad top.
- **Tee end:** the road ends on the through road's kerb edge at the through road's surface height. It leaves perpendicular with a level stub 40 to 260 long.

**Profile.**
- PVIs joined by straight grades, with a parabolic vertical curve at each interior PVI.
- A PVI may carry its own radius ({s, y, R}: fast crests and tee curves). Curve lengths share each gap in proportion to need (`RoadPath.curveLengths`) and never overlap.

**Fitter anchors:** ends and stubs; vertex y anchors (locked grades where marked); stack heights from the arc length actually driven; hairpin start and end anchors at exactly 4.5 %.

**Free intervals** follow box-smoothed ground (+1.5, and at least W + 9) inside a grade envelope at 98.5 % of the class maximum. Water gaps shorter than 900 are bridged level. Douglas-Peucker (tolerance 1.0) adds PVIs, and a removal loop drops PVIs whose curves cannot fit.

**Structures** come from per-sample ground, including the stack faces:
- a **lift** where fill is over 40 or the road is over water;
- extended while fill is over 12, and at least 40 long;
- an **arch** if wet and under 320, a **causeway** in the lagoon, otherwise a **viaduct**.

**Tee warps.** The last 80 studs of a branch twist from level to the through road's grade along its kerb edge (`RoadPath.warpSlope`). `surfaceY` includes the twist.

**Samples.** Every 8 studs (`RoadPath.STEP`). Pieces are 64 studs (8 samples) on a 256-stud spatial grid.

### 3.3 Every road: authored control points

Exactly as in `Island.Roads`. Vertex tuples are (x, z, fillet r, y anchor). "Locked" means a straight grade to the next anchor.

| Road (id) | Class / kind | From | To | Authored points |
|---|---|---|---|---|
| Windward Bridge (`windward`) | bridge | pad AW E edge | pad AE W edge | straight; deck 90 at the ends, level for 150 at each end (over the anchorages), 106 PVI mid |
| Emberline Bridge (`emberline`) | bridge | pad BW E edge | pad BE W edge | straight; deck 79 at the ends, level for 150, 90 PVI mid |
| Bayshore Road West (`bayshore_w`) | ring | pad AW S edge | pad BW W edge, offset 40 | (-1785, 3150, r600); (-1930, 2960, r600); (-2150, 2620, r700); (-2360, 2200, r1200); (-2330, 1800, r1200); (-2150, 1360, r1100); (-1850, 1000, r800); (-1540, 760, r350, y 8, locked); (-1540, -760, r450, y 8); (-1960, -1300, r850); (-1990, -1850, r550); (-1720, -2310, r300) |
| Bayshore Road East (`bayshore_e`) | ring | pad AE S edge | pad BE E edge, offset 40 | (1785, 3150, r600); (2000, 3000, r600); (2300, 2680, r700); (2430, 2250, r1200); (2340, 1850, r1200); (2080, 1360, r1100); (1780, 990, r800); (1540, 760, r350, y 8, locked); (1540, -760, r450, y 8); (2000, -1350, r850); (1990, -1900, r550); (1720, -2310, r300) |
| Ember Basin Road (`ember_basin`) | basin | pad BW W edge, offset -50 | pad BE E edge, offset -50 | (-1700, -2420, r250); (-1980, -2740, r450); (-2160, -3150, r275); (-1780, -3420, r600); (-1000, -3470, r1500); (-400, -3420, r2000); (300, -3450, r1500); (1000, -3470, r1200); (1720, -3360, r600); (2120, -3000, r300); (2040, -2640, r390); (1700, -2420, r250) |
| Harebell Pass Road (`harebell`) | mountain | tee on bayshore_w at (-1540, 0) (West Gate) | pad DC E edge | (-1950, 40, r700); (-2500, 60, r1200); (-2950, -120, r500); stack HarebellEast; (-3880, 110, r90); stack HarebellWest; (-4700, -480, r200); (-4850, -800, r500); (-5200, -900, r500) |
| Frostcrown Road (`frostcrown`) | mountain | tee on harebell at (-3790, 80) | pad SUMMIT W edge | (-3960, 600, r900); (-3920, 1150, r1200); (-3810, 1650, r900); (-3504, 2028, r200); stack Crown |
| Windward Ladder (`ladder`) | mountain | pad SUMMIT N edge | tee on bayshore_w at (-1786, 3200) | stack Ladder; (-2112, 3200, r140) |
| Anvil Road (`anvil`) | mountain | tee on bayshore_e at (2340, 1850) | pad BRINK E edge | (2700, 1880, r600); (3300, 1890, r900); (3900, 1820, r700); (4357, 1801, r200); stack Anvil; (4150, 1150, r300); (3600, 1150, r500); (3000, 1060, r500) |
| Sentinel Coast Road (`sentinel`) | coast | pad DC N edge | pad AW N edge | (-5480, -500, r800); (-5560, 0, r1500); (-5420, 1100, r1500); (-5500, 2200, r1500); (-5260, 3200, r1200); (-4800, 4000, r1200); (-4200, 4560, r1200); (-3500, 4880, r1200); (-2600, 4900, r1200); (-1950, 4650, r900); (-1600, 4250, r800); (-1780, 3800, r500) |
| Coast Road (`coast`) | coast | pad DC S edge | pad AE N edge | (-5450, -1500, r1200); (-5100, -2350, r1500); (-4550, -3250, r1200); (-3850, -3950, r1200); (-3050, -4550, r1200); (-2300, -5050, r1000); (-1500, -5560, r1200); (-300, -5880, r1500); (300, -5850, r1000); (1200, -5450, r1200); (2100, -4950, r1200); (2700, -4600, r800); (3100, -4380, r600, y 6); (3500, -4330, r1500, y 6); (3950, -4290, r800, y 6); (4500, -3900, r1200); (5000, -3200, r1500); (5320, -2300, r1500); (5450, -1300, r1500); (5300, -400, r1500); (5300, 600, r1500); (5250, 1500, r1200); (5330, 1850, r600); (5330, 2300, r600); (5300, 2900, r800); (5150, 3350, r600); (4800, 3850, r700); (4400, 4250, r900); (3900, 4450, r1200); (3300, 4600, r1500); (2700, 4650, r1500); (2100, 4600, r900); (1700, 4250, r600); (1780, 3800, r500) |
| Brightwater Road (`brightwater`) | express | tee on bayshore_e at (1540, 0) (East Gate) | tee on coast at (5300, -400) | (2200, -20, r3000); (3000, -300, r3000); (3800, -460, r3000); (4600, -430, r2000) |
| Anvil Descent (`anvil_descent`) | mountain | tee on anvil at (3900, 1150) | tee on coast at (5300, 300) | (3920, 700, r200); (4160, 450, r150); stack AnvilDescent; (5000, -60, r250) |
| Crater Road (`crater`) | mountain | tee on ember_basin at (-400, -3420) | tee on coast at (300, -5850) | stack CraterNorth; (-400, -4440, y 470, locked); (-400, -4650, y 470, locked); (-400, -4860, y 470); stack CraterSouth; (80, -5700, r200) |
| Sunrise Road (`sunrise`) | basin | tee on ember_basin at (1350, -3440) | tee on coast at (2300, -4830) | (1400, -3900, r600); (1900, -4400, r600) |
| Lava Track (`lava_track`) | trail (terrain) | tee on ember_basin at (-2160, -3150) | tee on coast at (-3050, -4550) | (-2600, -3500, r400); (-2850, -3800, r300) |

**Fitted result** (`IslandRoads`, check output):

| Road | Length | Max grade | y range | Smallest plan R | Smallest crest / sag R | Max cut / fill | Structures |
|---|---|---|---|---|---|---|---|
| Windward Bridge | 3,400 | 1.0 % | 90..103.3 | straight | 50,000 / 1,600 | 0 / 41 | suspension s 140..3,260 |
| Emberline Bridge | 2,400 | 1.0 % | 79..87.3 | straight | 50,000 / 1,600 | 0 / 0 | suspension s 140..2,260 |
| Bayshore Road West | 6,625 | 6.3 % | 8..92 | 300 | 1,600 / 700 | 33 / 37 | Paddock Bay Viaduct s 5,392..6,488 |
| Bayshore Road East | 6,705 | 6.9 % | 6..90 | 300 | 1,600 / 700 | 38 / 35 | Stormhorn Ridge Viaduct s 104..776 |
| Ember Basin Road | 6,610 | 6.9 % | 9..79 | 250 | 1,100 / 400 | 4 / 38 | Cinder Lands Viaduct s 136..1,104 |
| Harebell Pass Road | 9,412 | 10.0 % | 8..345 | 47 | 450 / 240 | 57 / 92 | none |
| Frostcrown Road | 7,444 | 10.0 % | 336..826 | 45 | 450 / 240 | 179 / 221 | none |
| Windward Ladder | 8,593 | 10.0 % | 88..826 | 48 | 450 / 240 | 130 / 145 | none |
| Anvil Road | 6,414 | 10.0 % | 18..405 | 45 | 450 / 240 | 83 / 54 | The Anvil Viaduct s 4,744..4,808 |
| Sentinel Coast Road | 9,330 | 7.9 % | 9..118 | 500 | 1,600 / 600 | 43 / 26 | Sentinel Coast Viaduct s 3,616..4,528; Frostcrown Highlands Viaduct s 8,208..9,112 |
| Coast Road | 25,049 | 7.9 % | 6..90 | 499 | 1,600 / 600 | 25 / 34 | Glasswater Causeway s 11,048..12,312; Kestrel Gorge Arch s 18,920..19,144 |
| Brightwater Road | 3,782 | 3.4 % | 8..46 | 1,593 | 4,000 / 1,780 | 2 / 24 | none |
| Anvil Descent | 5,345 | 10.0 % | 14..398 | 45 | 450 / 240 | 27 / 110 | Anvil Descent Viaduct s 696..888 |
| Crater Road | 11,115 | 10.0 % | 38..477 | 45 | 450 / 240 | 54 / 66 | none (the lava causeway is an embankment, §1.3) |
| Sunrise Road | 1,733 | 6.0 % | 8..42 | 265 | 1,100 / 400 | 2 / 1 | none |
| Lava Track | 1,771 | 6.8 % | 24..57 | 205 | 1,100 / 150 | 4 / 10 | none |

The cut and fill figures are where the stack faces and cones meet natural ground. Faces are listed in §3.4.

**Totals.**
- Paved 108,158; bridge decks 5,800 (suspended 5,240); trail 1,771.
- Viaducts 4,808; arch 224; causeway 1,264; 52 hairpins; 38 fast crests.

**Loops.** At a flat-out average of 75 % of vmax:

| Loop | Route | Length | GP-1 | Rusty bike |
|---|---|---|---|---|
| Outer ring | Sentinel Coast + Windward Bridge + Coast | 37,779 | about 5 min | about 20 min |
| Bay ring | Bayshore West + Emberline Bridge + Bayshore East + Windward Bridge | 19,130 | about 2.7 min | about 10 min |
| Summit loop | West Gate, Harebell Pass, Frostcrown Road, Windward Ladder, Bayshore West | about 27,000 | | |

### 3.4 Switchback stacks (`Island.Stacks`)

| Stack | First leg start (x, z, y) | Heading | Steps to | Legs × length | Spacing (hairpin r) | Direction | First / last leg | Entry / exit fillet |
|---|---|---|---|---|---|---|---|---|
| Harebell East (`HarebellEast`) | (-3271.83, -141.42, 69.62) | -114.39 | right | 6 × 407.56 | 94 (47) | climbs | 1 / 1 | 80 / 70 |
| Harebell West (`HarebellWest`) | (-3904.94, -79.65, 345) | -116.65 | right | 5 × 453.11 | 125 (62.5) | descends | 1 / 1 | 90 / 70 |
| Crown (`Crown`) | (-3424.22, 2187.53, 375.08) | 18.83 | left | 9 × 444.58 | 90 (45) | climbs | 1 / 1 | 80 / 70 |
| Windward Ladder (`Ladder`) | (-3152.67, 3156.83, 824.5) | 101.12 | right | 12 × 541.02 | 95.45 (47.7) | descends | 1 / 1 | 90 / 70 |
| Crater North (`CraterNorth`) | (-400, -3530, 38) | 0 | right | 9 × 480 | 90 (45) | climbs | 0.5 / 0.5 | 45 / 110 |
| Crater South (`CraterSouth`) | (-400, -5050, 472) | 180 | left | 8 × 520 | 90 (45) | descends | 0.5 / 1 | 90 / 70 |
| Anvil (`Anvil`) | (4416.92, 1700.88, 174.47) | -49.52 | right | 5 × 431.3 | 90 (45) | climbs | 1 / 1 | 80 / 70 |
| Anvil Descent (`AnvilDescent`) | (4285.36, 390.31, 400) | 47.12 | right | 6 × 498.95 | 90 (45) | descends | 1 / 1 | 80 / 70 |

**Faces.** Each stack sits on a planar face written into the terrain:

| Face | Raises / lowers natural ground by up to |
|---|---|
| Crown | +211 / -181 |
| Ladder | +166 / -95 |
| AnvilDescent | +112 / -21 |
| HarebellEast | +75 / -15 |
| others | 62 or less |

Between legs, the cones are capped at 53.5° and the retaining band adds crib walls where one leg's cut undercuts the next leg's verge (§2.2). The check warns about the two faces over 160. They are deliberate graded terraces.

### 3.5 Pads (`Island.Pads`)

All pads are part-built, 3-thick slabs, level at the top y. Every pad has `depot = true`: it is a fallback reset point (§6.4).

| Pad | Name | Centre | Half size | Top | Rotation | Role |
|---|---|---|---|---|---|---|
| AW | Windward West Plaza | (-1780, 3500) | 80 × 60 | 90 | 0 | bridge, Bayshore and Sentinel ends |
| AE | Windward East Plaza | (1780, 3500) | 80 × 60 | 90 | 0 | bridge, Bayshore and Coast ends |
| BW | Emberline West Plaza | (-1300, -2350) | 100 × 80 | 79 | 0 | bridge, Bayshore and Ember Basin |
| BE | Emberline East Plaza | (1300, -2350) | 100 × 80 | 79 | 0 | bridge, Bayshore and Ember Basin |
| DC | Driftwood Cove | (-5480, -900) | 70 × 70 | 16 | 0 | Harebell, Sentinel and Coast ends |
| SUMMIT | Frostcrown Summit | (-3117.67, 3052.25) | 60 × 50 | 826 | 18.8 | Frostcrown Road and Ladder; lookout |
| BRINK | Anvil Brink | (2640, 1010) | 60 × 50 | 398 | 0 | end of the Anvil Road; lookout |

**Pad layouts** (`Island.PadLayouts`). Rectangles are in pad coordinates: u along the pad's rotated x axis, v along its z axis, from the centre. Inside a rectangle its owner builds everything (rails, CarBarriers, lamps, signs). The rest of every pad belongs to roads.

| Pad | Owner | Use | u | v |
|---|---|---|---|---|
| SUMMIT | landmarks | Frostcrown Lookout tower (24 × 24) and its railed yard | 20..56 | -46..-14 |
| SUMMIT | roads | 8 parking bays, 12 × 24 | -48..48 | 0..24 |
| BRINK | landmarks | lookout platform, west-edge railing and its CarBarrier, 2 viewers, name board | -60..-36 | -40..40 |
| BRINK | roads | 8 parking bays | -24..48 | 12..36 |
| DC | roads | 8 parking bays | -48..48 | -10..14 |

### 3.6 Junctions

**Rules.**
1. Every road end is a **pad end** or a **tee**. There are no dead ends: BRINK and SUMMIT are destinations, and every other end joins the network.
2. **At a tee**, the branch ends exactly on the through road's kerb edge at the through road's surface height, and leaves perpendicular.
   - The through road's kerb on that side is omitted over the mouth.
   - The mouth is filled with fan quads from the branch's end edge to the through road's edge.
3. **Flares.** Each mouth corner gets a kerb-return fillet of r 20 (`RoadPath.flares()`; trails get none).
   - In the through road's coordinates a flare covers stations s + dir·a (a 0..20) and lateral offsets side·(half + b), with 0 ≤ b ≤ `flareWidth(20, a)`.
   - Its top is `RoadPath.surfaceY` of the through road. Each is built from 5 parts (wedge fan plus kerb arc).
   - 24 corners in all.
4. **Warps.** The branch's last 80 studs twist from level to the through road's grade along the kerb line (`RoadPath.surfaceY`, `warpSlope`), with folds ≤ 0.025. The through road's vertical curve over the mouth has R ≥ 1,600, so both corners agree within 0.1.
5. **No junction on a hairpin** (checked).

**The tees:**

| Branch end | Joins | At (x, z, y) |
|---|---|---|
| harebell start | bayshore_w right kerb, s 3,845 | (-1559.5, 0, 8.0) |
| frostcrown start | harebell right kerb, s 4,971 | (-3787.2, 95.8, 345.0) |
| ladder end | bayshore_w right kerb, s 238 | (-1819.9, 3209.0, 88.3) |
| anvil start | bayshore_e left kerb, s 1,801 | (2349.3, 1846.6, 18.1) |
| brightwater start | bayshore_e left kerb, s 3,906 | (1559.5, 0, 8.0) |
| brightwater end | coast left kerb, s 16,578 | (5287.7, -401.0, 45.1) |
| anvil_descent start | anvil left kerb, s 5,203 | (3900, 1134.5, 397.9) |
| anvil_descent end | coast left kerb, s 17,278 | (5282.5, 300, 14.4) |
| crater start | ember_basin right kerb, s 2,931 | (-399.6, -3441.5, 37.8) |
| crater end | coast left kerb, s 8,173 | (292.0, -5816.2, 53.2) |
| sunrise start | ember_basin right kerb, s 4,682 | (1349.1, -3434.4, 10.1) |
| sunrise end | coast left kerb, s 10,419 | (2292.6, -4817.4, 7.6) |
| lava_track start | ember_basin right kerb, s 1,127 | (-2099.9, -3134.1, 24.2) |
| lava_track end | coast left kerb, s 4,489 | (-3039.6, -4535.3, 39.3) |

**Warnings the check keeps** (by design):
- frostcrown on harebell: the through radius is 89, so build the edge fan along the curved kerb line;
- brightwater on coast (-7.8 %), lava_track on ember_basin (-5.0 %) and lava_track on coast (-5.7 %) are warped.

The pad ends are listed in `IslandRoads.Junctions`:
- AW: windward, bayshore_w, sentinel;
- AE: windward, bayshore_e, coast;
- BW and BE: emberline, Bayshore, Ember Basin;
- DC: harebell, sentinel, coast;
- SUMMIT: frostcrown, ladder;
- BRINK: anvil.

### 3.7 Part construction rules (roads builder; bridges for the bridge roads)

**Surface.** Planar quads between stations.

- **Chord** = clamp(√(8 · 0.18 · r_plan), 8, 64): 8.05 at r 45, 20.8 at r 300, 64 on straights. Inside a vertical curve it is at most max(8, fold·R) (`Island.RoadBuild`, the class `fold`).
- **Joints.** Quads meet on bisector planes in butt joints, with no overlap and no coplanar faces. Every fold is ≤ the class fold.
- **Top.** The surface at lateral offset q is `RoadPath.surfaceY(path, s, q)`, which includes the warps.
- **Slab:** 3 thick, Asphalt, colour 52,54,58. The width is `RoadPath.halfAt(path, s)` each side: the hairpin widening tapers over 24 studs.
- **Kerbs:** 1.5-wide flush concrete strips (top = road top). They alternate white and grey every 8 in hairpins only.
- **Skirt:** a 4-wide wedge outside each kerb, from top - 0.05 down to top - 1.0. The terrain follows 0.3 under it (§2.2).
- **Markings:** a dashed centre line, 0.5 × 12 every 24, 0.05 proud, CanCollide false, CanQuery false.
- **Hairpins:** widened on the inside to a 36 surface, with a white-red chevron board on the outside.

**Rails and barriers.**
- A visual steel guard rail (posts every 16, plus a beam per segment) goes:
  - wherever the ground 6 or 10 out from the kerb is more than 4 under the road;
  - on every hairpin outside;
  - on the outside of every plan curve tighter than design²/21.9, with chevron boards every 24 there.
- Behind every rail is an invisible barrier: a Part named `"Collider"`, `CollisionGroup = "CarBarrier"`, 1.6 thick and 5 tall, Transparency 1, CanQuery false, CanCollide true, CanTouch false, anchored. This is the Circuit's convention (`Physics.luau` makes CarBarrier and Character non-colliding, and `DriveController` drops CarBarrier wheel hits).
- Modelled length: 26,192 studs.

**Crib walls** (`Island.Walls`, `IslandShape.wallAt`).
- **Where.** Sample `wallAt(path, s, side)` every 8 studs on both sides of every paved road, except on lifted structures and inside a tee mouth (branch half + kerb + 20 either side of the mouth).
- **Runs.** Where it returns needed, form runs, extend each 8 past both ends, and merge runs less than 24 apart.
- **Build.** Over each run, a Slate wall in the 8-stud band outside the verge edge:
  - back face on the verge edge, front face 8 out;
  - top = the wall-top return (verge terrain + 0.6);
  - foot = the foot return (ground - 2);
  - one block per 8-stud station step following the road's plan, plus a 1-thick coping.
- **Totals:** 14,248 studs of runs, about 1,517 parts (VERSION 5: 14,152 studs, about 1,503 parts).

**Viaducts.**
- A deck the road width + 2, 3 thick, with a box girder 6 deep under it (girder bottom at deck - 9).
- Piers every 64: 2 columns 4 × 4 and a cap. Feet go 4 into the terrain.
- Parapets 2.5 tall plus a CarBarrier. Terrain stays at least 15 under the deck, 6 under the girder.

**Causeways.**
- **Glasswater** (y 6): the terrain embankment from `sample` carries the road slab, with rock armour of 6 to 10 parts per 64 each side and rails both sides.
- **Lava causeway** (Crater Road, |z + 4,650| ≤ 210): rails and CarBarriers both sides. Eight lamp posts (`Island.CausewayLamps`, 5 out from the kerb, alternating sides, in the rail line) carry one PointLight each.

**Pieces and streaming.**
- Every 64-stud piece is one Model, `ModelStreamingMode = Atomic`, named `<roadId>_<pieceIndex>`, under `workspace.Island.Roads.<roadId>`.
- Everything is anchored, and markings and kerbs have CastShadow false.

**Pads and gate plazas.**
- Same slab rules. Edges carry the kerb, except where a road joins.
- Plazas follow §1.4, including the quay walls, end walls, quay rail and bay outlines.

### 3.8 Signs and furniture (roads)

All signs follow the house rules:
- original names and no abbreviations;
- FredokaOne, white text on dark green (directions) or dark brown (places), at least 14 px at 50 px per stud;
- arrows drawn with rotated Frames.

Content:
- **Direction signs at every tee:** 2 on the through road plus 1 on the branch, naming the next destination. 42 in all.
- **Place signs:**
  - every pad's name (7);
  - each gate ("West Gate", subtitle "Free roam starts here");
  - region boundary signs, about 30.
- **Structure name plaques** at both ends of every viaduct and causeway (18). Bridge and arch plaques belong to bridges.
- **Furniture:**
  - lamps on the gate plazas (8 each) and pads (4 each);
  - chevron boards;
  - parking bays painted on pads, in the roads rectangles.

---

## 4. Bridges (exact; bridges builder)

Both are Golden-Gate-style suspension bridges: red-orange paint, stepped art-deco towers with portal struts, two main cables, vertical suspenders and a stiffening truss. They are original designs, and no dimension or name copies a real bridge. All numbers are in `Island.Bridges` and `Island.BridgeDeck`. bridges builds the whole bridge road (s 0..length, approach slabs included) and butt-joins the pads.

| | Windward Bridge | Emberline Bridge |
|---|---|---|
| Axis (deck runs along x) | z = 3,500 | z = -2,350 |
| Deck road | x -1,700..1,700 | x -1,200..1,200 |
| Anchorage front faces | x ±1,560 | x ±1,060 |
| Towers (centres) | x ±1,000; main span 2,000, side spans 560 | x ±700; main span 1,400, side spans 360 |
| Shoreline under the deck | x ±1,250 | x ±920 |
| Tower top (housing top) | 346 | 264 |
| Legs and cable planes | z = axis ± 42 | same |
| Leg sections {y0, y1, along x, across z} | {8,80,24,16} {80,160,22,15} {160,222,20,14} {222,282,18,13} {282,334,16,12} | {8,66,24,16} {66,128,22,15} {128,172,20,14} {172,216,18,13} {216,250,16,12} |
| Deck section (contains the deck band) | 2 (road 95.7 at the towers; band 83..102) | 2 (road 82.7; band 70..89) |
| Portal struts {y0, y1, section} | {56,68,1} {146,156,2} {212,220,3} {270,278,4} {322,330,5} | {40,52,1} {114,124,2} {160,168,3} {204,212,4} {238,246,5} |
| Strut length (between inner faces) | 68, 69, 70, 71, 72 | same |
| Saddle housing | y 334..346, 18 × 14 | y 250..264, 18 × 14 |
| Cable saddle | 338 | 257 |
| Main-span sag | 224 (1 : 8.9; low point 114) | 159 (1 : 8.8; low point 98) |
| Deck profile | 90 at the ends, level for 150, crest to 103.3 at midspan (R 50,000) | 79, level 150, crest to 87.3 |
| Truss clearance over the water at midspan | 94.3 | 78.3 |
| Cable low point over the road | 10.7 | 10.7 |
| Paint (RGB) | 214, 74, 44 | 168, 52, 40 |

**Deck cross-section** (`Island.BridgeDeck`). Values are |z| from the axis; y is relative to the deck road top.

| Element | |z| | y |
|---|---|---|
| Roadway (4 lanes of 12 + shoulders) | 0..31.5 | top 0 |
| Slab, 3 thick; passes between the legs | 0..33 | 0..-3 |
| Concrete barrier + CarBarrier behind it | 31.5..33 | 0..2.5 |
| Service strip (lamps); ends at the leg x faces | 33..41 | |
| Stiffening truss in the cable plane; ends at the leg x faces | 41..43 | +1.5..-12 |
| Floor beams every 20 | under the slab | 7 deep, 2 wide |
| Walkway; goes round each leg | 43..51 | top +0.5, 1.5 thick |
| Walkway rail | 51..51.5 | 4 tall |
| Bump-out round each leg | walkway swings out to 57.5 | 10-stud aprons each side of the leg |

**Clearances at the towers.** Leg inner faces in the deck section are at 42 - 15/2 = 34.5, at least the slab half + 1. Nothing but the slab passes between the legs.

**Piers.** One caisson under both legs of a tower: 40 along x by 110 across, top 8, with a 2 cap. It stands in at least 8 of water (checked).

**Anchorages.**
- One block per cable plane: |x| from anchorX to anchorX + 100 (inside the level road), |z - axis| 34..62.
- It rises from 2 into the terrain to deck road + 20.
- The walkway passes through a portal (|z| 43..51, 9.5 tall).
- The cable enters the front face at deck road + 16, above the portal.
- The road over each anchorage is level.

**Cable geometry.**
- **Main span:** y = saddle - sag·(1 - (x/towerX)²) for |x| ≤ towerX.
- **Side spans:** the same curvature (y'' = 8·sag/(2·towerX)²) through the saddle and through (anchorX, deck road + 16). It falls monotonically to the anchorage (checked).
- **Main cable:** diameter 3.5, built as straight segments every 40 that end exactly at the band points. Cable bands are 4.2.
- **Suspenders** hang from the cable to the truss top every 40, in the main and side spans. The shortest is 24.4 (Windward) and 26.3 (Emberline).
- Cables, suspenders and lamps are CanCollide false, CanQuery false, CastShadow false.

**Art-deco towers.**
- **Legs.** Each leg section is:
  - a core of (w - 2) × (d - 2);
  - 4 corner pilasters, 2 × 2;
  - one 2-wide centre pilaster on each of the three faces that do not face the other leg.

  That leaves 1-deep vertical flutes between the pilasters. The inner face is plain, so struts butt flat against it. Pilasters stop 2 under the section top.
- **Setback bands.** A band (w + 1) × (d + 1) × 2 tops every section: the setback step.
- **Struts.** Each strut is a beam (along x: section width - 2·`strutInset`, recessed 2 each side) with two stepped fascias on each x face: 0.5 proud, heights h - 2 and h - 4.
- **Saddle housings** sit on the leg tops, with a stepped cap.
- **Beacons.** A red Neon beacon with a PointLight tops each housing.
- No two faces are coplanar: every band overhangs its pilasters by 0.5, and pilasters stop under bands.

**Deck sections.** Each 200-long section is one Atomic model:
- slab, 4 lane strips with dashed lines, barriers + CarBarriers, service strip and lamps;
- truss (4 chords, verticals and diagonals every 20 per side), floor beams;
- walkways and rails.

Sections meet in butt joints on the vertical curve. The fold at each joint is under 0.0005.

**Plaques** (bridges): name plaques at both ends of each bridge and of the arch.

**Parts** (modelled): about 5,066 for both bridges and the arch.

**Kestrel Gorge Arch** (`Island.KestrelArch`, bridges).
- **Position.** Coast Road s 18,920..19,144, heading +z at x 5,330, deck road 67 to 68.
- **Ribs.** Two concrete ribs at x 5,318 and 5,342, each 4 wide and 5 deep.
  - They spring at y 8 from skewback blocks (8 × 12 × 16, sunk 10 into the gorge walls).
  - Springing z: 1,943.0 to 2,151.0 (west rib) and 1,941.5 to 2,152.0 (east rib).
  - They rise to a crown 6 under the deck road.
- **Spandrels.** Columns every 16 carry the deck.
- **Deck.** bridges builds the arch deck (slab, parapets, CarBarriers) between s 18,920 and 19,144, butt-joined to the roads builder's Coast Road at both stations, with the top on `RoadPath.surfaceY`.
- About 260 parts.

**Other structures** (roads, §3.7):
- Paddock Bay Viaduct (1,096);
- Stormhorn Ridge Viaduct (672);
- Cinder Lands Viaduct (968);
- Sentinel Coast Viaduct (912);
- Frostcrown Highlands Viaduct (904);
- The Anvil Viaduct (64);
- Anvil Descent Viaduct (192);
- Glasswater Causeway (1,264).

---

## 5. Landmarks and dressing (landmarks builder)

### 5.1 Points of interest (`Island.POIs`; every POI's owner is landmarks)

Heights come from `IslandShape.height`, or the pad top on pads. Structure name plaques are not POIs: they belong to roads or bridges (§3.8, §4).

| Id | At (x, z) | What to build |
|---|---|---|
| FrostcrownLookout | (-3072.0, 3036.1), in the SUMMIT landmarks rectangle | A 40-tall timber and stone lookout tower (24 × 24) with stairs, a railed top, a railed yard (rail + CarBarrier) and a name board. About 120 parts. |
| HarebellPassSign | (-3880, 110) | A large carved place board at least 8 clear of the verge. |
| DriftwoodPier | root (-5636, -900) | `Island.Pier`: deck top 4, 12 wide, from x -5,636 to -5,836, then a 30 × 36 end platform (x -5,836..-5,866, z -918..-882). Piles 1.2 thick every 16 along both deck edges, from the bed - 4 to the deck. A stone abutment (x -5,640..-5,636) sunk to -2. 3 bollards with 3-wide gaps across the root. 2 moored boats. About 150 parts. |
| LavaPlume | (-490, -4610) | A Persistent model `PlumeVent` holding one invisible anchored part (CanCollide false, CanQuery false, CanTouch false) at y 466. It carries a `ParticleEmitter` with the default texture (Rate 6, Lifetime 18..22, Speed 32..38, Size 40 to 160, grey ColorSequence, LightEmission 0) and a built-in `Smoke` (Size 60, RiseVelocity 20, Opacity 0.3). The smoke rises to about 1,150. No asset ids. |
| (lava glow) | `Island.LavaLights` | 6 PointLights (orange, Range 60, Brightness 2, Shadows off) in invisible anchored parts at y 461, on a radius-110 ring round the crater centre, each at least 60 off the causeway. Tagged `IslandLava`. |
| AnvilBrink | (2592, 1010), in the BRINK landmarks rectangle | A lookout platform with a west-edge railing and its CarBarrier, 2 viewers and a name board facing the hub. |
| WindFarm | `Island.Turbines` (8) | Turbines on the mesa top, at least 40 clear of roads. Tower 70 (4 tapering parts), a nacelle, and a 3-blade rotor model tagged `IslandRotor` (attribute Rpm 12). About 30 parts each. |
| BeaconLighthouse | (4700, -3720) | A stone plinth (radius 14, top 4) on the Beacon Point beach, a 60-tall white and red tower and a keeper's hut. The lamp housing is tagged `IslandBeam`: a SpotLight plus a Neon lens the client rotates. About 150 parts. |
| GullRock | (620, 2250) | A terrain islet; 3 seabird posts. |
| BrightwaterStraight | (2300, 0) | A place sign "Brightwater Straight", at least 8 clear of the verge. |

### 5.2 Dressing

- **Trees.** Part-built (a trunk cylinder plus 2 or 3 ball or cone canopies, 3 to 4 parts).
  - Only on Grass or LeafyGrass, slope under 30°, above 6.
  - More than 12 outside any road corridor (half + verge + 12), pad, plaza or crib wall.
  - Clustered by the forest noise, placed with `Random.new(Island.SEED)`.
- **Rocks.** Boulders of 1 to 3 parts on Rock and Slate.
- **Budget:** 9,000 parts (about 2,300 trees and 600 rocks), at most 1,500 in any 1,024 circle.
- **Grounding:** every dressing part sits 0.5 into the ground at its lowest corner, measured from `IslandShape.height` at 4 corners. Nothing floats.
- **Streaming:** dressing goes in Atomic models of one 256 cell each, under `workspace.Island.Landmarks.Dressing`.

### 5.3 Persistent silhouettes (far view under streaming)

Terrain and parts beyond the streaming radius are not on a phone. Runtime-built models cannot use `ModelLevelOfDetail` StreamingMesh, because those meshes are made at publish time. So each builder makes its own `Persistent` low-part silhouettes under `workspace.Island.Silhouettes`.

| Builder | Silhouette | Cells or parts |
|---|---|---|
| landmarks | Frostcrown massif | 8 × 8 cells of 256 (256 wedges) |
| landmarks | Mount Emberhold | 6 × 6 (144) |
| landmarks | Stormhorn Ridge | 8 × 4 (128) |
| landmarks | The Anvil | 6 × 4 (96) |
| landmarks | Plume vent | 1 |
| bridges | Each bridge: towers (5 boxes per leg) and main cables (8 segments per span) | about 40 |

**Terrain silhouettes.**
- Each 256 cell is 2 triangles of 2 wedges each (4 wedges).
- A vertex height is the lowest final ground within 32 of the vertex, minus 12.
- Each triangle's interior is sampled at 16 points. Where the triangle stands within 2 of the ground, its vertices are lowered by the excess, repeated until clear.
- They are coloured by material: snow above 720, Basalt on the volcano, Sandstone on the mesa.

**Rules.**
- At most 900 parts.
- Tagged `IslandSilhouette`, CanCollide false, CanQuery false, CastShadow false.
- The client hides any silhouette part within `Island.Streaming.silhouetteHide` 800 of the camera.
- Being under the real ground, they never z-fight with loaded terrain.

---

## 6. Free roam

### 6.1 Modes

`VehicleService.Mode` gains `"Roam"`. The existing modes are unchanged:
- **Plot:** the player's own track; the Aero-Formula in the world box round the hub.
- **Race:** the Grand Prix.

`Laps` counts Mode "Plot" only, and `RaceHud` shows no clock off the own plot, so neither changes. `VehicleService` already sets the model's `Mode` attribute.

### 6.2 Entry

**The ROAM side button** (`TopBar.registerButton("ROAM", "Car", cb)`).
- It opens a picker of owned vehicles, the last driven first, and invokes `RoamVehicle(vehicleId)`.
- While `workspace:GetAttribute("IslandReady")` is not true, it reads "The island is still forming: 64 %" (from `IslandProgress`) and does nothing.

**Server `VehicleService.spawnRoam`** checks, in order:
1. a throttle of 1.5 s;
2. `canUse(player, v, true)`;
3. not registered in, or driving, a Grand Prix;
4. the island is ready.

It then:
- picks the gate (`IslandShape.gateForPlot`; middle plots and players with no plot take West Gate first);
- picks the first bay with no vehicle within 20, trying the other gate if every bay at the first is taken;
- if all 16 bays are taken, returns false with "All spawn bays are busy. Try again in a few seconds.";
- calls `player:RequestStreamAroundAsync(bay, Island.Streaming.requestTimeout)`;
- builds the car at the bay (`IslandShape.gateBay` gives x, y, z and heading) with Mode "Roam", and seats the driver.

**On foot.** The footbridges let walkers reach the plazas and walk anywhere. Characters are never bounded.

### 6.3 Leaving

- **Exiting a Roam vehicle** parks it with a Drive prompt (E) for its owner. It is removed when the owner spawns anything else, leaves, or is away for 120 s.
- **PADDOCK** (`GoToPlot`) calls `endRoam` and teleports home.
- **GO TO RACE** works as now.
- **Season change:** removes Roam cars as it does Plot cars.

### 6.4 Resets

**Client (R key, D-pad down, RESET button, flip recovery):** the `resetTarget` Roam branch.
- Uses `RoadPath.nearest(x, z, 600)`. The car goes to `RoadPath.surfaceY` + `RESET_HEIGHT`, facing whichever tangent is closer to its heading.
- With no road within 600: the nearest pad (all pads are depots) at top + 3. If that is over 3,000 away, the player's gate bay.

**Server guard (4 Hz), Roam:**

| Rule | Trigger | Action |
|---|---|---|
| Out of bounds | \|x\| or \|z\| > `MAP_HALF` 7,400, or y < `MAP_FLOOR` -60 | Nearest road within 600, else nearest depot pad |
| Hub box | Any Roam vehicle, flying included, inside \|x\| < 1,328 and \|z\| < 1,300 at any y | Back to its gate bay. This keeps every Roam car out of the plot footprints, whose door rules have no height limit |
| Water | Non-flying chassis with y < `WATER_Y` + 2 = -1 and `IslandShape.isWater(x, z)` (false in the hub) for 1.0 s | Nearest road. Backup: y < `WATER_Y` - 4 = -7 anywhere outside the hub for 1.0 s, same reset |
| Lava | `IslandShape.lavaAt(chassis position)`: within radius 170 (as built: 221) of the crater centre and y < 463 | Immediate reset to the nearest Crater Road station on the causeway |
| Speed | vmax × 1.35 + 20 with strikes | For Roam, measured on the horizontal component of velocity and movement only, so long falls never strike |

Any server reset that moves a car more than `Streaming.farReset` 512 runs in its own task (`task.spawn`), never inside the guard loop:
1. it calls `RequestStreamAroundAsync(target, requestTimeout)`;
2. then it pivots the car.

The guard skips that car while the task runs.

### 6.5 Flight

- A Roam Aero-Formula flies inside |x|, |z| ≤ `FLIGHT_HALF` 7,000 and y ≤ `FLIGHT_CEILING` 1,200 (absolute). The highest ground is 986, the tower tops 346 and the plume about 1,150.
- **Server.** Leaving the box clamps the car back inside. `clampedWorld` for Roam is terrain-aware: y = max(`IslandShape.height(x, z)` + 10, min(y, 1,200)).
- **Client** (gameplay-client, `DriveController` line 670): `opts.flightCeiling = if model:GetAttribute("Mode") == "Roam" then Island.FLIGHT_CEILING else World.FLIGHT_CEILING`.
- Plot mode keeps `World.FLIGHT_CEILING` and the world box. `VehiclePhysics.DEFAULT_CEILING` stays 420, so `test_physics` keeps passing.

### 6.6 Streaming

Workspace properties, set in the place by the bake and mirrored in `default.project.json`:

| Property | Value |
|---|---|
| `StreamingEnabled` | true |
| `StreamingMinRadius` | 256 (`Island.Streaming.minRadius`) |
| `StreamingTargetRadius` | 1,024 |
| `StreamOutBehavior` | Opportunistic |
| `StreamingIntegrityMode` | MinimumRadiusPause |

- A GP-1 at 160 studs/s has 1.6 s inside the minimum radius. Pausing happens only if the client really outruns it.
- **Model streaming:** road pieces, deck sections, towers, landmarks and dressing cells are `Atomic`; silhouettes and the plume vent are `Persistent`; the player's own vehicle stays `PersistentPerPlayer`.

### 6.7 Client driving additions (gameplay-client, DriveController, Roam only unless stated)

**Startup.**
- `IslandFX.init` spawns a task that calls `IslandShape.init(function() task.wait() end)`.
- Nothing calls `height`, `isWater` or `regionAt` until `IslandShape.ready()`.

**Safety net** (Roam, at most 10 Hz, only once `ready()`).
- It applies when every wheel cast misses within rest + 2 and the chassis is under `IslandShape.height(x, z) - 2`.
- It then calls `RoadPath.nearest(x, z, 40)` and lifts the car to the higher of the two (road via `surfaceY`) plus its rest height, zeroing vertical velocity.
- This covers a streaming hole. `RoadPath.nearest` runs only in that case (about 290 µs interpreted).

**Hill-hold** (every mode, ground vehicles).
- Conditions:
  - forward speed under 1 stud/s;
  - at least 2 wheels in contact;
  - the contact normal more than 0.5 % off vertical (as built; 2 % let an idle car creep down the 1.55 % gate plazas);
  - no throttle.
- Then `DriveController` sets `input.hold = true`: full brakes and drive cut, through the existing input. The car stays put on a 10 % leg.
- **Reverse only on a fresh press.** A brake held continuously since the car was moving keeps `hold` and is not passed on as brake. Releasing and pressing again at a standstill passes the brake through, and `VehiclePhysics` selects reverse after 0.3 s as today.
- `VehiclePhysics` is not changed.

**Region strip** (IslandFX): `IslandShape.regionAt` at 4 Hz, with a banner on change.

### 6.8 Cash

- Roam earns no lap or race cash, so the economy stays as tuned.
- Passive plot income and playtime rewards keep running.
- No new currency.

---

## 7. Generation architecture, timing and boot order

### 7.1 What is generated where

| Thing | How | When |
|---|---|---|
| Terrain (land, sea bed, water) | `Island/Terrain` from `IslandShape.sample` | Baked into the place. The runtime fallback runs only when the stamp differs. |
| Roads, pads, plazas, quay walls, crib walls, footbridges, viaducts, causeways, signs | `Island/Roads` | Every server start |
| Bridge roads, both suspension bridges, the Kestrel arch, their silhouettes | `Island/Bridges` | Every server start |
| POIs, lava lights, plume, wind farm, lighthouse, pier, dressing, mountain silhouettes | `Island/Landmarks` | Every server start |

**Instance layout.** `workspace.Island` (Model) holds Roads, Bridges, Landmarks and Silhouettes. Silhouettes is `ModelStreamingMode = Persistent`; the others are non-atomic containers.
- As with `workspace.World`, delete `workspace.Island` in Edit before Play.
- Terrain is not in it.

**Folder.** The modules live in `src/server/Island/`, not `src/server/Build/`, so PlotBuild never loads them as plot layers.

### 7.2 Terrain generator

**Stamp** (on `workspace.Terrain`):
- `IslandVersion = Island.VERSION`;
- `IslandRoadsVersion = IslandRoads.VERSION`;
- `IslandChecksum`: 64 heights joined with "," at %.1f. Each is `IslandShape.sample` at 4 stations per road (s = (k + 0.5)/4 × length, k = 0..3, for all 16 roads), 10 studs beyond the left verge edge, with y clamped to at least -100. That costs about 3 ms.

`Terrain.isBaked()` is true only if all three match.

**Clear first.** The bake and the fallback both start with `workspace.Terrain:Clear()`, which also removes the old WorldHub sea slab.

**Chunks.** 128 × 128 studs (32 × 32 columns). Order:
1. land chunks inside |x|, |z| ≤ 2,048 by distance from the hub;
2. the rest by distance;
3. the open sea.

**Per chunk:**
- candidate pieces once (`RoadPath.piecesIn(chunk, CUT_REACH + 40)`);
- sample 33 × 33 (with a border for slope) **one row at a time, yielding between rows** when the slice is used up;
- build the voxel arrays one row at a time, also yielding;
- `FillBlock` solid from -64 up to the chunk's minimum height - 8;
- write [min - 8, max + 4] with `WriteVoxels`, split into y-slabs of at most 65,536 voxels each (about 2 ms each);
- water where h < -3, outside the Air.

**Open sea** beyond 1,400 off the land: `FillBlock` water from the bed to -3 and Sand under it, in 512 tiles.

**Bake** (`tools/dev/bake_island.luau`, run in Edit through the sync loader). It:
1. clears;
2. generates everything with no slices;
3. sets the streaming properties;
4. stamps.

The owner then saves.

**Runtime fallback** (stamp differs):
- `Terrain.generate(Island.Budget.sliceMs = 8)` runs in a server task with row-level yields. No Heartbeat runs more than 8 ms of island work.
- Progress goes to `workspace:SetAttribute("IslandProgress", 0..1)`.

### 7.3 Timing

Measured with the CLI and `--codegen`. Servers are about 2× slower.

| Item | Measured or estimated |
|---|---|
| Height function | 7.5 µs per column island average. Average land chunk 9.5 ms; worst chunk 40.3 ms (Crown stack); worst 33-column row 1.12 ms |
| Columns | 6.07 M (land + 300 margin at 4 studs) |
| Height evaluation | 53 s here, about 105 s on a server |
| Voxel writes | about 245 M solid voxels, mostly by `FillBlock`; the `WriteVoxels` band is about 40 M voxels, an estimated 20 to 40 s on a server |
| Fallback CPU | about 125 to 145 s on a server (`Budget.generationSeconds` 180) |
| Fallback wall time | 8 ms per Heartbeat (about 48 % of a 60 Hz frame) gives about 4.5 to 5 min. The ±2,048 square is done in about 25 s. Players play the hub meanwhile, and ROAM waits for `IslandReady` |
| Bake | Edit-mode scripts loaded through the sync loader get no native code: about 28 µs per column, about 170 s of heights plus writes, so 4 to 5 min on the owner's Mac |
| Parts | about 62,000 instances at roughly 15 µs each is about 1 s of CPU. Built in 8 ms slices, nearest the hub first; ready within about 10 s of start |

### 7.4 Boot order (`Main.server.luau`)

```
Net.init, Physics.init
WorldHub.build              -- hub, promenades, circuit (unchanged)
WorldHub.lighting           -- island atmosphere values (terrain builder edits this section only)
DayNight.init
WorldHub.sea                -- now delegates to Terrain.ensureSea() (no-op when baked)
IslandBuild.start           -- NEW, non-blocking (one task)
Plots.init ... PlayerData.init (unchanged)
```

`IslandBuild.start` spawns one task:
1. Create `workspace.Island` and its four children.
2. Run `Roads.build`, `Bridges.build` and `Landmarks.build` interleaved in 8 ms slices, nearest the hub first.
3. If not baked: `Terrain.generate(8)`, which clears first, then the ±2,048 square, then the rest, then stamps nothing (only the bake stamps).
4. `workspace:SetAttribute("IslandReady", true)`.

Any builder error is caught and warned, and the hub still runs.

### 7.5 Lighting and sea (terrain builder; WorldHub sea and lighting sections only)

- `WorldHub.sea()` keeps its signature `(): boolean` and contract. It delegates to `Terrain.ensureSea()`.
- **Lighting**, so mountains 5 km away read:
  - Atmosphere Density 0.3 → 0.26, Haze 1.4 → 1.1, Offset 0.2 → 0.25. The Color and Decay tints stay.
  - Clouds Cover stays 0.55.
  - `Services/DayNight.luau` dusk and night atmosphere numbers scale by the same ratios: dusk density 0.36 → 0.31, haze 2.2 → 1.7; night 0.26 → 0.22, haze 0.8 → 0.63.
- **Water** (WaterColor 22,112,132, Reflectance 0.7, Transparency 0.45, WaveSize 0.12, WaveSpeed 8) stays. As built: Transparency 0.3, so the deep straits read dark over the Mud bed.
- Re-read `WorldHub.luau` before every edit, and never revert anyone else's change.

---

## 8. Module layout and APIs

### 8.1 Shared (exist now; `src/shared`)

```lua
-- Config/Island.luau (pure data; owner: roads)
Island.VERSION = 2; Island.NAME = "Emberfrost Island"; Island.SEED = 7341
Island.WATER_Y = -3; SEA_HALF = 8192; MAP_HALF = 7400; MAP_FLOOR = -60; FLIGHT_HALF = 7000
Island.FLIGHT_CEILING = 1200; BEDROCK_Y = -64; VOXEL = 4
Island.Hub, Gates, MIDDLE_PLOTS, Footbridges, Land, WaterCuts, Coast, Peaks, Ridges, Erosion, Tables,
Island.Volcano, Mesa, Islets, Materials, Pads, RoadClasses, FastCrest, HairpinCore, TeeCurve, RoadBuild,
Island.Walls, Stacks, Roads, BridgeDeck, Bridges, Regions, POIs, Pier, CausewayLamps, LavaLights,
Island.KestrelArch, PadLayouts, Turbines, Streaming, Budget
export type Peak, Ridge, TableLand, Islet, Region, Pad, RoadEnd, RoadPoint, RoadDesign, RoadClass, Stack,
    BridgeDeck, SuspensionBridge, POI, PadRect

-- Config/IslandRoads.luau (generated by tools/island_fit.luau; owner: roads)
IslandRoads.VERSION: number
IslandRoads.Roads: { { id: string, name: string, class: string, kind: string, plan: { { number } },
    profile: { { number } },  -- {s, y} or {s, y, R}
    structures: { { any } }, hairpins: { { number } }, from: any, to: any } }
IslandRoads.Faces: { { stack: string, ox: number, oz: number, ux: number, uz: number, vx: number, vz: number,
    u0: number, u1: number, W: number, y0: number, y1: number, margin: number, blend: number } }
IslandRoads.Junctions: { { [string]: any } }  -- pad ends and tees {road, s, side, branch, at, x, z, y}

-- Island/IslandShape.luau (owner: terrain)
IslandShape.Zone: { [string]: number }  -- Land 0, Hub 1, Road 2, Verge 3, Trail 4, Volcano 5, Crater 6, Lava 7,
    -- MesaTop 8, MesaCliff 9, Headland 10, Plaza 11, Sea 12, Harbour 13, Lagoon 14, Gorge 15, Cut 16,
    -- Fill 17, Islet 18, Bridge 19, Wall 20
IslandShape.PAD_UNDER = 1.5; VERGE_UNDER = 0.7; CUT_REACH = 180; CONE_REACH = 205; FILL_SLOPE = 0.5
IslandShape.END_WALL_X = 1516.5
IslandShape.init(yield: (() -> ())?): ()
IslandShape.ready(): boolean
IslandShape.outline(): { { number } }
IslandShape.landSD(x: number, z: number): number
IslandShape.natural(x: number, z: number): (number, number, number)              -- h, zone, landSD
IslandShape.sample(x: number, z: number, pieces: { number }?): (number, number, number)
IslandShape.height(x: number, z: number): number
IslandShape.wallAt(path: any, s: number, side: number): (boolean, number, number, number) -- needed, top, foot, step
IslandShape.boxBed(ax: number, az: number, nat: number): number
IslandShape.plazaTop(x: number, z: number): number?
IslandShape.vergeDepth(e: number): number
IslandShape.cutRise(e: number): number
IslandShape.fillDrop(e: number): number
IslandShape.isWater(x: number, z: number): boolean                               -- never in the hub
IslandShape.lavaAt(x: number, y: number, z: number): boolean                     -- r < rimR * lakeFrac (221), y < 463
IslandShape.inHub(x: number, z: number): boolean
IslandShape.material(zone: number, h: number, slope: number, x: number, z: number, d: number): string
IslandShape.regionAt(x: number, z: number): Island.Region
IslandShape.gateBay(g: number, b: number): (number, number, number, number)       -- x, y, z, headingDeg
IslandShape.gateForPlot(plotIndex: number): number?

-- Island/RoadPath.luau (owner: roads)
RoadPath.STEP = 8; RoadPath.HAIRPIN_TAPER = 24
RoadPath.data(): any
RoadPath.make(def: RoadPath.RoadDef): RoadPath.Path
RoadPath.curveLengths(pvS: { number }, pvY: { number }, crestR: number, sagR: number, pvR: { number }?)
    : ({ number }, { number }, { number })                                        -- lengths, needs, radii
RoadPath.all(): { RoadPath.Path }
RoadPath.get(id: string): RoadPath.Path?
RoadPath.eval(path: Path, s: number): (number, number, number, number, number, number, number) -- x, y, z, tx, tz, grade, curvature
RoadPath.planAt(path: Path, s: number): (number, number, number, number, number)               -- x, z, tx, tz, curvature
RoadPath.heightAt(path: Path, s: number): (number, number)                                     -- centreline y, grade
RoadPath.surfaceY(path: Path, s: number, q: number): number                                   -- top at lateral q (left +), warps included
RoadPath.warpSlope(path: Path, s: number): number                                             -- dy/dq from tee warps
RoadPath.halfAt(path: Path, s: number): number                                                -- kerb edge to centre
RoadPath.flares(): { RoadPath.Flare }
RoadPath.flareWidth(r: number, a: number): number
RoadPath.structureAt(path: Path, s: number): RoadPath.Structure?
RoadPath.sideAt(path: Path, s: number, x: number, z: number): number                           -- +1 left, -1 right
RoadPath.piecesIn(x0: number, z0: number, x1: number, z1: number, margin: number): { number }
RoadPath.piecesNear(x: number, z: number, radius: number): { number }
RoadPath.pieceNearest(id: number, x: number, z: number)
    : (Path?, number, number, number, Structure?, number, number)  -- path, s, dist, y (surface at clamped q), structure, half, q
RoadPath.nearest(x: number, z: number, maxDist: number): (Path?, number, number, number)       -- path, s, dist, y
export type Structure = { kind: string, s0: number, s1: number, name: string, clearance: number, lift: boolean }
export type Flare = { road: Path, branch: Path, side: number, s: number, dir: number, r: number, x: number, z: number }
export type Path = { id, name, class, kind, width, kerb, verge, design, crestR, sagR, hairpinHalf, length,
    elements, vertexS, pvS, pvY, pvL, pvR, structures, warps, hairpins, n, xs, zs, ys, ss }
```

### 8.2 Server (new; `src/server/Island/`)

```lua
-- Island/Terrain.luau (terrain)
Terrain.CHUNK: number                                        -- 128
Terrain.checksum(): string                                   -- 64 sample() heights (see section 7.2)
Terrain.isBaked(): boolean                                   -- IslandVersion, IslandRoadsVersion, IslandChecksum all match
Terrain.clear(): ()                                          -- workspace.Terrain:Clear()
Terrain.ensureSea(): boolean                                 -- open-sea water + bed if not baked; true if written
Terrain.chunks(): { Vector2 }                                -- land chunk origins: inside +-2048 first, then hub-outward
Terrain.writeChunk(origin: Vector2, sliceMs: number?): ()    -- yields between rows when sliceMs is given
Terrain.generate(sliceMs: number, onProgress: ((done: number, total: number) -> ())?): () -- clears first; yields
Terrain.stamp(): ()                                          -- bake only: the three attributes

-- Island/Roads.luau (roads)
Roads.build(parent: Instance, sliceMs: number): Model        -- "Roads": paved roads, pads, plazas, quay and end walls,
                                                             --   crib walls, footbridges, viaducts, causeways, rails,
                                                             --   CarBarriers, flares, signs, plaques, lamps

-- Island/Bridges.luau (bridges)
Bridges.build(parent: Instance, silhouettes: Instance, sliceMs: number): Model -- "Bridges": both bridge roads and
                                                             --   bridges, the Kestrel arch; silhouettes into `silhouettes`

-- Island/Landmarks.luau (landmarks)
Landmarks.build(parent: Instance, silhouettes: Instance, sliceMs: number): Model -- "Landmarks": POIs, plume, lava lights,
                                                             --   wind farm, lighthouse, pier, dressing; mountain silhouettes

-- Island/IslandBuild.luau (gameplay-server)
IslandBuild.start(): ()                                      -- non-blocking (section 7.4)
IslandBuild.ready(): boolean
IslandBuild.whenReady(): ()                                  -- yields until IslandReady
IslandBuild.progress(): number                               -- 0..1
```

### 8.3 Existing services (gameplay-server edits)

```lua
-- Services/VehicleService.luau
export type Mode = "Plot" | "Race" | "Roam"
VehicleService.spawnRoam(player: Player, vehicleId: any): (boolean, string?)   -- Remote "RoamVehicle"
VehicleService.endRoam(player: Player): ()                                       -- despawn the Roam car (GoToPlot)
VehicleService.roamCar(player: Player): Model?
-- guard Roam branch (section 6.4), flight box and terrain-aware clampedWorld (section 6.5),
-- exit prompt (E) for Roam cars, season removal, flightRemote allows Roam
-- Net.luau: RemoteFunction "RoamVehicle" -- (vehicleId: string) -> (ok: boolean, msg: string?)
```

### 8.4 Client (gameplay-client)

```lua
-- UI/Roam.luau (new): Roam.init(): ()   registers ROAM on TopBar, the picker, progress text (UI/Kit look)
-- Controllers/IslandFX.luau (new): IslandFX.init(): ()
--   IslandShape.init(yield) in a task; region strip (4 Hz); rotors (IslandRotor, Rpm);
--   lighthouse beam (IslandBeam); lava glow flicker (IslandLava); silhouette hide (IslandSilhouette, 800)
-- Controllers/DriveController.luau: resetTarget() Roam branch; line 670 flight ceiling for Roam;
--   safety net (Roam, 10 Hz); hill-hold (section 6.7)
```

**Tags and attributes between builders:**

| Name | Kind | Set by | Meaning |
|---|---|---|---|
| `IslandRotor` | tag, with attribute `Rpm` | landmarks | a rotor the client spins |
| `IslandBeam` | tag | landmarks | the lighthouse lamp the client rotates |
| `IslandSilhouette` | tag | landmarks, bridges | a part the client hides near the camera |
| `IslandLava` | tag | landmarks | a lava glow PointLight the client flickers |
| `CarBarrier` | **CollisionGroup** (Part named `"Collider"`, Transparency 1, CanQuery false, CanCollide true, anchored) | roads, bridges, landmarks | an invisible vehicle collider; characters pass through |
| `NightLight`, `NightNeon` | tags (existing DayNight) | roads, bridges, landmarks | lamps and Neon lit at night |
| `IslandReady`, `IslandProgress` | workspace attributes | gameplay-server | island build state |
| `IslandVersion`, `IslandRoadsVersion`, `IslandChecksum` | Terrain attributes | terrain | the bake stamp |

---

## 9. Ownership (every file has exactly one owner)

**terrain**
- `src/shared/Island/IslandShape.luau`: height, zone and material. Tune only with the check passing; any change that moves the ground bumps `Island.VERSION` (through roads).
- `src/server/Island/Terrain.luau` (new): the generator, sea, clear, checksum and stamp.
- `tools/dev/bake_island.luau` (new): the Edit-mode bake. Also sets the streaming properties.
- `src/server/Build/WorldHub.luau`: **only** the `sea()` and `lighting()` sections.
- `src/server/Services/DayNight.luau`: **only** the dusk and night Atmosphere numbers (§7.5).

**roads**
- `src/shared/Config/Island.luau`: only roads edits it. Other builders send requests. Any change bumps `VERSION`, refits and passes the check.
- `src/shared/Config/IslandRoads.luau` (generated).
- `src/shared/Island/RoadPath.luau`.
- `tools/island_fit.luau`, `tools/check_island.luau`, `tools/dump_island.luau`.
- `src/server/Island/Roads.luau` (new). It builds:
  - every paved road;
  - pads (outside landmarks rectangles) and gate plazas, with their quay walls, end walls and quay rails;
  - crib walls, footbridges, viaducts, the Glasswater and lava causeways and the causeway lamps;
  - rails and CarBarriers, flares, markings;
  - direction, place and region signs, viaduct and causeway plaques, lamps.

**bridges**
- `src/server/Island/Bridges.luau` (new). It builds:
  - the Windward and Emberline bridge roads end to end, and both suspension bridges;
  - the Kestrel Gorge Arch with its deck;
  - their plaques, lamps and beacons, and the bridge silhouettes.

**landmarks**
- `src/server/Island/Landmarks.luau` (new). It builds:
  - every `Island.POIs` entry and the landmarks rectangles of `Island.PadLayouts`;
  - the pier, the plume vent, the lava lights, the wind farm and the lighthouse;
  - dressing and the mountain silhouettes.

**gameplay-server**
- `src/server/Island/IslandBuild.luau` (new).
- `src/server/Main.server.luau`: the `IslandBuild.start` call.
- `src/server/Services/VehicleService.luau`: Roam mode, spawnRoam, endRoam, the guard, flight and clamp.
- `src/shared/Net/Net.luau`: `RoamVehicle`.
- `src/server/Services/Lobby.luau`: GoToPlot calls `endRoam`.
- `default.project.json`: the Workspace streaming properties.

**gameplay-client**
- `src/client/UI/Roam.luau` (new).
- `src/client/Controllers/IslandFX.luau` (new).
- `src/client/Controllers/DriveController.luau`: the Roam reset, the flight ceiling, the safety net and hill-hold.
- `src/client/Main.client.luau`: the two new LATER entries, after TopBar and WorldFX.

**Nobody touches:**
- `src/server/Build/Circuit.luau`, `src/server/Build/Decor.luau`, `src/shared/Config/Circuit.luau`;
- `Trackside.luau` and every other file in `src/server/Build` (apart from the WorldHub sections above);
- `src/shared/Vehicle/*` (hill-hold uses the existing `hold` input);
- README.md, DESIGN.md, `docs/` (the doc notes are in §12);
- `tools/bundle.py`.

---

## 10. Budgets

All are set in `Island.Budget` and modelled or measured by `check_island`.

| Budget | Limit | Planned or measured |
|---|---|---|
| Parts, island total | 75,000 | 62,455 = roads 46,089 (surfaces, rails and viaducts 42,899; crib walls 1,517; pads 221; plazas 512; footbridges 400; flares 120; signs 420) + bridges and arch 5,066 + landmarks 1,400 + dressing 9,000 + silhouettes 900 |
| Parts in any 1,024-stud circle | 14,000 | worst 7,887 road, wall and bridge parts at (-2,672, 2,960) (the Crown and Ladder stacks) + 1,500 dressing + 600 landmarks = 9,987 |
| Gate circles | | island about 3,000 (996 road and wall parts + about 260 plaza + dressing), on top of what a hub client already holds (World about 10,400, of which the circuit is 8,972 parts and 472 SurfaceGuis, plus the nearest plots) |
| Persistent parts | 900 | about 705 (terrain silhouettes 624, bridges 80, plume vent 1) |
| SurfaceGuis | 140 total, 30 per circle | about 111: tee signs 42, pad names 7, gates 2, plaques 22, region signs about 30, POI boards 8 |
| Lights (Shadows off) | 170 total, 40 per circle | about 110: bridge beacons 8, bridge deck lamps 54 (one Light per 200 per side, Neon heads elsewhere), gate plazas 16, pads 12, causeway 8, lava 6, lighthouse 2, lookouts 2, pier 2 |
| Dressing | 9,000, 1,500 per circle | |
| Terrain | 4-stud columns | 80.3 M stud² of land; about 245 M solid voxels; open-sea water to ±8,192 by `FillBlock` |
| Generation | 180 s server CPU (fallback); 8 ms slices; ±2,048 within 20 s of CPU | 53 s of heights here (about 105 s on a server) + 20 to 40 s of writes; about 4.5 to 5 min of wall time; the bake 4 to 5 min |
| Parts build | ready within about 10 s of start | about 1 s of CPU in 8 ms slices |
| Client memory, island share | 160 MB | terrain inside 1,024 (3.3 M stud²) 10 to 20 MB + up to 14,000 parts about 25 MB + silhouettes about 1 MB + IslandShape grids and RoadPath data about 4 MB: about 50 MB |
| Server memory | | whole terrain 250 to 450 MB + 62,000 parts |
| Place file | | about 20 to 25 MB with baked terrain |
| Height function speed | island average ≤ 10 µs per column on the CLI; worst row ≤ 4 ms | 7.5 µs; worst row 1.12 ms |

**Phones.**
- A phone at the target radius holds at most about 10,000 island parts, about 30 SurfaceGuis and 40 lights, 10 to 20 MB of terrain, and about 700 Persistent silhouette parts.
- `IslandShape.init` takes about 1 s interpreted on a desktop and 2 to 4 s on a phone, spread over frames by the yield, so nothing freezes.

---

## 11. Verification each builder owes

- **roads:**
  - `luau --codegen tools/check_island.luau` passes after any data change, and selene is clean;
  - screenshot review of every pad, tee (flares), hairpin, crib wall, viaduct end, gate plaza (quay, end walls, rails, bays) and footbridge from 4 angles: no z-fighting (`tools/dev/zscan2.luau`), no gaps, nothing floating.
- **terrain:**
  - in Edit, compare a 2 × 2 km block of written terrain against `IslandShape.sample` (ReadVoxels, surface within ±0.5);
  - the hub stays Air;
  - the bed at the hub walls and harbour quays is -14;
  - no terrain above any road slab;
  - `isBaked` is false after any `IslandShape` change.
- **bridges and landmarks:** the same 4-angle review with `zscan2` clean. bridges reviews the legs against the deck, struts, piers, anchorage portals and walkway bump-outs.
- **gameplay:**
  - drive every road once in each class (bike, kart, F4, GP-1), including the fast crests at full speed and hill-hold on a 10 % leg;
  - ROAM from both gates and with all bays taken;
  - the water, lava and hub resets;
  - a Roam flight from the summit pad;
  - streaming on a phone emulator at the target radius, and the chase camera on steep downhill legs;
  - never while the owner is playing.

---

## 12. Doc notes (for whoever updates README and DESIGN; not edited here)

- **DESIGN, World:**
  - the central complex sits in Paddock Bay at the centre of Emberfrost Island;
  - roads and classes (fast crests, hairpins, crib walls);
  - bridges and regions;
  - the free-roam mode, its resets (water at -1 over water, the hub box, lava, nearest road) and all bays busy;
  - the Roam flight box and ceiling;
  - hill-hold;
  - the streaming settings;
  - the terrain bake and its three-attribute stamp;
  - the locked driving decision: all roads are part-built and the terrain is a bed only;
  - the lighting change.
- **README:**
  - the ROAM button and the gates;
  - how to bake the island (`tools/dev/bake_island.luau` in Edit, then save; about 4 to 5 min);
  - "delete `workspace.Island` before Play";
  - the island tools (`island_fit`, `check_island`, `dump_island`);
  - boot time with and without a bake (0 s against about 5 min before ROAM opens).
- **STATUS:** island architecture revision 2 done; six builders next.
- **Stale comment:** `src/server/Build/Trackside.luau` around line 994 to 1015 says "world z 592..594". The quay is at 932..934 now. No builder owns Trackside, so leave it to the docs pass.

---

## 13. Studio check plan (after the offline build)

Written after the integration and fix passes, with the numbers of the final offline build. Nothing below has been run yet.

0. **Before you start.** The owner must say Studio is free: never move their character or run drive tests while they play. Screenshots need the Mac screen unlocked (a locked screen gives no render). Open `build/PaddockTycoon.rbxlx` with File > Open from File and get the Studio id from `list_roblox_studios`. `HttpService.HttpEnabled` and `Workspace.StreamingEnabled` must be true.
1. **Sync.** Serve the repo (`python3 -m http.server 34999 --bind 127.0.0.1 --directory ~/Documents/paddock-tycoon`), run `python3 tools/bundle.py`, then in Edit: `local H=game:GetService('HttpService'); H.HttpEnabled=true; loadstring(H:GetAsync('http://127.0.0.1:34999/tools/sync.luau'))(); return _G.sync()`. Confirm that `ReplicatedStorage.Shared.Island.FarView`, the client Controllers `IslandFar` and `IslandFX`, and `ServerScriptService.Server.Island` (IslandBuild, Roads, Bridges, Landmarks, Terrain) exist.
2. **Bake in Edit.** `loadstring(H:GetAsync('http://127.0.0.1:34999/tools/dev/bake_island.luau'))(); return _G.islandBake.start()`. Poll `return _G.islandBake.status()` about every 30 s until it says done: about 4 to 5 minutes and about 10,200 chunks. Then `return _G.islandBake.verify()`: every line must pass and `isBaked` must be true. `workspace.Terrain:GetAttribute('IslandChecksum')` must be set, and Workspace must read StreamingTargetRadius 1024, StreamingMinRadius 256, Opportunistic.
3. **Save.** Delete `workspace.World` and `workspace.Island` in Edit if they exist, then `save_place`. From the repo root, `grep -c IslandChecksum build/PaddockTycoon.rbxlx` must be 1 or more.
4. **Play.** The server output must show `[IslandBuild] parts in ~11 s, far view in ~2 s, terrain baked, Roads 57,845 parts 36 lights 123 signs, Bridges 5,600 parts 62 lights 6 signs, Landmarks 9,747 parts 12 lights 8 signs, Silhouettes 857 parts`, then "island ready". It must not show the "not baked" warning. Server: `IslandReady` true, `IslandError` nil, `ReplicatedStorage.IslandFar` a StringValue with 27,617 characters. Client: `workspace.IslandFarView` with about 4,800 FarLand, 2 FarHub and 64 to 190 FarSea children.
5. **Camera for screenshots.** Streaming follows the character, so before each shot, on the server: `local p=game.Players:GetPlayers()[1]; p.Character.HumanoidRootPart.Anchored=true; p.Character:PivotTo(CFrame.new(tx,ty+6,tz)); p:RequestStreamAroundAsync(Vector3.new(cx,cy,cz))`, then wait 3 s. On the client: `local RS=game:GetService('RunService'); local cam=workspace.CurrentCamera; RS:UnbindFromRenderStep('Shot'); cam.CameraType=Enum.CameraType.Scriptable; RS:BindToRenderStep('Shot', Enum.RenderPriority.Last.Value+50, function() cam.CFrame=CFrame.lookAt(Vector3.new(cx,cy,cz), Vector3.new(tx,ty,tz)) end)`, then `screen_capture`. Afterwards unbind, set CameraType to Custom and unanchor. Set the time with the admin `/time day`, `/time night` (also dusk and dawn).
6. **Regions by day** (camera, then look-at point). Windward Strait (420,127,3700) to (0,9,3700). Emberline Narrows (420,127,-2100) to (0,9,-2100). Ember Basin (420,127,-3000) to (0,9,-3000). Frostcrown Highlands (-2890,851,2936) to (-3100,733,3300). Palehorn Wilds (-5164,624,2010) to (-4800,506,1800). Harebell Vale (-2997,168,497) to (-2700,50,200). Harebell Pass (-4160,410,364) to (-3950,292,0). Driftwood Cove (-5559,144,-494) to (-5450,26,-900). Cinder Lands (-4120,159,-3000) to (-3700,38,-3000). Mount Emberhold (-400,598,-4230) to (-400,480,-4650). Lava Coast (-697,159,-6197) to (-400,41,-5900). The Anvil (3610,530,1414) to (3400,412,1050). Stormhorn Ridge (3280,567,3500) to (3700,449,3500). Northwind Coast (3497,143,4997) to (3200,25,4700). Kestrel Downs (5520,127,2050) to (5100,9,2050). Brightwater Flats (3136,172,-290) to (3500,54,-500). Saltback Hills (4597,272,-2297) to (4300,154,-2000). Sunrise Hill (2670,319,-3800) to (2250,201,-3800). Glasswater Lagoon (3770,134,-4350) to (3350,16,-4350). Beacon Point (4947,134,-3403) to (4650,16,-3700). Sentinel Coast (-5709,142,3006) to (-5600,24,2600).
7. **Bridges and the seam,** by day and again at night. Windward mid-span (0,170,2850) to (0,140,3500). Windward west tower (-1350,112,3400) to (-1000,220,3500). Emberline mid-span (0,140,-1750) to (0,110,-2350). Emberline east tower (1050,100,-2250) to (700,170,-2350). Kestrel Gorge Arch (5640,40,2047) to (5330,22,2047). Seam west channel (-1185,70,-980) to (-1185,4,0). Seam east channel (1185,70,980) to (1185,4,0). Seam north shore (0,140,1700) to (0,6,940). West Gate plaza (-1130,65,0) to (-1430,17,0). East Gate plaza (1430,65,300) to (1430,17,0).
8. **Pads and points of interest.** Windward West Plaza (-1480,168,3500) to (-1780,100,3500). Emberline West Plaza (-1000,158,-2350) to (-1300,90,-2350). Frostcrown Summit (-2818,904,3052) to (-3118,836,3052). Anvil Brink (2930,476,1088) to (2640,408,1010). Lava causeway (-400,548,-4350) to (-400,480,-4650). Glasswater Causeway (3764,74,-4337) to (3444,16,-4337). Driftwood Pier (-5926,59,-822) to (-5636,11,-900). Beacon Lighthouse (5000,80,-3720) to (4700,12,-3720). Wind farm (3847,518,1347) to (3600,410,1100). Review each from all angles for z-fighting, gaps, floating and clipping. **Skirt wedges:** from 8 studs away at a low angle, look for flicker at the five that lie close to the ground: frostcrown_79 (-3126,621,2694), crater_117 (-661,323,-5297), harebell_43 (-3378,156,-92), crater_138 (-661,206,-5477) and ladder_96 (x -2485, z 3840). Check for a gap where the 3 wedges were left out as buried: crater_5 (x -159, z -3553), crater_64 (x -159, z -4093) and crater_128 (-140,266,-5387). Also look at the places the road seam check flagged (STATUS lists them).
9. **Night.** After `/time night`, stand by the Harebell Pass hairpins (-3950,292,0) and the Crater Road switchbacks (-400,300,-5300). The centre-line dashes and chevron bars should glow and the bridge lamps be on. A Roam car you drive should show headlights (for cars within 350 studs, at most 4). `/time day` turns them off and the dashes go back to plain white.
10. **Far view.** Stand on the Frostcrown Summit pad (-3118,830,3052), camera (-2950,900,2980) looking at (1000,0,-2000). Past about 1 km you should see FarLand wedges in terrain colours, the FarHub slab and the FarSea, with no void and no mountain silhouettes over nothing. Fly an Aero-Formula to (-1500,1100,-1500) and look at (0,0,-4650): the volcano and coast should show as the far mesh where the terrain has streamed out. For a phone radius, set Workspace.StreamingTargetRadius to 256 in Edit, play, repeat, then **restore 1024 before any save**. Read the client part count and frame time at the summit (MicroProfiler or Stats).
11. **Z-fighting scan** on the server in Play: `_G.zsRoot = workspace.Island; _G.zsCap = 4000; loadstring(H:GetAsync('http://127.0.0.1:34999/tools/dev/zscan2.luau'))()` (needs HttpEnabled in the Play server). Expect 0 pairs that differ in colour or material, or list them.
12. **Drive test** with a Roam car. ROAM from plot 1 to the West Gate plaza (-1430,17,0). Harebell Pass Road west across Harebell Vale, up the Harebell Pass hairpins (-3950,292,0), down to Driftwood Cove (-5450,26,-900), south on the Coast Road through Cinder Lands to the Lava Coast (-400,41,-5900). Climb the Crater Road switchbacks to the lava causeway (-400,480,-4650) and go down the north side to Ember Basin. Cross the Emberline Bridge from (-1300,90,-2350) to (1300,90,-2350), then Sunrise Hill (2250,201,-3800), the Glasswater Causeway (3444,16,-4337) and Beacon Point. North on the Coast Road to the Brightwater straight (2300,0), up the Anvil switchbacks to Anvil Brink (2640,398,1010), back to the Coast Road over the Kestrel Gorge Arch (5330,22,2047), along the Northwind Coast to the Windward East Plaza (1780,100,3500). Cross the Windward Bridge to the west plaza (-1780,100,3500), climb the Frostcrown switchbacks to the summit (-3118,826,3052), come down through Harebell to the West Gate and press PADDOCK. Watch for launches at joins, crests and bridge ends, traps, guard rails holding on hairpins, hill-hold on a 10 % leg, and water and lava resets landing on a road. Test the water reset with a car that floats (the margin is tight, see STATUS).
13. **Aero-Formula handover.** From your own plot, take off and fly west past x -1,328 at about 300 high. Expect "Free roam! Fly anywhere on the island. PADDOCK takes you home", Mode "Roam", and a ceiling of 1,200 (climb to about 1,100). Fly back over the paddocks above 420: you are put back just outside the hub box with "Come in under 420 to fly over the paddocks". Come in under 420: the car becomes a Plot car again and can land on your plot. Repeat entered in a race (`/race GrandPrix 0`): crossing out is refused with the Grand Prix reason.
