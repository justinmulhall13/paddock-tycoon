# Emberfrost Island: build spec (VERSION 6)

The open world round the central complex, as built. This file matches the code at `Island.VERSION`
and `IslandRoads.VERSION` 6: where it and the code disagree, the code is right and this file is out
of date. The player-facing rules are in the "Emberfrost Island" section of `DESIGN.md`; this file is
the build reference behind them (every number, every module and every check).

VERSION 6 replaced the first build's eight switchback stacks (52 hairpins) with six hand-designed
mountain roads that wind round the mountains (8 hairpins), on master's VERSION 5 ground (the
landforms join the land with no scarps, the lagoon bed shelves, the lava lake is wider, Saltback
has spurs, and the materials have region character). Versions 4 and 5 were baked and checked in
Studio (`docs/STATUS.md`); VERSION 6 has been built and checked offline only, and has not been
baked, seen or driven in Studio yet.

| What | Where |
|---|---|
| Authored data: outline, mountains, pads, road designs and control points, faces, bridges, regions, points of interest, pad layouts, budgets | `src/shared/Config/Island.luau` |
| Fitted roads: plans, profiles with their own crest radii, structures, hairpins, faces, junctions. Generated, never edited by hand | `src/shared/Config/IslandRoads.luau` |
| Height, zone and material function | `src/shared/Island/IslandShape.luau` |
| Road centrelines, surfaces and queries | `src/shared/Island/RoadPath.luau` |
| The far-view mesh | `src/shared/Island/FarView.luau` |
| Builders and the boot task | `src/server/Island/` (`IslandBuild`, `Terrain`, `Roads`, `Bridges`, `Landmarks`) |
| Fitter (writes IslandRoads) | `tools/island_fit.luau` |
| Acceptance check | `tools/check_island.luau` |
| Offline part build and measurement | `tools/measure_island.luau` (bundled by `tools/lib/islandbundle.py`), calibration `tools/lib/island_cal.luau` |
| Dumps for previews | `tools/dump_island.luau` |
| Map and road profiles | `docs/research/island/previews/` (rendered from the first build, with the switchback stacks; not re-rendered since) |

To refit and verify, from the repo root:

```
luau --codegen tools/island_fit.luau > src/shared/Config/IslandRoads.luau   # -a report prints the fit report instead
luau --codegen tools/check_island.luau                                      # must print "island check passed"
python3 tools/lib/islandbundle.py tools/measure_island.luau && luau --codegen build/measure_island.luau
luau --codegen tools/dump_island.luau -a grid final 16 | meta | roads          # preview inputs
```

Bump `Island.VERSION` before any change that moves the ground or the roads; the fitter copies it
into `IslandRoads.VERSION` and the check fails when they differ. A change to `Island.Faces` needs a
second fit, because the fitter measures fill over the faces as last generated.

Coordinates are studs, with x east, z north and y up. Headings are degrees, with 0 = +x and 90 = +z.
The central complex is untouched at Y = 0.

---

## 1. The island

### 1.1 Size, outline and sea

- **Outline.** `Island.Land` is a 78-point clockwise polygon, Chaikin-smoothed 3 times, then given
  ±60 of coast noise (fbm, scale 900). The noise is pinned to zero within 400 to 700 of the bridge
  headlands and the Driftwood pad, and within 900 of the hub water box.
- **Extent.** Main island x -5,800..5,750, z -6,100..5,100. Islets reach x ±6,760 and z -6,870.
- **Land.** 80.3 M stud² above the water.

| Height band | Area (M stud²) |
|---|---|
| 0–50 | 38.4 |
| 50–200 | 23.7 |
| 200–400 | 12.7 |
| 400–600 | 4.3 |
| 600–986 | 1.3 |

- **Sea.** Water surface `WATER_Y` -3; water fills |x|, |z| ≤ `SEA_HALF` 8,192. The bed is -3 at the
  shore, -24 within 220 and -46 by 1,400 out, flat beyond. `MAP_FLOOR` is -60.
- **Islets:** Gull Rock (in the bay, 34 high), Sentinel Stack (150), Little Sentinel (95), Petrel
  Isle (120), Cinder Skerry (70), Northwind Rock (80).
- **Water cuts.** **Kestrel Gorge**, a sheer-walled inlet (28-wide walls, bed -9..-27), crossed by
  the Kestrel Gorge Arch. **Glasswater Lagoon**, shallow (bed -9), crossed by the Glasswater
  Causeway at y 6.

### 1.2 Regions

22 named regions (`Island.Regions`, `IslandShape.regionAt(x, z)`). The nearest seed wins, with
distance divided by the region's scale. "Open Sea" is returned more than 400 off the coast and more
than 1,500 (scaled) from every seed.

- **Bay waters:** Paddock Bay, Windward Strait, Emberline Narrows, Ember Basin.
- **West:** Frostcrown Highlands, Palehorn Wilds, Harebell Vale, Harebell Pass, Driftwood Cove,
  Sentinel Coast, Cinder Lands.
- **South:** Mount Emberhold, Lava Coast.
- **East:** The Anvil, Stormhorn Ridge, Northwind Coast, Kestrel Downs, Brightwater Flats, Saltback
  Hills, Sunrise Hill, Glasswater Lagoon, Beacon Point.

### 1.3 Mountains and landforms

**Peaks** (`Island.Peaks`) follow h·(1 - d/r)^p; the two tallest fields merge by a smooth max (k 40
to 60). Measured summits:

| Peak | Summit | Peak | Summit |
|---|---|---|---|
| Frostcrown | 986 | Stormhorn | 728 |
| Palehorn | 767 | Cairn Ridge | 515 |
| Glimmer Peak | 562 | Gale Point | 415 |
| Hollow Top | 399 | Saltback | 359 |
| Larch Knoll | 316 | Harrier Bluff | 302 |
| Sunrise Hill | 192 | Kestrel Downs | 189 |
| Ash Cone | 167 | Smoke Cone | 117 |

**Ridges** (`Island.Ridges`): eight spines of {x, z, h} with flank exponents link the peaks into
massifs: Frostcrown to Palehorn, Frostcrown to Glimmer Peak, the Frostcrown South Ridge down to
Harebell Pass, Harebell Pass to Cairn Ridge, Palehorn South, the Windward Spur, Stormhorn to Gale
Point, and Stormhorn South-East.

**Erosion** (`Island.Erosion`): ridged noise (scale 1,100, 5 octaves, depth 0.35) carves gullies
below 1,000.

**Table lands** (`Island.Tables`): the four bridge headlands (the Windward pair at 88, the Emberline
pair at 77) and Harebell Hollow (top 120, a 200 limestone cliff).

**Mount Emberhold** (`Island.Volcano`): centre (-400, -4,650), rim 560 at radius 340, base radius
1,450, 13 gullies, crater floor 462 and a CrackedLava lake at 458 filling the inner 221 (`lakeFrac`
0.65: flat to about 187, shelving up to the floor over the last 34), with ten soft Neon pools. Notches:
north at 478, the south breach at 474. The Crater Road crosses the lake level at 470 for
|z + 4,650| ≤ 210 on a basalt embankment. The plume vent is at (-490, -4,610).

**The Anvil** (`Island.Mesa`): centre (3,400, 1,050), semi-axes 900 × 620, rotated -10°. Top 400
with a slight dish, sandstone cliffs 130 tall, a 170 apron.

### 1.4 The seam with the central complex (hard rule: nothing there changes)

**Air.** Column centres with |x| < 1,040 and |z| < 932 (`Island.Hub.airX/airZ`, the quay walls'
inner faces, both on voxel faces) are Air (`IslandShape.inHub`, zone Hub). Terrain is never written
there; `Terrain:Clear()` removes the old WorldHub sea. The quay walls, lawn, plots, buy pads, tracks
and circuit are not touched.

**Harbour bed** (`IslandShape.boxBed`):
- exactly -14 within 14 of the hub quay faces (|x| 1,042 or |z| 934, rounded at the corners): a
  floor and a ceiling, so the hub quay walls (bottom -15) and every plot's Harbour quay (|z|
  934..944, bottom -15) sink 1 into sand;
- the first column outside the Air (centre 1,042 or 934) gets water from -3 down to -14 and sand
  under it, half inside the wall part, so no air slot opens at the quay face;
- from 14 out it falls to -24 by 74 out (smoothstep), then blends over 120 to the natural bed where
  that is deeper. The yachts (bottoms -5.34) and fireworks are unaffected.

**Water box** (|x| < 1,328, |z| < 1,300): the ground is clamped to the harbour bed, fading out over
the last 60 studs inside the box's open edges (|z| = 1,300, and |x| = 1,328 beyond the plaza end
walls, measured to the corner at (1,328, 568)). No step in the bed is steeper than 2 per 4 studs
(measured 1.98).

**Gate plazas** (`Island.Gates`: West Gate and East Gate).
- **Deck.** Part-built at |x| 1,328..1,522, |z| ≤ 560. Top 5.0 at the quay edge and 8.0 at the
  Bayshore edge (a 1.55 % cross-fall). A 3-thick slab of 64 × 64 Concrete tiles (150, 150, 156) with
  a darker 2-wide border. Terrain sits 1.5 under the deck top.
- **Quay wall.** Slate, 8 thick, at |x| 1,328..1,336, from the deck top down to -26.
- **End walls.** At |z| 560..568, from |x| 1,328 to `IslandShape.END_WALL_X` 1,516.5 (where the
  Bayshore's kerb and skirt begin), same top and bottom. Terrain columns inside a wall take the
  ground in front of it, capped at deck - 1.5, so every step renders inside a wall.
- **Beyond the end walls** a 6-stud shelf with its cap at deck - 0.7, then a cut cone; the ground
  never rises over the end-wall top (checked: at least 0.3 under the deck).
- **Quay rail.** A steel guard rail on the wall top along the whole quay edge and both end walls,
  posts every 16 with a beam and a CarBarrier behind it (1.6 × 5), and on the rail's line an
  invisible FootBarrier wall (1 thick, deck - 0.5 to deck + 10) that stops walkers, who pass the
  CarBarrier (checked by tools/measure_island.luau). It stops only at the two footbridge mouths
  (z 470..486 and -490..-474), each closed to vehicles by 3 Concrete bollards with 3-wide gaps and a
  CarBarrier in each gap, and at the car bridge mouths.
- **Bayshore seam.** The plaza meets the Bayshore's inner surfaced edge at |x| 1,522 in a butt
  joint; the Bayshore's kerb on that side is left out for |z| ≤ 560. The Bayshore is straight at
  |x| 1,540 and level at 8.0 for |z| ≤ 580 (checked within 0.01).
- **Spawn bays.** Eight per gate at |x| 1,470, z ±20, ±60, ±100, ±140, 60 long with a painted
  outline (flush parts 0.05 proud), facing the Bayshore.
- **Gate assignment.** Plots 1 and 4 use West Gate, plots 3 and 6 East Gate; plots 2 and 5
  (`MIDDLE_PLOTS`) take the first free bay, West Gate first.
- **Exits.** The Frostcrown Road leaves the West Gate straight inland at z = 0; the Brightwater Road
  leaves the East Gate.

**Footbridges** (walkers only, `Island.Footbridges`): four spans at (sign, z) = (-1, 478), (-1, -482),
(1, 478), (1, -482).

| Element | Spec |
|---|---|
| Length and ramp | From x ±1,042 (butt joint to the hub quay cap, deck 0.0) to ±1,328 (butt joint to the plaza quay face, deck 5.0): 286 long, a 1.75 % ramp |
| Deck | 16 wide, WoodPlanks 1.2 thick |
| Girders | Two steel girders, 1.6 × 2.4, at dz ±6.4 under the deck |
| Bents | 5 pile bents, 6 spans of 47.67. Each has a 1.6 cap and two Concrete cylinder piles (diameter 2.4) at dz ±6.4, down to the bed - 4 |
| Rails | Glass, 4 tall, 0.03 in from the deck edge |
| Hub mouth | 3 Concrete bollards with 3-wide gaps and a CarBarrier in each gap, 2.5 onto the deck (`mouthInset`), as at the plaza end: the quay strip beside the outer paddocks is open lawn a car can reach |
| Landings | Between the existing quay bollards at z 458/498 and -462/-502; the hub quay itself is not modified |

---

## 2. Height function and material rules

### 2.1 `IslandShape.natural(x, z)`: the land before roads

Returns h, zone and landSD. Layers, in order:
1. **Coast signed distance:** a polygon SDF on a 32-stud grid, capped at 1,600, plus the pinned coast
   noise; the gorge and lagoon have their own 8- and 16-stud grids. Beyond 1,400 out it returns only
   the sea bed and islets.
2. **Sea bed:** -3, then -24 by 220 and -46 by 1,400.
3. **Lowland** (inland of -300): a beach rising 0..9 over 150; hinterland at 30 ± 26 (fbm, scale
   1,400) phased in from 90 to 1,100 inland; cliff coasts (+55 where low-frequency noise is over
   0.15, within 70 of the shore).
4. **Mountains:** peaks and ridges by smooth max, then erosion, faded out at the coast.
5. **Volcano** and **mesa**, each by smooth max (k 40), then the **table lands**.
6. **Shoreline blend** over the last 90.
7. **Gorge** and **lagoon**.
8. **Islets.**

Zones: Land, Sea, Headland, Volcano, Crater, Lava, MesaTop, MesaCliff, Gorge, Lagoon, Islet. Noise is
`math.noise` scaled by 0.78, seeded from `Island.SEED` 7341: deterministic everywhere, the CLI
included.

### 2.2 `IslandShape.sample(x, z, pieces?)`: the final ground

Returns h, zone and landSD. `pieces` is the list of 64-stud road pieces to consider (nil: the ones
near the point); an empty list gives the island with no roads on it, which is the ground the fitter
and the check measure fill from (§3.2). Layers, in order:

1. **Hub Air** (zone Hub), §1.4.
2. `natural()`.
3. **Water box:** `boxBed` (zone Harbour where under -3.5).
4. **Gate plaza** (a deck column returns at once): deck top - 1.5 (zone Plaza); under the quay wall
   min(the bed 2 in front of the quay, top - 1.5); under an end wall min(the ground 2 outside it,
   top - 1.5).
5. **Faces** (`IslandRoads.Faces`, from `Island.Faces`). Inside a face's rectangle plus a 24 margin
   the ground is the face's plane; the blend outside widens with |plane - ground|: max(150,
   1.2·gap), capped at 300.
6. **Plaza-end shelf:** a cut cap at deck - 0.7 for 6 studs beyond each end wall, then
   deck - 0.7 + cutRise(e - 6).
7. **Pads**, honouring rotation: inside, top - 1.5 (zone Plaza); in the 6-stud verge,
   top - vergeDepth(e); beyond, cut and fill cones from top - 0.7.
8. **Roads**, for every 64-stud piece whose box is within `CUT_REACH` + 40 (220). Only the nearest
   station of each piece counts, and only if the point is not past the piece's road end. The road
   surface at each point is `RoadPath.pieceNearest`'s y: the top at the kerb-clamped lateral offset,
   tee warps included.
   - **Lifted structures** (suspension, viaduct, arch) only cut: the ground stays under
     y - clearance (bridges 25, viaducts and the arch 15), opening by 0.8 per stud past half + 20,
     plus 0.01·q² with q the distance past half + 60.
   - **Paved roads:** inside the kerb edge (`RoadPath.halfAt`: width/2 + kerb, widened to the
     hairpin half with 24-stud tapers) the ground is y - 1.5 (zone Road); in the 6-stud verge
     y - vergeDepth(e) (zone Verge); beyond, cones from y - 0.7. Round each tee flare the verge and
     its cones widen by up to 6 (in full within 12 of the flare's middle chord, fading out by 30).
   - **The trail** is terrain at the trail surface (zone Trail), with its verge at the same height.
9. **Cones.**
   - cutRise(e) = e + 0.01·clamp(e - 20, 0, 17.5)² + 0.35·max(0, e - 37.5) + 0.0417·max(0, e - 140)²
   - fillDrop(e) = 0.5·e + 0.02·clamp(e - 20, 0, 21.25)² + 0.85·max(0, e - 41.25) + 0.03·max(0, e - 120)²
   - Near the road both are capped at a slope of 1.35 (53.5°): cut is 1:1 to 20 out and reaches 1.35
     at 37.5; fill is 1:2 to 20 out and reaches 1.35 at 41.25. Past 140 (cut) and 120 (fill) they
     steepen again, so every cone meets the ground before `CONE_REACH` 205, inside every piece
     search (checked: no step where a cone ends).
   - Cut caps at t + cutRise(e); fill floors at t - fillDrop(e), with t the verge terrain (y - 0.7)
     and e the distance past the verge edge.
   - `vergeDepth(e)`: 0.3 under the skirt wedge for 3 studs, rising to bury the skirt's tip by 4
     out, then `VERGE_UNDER` 0.7 to the verge edge.
10. **Resolution.** A hard constraint wins, nearest centreline first (a pad interior beats any road):
    zones Road, Verge, Trail, Plaza. Otherwise the fill floor, then the cut cap: zones Fill or Cut
    (more than 2 off natural), or Bridge under a lifted deck.
11. **Retaining-wall band** (`Island.Walls` = {band 8, ramp 2, capAbove 0.6, footBelow 2}). Within 8
    outside a paved road's verge edge (u = 0..8), where the ground other roads' cuts left is below
    this road's own fill line F = t - fillDrop(u): `IslandShape.wallAt(path, s, side)` at the
    column's own station takes step = t - fillDrop(6) - ground at u = 6 (sampled without the band).
    Over 2 a wall is needed: h = F for u ≤ 4 and the ground beyond stays low, so the step renders
    inside the crib wall the roads builder puts in the band (zone Wall, Slate). Otherwise
    h += (F - h)·(1 - u/8), a ramp of at most 2 over 8 (zone Verge).

### 2.3 Voxel rule

- Voxels are 4 studs; column centres sit at 4k + 2, voxel faces at 4k.
- Solid terrain renders 2 over a full voxel's fill, so a column of height h fills to h - 2
  (occupancy clamp((h - 2 - yBottom) / 4, 0, 1)). Water renders at its fill, so the sea, harbours,
  gate channels, lagoon and gorge fill to `WATER_Y` itself.
- Solid from `BEDROCK_Y` -64. Water from the bed to -3 wherever h < -3, outside the Air.
- Under every part slab, terrain sits 1.5 under the slab top: never coplanar with a part face and
  never above one. Under kerbs and skirts it stays at least 0.2 under the skirt line.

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
| Sea, Harbour, Lagoon | Sand; Mud on the bed deeper than `mudBelow` -14 |
| Gorge | Rock above 45°, else Sand |
| Fill above 33° | Rock above 540, else Ground |
| Islet | Rock above 30°, else Grass |
| Natural land, cuts, verges | Rock (Basalt within 1,600 of the volcano) above 42°, or cuts above 30°; Snow above 720 ± 40 (noise) below 38°; Slate above 540; Sand (Basalt near the volcano) within 170 of the coast, below 6 and under 20°; Ground near the volcano below 60; LeafyGrass where forest noise > 0.12; Grass otherwise |

Region character on natural ground (`Island.Materials.regions`): no grass on Mount Emberhold
(Basalt where steep, high or near the shore, Basalt and Ground elsewhere; CrackedLava crust patches
on the crater floor), Sandstone and Ground on the Anvil top, basalt and ash patches in the Cinder
Lands, rock outcrops on knolls and long LeafyGrass meadows in Harebell Vale, and farm fields with
hedges on Brightwater Flats and Ember Basin. The dressing follows the materials.

The terrain builder computes slope from the 4 neighbouring column heights at ±4. Colours are
`Island.MaterialColors`, applied by `WorldHub.lighting` and saved by the bake.

### 2.5 What the check guarantees (`tools/check_island.luau`)

`luau --codegen tools/check_island.luau` exits 1 on any failure; `-a verbose` adds per-road tables
and the calibration fits. It also passes under plain `luau`, with its timing budgets scaled by
`Island.Budget.interpreterScale` 4.5.

1. **Per-road geometry:** grade against the class (the hairpin grade in hairpin cores, 14 inside
   each end), plan radius (the class `hairpinR` 41.5 inside the hairpins and their tapers, `minR`
   everywhere else), the plan heading continuous between elements (a jump over 0.002 rad fails on
   the mountain roads; on the version 5 fits it is reported: Bayshore Road East 0.02 at s 40),
   a GP-1 round the tightest hairpin the class allows (the inside kerb edge, `hairpinR` -
   `hairpinHalf`, outside the inner rear tyre's full-lock radius from `VehicleSpecs`), crest and sag
   radius at every PVI, fast crests and their hairpin cap, level and straight ends
   (`Island.RoadEnds` on the mountain roads and the Lava Track's straight; the 14 shorter ends of
   the version 5 fits are reported), no ground over water without a structure, the hub box, plot
   footprints, map
   edge. **Vertical folds:** the sharpest vertical curve on each road, taken at the inner kerb edge
   (`RoadPath.vCurveR`), and the fold of the builder's joints in it (chord max(`minVChord`, fold·R),
   and under fold / twist across a tee warp) stay within the class fold. The fold across a twisted
   strip is measured on the built parts instead (§3.7, §11).
2. **Junctions:** tee ends on the through road's kerb at its height, level at the joint, and pad
   ends at pad height; tee kerb corners within 0.1; warp cross slope ≤ 0.08 with no jump; the
   through road's vertical curve over each mouth (the branch's half and kerb plus the margin, either
   side) at least 0.97 of `TeeCurve.minR`. Warnings: a through radius under 250 at a tee (a hairpin,
   or a bend whose mouth would need an edge fan) and a through grade over 4 % (the branch end is
   warped); the current build has no radius warning.
   **Clearance:** two different roads within 10 of each other in height, away from a tee joining
   them (150) and a pad both end on, keep their verge edges 40 or more apart (closest 48.4, the
   Frostcrown Road at s 9,336 and the Windward Ladder at s 1,832).
3. **Terrain against part ground:** under road slabs at 5 lateral offsets via `surfaceY` and
   `halfAt` (0 pokes above top - 0.3, 0 gaps below top - 3), verges at least 0.2 under the skirt
   line, tee flares at least 0.2 under the through surface.
4. **Hub seam:** Air in the footprint, the bed exactly -14 at the quay faces, harbours, plaza quay
   and end-wall columns, the ground outside the end walls, wall bottoms below the lowest ground,
   steps ≤ 6 (worst 1.98), the Bayshore edge, footbridge bents.
5. **Bridges:** piers in at least 8 of water and covering the legs; clearance, the cable over the
   road, the deck band in one section, leg inner faces, truss and bump-out; struts inside a section
   and at least 25 off the road; housing, anchorage, portal and cable landing, a level road over the
   anchorage, the side cable monotone, suspenders ≥ 6.
6. **Faces:** how far each face moves the natural ground (a warning over 160).
7. **Walls and edges:**
   - crib wall runs cover every Wall column; no graded fall steeper than 60° within 12 of a verge
     outside a run;
   - **fill with no lifted structure:** over 40 for no run of 40 studs or more outside a
     structure. On the mountain roads the fill is what `IslandShape.fillAt` measures (the larger of
     the centreline's and both kerb edges' fill over the designed ground: the natural ground with
     the faces graded in, the pads, plazas and road cones left out; deepest left 32.0, the Frostcrown
     Road at s 10,740). On the roads fitted from control points it is the version 5 measure, the
     centreline over the island with no roads (`IslandShape.sample(x, z, {})`; deepest left 38.2,
     Ember Basin Road at s 6,428), and the `fillAt` runs over 40 are reported (one: Bayshore Road
     West s 348..428);
   - **made-ground cliffs:** within 40 of a verge, outside crib wall runs (this road's, and the Wall
     zone of another road's), tee mouths and lifted structures, ground that roads and pads made
     (zones Road, Verge, Plaza, Cut, Fill, Wall, Bridge, Trail) never rises steeper than 70° across
     a 1-stud step on it or from it onto natural ground (steepest 58° and 54°); natural cliffs are
     reported only (up to 64°), and so is made ground that falls away steeper than 70° within 40 of
     a verge (4 stretches, all on the Frostcrown Road: s 9,324 and 9,348 on its left in hairpin 2,
     s 10,844 on its left in the top hairpin, where the Windward Ladder's cut cone falls about 52 at
     70° to 75° below a ridge the road's own cut bank makes, and s 11,380 on its right beside the
     summit pad);
   - cone ends have no step; trail ends meet their through roads within 0.25; the lava causeway,
     the reset stopping at the basalt shelf (radii 200 and 210), and a walker's feet on every lava
     surface column (the Lava zone, sampled every 4) counting as in lava and on no shelf column.
8. **Points of interest:** pad rectangles inside their pads and not overlapping, non-road
   rectangles 12 clear of road mouths, signs at least 8 clear of a verge, the plume in Lava and at
   least 40 clear of the road, the lighthouse plinth, the pier depths, turbines on the mesa top, the
   arch springing.
9. **Budgets:** the part model (the roads builder's rules, scaled by `tools/lib/island_cal.luau`),
   the densest 1,024-stud circle and the gate circles, held against the larger of the model and the
   measured build; a warning when a scale is more than 1 % off the measured build; chunk timing (the
   island average under `heightMicros`, one row of the worst chunk under half a slice).

---

## 3. Roads

### 3.1 Classes (`Island.RoadClasses`)

| Class | Surfaced width | Lanes | Kerb | Verge | Design (vertical) | Max grade | Crest R | Sag R | Min plan R | Fold |
|---|---|---|---|---|---|---|---|---|---|---|
| ring (Bayshore) | 36 | 2 × 12 + shoulders | 1.5 | 6 | 120 | 7 % | 1,600 | 700 | 250 | 0.015 |
| express (Brightwater) | 32 | 2 × 12 | 1.5 | 6 | 140 | 4 % | 4,000 | 1,800 | 1,500 | 0.015 |
| coast | 32 | 2 × 12 | 1.5 | 6 | 110 | 8 % | 1,600 | 600 | 500 | 0.015 |
| basin | 32 | 2 × 12 | 1.5 | 6 | 90 | 7 % | 800 | 400 | 250 | 0.025 |
| mountain | 28 (36 in hairpins) | 2 × 12 | 1.5 | 6 | 70 | 11 %, 4.5 % in hairpins | 450 | 240 | 60 (hairpins 41.5) | 0.025 |
| trail (Lava Track) | 20, terrain | 1 | 0 | 4 | 45 | 12 % | 250 | 150 | 200 | 0.025 |
| bridge deck | 63 roadway | 4 × 12 + shoulders | 0 (barriers) | 0 | 140 | 3 % | 50,000 | 1,600 | straight | 0.015 |

Rules, from the driving model (effective gravity 21.9):
- **Crest R** ≥ 2v²/21.9, and ≥ 1,600 where v ≥ 100. **Sag R** ≥ v²/21.9.
- **Fast crests** (`Island.FastCrest` = {crestR 1,100, runUp 400, runUpR 150}): R ≥ 1,100 wherever
  the run-up on either side is over 400 studs with no plan curve under r 150 and no hairpin. A fast
  crest whose curve would reach a hairpin core (`HairpinCore` 14 inside its ends) takes the largest
  radius that stays out, never under the class crest: 2·gap / |grade change|. 54 crests are fast;
  two are capped (845 and 850, both on the Frostcrown Road beside hairpins).
- **Tee mouths:** a through road's vertical curve that covers a mouth (the branch's kerb corners
  plus `TeeCurve.margin` 4) has R ≥ 1,600 (`Island.TeeCurve`), so the level branch end meets the
  kerb line within 0.1 at both corners.
- **Plan curves:** `design` is the vertical design speed. A plan curve tighter than design²/21.9
  (ring 657, coast 552, basin 370, express 895, mountain 224) gets an outside guard rail with a
  CarBarrier and chevron boards every 24. Outside the hairpins no mountain curve is under r 60.
- **Hairpins:** centreline radius at least 41.5 (`hairpinR`; the eight are 41.5 to 47.7), widened to
  a 36 surface with 24-stud tapers, so at radius 41.5 the inside kerb edge is r - 19.5 = 22.0 from
  the centre. A GP-1 (wheelbase 10.93 studs, rear track 4.71, tyres 1.12 wide, lock 25°) runs its
  inner rear tyre edge on radius 20.5 at full lock (rear axle 23.4), so it follows the inside kerb
  at 23.6° of lock. A wider hairpin would fold its strips more at the arc ends. The hairpin cores
  are designed at 4.5 % and hold 4.6 to 4.7 % (the check allows 5 % there).

### 3.2 How a road is made (fitter, then RoadPath)

`tools/island_fit.luau` reads `Island.Roads` in order (a tee may only join a road listed above it)
and writes `Config/IslandRoads`. `RoadPath` turns each fitted road into a sampled path.

**Plan.** Straight legs between vertices, each rounded by a circular fillet of radius r. Fillets
too big for their legs shrink in proportion and the fitter reports them; overlapping fillets are an
error. There are no transition spirals.

**Profile.** PVIs joined by straight grades with a parabolic vertical curve at each interior PVI. A
PVI may carry its own radius ({s, y, R}: fast crests and tee curves). Curve lengths share each gap
in proportion to need (`RoadPath.curveLengths`) and never overlap.

**Ends** (`Island.RoadEnds` = {pad 30, tee 40, trail 8}).
- **Pad end:** the road leaves square to the pad edge, level and straight at the pad top for its
  first or last 30.
- **Tee end:** the road ends on the through road's kerb edge (within 0.5) at the through road's
  surface height, square to it, level and straight for at least 40 (the radius-20 flares plus 20).
- Both hold on the mountain roads (hand-designed alignments, which meet them by design). The roads
  fitted from control points keep the fit of VERSION 5, baked and checked in Studio: the pad or kerb
  height held to a PVI 30 out (the next vertical curve may reach into it) and the stub fillet
  starting at least 8 from the end. 14 of their ends are shorter than
  the rule (the shortest: Bayshore Road West's end level for 1.3, Brightwater Road's start level
  for 0 and straight for 8), and `check_island` reports them. The Lava Track keeps 8 straight and
  no level stub.
- **Tee warps:** the last 80 studs of a branch twist from level to the through road's grade along
  its kerb line (`RoadPath.warpSlope`, cross slope at most 0.08); `RoadPath.surfaceY` includes the
  twist.

**Two kinds of design.**
- **Control-point roads** (bridges, the ring, coast, basin and express roads, the Lava Track):
  `points` with fillet radii and y anchors ("locked" means a straight grade to the next anchor). The
  free intervals follow box-smoothed ground (+1.5, and at least `WATER_Y` + 9) inside a grade
  envelope at 98.5 % of the class maximum; water gaps under 900 are bridged level; Douglas-Peucker
  (tolerance 1.0) adds PVIs and a removal loop drops PVIs whose curves cannot fit; fast crests get
  their radius.
- **Designed alignments** (`RoadDesign.alignment`, the six mountain roads): the plan {x, z, r}, the
  profile {s, y[, R]} and the hairpins {s0, s1} are taken as given. Only the level end heights are
  snapped to the pad or through road they meet (iterated until no end moves, since a tee's height
  depends on the through road it meets). Structures the design gives are kept.

**Structures.** On every paved road, a **lift** where the fill (below) is over 40 (`MAX_FILL`), or
the road crosses a gorge or the sea; each run is extended while the fill is
over 12, kept when at least 40 long, and merged with a neighbour less than 60 away. A wet run under
320 becomes an **arch**, any other a **viaduct**, named after the nearest region; lagoon runs become
the **causeway** (terrain, with armour). On a designed alignment the same rule adds structures
outside the design's own, and the fill is `IslandShape.fillAt`: the larger of the centreline's and
both kerb edges' fill over the designed ground (`IslandShape.designed`, the natural ground with the
faces graded in), so a sidehill road's downhill embankment counts. On the roads fitted from control
points the fill is VERSION 5's, the centreline over the island with no roads, so the fitter prints
their VERSION 5 fit unchanged. The Frostcrown Road's design
declares its two viaducts (East Face s 7,792..9,264 and Summit s 9,800..10,224); outside them the
deepest fill on the mountain roads is 32.0 (the Frostcrown Road at s 10,740).

**Samples.** Every 8 studs (`RoadPath.STEP`). Pieces are 64 studs (8 samples) on a 256-stud spatial
grid.

### 3.3 Every road

Order as in `Island.Roads`. Control-point tuples are (x, z, fillet r, y anchor).

| Road (id) | Class / kind | From | To | Design |
|---|---|---|---|---|
| Windward Bridge (`windward`) | bridge | pad AW E edge | pad AE W edge | straight; deck 90 at the ends, level for 150 at each end (over the anchorages), 106 PVI mid |
| Emberline Bridge (`emberline`) | bridge | pad BW E edge | pad BE W edge | straight; deck 79 at the ends, level for 150, 90 PVI mid |
| Bayshore Road West (`bayshore_w`) | ring | pad AW S edge | pad BW W edge, offset 40 | (-1785, 3150, r600); (-1930, 2960, r600); (-2150, 2620, r700); (-2360, 2200, r1200); (-2330, 1800, r1200); (-2150, 1360, r1100); (-1850, 1000, r800); (-1540, 760, r350, y 8, locked); (-1540, -760, r450, y 8); (-1960, -1300, r850); (-1990, -1850, r550); (-1720, -2310, r300) |
| Bayshore Road East (`bayshore_e`) | ring | pad AE S edge | pad BE E edge, offset 40 | (1785, 3150, r600); (2000, 3000, r600); (2300, 2680, r700); (2430, 2250, r1200); (2340, 1850, r1200); (2080, 1360, r1100); (1780, 990, r800); (1540, 760, r350, y 8, locked); (1540, -760, r450, y 8); (2000, -1350, r850); (1990, -1900, r550); (1720, -2310, r300) |
| Ember Basin Road (`ember_basin`) | basin | pad BW W edge, offset -50 | pad BE E edge, offset -50 | (-1700, -2420, r250); (-1980, -2740, r450); (-2160, -3150, r275); (-1780, -3420, r600); (-1000, -3470, r1500); (-400, -3420, r2000); (300, -3450, r1500); (1000, -3470, r1200); (1720, -3360, r600); (2120, -3000, r300); (2040, -2640, r390); (1700, -2420, r250) |
| Sentinel Coast Road (`sentinel`) | coast | pad DC N edge | pad AW N edge | (-5480, -500, r800); (-5560, 0, r1500); (-5420, 1100, r1500); (-5500, 2200, r1500); (-5260, 3200, r1200); (-4800, 4000, r1200); (-4200, 4560, r1200); (-3500, 4880, r1200); (-2600, 4900, r1200); (-1950, 4650, r900); (-1600, 4250, r800); (-1780, 3800, r500) |
| Coast Road (`coast`) | coast | pad DC S edge | pad AE N edge | (-5450, -1500, r1200); (-5100, -2350, r1500); (-4550, -3250, r1200); (-3850, -3950, r1200); (-3050, -4550, r1200); (-2300, -5050, r1000); (-1500, -5560, r1200); (-300, -5880, r1500); (300, -5850, r1000); (1200, -5450, r1200); (2100, -4950, r1200); (2700, -4600, r800); (3100, -4380, r600, y 6); (3500, -4330, r1500, y 6); (3950, -4290, r800, y 6); (4500, -3900, r1200); (5000, -3200, r1500); (5320, -2300, r1500); (5450, -1300, r1500); (5300, -400, r1500); (5300, 600, r1500); (5250, 1500, r1200); (5330, 1850, r600); (5330, 2300, r600); (5300, 2900, r800); (5150, 3350, r600); (4800, 3850, r700); (4400, 4250, r900); (3900, 4450, r1200); (3300, 4600, r1500); (2700, 4650, r1500); (2100, 4600, r900); (1700, 4250, r600); (1780, 3800, r500) |
| Frostcrown Road (`frostcrown`) | mountain, alignment | tee on bayshore_w at (-1559.5, 0) (West Gate) | pad SUMMIT W edge | 42 vertices (r 41.54 to 2,500), 27 PVIs, 3 hairpins, 2 viaducts: west from the West Gate, two long legs up the ridge flank with hairpin 1 (s 3,368..3,528), north onto the straight over the saddle (level at 316 for s 5,036..5,156, where Harebell Pass Road leaves), up the south arete, two curved traverses across the east face (the second on the East Face Viaduct, s 7,792..9,264) with hairpin 2 (s 9,229..9,378), then the summit traverse (the Summit Viaduct, s 9,800..10,224), which passes 113 to 131 from the pad's edge, and the last two legs with the top hairpin (s 10,731..10,875) on the FrostcrownTop face into the pad |
| Harebell Pass Road (`harebell`) | mountain, alignment | tee on frostcrown at (-3882.1, 1.2) | tee on coast at (-4848.3, -2728.2) | 20 vertices (r 60 to 2,500), 8 PVIs, no hairpins: west off the saddle straight, level from the tee round the radius-60 pass bend (to s 120), then one 3.3 km sweep round the ridge toe down to the Coast Road (Driftwood Cove is 1,900 up the coast) |
| Windward Ladder (`ladder`) | mountain, alignment | pad SUMMIT N edge | tee on sentinel at (-3266.1, 4867.6) | 44 vertices (r 42.64 to 2,500), 14 PVIs, 5 hairpins: down the north face in six curved traverses (0.7 to 2.0 km), the last leg 100 out from the Sentinel kerb onto the tee stub on a radius of 60 |
| Anvil Road (`anvil`) | mountain, alignment | tee on bayshore_e at (2349.3, 1846.6) | tee on coast at (5281.9, 601.9) | 12 vertices (r 75 to 900), 9 PVIs, no hairpins: from the bay up to the north-east col (level at 184, where the Anvil Climb leaves) and down the east flank |
| Anvil Climb (`anvil_climb`) | mountain, alignment | tee on anvil at (4293.6, 1762.6) | pad BRINK E edge | 12 vertices (r 68.8 to 700), 8 PVIs, no hairpins: round the east flank and across the mesa top |
| Brightwater Road (`brightwater`) | express | tee on bayshore_e at (1540, 0) (East Gate) | tee on coast at (5300, -400) | (2200, -20, r3000); (3000, -300, r3000); (3800, -460, r3000); (4600, -430, r2000) |
| Crater Road (`crater`) | mountain, alignment | tee on ember_basin at (-399.6, -3441.5) | tee on coast at (292.0, -5816.2) | 43 vertices (r 60 to 958), 23 PVIs, no hairpins: a double spiral, the north thread one full clockwise turn to the north notch, the causeway level at 470 for \|z + 4,650\| ≤ 210, the south thread about 390° anticlockwise to the south breach; the threads stay 230 or more apart |
| Sunrise Road (`sunrise`) | basin | tee on ember_basin at (1350, -3440) | tee on coast at (2300, -4830) | (1400, -3900, r600); (1900, -4400, r600) |
| Lava Track (`lava_track`) | trail (terrain) | tee on ember_basin at (-2160, -3150) | tee on coast at (-3050, -4550) | (-2600, -3500, r400); (-2850, -3800, r300) |

**Fitted result** (`check_island` output). Cut and fill are against natural ground, so they include
the faces and the pads' cones.

| Road | Length | Max grade | y range | Smallest plan R | Smallest crest / sag R | Max cut / fill | Structures |
|---|---|---|---|---|---|---|---|
| Windward Bridge | 3,400 | 1.0 % | 90..103 | straight | 50,000 / 1,600 | 0 / 41 | suspension s 140..3,260 |
| Emberline Bridge | 2,400 | 1.0 % | 79..87 | straight | 50,000 / 1,600 | 0 / 0 | suspension s 140..2,260 |
| Bayshore Road West | 6,625 | 6.3 % | 8..92 | 300 | 1,600 / 700 | 33 / 37 | Paddock Bay Viaduct s 5,392..6,488 |
| Bayshore Road East | 6,705 | 6.9 % | 6..90 | 300 | 1,600 / 700 | 38 / 35 | Stormhorn Ridge Viaduct s 104..776 |
| Ember Basin Road | 6,610 | 6.9 % | 9..79 | 250 | 1,100 / 400 | 4 / 38 | Cinder Lands Viaduct s 136..1,104 |
| Sentinel Coast Road | 9,330 | 7.9 % | 10..118 | 500 | 1,600 / 600 | 44 / 26 | Sentinel Coast Viaduct s 3,616..4,568; Frostcrown Highlands Viaduct s 8,208..9,112 |
| Coast Road | 25,049 | 7.9 % | 6..90 | 499 | 1,600 / 600 | 27 / 34 | Glasswater Causeway s 11,048..12,312; Kestrel Gorge Arch s 18,920..19,144 |
| Frostcrown Road | 11,390 | 10.8 % | 8..826 | 41.5 | 845 / 600 | 136 / 225 | Frostcrown East Face Viaduct s 7,792..9,264; Frostcrown Summit Viaduct s 9,800..10,224 |
| Harebell Pass Road | 3,775 | 9.8 % | 8..316 | 60 | 1,100 / 600 | 30 / 17 | none |
| Windward Ladder | 8,464 | 10.9 % | 30..826 | 42.6 | 450 / 600 | 62 / 37 | none |
| Anvil Road | 3,630 | 10.4 % | 17..184 | 75 | 1,100 / 240 | 67 / 14 | none |
| Anvil Climb | 3,263 | 9.8 % | 184..398 | 69 | 1,100 / 240 | 49 / 12 | none |
| Brightwater Road | 3,782 | 3.4 % | 8..46 | 1,593 | 4,000 / 1,780 | 2 / 23 | none |
| Crater Road | 10,691 | 10.7 % | 38..477 | 60 | 450 / 240 | 42 / 11 | none (the lava causeway is an embankment, §1.3) |
| Sunrise Road | 1,733 | 6.0 % | 8..42 | 265 | 1,100 / 400 | 2 / 1 | none |
| Lava Track | 1,771 | 6.8 % | 24..57 | 205 | 1,100 / 150 | 4 / 10 | none |

The Frostcrown Road's 225 of fill and 136 of cut are on its viaducts and the FrostcrownTop face
(§3.4), where the natural ground lies 220 under the top hairpin. Outside the structures the deepest
fill on the mountain roads over the designed ground (`IslandShape.fillAt`, centre or kerb) is 32.0
(the Frostcrown Road at s 10,740); on the roads fitted from control points, at the centre over the
island with no roads, 38.2 (Ember Basin Road at s 6,428). The deepest cuts over the designed ground
are 82.0 (the Frostcrown Road on the south arete, s 5,900), 71.8 (the Windward Ladder in its third
hairpin, s 2,992) and 66.6 (the Anvil Road, s 1,604).

**Hairpins** (8; the core grade is the steepest 14 inside the ends): Frostcrown Road
s 3,368..3,528 (r 47.7, 4.7 %), s 9,229..9,378 (r 41.5, 4.6 %) and s 10,731..10,875 (r 43.7,
4.7 %); Windward Ladder s 888..1,032 (r 42.8, 4.7 %), s 1,779..1,931 (r 42.6, 4.7 %),
s 2,948..3,092 (r 42.8, 4.7 %), s 4,548..4,692 (r 42.7, 4.7 %) and s 6,292..6,444 (r 45.0, 4.7 %).

**Totals.** Paved 101,047; bridge decks 5,800 (suspended 5,240); trail 1,771. Viaducts 6,488, arch
224, causeway 1,264. 8 hairpins; 54 fast crests.

**Loops**, at a flat-out average of 75 % of top speed:

| Loop | Route | Length | GP-1 | Rusty Roadster |
|---|---|---|---|---|
| Outer ring | Sentinel Coast Road + Windward Bridge + Coast Road | 37,779 | about 5 min | about 20 min |
| Bay ring | Bayshore Road West + Emberline Bridge + Bayshore Road East + Windward Bridge | 19,130 | about 2.7 min | about 10 min |
| Summit loop | West Gate, Frostcrown Road to the summit, Windward Ladder, Sentinel Coast Road east, Bayshore Road West | about 26,200 | | |

### 3.4 Faces (`Island.Faces`)

A face is a planar stretch of ground under a road: u along the heading from (x0, z0), v to its left;
inside u0..u1 by 0..W the ground is y0 + (y1 - y0)·v/W, blended out as in §2.2. The fitter writes
each to `IslandRoads.Faces` (with its unit vectors, margin 24 and blend 150).

| Face | Origin | Heading | u | W | y0..y1 | Moves natural ground by |
|---|---|---|---|---|---|---|
| FrostcrownTop (Frostcrown Top Terrace) | (-3627.53, 2783.82) | 18.827 | -45..489.58 | 90 | 753.05..803.87 | +211 / -142 |

It is the top band of the first build's Crown stack face, kept under the Frostcrown Road's last two
legs and its top hairpin: it fills the slot west of the summit under the hairpin and cuts the arete
east of it. The check warns that it moves the ground by more than 160; that is the designed terrace.

`Island.Stacks` is empty. The fitter still expands a switchback stack (`RoadPoint.stack`: legs at
the class grade, hairpins as two 90° fillets of radius spacing/2, each stack on its own face), but
no road uses one.

### 3.5 Pads (`Island.Pads`)

All pads are part-built 3-thick slabs, level at the top y. Every pad has `depot = true`: it is a
fallback reset point (§6.4).

| Pad | Name | Centre | Half size | Top | Rotation | Roads |
|---|---|---|---|---|---|---|
| AW | Windward West Plaza | (-1780, 3500) | 80 × 60 | 90 | 0 | windward, bayshore_w, sentinel |
| AE | Windward East Plaza | (1780, 3500) | 80 × 60 | 90 | 0 | windward, bayshore_e, coast |
| BW | Emberline West Plaza | (-1300, -2350) | 100 × 80 | 79 | 0 | emberline, bayshore_w, ember_basin |
| BE | Emberline East Plaza | (1300, -2350) | 100 × 80 | 79 | 0 | emberline, bayshore_e, ember_basin |
| DC | Driftwood Cove | (-5480, -900) | 70 × 70 | 16 | 0 | sentinel, coast |
| SUMMIT | Frostcrown Summit | (-3117.67, 3052.25) | 60 × 50 | 826 | 18.8 | frostcrown (W edge), ladder (N edge); lookout |
| BRINK | Anvil Brink | (2640, 1010) | 60 × 50 | 398 | 0 | anvil_climb (E edge); lookout |

**Pad layouts** (`Island.PadLayouts`). Rectangles in pad coordinates (u along the pad's rotated x
axis, v along its z axis, from the centre). Inside one, its owner builds everything; the rest of
every pad is the roads builder's.

| Pad | Owner | Use | u | v |
|---|---|---|---|---|
| SUMMIT | landmarks | Frostcrown Lookout tower (24 × 24) and its railed yard | 20..56 | -46..-14 |
| SUMMIT | roads | 8 parking bays, 12 × 24 | -48..48 | 0..24 |
| BRINK | landmarks | lookout platform, west-edge railing and its CarBarrier, 2 viewers, name board | -60..-36 | -40..40 |
| BRINK | roads | 8 parking bays | -24..48 | 12..36 |
| DC | roads | 8 parking bays | -48..48 | -10..14 |

### 3.6 Junctions (`IslandRoads.Junctions`)

**Rules.**
1. Every road end is a pad end or a tee. There are no dead ends: SUMMIT and BRINK are destinations,
   and every other end joins the network.
2. At a tee the branch ends exactly on the through road's kerb edge at its surface height, square to
   it. The through road's kerb is left out over the mouth, and the mouth is filled with fan quads
   from the branch's end edge to the through road's edge.
3. **Flares.** Each mouth corner gets a kerb-return fillet of r 20 (`RoadPath.flares()`; the trail
   gets none): 26 corners. In the through road's coordinates a flare covers stations s + dir·a
   (a 0..20) and lateral offsets side·(half + b) with 0 ≤ b ≤ `flareWidth(20, a)`, its top on the
   through road's `surfaceY`.
4. **Warps.** The branch's last 80 studs twist from level to the through road's grade; the through
   road's vertical curve over the mouth has R ≥ 1,600.
5. No junction on a hairpin: every tee is on a straight or a through curve of radius 250 or more, so
   no mouth needs an edge fan along a curved kerb (the check warns otherwise).

**The tees** (side: left is +1, right -1, facing the through road's direction on the plan drawn
with +z up, the tools' convention; to a driver in the game, whose right is heading x Up, side +1
is on the right):

| Branch end | Joins | At (x, z, y) |
|---|---|---|
| frostcrown start | bayshore_w right kerb, s 3,845 | (-1559.5, 0, 8.0) |
| harebell start | frostcrown left kerb, s 5,106 | (-3882.1, 1.2, 316.0) |
| harebell end | coast left kerb, s 1,900 | (-4848.3, -2728.2, 7.8) |
| ladder end | sentinel right kerb, s 6,800 | (-3266.1, 4867.6, 29.8) |
| anvil start | bayshore_e left kerb, s 1,801 | (2349.3, 1846.6, 16.9) |
| anvil end | coast left kerb, s 17,580 | (5281.9, 601.9, 28.6) |
| anvil_climb start | anvil right kerb, s 1,965 | (4293.6, 1762.6, 184.5) |
| brightwater start | bayshore_e left kerb, s 3,907 | (1559.5, 0, 8.0) |
| brightwater end | coast left kerb, s 16,578 | (5287.7, -401.0, 44.8) |
| crater start | ember_basin right kerb, s 2,931 | (-399.6, -3441.5, 37.9) |
| crater end | coast left kerb, s 8,173 | (292.0, -5816.2, 53.2) |
| sunrise start | ember_basin right kerb, s 4,682 | (1349.1, -3434.4, 10.1) |
| sunrise end | coast left kerb, s 10,419 | (2292.6, -4817.4, 8.3) |
| lava_track start | ember_basin right kerb, s 1,127 | (-2099.9, -3134.1, 24.2) |
| lava_track end | coast left kerb, s 4,489 | (-3039.6, -4535.3, 39.3) |

**Warnings the check keeps** (by design): the branch end is warped where the through grade is over
4 %: anvil on coast (6.9 %), brightwater on coast (-7.9 %), lava_track on ember_basin (-5.0 %) and
lava_track on coast (-5.7 %). The Anvil Road's tee on the Coast Road at s 17,580 is new in this
version and stays on the 6.9 % climb: the joint is flush (steps of 0.01 or less), and moving it to
a stretch of 4 % or less would move the Anvil Road's alignment. It also warns that FrostcrownTop moves the ground by more than 160
(§3.4), about the 4 stretches of made ground that fall away steeper than 70° (§2.5, item 7), and
about three things the version 5 fits keep as baked: 14 ends shorter than `Island.RoadEnds`,
Bayshore Road East's 0.02 rad heading jump at s 40, and Bayshore Road West's kerb fill over 40 at
s 348..428.

### 3.7 Part construction rules (roads builder; the bridges builder for the bridge roads)

**Surface.** Strips between joint stations, on radial joint lines.
- **Chord** = clamp(√(8·`sagitta`·r), `minChord` 8, `maxChord` 64) with sagitta 0.18: 8.05 at r 45,
  20.8 at r 300, 64 on straights. Inside a vertical curve it is at most max(`minVChord` 4, fold·R),
  and that holds for half a chord past each end of the curve, so every vertical fold at a joint is
  within the class fold (6 studs at the mountain sag radius of 240). R is the vertical radius the
  inner kerb edge sees (`RoadPath.vCurveR`): on a plan arc of radius r it is the centreline's times
  ((r - half) / r)², 0.55 at r 60. Across a tee warp the chord is also at most
  max(`minVChord`, fold / twist), with twist the warp's change of cross slope per stud
  (`RoadPath.warpTwist`). Plan element starts are joints.
- **Strips.** Inside a plain arc, rectangles (one Part a strip) alternate with trapezoids. Every
  corner is on `RoadPath.surfaceY`; a strip's far corners may move by up to 0.045 to keep it one
  plane, past that it is two exact triangles (wedges). Where those two triangles would fold by more
  than the class fold (a graded curve's helical twist, a tee warp), the strip is split across the
  road into n = clamp(⌈crease / (0.8·fold)⌉, 1, `maxSplit` 6) strips, every corner exact
  (`RoadBuild.splitFold` 0.8).
- **Joints.** Butt joints, no overlap and no coplanar faces.
- **Slab:** 3 thick, Asphalt (52, 54, 58), `RoadPath.halfAt(path, s)` each side.
- **Kerbs:** 1.5-wide concrete strips 0.02 under the asphalt top (flush to the eye; truly flush tops
  flickered), white and grey every 8 in hairpins only.
- **Skirt:** a 4-wide wedge outside each kerb, from top - 0.05 down to top - 1.0. Wedges the terrain
  buries by at least 0.25 under the lower triangulation are left out (1 in the current build).
- **Markings:** a dashed centre line, 0.5 × 12 every 24, 0.05 proud, CanCollide and CanQuery false,
  tagged `NightNeon`.
- **Hairpins:** widened on the inside to a 36 surface, with a chevron board on the outside.
- **Merged runs** (`Roads` mergeRuns, a job per road after all its pieces). Where consecutive
  segments built the same strip (the asphalt, a kerb or a skirt) as one box Part each, end to end
  (ends within 0.01) in one plane and one line, the run becomes one Part: the first box stretched
  over the run, moved into the piece that holds the run's middle, the others destroyed. Every corner
  of every box in a run lies within `MERGE_TOL` 0.002 of the merged box (`KERB_SINK` is 0.02); a
  run ends at a colour change (the hairpin kerbs), at a strip that is not one box and at `MERGE_MAX`
  256 studs (`Island.Streaming.minRadius`, so no point of a run is more than 128 from its middle,
  in its piece). As built: 1,912 parts fewer (kerbs 816, skirts 633, asphalt 463). Only that much
  merges: on plan straights the strips are already up to 64 long, and almost every kerb and skirt
  part is on a curve (a trapezoid's Part and its two end wedges, or two triangles' four wedges),
  where no two strips share a plane; the 10,000 to 15,000 once estimated would need a change of
  look.

**Folds as built** (`tools/measure_island.luau`, across every edge between asphalt faces, at a
quarter, half and three quarters of each edge). The largest per road:

| Road | Class fold | Largest fold | Edges over the class fold |
|---|---|---|---|
| Bayshore Road West, East | 0.015 | 0.015, 0.015 | 0 of 1,517, 0 of 1,612 |
| Sentinel Coast Road, Coast Road | 0.015 | 0.015, 0.015 | 0 of 1,898, 0 of 4,107 |
| Brightwater Road | 0.015 | 0.017 (its coast tee warp) | 97 of 712 |
| Ember Basin Road, Sunrise Road | 0.025 | 0.024, 0.022 | 0 of 1,662, 0 of 338 |
| Anvil Climb | 0.025 | 0.029 | 18 of 1,272 |
| Harebell Pass Road | 0.025 | 0.036 | 6 of 1,434 |
| Crater Road | 0.025 | 0.036 | 51 of 4,808 |
| Anvil Road | 0.025 | 0.037 | 18 of 1,296 |
| Windward Ladder | 0.025 | 0.039 at (-3613, 3137) | 519 of 6,672 |
| Frostcrown Road | 0.025 | 0.047 at (-3039, 3573), by hairpin 2 | 232 of 4,879 |

The measure fails where a road folds by more than twice its class fold (`FOLD_CAP` 2: 0.03 on the
ring, coast and express roads, 0.05 on the rest; before the split strips the worst was 0.061). What is left over the
class fold sits at the tangent points of graded tight curves and hairpins (with no transition
spirals the grade leaves a kink of grade·q / (r - q) at lateral offset q), where a vertical curve
starts beside a plan curve, and at the ends of tee warps on steep through roads.

**Rails and barriers.**
- A steel guard rail (posts every 16, a beam per segment) wherever the ground 6 or 10 out from the
  kerb is more than 4 under the road, or more than 25 under it 40 out or 80 under it 100 out
  (`RoadBuild.railFalls`: a fall steeper than about 1 in 1.3 beyond the verge, or a tall one, which
  the fill cone hides near the road), on every hairpin outside, and on the outside of every plan
  curve tighter than design²/21.9 (with chevron boards every 24): 26,359 studs (6,275 of them on
  tight-curve and hairpin outsides). Viaducts carry parapets instead. A run that stops 64 or less
  short of a viaduct's deck, with nothing excluded between (a tee mouth, a pad), runs on to the
  abutment line and `RAIL_OVERLAP` 4 along the parapet, its posts stopping at the line (`RailRun`
  p0..p1). Over its last `RAIL_TURN` 12 before the line it turns in, beam and CarBarrier together,
  from 4.5 beyond the kerb edge to the parapet's outer face (inner faces 0.02 outside it, the
  CarBarrier overlapping the parapet's own by 0.58), so no lane is left between rail and parapet
  onto the abutment's shoulder: the 13 railed viaduct ends (the Cinder Lands Viaduct's east end on
  the right opens into the Lava Track's mouth, where the run stops 58 short by design). The Kestrel
  Gorge Arch is the bridges builder's and is not covered: the Coast Road's rails stop 8 short of its
  south end and 24 short of its north end.
- **Pad edges** take the same rule: where the ground 6 or 10 out from a pad edge is more than 4
  under the pad, or falls by `railFalls` further out, the pad gets the same rail (beam, CarBarrier
  and posts, inner faces 4.5 out) along the edge and round its outside corners, sampled every 4 and
  joined as on the roads, except across a mouth (to the road's rail line) or where a landmarks
  rectangle holds the edge. As built: the Frostcrown Summit's south and east edges with 8 to 13 onto
  the west and north edges (261 studs; the ground falls 18 to 26 within 10 there and 64 to 139 at
  40 to 100 out), and Anvil Brink's south west corner beside the lookout platform's CarBarrier
  (22 studs; 102 under at 100 out).
- Behind every rail an invisible barrier: a Part named "Collider", `CollisionGroup = "CarBarrier"`,
  1.6 thick and 5 tall, Transparency 1, CanQuery false, CanCollide true, CanTouch false, anchored
  (the Circuit's convention: `Physics.luau` makes CarBarrier and Character non-colliding, and
  `DriveController` drops CarBarrier wheel hits).

**Crib walls** (`Island.Walls`, `IslandShape.wallAt`). Sampled every 8 studs on both sides of every
paved road, except on lifted structures and inside a tee mouth (branch half + kerb + 20 either side).
Runs are extended 8 past both ends and merged when less than 24 apart. Over each run a Slate wall
fills the 8-stud band outside the verge edge (back face on the verge edge, face 8 out, top = verge
terrain + 0.6, foot = ground - 2), one block per station step plus a coping: 1,544 studs, 256 parts
as built.

**Viaducts.** A deck the road width + 2, 3 thick, a box girder 6 deep under it (girder bottom at
deck - 9), piers every 64 (2 columns 4 × 4 and a cap, feet 4 into the terrain), parapets 2.5 tall
reaching 0.05 under the deck slab, plus a CarBarrier. Terrain stays at least 15 under the deck.

**Causeways.**
- **Glasswater** (y 6): the terrain embankment carries the road slab, with rock armour (6 to 10
  parts per 64 each side) and rails both sides.
- **Lava causeway** (Crater Road, |z + 4,650| ≤ 210): rails and CarBarriers both sides, 8 lamp posts
  (`Island.CausewayLamps`, 5 out from the kerb, alternating sides) with one PointLight each.

**Pieces and streaming.** Every 64-stud piece is one Model, `ModelStreamingMode = Atomic`, named
`<roadId>_<pieceIndex>`, under `workspace.Island.Roads.<roadId>`. Everything is anchored; markings
and kerbs have CastShadow false.

**Pads and gate plazas.** The same slab rules; pad edges carry the kerb except where a road joins.
Plazas as in §1.4.

### 3.8 Signs and furniture (roads)

Original names, no abbreviations; FredokaOne, white on dark green (directions) or dark brown
(places), at least 14 px at 50 px per stud; arrows drawn with rotated Frames.
- **Direction signs at every tee:** 2 on the through road and 1 on the branch. A turnoff names the
  place its branch leads to, or its `Island.SignDestinations` name (one name, or one for each end:
  `{ atStart, atEnd }`): the Crater Road's turnoffs read Mount Emberhold, the Anvil Road's read
  Anvil Brink, and Harebell Pass Road's read Driftwood Cove on the Frostcrown Road and Harebell Pass
  on the Coast Road. Each stands on the right of travel, 70 before the tee (searched back to 200),
  its board's inner edge 8 past the verge. The road's lateral +1, (-tz, tx), is heading x Up, the
  right of a driver going +s (the tools call it the plan's left, with +z drawn up), so on a through
  road the board stands on side `travel`, and the turn arrow is 90 (right) when the branch's side
  is the side of travel, else -90; on a branch the through road's +s end is a right turn when the
  through tangent points to the right of the branch's heading. Where the right has no clear spot
  the sign stands on the left: 4 of 39 (Ember Basin Road s 3,001, from the east to the Crater Road
  turnoff; the Sentinel Coast Road s 6,870, from the east to the Windward Ladder turnoff; the
  Frostcrown Road s 5,036, going up to the Harebell turnoff; the Anvil Road s 30, its own sign at
  Bayshore Road East). Where neither side has a spot in that search, a through-road sign takes the
  first clear spot nearer the tee, every 2 studs up to the mouth's near edge, right then left: Ember
  Basin Road eastbound at the Lava Track turnoff stands at s 1,109 on the right (the Cinder Lands
  Viaduct ends at s 1,104, its wing walls at 1,108, the mouth starts at 1,117.6), and the Anvil
  Road toward Bayshore Road East at the Anvil Climb turnoff at s 1,992.7 on the right, 28 before
  the tee. Four of the 45 have no clear spot and are not built, all on branches: the Anvil Road at
  its Coast Road end, the Anvil Climb at its start, the Crater Road at its Ember Basin Road start
  and the Windward Ladder at its Sentinel Coast Road end. `measure_island` checks every arrow and side on the boards as built
  (reader heading -LookVector, right = heading x Up) and fails a wrong arrow or more than 4 boards
  on the left.
- **Place signs** on every pad and gate ("West Gate", "Free roam starts here"), and region signs:
  one each way where a road crosses a region boundary, 30 before it on the right of travel, none
  where the right has no clear spot (47 stand; a fallback to the left would add 9 and take the
  SurfaceGuis to 136 of 140).
- **Structure name plaques** at both ends of every viaduct and causeway (bridge and arch plaques are
  the bridges builder's).
- **Bridge name signs** on the four bridge pads (Windward and Emberline, West and East Plaza): a
  22-wide brown place sign with the bridge's name where the deck leaves the pad, on the right of the
  traffic heading onto the bridge, its inner edge 2 beyond the deck slab's edge (|lateral| 35 to 57
  from the deck's axis), facing that traffic, inset from the pad edge by the first of 6, 10, 14,
  18, 24 and 30 that stands 3 clear of every lamp post and out of every other mouth (as built: 6 on
  the Emberline plazas, 10 on the Windward plazas, beside the corner lamps at lateral 55).
- **Furniture:** lamps on the gate plazas (8 each) and pads (4 each), chevron boards, parking bays.
  Each gate plaza also has a gatehouse kiosk either side of the gate sign, 10 planters with shrubs
  behind the bays and 6 more (unlit) lamp posts.
- As built: 119 SurfaceGui signs and 36 lights from the roads builder; 290 sign parts (SignPost,
  SignBoard, Plaque) beside the roads, and the 4 bridge signs' 12 parts with the pads.

---

## 4. Bridges (bridges builder)

Two Golden-Gate-style suspension bridges, original designs in red-orange paint: stepped art-deco
towers with portal struts, two main cables, vertical suspenders and a stiffening truss. No dimension
or name copies a real bridge. All numbers are in `Island.Bridges` and `Island.BridgeDeck`. The
bridges builder builds the whole bridge road (s 0..length, approach slabs included) and butt-joins
the pads.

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
| Deck section | 2 (road 95.7 at the towers; band 83..102) | 2 (road 82.7; band 70..89) |
| Portal struts {y0, y1, section} | {56,68,1} {146,156,2} {212,220,3} {270,278,4} {322,330,5} | {40,52,1} {114,124,2} {160,168,3} {204,212,4} {238,246,5} |
| Strut length (between inner faces) | 68, 69, 70, 71, 72 | same |
| Saddle housing | y 334..346, 18 × 14 | y 250..264, 18 × 14 |
| Cable saddle | 338 | 257 |
| Main-span sag | 224 (1 : 8.9; low point 114) | 159 (1 : 8.8; low point 98) |
| Deck profile | 90 at the ends, level for 150, crest to 103.3 at midspan (R 50,000) | 79, level 150, crest to 87.3 |
| Truss clearance over the water at midspan | 94.3 | 78.3 |
| Shortest side suspender | 24.4 | 26.3 |
| Paint (RGB) | 214, 74, 44 | 168, 52, 40 |

**Deck cross-section** (`Island.BridgeDeck`; |z| from the axis, y from the deck road top):

| Element | \|z\| | y |
|---|---|---|
| Roadway (4 lanes of 12 + shoulders) | 0..31.5 | top 0 |
| Slab, 3 thick; passes between the legs | 0..33 | 0..-3 |
| Concrete barrier + CarBarrier behind it | 31.5..33 | 0..2.5 |
| Service strip (lamps); ends at the leg x faces | 33..41 | |
| Stiffening truss in the cable plane; ends at the leg x faces | 41..43 | +1.5..-12 |
| Floor beams every 20 | under the slab | 7 deep, 2 wide |
| Walkway; goes round each leg | 43..51 | top +0.5, 1.5 thick |
| Walkway rail | 51..51.5 | 4 tall |
| Bump-out round each leg | walkway out to 57.5 | 10-stud aprons each side of the leg |

- **Towers.** Leg inner faces in the deck section are at 42 - 15/2 = 34.5; nothing but the slab
  passes between the legs. Each leg section is a core of (w - 2) × (d - 2) with 4 corner pilasters
  (2 × 2) and a 2-wide centre pilaster on each face that does not face the other leg, leaving 1-deep
  flutes; pilasters stop 2 under the section top. A setback band (w + 1) × (d + 1) × 2 tops every
  section. Struts are beams recessed 2 each side with two stepped fascias on each x face. Saddle
  housings with a stepped cap sit on the leg tops, each with a red Neon beacon and a PointLight. No
  two faces are coplanar.
- **Piers.** One caisson under both legs of a tower: 40 along x by 110 across, top 8, a 2 cap, in at
  least 8 of water.
- **Anchorages.** One block per cable plane, |x| from anchorX to anchorX + 100, |z - axis| 34..62,
  from 2 into the terrain to deck road + 20, with a walkway portal (|z| 43..51, 9.5 tall). The cable
  enters the front face at deck road + 16; the road over each anchorage is level.
- **Cables.** Main span y = saddle - sag·(1 - (x/towerX)²); side spans with the same curvature
  through the saddle and (anchorX, deck road + 16), falling monotonically to the anchorage. Main
  cable diameter 3.5 in straight segments every 40, cable bands 4.2, suspenders every 40 to the
  truss top. Cables, suspenders and lamps are CanCollide false, CanQuery false, CastShadow false.
- **Deck sections.** 200 long, each one Atomic model (slab, lane strips and dashes, barriers and
  CarBarriers, service strip and lamps, truss, floor beams, walkways and rails), meeting in butt
  joints with folds under 0.0005.
- **Kestrel Gorge Arch** (`Island.KestrelArch`). Coast Road s 18,920..19,144, heading +z at x 5,330,
  deck road 67 to 68. Two concrete ribs (4 wide, 5 deep) at x 5,318 and 5,342 spring at y 8 from
  skewback blocks (8 × 12 × 16, sunk 10 into the gorge walls) at z 1,943.0..2,151.0 (west rib) and
  1,941.5..2,152.0 (east rib), and rise to a crown 6 under the deck road; spandrel columns every 16.
  The bridges builder builds its deck, butt-joined to the Coast Road at both stations.
- **Plaques** at both ends of each bridge and of the arch.
- The deck's long runs (barriers, strip, truss chords, walkways, rails, edge lines) are cut into
  chords up to 100 long that sag at most 0.025 under the vertical curve, and each main cable segment
  spans two suspender intervals where its chord passes within 0.4 of the skipped node.
- As built: 5,600 parts (Windward 3,048, Emberline 2,333, the arch 219), 62 lights, 6 signs.

---

## 5. Landmarks and dressing (landmarks builder)

### 5.1 Points of interest (`Island.POIs`)

Heights come from `IslandShape.height`, or the pad top on pads.

| Id | At (x, z) | What |
|---|---|---|
| FrostcrownLookout | (-3072.0, 3036.1), SUMMIT landmarks rectangle | A 40-tall timber and stone lookout tower (24 × 24) with stairs, a railed top, a railed yard (rail + CarBarrier) and a name board |
| HarebellPassSign | (-3910, 150) | A large carved place board "Harebell Pass", at least 8 clear of the verge |
| DriftwoodPier | root (-5636, -900) | `Island.Pier`: deck top 4, 12 wide, x -5,636 to -5,836, then a 30 × 36 end platform; piles 1.2 thick every 16 from the bed - 4; a stone abutment sunk to -2; 3 bollards across the root; 2 moored boats |
| LavaPlume | (-490, -4610) | A Persistent model `PlumeVent` with one invisible anchored part at y 466 carrying a `ParticleEmitter` with the built-in soft smoke texture (`rbxasset://textures/particles/smoke_main.dds`) and a built-in `Smoke`. The smoke rises to about 1,150. No uploaded asset |
| (lava glow) | `Island.LavaLights` | 6 orange PointLights (Range 60, no shadows) at y 461 on a radius-110 ring round the crater centre, each at least 60 off the causeway, tagged `IslandLava` |
| AnvilBrink | (2592, 1010), BRINK landmarks rectangle | A lookout platform with a west-edge railing and its CarBarrier, 2 viewers and a name board |
| WindFarm | `Island.Turbines` (8) | Turbines on the mesa top, at least 40 clear of roads; rotors tagged `IslandRotor` (attribute Rpm 12) |
| BeaconLighthouse | (4700, -3720) | A stone plinth (radius 14, top 4) on the Beacon Point beach, a 60-tall white and red tower and a keeper's hut; the lamp housing is tagged `IslandBeam` |
| GullRock | (620, 2250) | A terrain islet with 3 seabird posts |
| BrightwaterStraight | (2300, 0) | A place sign "Brightwater Straight", at least 8 clear of the verge |

### 5.2 Dressing

- **Trees** (a trunk cylinder plus 2 or 3 canopies) only on Grass or LeafyGrass under 30° and above
  6, more than 12 outside any road corridor, pad, plaza or crib wall, clear of every viaduct and arch
  end, clustered by the forest noise and placed with `Random.new(Island.SEED)`. **Rocks** of 1 to 3
  parts on Rock and Slate. About 2,100 trees in all.
- 9,000 parts, at most 1,500 in any 1,024 circle (827 measured, the offline scatter). Every part sits
  0.5 into the ground at its lowest corner.
- Atomic models of one 256 cell each, under `workspace.Island.Landmarks.Dressing`.

### 5.3 Persistent silhouettes

Runtime-built models cannot use `ModelLevelOfDetail` StreamingMesh, so each builder makes its own
`Persistent` low-part silhouettes under `workspace.Island.Silhouettes`: the four massifs (Frostcrown,
Mount Emberhold, Stormhorn Ridge, The Anvil) as sheets of 256 cells, each cell 2 triangles of 2
wedges with vertices under the final ground (lowered until every triangle interior stays at least 2
under it), the plume vent, and each bridge's towers, cables and deck (the truss as two girders; it
shows from `ShowBeyond` 450 of the camera on, or from the streamed radius when that is less). 857 parts (cap 900), tagged
`IslandSilhouette`, CanCollide, CanQuery and CastShadow false. The client hides them where its own
terrain has streamed in (the far view's probed radius) and, until that is measured, within
`Island.Streaming.silhouetteHide` 800 of the camera.

### 5.4 Far view

The server computes a coarse 256-stud mesh of the island once (`Island/FarView`, 1.5 s offline) and
publishes it as `ReplicatedStorage.IslandFar` (a 27,617-character StringValue). The client
(`Controllers/IslandFar`) builds it locally as wedges in the terrain colours, with far sea tiles 5
under the water (`Island.FarView`) and a stand-in slab for the hub, and shows each cell only where
its own terrain has streamed out, probing with `Terrain:ReadVoxels` every 0.5 s within 3,000. The
mesh lies under the real ground and sea everywhere.

---

## 6. Free roam

The player-facing rules are in DESIGN.md "Free roam"; the code is `Services/VehicleService`
(Roam mode), `UI/Roam`, `Controllers/DriveController` and `Controllers/IslandFX`.

### 6.1 Modes

`VehicleService.Mode` is "Plot", "Race" or "Roam". `Laps` counts Plot only and `RaceHud` shows no
clock off the own plot. Roam earns no lap or race cash; plot income and playtime rewards keep
running.

### 6.2 Entry

- **ROAM** (`UI/Roam`, side menu after PADDOCK) opens the FREE ROAM picker and invokes
  `RoamVehicle(vehicleId)`. While `IslandReady` is not set it reads "The island is still forming:
  64 %" (from `IslandProgress`); if the build gave up (`IslandError` without `IslandReady`) it reads
  CLOSED. Both texts are in `Island.RoamText`.
- **`VehicleService.spawnRoam`** checks a 1.5 s throttle, `canUse`, that the player is not entered in
  or driving a Grand Prix, and that the island is ready. It picks the gate (`IslandShape.gateForPlot`),
  the first bay with no vehicle within 20 (then the other gate; with all 16 taken, "All spawn bays
  are busy. Try again in a few seconds."), streams the bay in (`RequestStreamAroundAsync`,
  `Island.Streaming.requestTimeout` 6 s), builds the car at `IslandShape.gateBay` with Mode "Roam" and
  seats the driver.
- **On foot** the footbridges reach the plazas; characters are never bounded.

### 6.3 Leaving

Getting out parks the car with a Drive prompt (E) on a clear spot beside it; it is removed when its
owner spawns anything else, goes home, leaves, or stays more than 60 away for 120 s. PADDOCK
(`GoToPlot`) calls `endRoam` and goes home. A new season removes Roam cars like plot cars.

### 6.4 Resets

**Client** (R, D-pad down, RESET, flip recovery): `RoadPath.nearest(x, z, 600)`, onto
`RoadPath.surfaceY` + the reset height on the player's side of the centre line, facing whichever
tangent is closer to the heading. With no road within 600: the nearest pad within 3,000 (all are
depots), 3 over its top; failing that, the gate bay.

**Server guard** (4 Hz) for Roam cars:

| Rule | Trigger | Action |
|---|---|---|
| Hub box | inside \|x\| < 1,328 and \|z\| < 1,300 at any height (the flying car excepted: §6.5) | back to its gate bay |
| Water | a ground car's chassis under `WATER_Y` + 4 over `IslandShape.isWater` ground for 1 s; backup under `WATER_Y` - 4 anywhere outside the hub | nearest road |
| Lava | `IslandShape.lavaAt`: on the lava surface (about radius 195 of the crater centre) and under lake + 5 | the causeway at once (the nearest road if no Crater Road is built) |
| Map edge | \|x\| or \|z\| over `MAP_HALF` 7,400, or under `MAP_FLOOR` -60 | nearest road, else nearest pad |
| Speed | over 1.35 × top speed + 20, with strikes | measured on horizontal speed only |

A reset that moves a car more than `Streaming.farReset` 512 runs in its own task: it streams the
target in first, then pivots the car.

The same guard checks every player on foot (not seated): feet (the HumanoidRootPart centre less 3)
in the lava lake put them straight back on the causeway with the same message, no damage (the
nearest road, as for a car, if no Crater Road is built). Getting
out of a flyer over the lake is refused ("Fly over solid ground to get out"), as over the sea.

### 6.5 Flight

- A Roam Aero-Formula flies inside |x|, |z| ≤ `FLIGHT_HALF` 7,000, under `FLIGHT_CEILING` 1,200 and
  at least 10 over the ground or the sea. The highest ground is 986, tower tops 346, the plume about
  1,150.
- **Handover.** A plot flyer may cross the hub box under 440; past it, under 1,200, it becomes a Roam
  car and keeps flying, its driver and its network owner. A Roam flyer that comes back over the
  paddocks under 420 becomes a plot car again; higher up it is put back just outside the hub box.
  While free roam is closed, or the player is in the Grand Prix, it is turned back.
- The client takes its ceiling from the model's `Mode` attribute (1,200 in Roam, 420 on plots).
  `VehiclePhysics.DEFAULT_CEILING` stays 420.

### 6.6 Streaming

| Workspace property (set by the bake, mirrored in `default.project.json`) | Value |
|---|---|
| `StreamingEnabled` | true |
| `StreamingMinRadius` | 256 (`Island.Streaming.minRadius`) |
| `StreamingTargetRadius` | 1,024 |
| `StreamOutBehavior` | Opportunistic |
| `StreamingIntegrityMode` | MinimumRadiusPause |

Road pieces, deck sections, towers, landmarks and dressing cells are Atomic; silhouettes and the
plume vent Persistent; the player's own car PersistentPerPlayer.

### 6.7 Client driving additions

- **Startup.** `IslandFX.init` calls `IslandShape.init` with a yield between rows in a task; nothing
  queries `height`, `isWater` or `regionAt` until `IslandShape.ready()`.
- **Safety net** (Roam, at most 10 Hz): when every wheel cast misses and the chassis is under the
  island ground, the car is lifted to the higher of the ground and `RoadPath.nearest(x, z, 40)`'s
  surface, plus its rest height.
- **Hill-hold** (every mode, ground vehicles): under 1 stud/s forward, at least 2 wheels down, the
  contact normal more than 0.5 % off vertical and no throttle: `input.hold` (full brakes, drive cut).
  Reverse only on a fresh brake press at a standstill.
- **Region banner** (`IslandFX`): `regionAt` at 4 Hz, NOW ENTERING on change.
- **Night** (`IslandFX`): own and nearby cars (up to 4 within 350) get a local SpotLight and a nose
  glow.

---

## 7. Generation, timing and boot order

### 7.1 What is built where

| Thing | Module | When |
|---|---|---|
| Terrain (land, sea bed, water) | `Island/Terrain` from `IslandShape.sample` | Baked into the place; the runtime fallback runs only when the stamp differs |
| Roads, pads, plazas, quay and end walls, crib walls, footbridges, viaducts, causeways, rails, flares, signs, lamps | `Island/Roads` | Every server start |
| Bridge roads, both suspension bridges, the Kestrel arch, their silhouettes | `Island/Bridges` | Every server start |
| POIs, lava lights, plume, wind farm, lighthouse, pier, dressing, mountain silhouettes | `Island/Landmarks` | Every server start |
| The far-view mesh | `Island/FarView` (shared) | Once, after the parts |

`workspace.Island` holds Roads, Bridges, Landmarks and Silhouettes (Persistent). Delete it in Edit
before Play or saving, as with `workspace.World`. The modules live in `src/server/Island/`, not
`src/server/Build/`, so PlotBuild never loads them.

### 7.2 Terrain generator

- **Stamp** on `workspace.Terrain`: `IslandVersion`, `IslandRoadsVersion` and `IslandChecksum` (64
  `sample` heights at %.1f: 4 stations on each of the 16 roads, 10 beyond the left verge edge).
  `Terrain.isBaked()` is true only when all three match. The checksum does not sample everywhere,
  which is why every ground change bumps the version.
- **Clear first:** the bake and the fallback both start with `Terrain:Clear()`.
- **Chunks:** 128 × 128 (32 × 32 columns): land chunks inside ±2,048 by distance from the hub, then
  the rest, then the open sea. Per chunk the candidate pieces once (`RoadPath.piecesIn`), 33 × 33
  samples one row at a time (yielding between rows when a slice is used up), `FillBlock` solid from
  -64 up to the chunk's minimum - 8, then `WriteVoxels` over [min - 8, max + 4] in y-slabs of at most
  65,536 voxels, water where h < -3 outside the Air. The open sea beyond 1,400 off the land is
  `FillBlock` water and Sand in 512 tiles.
- **Bake** (`tools/dev/bake_island.luau`, Edit, through the sync loader): clears, writes every chunk,
  sets the streaming properties and the terrain colours, and stamps. About 4 to 5 minutes (Edit has
  no native code). Then save.
- **Runtime fallback:** a flat sea at once, then `Terrain.generate(Island.Budget.sliceMs = 8)` in a
  server task, the ±2,048 square first, `IslandProgress` 0 to 1. ROAM stays closed until it is done.
  Only the bake stamps.

### 7.3 Timing

Measured with the CLI and `--codegen`; servers are about 2 × slower.

| Item | Measured |
|---|---|
| Height function | 3.8 µs per column island average; a sample of 39 land chunks averages 5.2 ms (4.8 µs per column); worst chunk 22.7 ms (the Ladder's north face), 0.69 ms per 33-column row |
| Columns | 6.07 M (land + 300 margin at 4 studs): 29 s of height evaluation here |
| Fallback wall time | 8 ms per Heartbeat: about 3 to 8 minutes of server time |
| Parts | offline, the three builders in 7.0 s (Roads 7.0 s, Bridges 1.7 s, Landmarks 6.0 s, in parallel slices), the far view 1.5 s; the island is ready about 9 s after the build starts on a baked place (offline) |

### 7.4 Boot order (`Main.server.luau`)

`WorldHub.build`, `WorldHub.lighting`, `DayNight.init`, `WorldHub.sea` (delegates to
`Terrain.ensureSea()`, a no-op when baked), then `IslandBuild.start()`, non-blocking, and the rest
of the services. `IslandBuild.start` spawns one task: it creates `workspace.Island`, runs
`IslandShape.init` over frames, requires each builder on a frame of its own (each compiles native
code; Roads about 75 ms on a server), runs Roads, Bridges and Landmarks interleaved in 8 ms slices
(shares 0.55, 0.07 and 0.38, nearest the hub first), generates the terrain if it is not baked, computes
the far view and sets `IslandReady`. A Roads failure keeps ROAM closed (`IslandError` says why); a
Bridges or Landmarks failure only warns. The hub runs whatever happens.

### 7.5 Lighting and sea

- `WorldHub.sea()` keeps its signature and delegates to `Terrain.ensureSea()`.
- Atmosphere: density 0.3 to 0.26, haze 1.4 to 1.1, offset 0.2 to 0.25; DayNight's dusk and night
  atmosphere scale by the same ratios (dusk density 0.31 and haze 1.7, night 0.22 and 0.63). Clouds
  are unchanged. WaterTransparency is 0.3 (was 0.45), so the deep straits read dark over the Mud bed.
- High air (`Island.HighAir`, client `IslandFX`): Atmosphere Density and Haze fall to 0.62 and 0.36
  of the ground values from camera Y 150 to Y 700, so the summits look out over a clear island.

---

## 8. Module layout and APIs

### 8.1 Shared (`src/shared`)

```lua
-- Config/Island.luau (pure data)
Island.VERSION = 6; Island.NAME = "Emberfrost Island"; Island.SEED = 7341
Island.WATER_Y = -3; SEA_HALF = 8192; MAP_HALF = 7400; MAP_FLOOR = -60; FLIGHT_HALF = 7000
Island.FLIGHT_CEILING = 1200; BEDROCK_Y = -64; VOXEL = 4
Island.Hub, Gates, MIDDLE_PLOTS, RoamText, Footbridges, Land, WaterCuts, Coast, Peaks, Ridges, Erosion,
Island.Tables, Volcano, Mesa, Islets, Materials, MaterialColors, FarView, Pads, RoadClasses, FastCrest,
Island.HairpinCore, TeeCurve, RoadEnds, RoadBuild, Walls, Stacks, Faces, Roads, SignDestinations, BridgeDeck,
Island.Bridges, Regions, POIs, Pier, CausewayLamps, LavaLights, KestrelArch, PadLayouts, Turbines,
Island.HighAir, Island.Streaming, Budget
Island.RoadEnds = { pad = 30, tee = 40, trail = 8 }
Island.RoadBuild = { sagitta = 0.18, maxChord = 64, minChord = 8, minVChord = 4, maxSplit = 6,
    splitFold = 0.8, skirt = 4, skirtDrop = 0.95, flare = 20, railPost = 16,
    railFalls = { { 40, 25 }, { 100, 80 } } }
Island.SignDestinations: { [roadId]: string | { atStart: string, atEnd: string } }
export type Peak, Ridge, TableLand, Islet, Region, Pad, RoadEnd, RoadPoint, Alignment, RoadDesign,
    RoadClass, Stack, Face, BridgeDeck, SuspensionBridge, POI, PadRect
export type Alignment = { plan: { { number } },     -- {x, z, r}
    profile: { { number } },                         -- {s, y} or {s, y, R}
    hairpins: { { number } },                        -- {s0, s1}
    structures: { { any } }? }                       -- {kind, s0, s1, name}; the fitter adds lifts

-- Config/IslandRoads.luau (generated by tools/island_fit.luau)
IslandRoads.VERSION = 6
IslandRoads.Roads: { { id, name, class, kind, plan: { { number } }, profile: { { number } },
    structures: { { any } }, hairpins: { { number } }, from: any, to: any } }
IslandRoads.Faces: { { stack: string, ox, oz, ux, uz, vx, vz, u0, u1, W, y0, y1, margin, blend } }
IslandRoads.Junctions: { { [string]: any } }  -- pad ends and tees {road, s, side, branch, at, x, z, y}

-- Island/IslandShape.luau
IslandShape.Zone  -- Land 0, Hub 1, Road 2, Verge 3, Trail 4, Volcano 5, Crater 6, Lava 7, MesaTop 8,
    -- MesaCliff 9, Headland 10, Plaza 11, Sea 12, Harbour 13, Lagoon 14, Gorge 15, Cut 16, Fill 17,
    -- Islet 18, Bridge 19, Wall 20
IslandShape.PAD_UNDER = 1.5; VERGE_UNDER = 0.7; CUT_REACH = 180; CONE_REACH = 205; FILL_SLOPE = 0.5
IslandShape.END_WALL_X = 1516.5
IslandShape.init(yield: (() -> ())?): ()
IslandShape.ready(): boolean
IslandShape.outline(): { { number } }
IslandShape.landSD(x, z): number
IslandShape.natural(x, z): (number, number, number)                -- h, zone, landSD
IslandShape.sample(x, z, pieces: { number }?): (number, number, number)  -- {} = no roads
IslandShape.height(x, z): number
IslandShape.designed(x, z): (number, number)                       -- natural with the faces graded in: h, zone
IslandShape.fillAt(path, s): (number, number, number)              -- fill (centre or kerb), centre fill, zone
IslandShape.wallAt(path, s, side): (boolean, number, number, number) -- needed, top, foot, step
IslandShape.boxBed(ax, az, nat): number
IslandShape.plazaTop(x, z): number?
IslandShape.vergeDepth(e): number
IslandShape.cutRise(e): number
IslandShape.fillDrop(e): number
IslandShape.isWater(x, z): boolean                                 -- never in the hub
IslandShape.lavaAt(x, y, z): boolean                               -- on the lava surface (r about 195), y < lake + 5
IslandShape.inHub(x, z): boolean
IslandShape.material(zone, h, slope, x, z, d): string
IslandShape.regionAt(x, z): Island.Region
IslandShape.gateBay(g, b): (number, number, number, number)        -- x, y, z, headingDeg
IslandShape.gateForPlot(plotIndex): number?

-- Island/RoadPath.luau
RoadPath.STEP = 8; RoadPath.HAIRPIN_TAPER = 24
RoadPath.data(): any
RoadPath.make(def: RoadDef): Path
RoadPath.curveLengths(pvS, pvY, crestR, sagR, pvR?): ({ number }, { number }, { number })  -- lengths, needs, radii
RoadPath.all(): { Path }
RoadPath.get(id): Path?
RoadPath.eval(path, s): (x, y, z, tx, tz, grade, curvature)
RoadPath.planAt(path, s): (x, z, tx, tz, curvature)
RoadPath.heightAt(path, s): (y, grade)
RoadPath.surfaceY(path, s, q): number          -- top at lateral q (left +), warps included
RoadPath.warpSlope(path, s): number            -- dy/dq from tee warps
RoadPath.warpTwist(path, s): number            -- change of that cross slope per stud
RoadPath.halfAt(path, s): number               -- kerb edge to centre
RoadPath.vCurveR(path, s, edge): number        -- vertical radius; at the inner kerb edge if edge
RoadPath.flares(): { Flare }
RoadPath.flareWidth(r, a): number
RoadPath.structureAt(path, s): Structure?
RoadPath.sideAt(path, s, x, z): number         -- +1 left, -1 right
RoadPath.piecesIn(x0, z0, x1, z1, margin): { number }
RoadPath.piecesNear(x, z, radius): { number }
RoadPath.pieceNearest(id, x, z): (Path?, s, dist, y, Structure?, half, q)
RoadPath.nearest(x, z, maxDist): (Path?, s, dist, y)
export type Structure = { kind, s0, s1, name, clearance, lift }
export type Flare = { road, branch, side, s, dir, r, x, z }
export type Path = { id, name, class, kind, width, kerb, verge, design, crestR, sagR, hairpinHalf, length,
    elements, vertexS, pvS, pvY, pvL, pvR, structures, warps, hairpins, n, xs, zs, ys, ss }

-- Island/FarView.luau
FarView.CELL, HALF, N, SEA_Y, MATERIALS
FarView.compute(yield?): Data; encode(data): string; decode(s): Data?
FarView.vertex(data, i, j); drawn(data, ci, cj): boolean; heightAt(data, x, z): number?
```

### 8.2 Server (`src/server/Island/`)

```lua
Terrain.CHUNK (128), Terrain.OPEN_BED, Terrain.MATERIAL_COLORS
Terrain.chunks(step?): { Vector2 }             -- inside +-2048 first, then hub-outward
Terrain.writeChunk(origin: Vector2, sliceMs: number?)
Terrain.clear(); Terrain.ensureSea(): boolean; Terrain.applyColors()
Terrain.generate(sliceMs, onProgress?)         -- clears first; yields
Terrain.checksum(): string; Terrain.isBaked(): boolean; Terrain.stamp()

Roads.build(parent, sliceMs): Model            -- "Roads"
Bridges.build(parent, silhouettes, sliceMs): Model
Landmarks.build(parent, silhouettes, sliceMs): Model

IslandBuild.start(); IslandBuild.ready(): boolean; IslandBuild.whenReady(); IslandBuild.progress(): number
```

### 8.3 Services and client

- `Services/VehicleService.luau`: Mode "Roam", `spawnRoam(player, vehicleId)` (Remote
  `RoamVehicle`), `endRoam(player)`, `roamCar(player)`, the guard's Roam branch, the flight box, the
  terrain-aware clamp, the Aero-Formula handover, the exit prompt and the closed answer
  (`Island.RoamText.closed`).
- `Services/Lobby.luau`: GoToPlot calls `endRoam`.
- `UI/Roam.luau`: the ROAM button and the FREE ROAM picker.
- `Controllers/IslandFX.luau`: region banner, rotors, lighthouse beam, lava flicker, silhouette
  hiding, headlights. `Controllers/IslandFar.luau`: the far view.
- `Controllers/DriveController.luau`: the Roam reset, the flight ceiling, the safety net, hill-hold.

**Tags and attributes:**

| Name | Kind | Set by | Meaning |
|---|---|---|---|
| `IslandRotor` (attribute `Rpm`) | tag | landmarks | a rotor the client spins |
| `IslandBeam` | tag | landmarks | the lighthouse lamp the client rotates |
| `IslandSilhouette` | tag | landmarks, bridges | a part the client hides near the player |
| `IslandLava` | tag | landmarks | a lava PointLight the client flickers |
| `CarBarrier` | CollisionGroup (Part "Collider", Transparency 1, CanQuery false, CanCollide true, anchored) | roads, bridges, landmarks | an invisible vehicle collider; characters pass through |
| `NightLight`, `NightNeon` | tags (DayNight) | roads, bridges, landmarks | lamps and Neon lit at night |
| `IslandReady`, `IslandProgress`, `IslandError` | workspace attributes | IslandBuild | build state |
| `IslandVersion`, `IslandRoadsVersion`, `IslandChecksum` | Terrain attributes | Terrain (bake) | the bake stamp |

### 8.4 Tools

| Tool | What |
|---|---|
| `tools/island_fit.luau` | Fits `Island.Roads` into `Config/IslandRoads` (`-a report` for the fit notes) |
| `tools/check_island.luau` | The acceptance check (§2.5) |
| `tools/measure_island.luau` | Builds every island part offline with the real builders under a mocked Roblox; counts them by group, road, bridge, circle and gate against `Island.Budget` and `tools/lib/island_cal.luau`; measures the asphalt folds as built (fails where a road folds by more than twice its class fold); checks every direction sign's arrows and every road sign's side on the boards as built, and a CarBarrier over every fall beside a road or pad edge; fails when the build no longer matches `CAL.measured` and prints the block to paste |
| `tools/lib/island_cal.luau` | The part model's calibration: scales per road, class and group, and the last measured counts |
| `tools/dump_island.luau` | Grids, roads and metadata for the map previews |
| `tools/test_roam.luau`, `tools/test_island_build.luau` | Free roam rules; the boot task |
| `tools/dev/bake_island.luau` | The Edit-mode bake |

---

## 9. Budgets

Set in `Island.Budget`; measured by `tools/measure_island.luau` and modelled by `check_island`.

| Budget | Limit | Measured |
|---|---|---|
| Island parts | 75,000 (check margin 300) | 63,590: Roads 47,358 (segments 44,883, walls 256, pads 412, plazas 650, footbridges 108, flares 207, armour 332, signs 290, other 220), Bridges 5,600, Landmarks 9,747 (dressing 9,000), Silhouettes 885 |
| Island parts in any 1,024-stud circle | 14,000 | 10,289 at (-3,584, 3,328), the Windward Ladder's windings under the summit, + 885 Persistent = 11,174 |
| Gate circles, hub included | 14,000 | West Gate 1,963 island + 885 + hub 6,497 = 9,345; East Gate 1,445 + 885 + 5,451 = 7,781 |
| Persistent parts | 900 | 885 |
| Lights (no shadows) | 170, 40 per circle | 110, 26 |
| SurfaceGuis | 140, 30 per circle | 133, 14 |
| Dressing | 9,000, 1,500 per circle | 9,000, 1,048 |
| Height function | island average ≤ 10 µs per column with native code | 3.8 µs (4.8 on land chunks; load-sensitive) |
| Generation (fallback) | 180 s of server CPU; 8 ms slices; the ±2,048 square within 20 s | about 3 to 8 minutes of wall time |
| Client memory, island share | 160 MB | estimated about 50 MB at the target radius |

Segment parts by road (after the merged runs, which took 1,912): anvil 1,518, anvil_climb 1,550,
bayshore_e 2,986, bayshore_w 2,898, brightwater 852, coast 6,657, crater 6,363, ember_basin 2,667,
frostcrown 6,096, harebell 2,132, ladder 7,336, sentinel 3,285, sunrise 531 (and 12 for the car
bridges). They include the split strips, the shorter joints in
vertical curves and across tee warps, the rails over steep falls and the rail turns at the viaduct
ends (the pad rails count with the pads: 34 parts). The winding roads take 9,068 fewer road parts
than master's switchback stacks (57,845). The hub and circuit add 11,580 parts.

---

## 10. Verification

- **Every change:** `selene src` (0 errors, 0 warnings); `luau --codegen tools/check_island.luau`
  passes; `tools/measure_island.luau` matches `tools/lib/island_cal.luau` (paste its block and refit
  the scales `check_island -a verbose` names); `test_roam`, `test_island_build`, `test_physics`,
  `test_progress`, `check_tracks`, `check_circuit` and `test_touch_look` pass.
- **Ground or road change:** bump `Island.VERSION`, refit, check twice if `Island.Faces` changed,
  re-render the previews, and bake again before shipping.
- **Builds:** every model is screenshot-reviewed from all angles before shipping: no z-fighting
  (`tools/dev/zscan2.luau`), gaps, floating or clipping.
- **Gameplay** (never while the owner is playing): drive every road class with a bike, a kart, an F4
  and a GP-1, the fast crests at full speed, hill-hold on a 10 % leg, ROAM from both gates and with
  all bays taken, the water, lava and hub resets, a flight from the summit pad, streaming at a phone
  radius.

---

## 11. Studio check plan

For VERSION 6 after a fresh bake. Nothing below has been run on VERSION 6.

0. **Before you start.** The owner must say Studio is free: never move their character or run drive
   tests while they play. Screenshots need the Mac screen unlocked. Open `build/PaddockTycoon.rbxlx`
   with File > Open from File and get the Studio id from `list_roblox_studios`. `HttpService.HttpEnabled`
   and `Workspace.StreamingEnabled` must be true.
1. **Sync.** Serve the repo (`python3 -m http.server 34999 --bind 127.0.0.1 --directory ~/Documents/paddock-tycoon`),
   run `python3 tools/bundle.py`, then in Edit: `local H=game:GetService('HttpService'); H.HttpEnabled=true; loadstring(H:GetAsync('http://127.0.0.1:34999/tools/sync.luau'))(); return _G.sync()`.
2. **Bake in Edit.** `loadstring(H:GetAsync('http://127.0.0.1:34999/tools/dev/bake_island.luau'))(); return _G.islandBake.start()`.
   Poll `return _G.islandBake.status()` about every 30 s until done (4 to 5 minutes), then
   `return _G.islandBake.verify()`: every line must pass, `isBaked` true, `IslandVersion` 6.
3. **Save.** Delete `workspace.World` and `workspace.Island` in Edit, then `save_place`.
   `grep -c IslandChecksum build/PaddockTycoon.rbxlx` must be 1 or more.
4. **Play.** The server output must show `[IslandBuild] parts in ...`, `terrain baked`, `Roads 48,777
   parts 36 lights 113 signs`, `Bridges 5,600 parts 62 lights 6 signs`, `Landmarks 9,747 parts 12
   lights 8 signs`, `Silhouettes 857 parts`, then "island ready", and no "not baked" warning.
   `IslandReady` true, `IslandError` nil, `ReplicatedStorage.IslandFar` set.
5. **Camera for screenshots.** Before each shot, on the server: anchor the character, pivot it to the
   target and `RequestStreamAroundAsync(camera)`, wait 3 s; on the client bind a RenderStep at
   `Enum.RenderPriority.Last.Value + 50` that sets a Scriptable camera, then `screen_capture`;
   afterwards unbind, set CameraType to Custom and unanchor. Set the time with `/time day` or
   `/time night`.
6. **The new mountain roads**, by day (camera, then look-at point):
   - Frostcrown Road hairpin 1 (-4000,280,-1450) to (-4154,186,-1592);
   - the saddle and the Harebell Pass Road turnoff (-3700,400,150) to (-3880,316,0), and the pass
     bend (-4150,380,120) to (-3975,311,-19);
   - the east traverse and the fill toe above it (-2650,640,2700) to (-2816,557,2805);
   - hairpin 2 (-2850,720,3700) to (-3014,644,3612), where the East Face Viaduct ends 35 studs into
     the hairpin (s 9,264; the hairpin starts at 9,229): the deck, parapets and abutment in the
     widening, and the chevron board and rail beyond it;
   - the summit traverse under the pad, where the cliff was (-2780,800,2880) to (-2938,713,2955),
     and from the pad looking down (-3060,836,3010) to (-2938,713,2955);
   - the top hairpin on the terrace (-3550,850,2700) to (-3691,775,2810);
   - Windward Ladder hairpin 1 (-3450,800,3000) to (-3584,730,3092) and hairpin 4 (-2900,460,3900)
     to (-3042,389,3999);
   - the Crater Road south thread (-600,350,-3900) to (-731,271,-4015); the Anvil col (4150,260,1700)
     to (4298,184,1778);
   - the Harebell Pass Road turnoff signs: Driftwood Cove on the Frostcrown Road (the sign for
     drivers coming down stands at s 5,336, 230 before the turnoff, on their right; the one for
     drivers going up at s 5,036 stands on their left, the turnoff's side), Harebell Pass on the Coast
     Road at s 1,900;
   - every direction sign's arrows and side (they all pointed the wrong way, and most stood on the
     driver's left, before this version; `measure_island` now checks them on the boards as built):
     the West Gate turnoff on Bayshore Road West (-1540,20,-120) to (-1540,10,0), where the sign for
     drivers heading north stands west of the road and its Frostcrown Summit arrow points right; the
     4 boards still on the left (Ember Basin Road s 3,001 (-329,40,-3381), the Sentinel Coast Road
     s 6,870 (-3198,32,4929), the Frostcrown Road s 5,036 (-3832,320,-73), the Anvil Road s 30
     (2392,20,1874)); the region signs, which moved to the right of travel (47);
   - the guard rails on the Frostcrown Summit pad's south and east edges and round its corners
     (camera (-3000,860,2950) looking at (-3100,828,3000)), and the short rail at Anvil Brink's south
     west corner beside the lookout platform's barrier (2560,420,940) to (2578,400,958);
   - the rails the fall rule added (`RoadBuild.railFalls`), for example the summit traverse beyond
     its viaduct, s 9,732..10,324 on its left;
   - the made ground that falls away steeper than 70° (`check_island` reports 4 stretches): the left
     of the top hairpin, camera (-3632,800,2813) looking at (-3761,725,2898), where the Frostcrown
     Road's cut bank makes a ridge about 28 high 30 out from the verge and the Windward Ladder's cut
     cone falls about 52 at 70° to 75° below it (s 10,844, left); the step on the left of hairpin 2
     at (-2994,640,3571) (s 9,324..9,348); the fall on the right of the last leg beside the summit
     pad at (-3165,796,2974) (s 11,380). Decide whether the ground needs softening;
   - the guard rails that run on to a viaduct's abutment, turned in over their last 12 to the
     parapet's outer face, and 4 along its parapet: the East Face Viaduct's start (s 7,792,
     (-3295,502,2522)), the Stormhorn Ridge Viaduct's end (Bayshore Road East s 776, (2193,67,2831))
     and the Sentinel Coast Viaduct's end (s 4,568, (-5030,27,3647)): the turn, the beam end against
     the parapet, the last post on the abutment line, the posts in the turn on the kerb's outer edge,
     no z-fighting and no beam standing clear of the deck edge;
   - the version 5 fits kept as baked: Bayshore Road East's 0.02 rad heading jump at s 40
     (1780,90,3400) and Bayshore Road West's kerb fill over 40 at s 348..428 (-1857,87,3065);
   - the ground beside the fitted roads where version 6 moved it (the roads themselves are version
     5's, entry for entry, but the old stack faces and tee sites went and new tees came): the Coast
     Road's north side at s 6,976..7,896, under the old Crater South stack face (up to 9 higher 12
     out, 24 at 24 out, 41 at 40 out), camera (-437,110,-5920) looking at (-437,55,-5790); Ember
     Basin Road's south side at s 2,480..3,376, under the old Crater North stack face (9, 20 and 37
     higher), camera (-403,100,-3350) looking at (-403,40,-3480); the Sentinel Coast Road's south
     side at s 6,080..6,856, the new Windward Ladder tee (7 lower 12 out, 24 at 40, 44 at 80), camera
     (-3593,100,4920) looking at (-3593,36,4790); Bayshore Road West at s 192..312, the old Windward
     Ladder tee, now gone (13 higher 40 out, 27 at 80), camera (-1880,150,3190) looking at
     (-1805,88,3190); Bayshore Road East at s 1,760..1,840, the Anvil Road tee, camera
     (2250,80,1854) looking at (2331,17,1854). The roads builder's newer rules also changed those
     roads' parts: the Sentinel Coast Road has about 356 more studs of guard rail (fall rule),
     Brightwater Road 117 more segment parts (split strips), the Coast and Sentinel Coast roads about
     89 more each;
   Look for z-fighting, gaps between asphalt strips (the split strips on graded curves and tee
   warps), terrain through the road, floating skirts and steps at joints.
7. **Regions, bridges and the seam** (unchanged from VERSION 4): Windward mid-span (0,170,2850) to
   (0,140,3500); Emberline mid-span (0,140,-1750) to (0,110,-2350); Kestrel Gorge Arch (5640,40,2047)
   to (5330,22,2047), and its ends, where the Coast Road's rails stop 8 short of the south end
   (5330,67,1935) and 24 short of the north end (5330,68,2159); seam west channel (-1185,70,-980) to (-1185,4,0); West Gate plaza
   (-1130,65,0) to (-1430,17,0); East Gate plaza (1430,65,300) to (1430,17,0).
8. **Pads and points of interest.** Frostcrown Summit (-2818,904,3052) to (-3118,836,3052); Anvil
   Brink (2930,476,1088) to (2640,408,1010); lava causeway (-400,548,-4350) to (-400,480,-4650);
   Glasswater Causeway (3764,74,-4337) to (3444,16,-4337); Driftwood Pier (-5926,59,-822) to
   (-5636,11,-900); Beacon Lighthouse (5000,80,-3720) to (4700,12,-3720); wind farm (3847,518,1347)
   to (3600,410,1100). The one skirt wedge left out as buried is `ladder_17` at (-3603, 729, 3136):
   check for a gap there.
9. **Night.** `/time night` by the Frostcrown Road's hairpin 1 (-4154,186,-1592) and the Crater Road
   (-731,271,-4015): centre-line dashes and chevron bars glow, bridge lamps on, headlights on a Roam
   car. `/time day` turns them off.
10. **Far view.** From the summit pad (-3118,830,3052), camera (-2950,900,2980) looking at
    (1000,0,-2000): FarLand wedges in terrain colours past about 1 km, the FarHub slab and the
    FarSea, no void. For a phone radius set StreamingTargetRadius 256 in Edit, play, repeat, and
    restore 1024 before any save.
11. **Z-fighting scan** on the server in Play: `_G.zsRoot = workspace.Island; _G.zsCap = 4000; loadstring(H:GetAsync('http://127.0.0.1:34999/tools/dev/zscan2.luau'))()`.
    Expect 0 pairs that differ in colour or material.
12. **Drive test** with a Roam car. ROAM from plot 1 to the West Gate (-1430,17,0). The Frostcrown
    Road west and up the ridge flank, round hairpin 1 (-4154,186,-1592), north onto the saddle
    (-3867,316,0); left onto Harebell Pass Road, round the pass bend and down the sweep to the Coast
    Road (-4848,8,-2728). North 1,900 to Driftwood Cove (-5480,16,-900), back south on the Coast
    Road through Cinder Lands to the Lava Coast, up the Crater Road's south thread to the lava
    causeway (-400,470,-4650) and down the north thread to Ember Basin Road. Cross the Emberline
    Bridge, then Sunrise Road, the Glasswater Causeway and Beacon Point; north on the Coast Road to
    the Anvil Road turnoff (5282,30,602), up to the col (4298,184,1778) and the Anvil Climb to Anvil
    Brink (2640,398,1010), back down and along the Coast Road over the Kestrel Gorge Arch and the
    Northwind Coast to the Windward East Plaza (1780,90,3500). Cross the Windward Bridge, take the
    Sentinel Coast Road west to the Windward Ladder (-3266,30,4868), climb its five hairpins to the
    summit (-3118,826,3052), come down the Frostcrown Road past the summit traverse and its three
    hairpins to the West Gate, and press PADDOCK. Watch for launches at joins, crests and bridge
    ends, guard rails holding on hairpins, hill-hold on a 10 % leg, and water and lava resets
    landing on a road.
13. **Aero-Formula handover.** From your own plot, fly west past x -1,328 at about 300: "Free roam!
    Fly anywhere on the island. PADDOCK takes you home", Mode "Roam", ceiling 1,200. Fly back over
    the paddocks above 420: put back outside the hub box with "Come in under 420 to fly over the
    paddocks". Under 420 it becomes a Plot car again. Entered in a race (`/race GrandPrix 0`),
    crossing out is refused with the Grand Prix reason.
