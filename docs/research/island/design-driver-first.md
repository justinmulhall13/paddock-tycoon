# Paddock Tycoon island: driver-first design

Preview: `preview.png`, in the same folder. It shows a hillshade of the prototype height function after road carving. Roads are coloured by class; the suspension bridges are red, viaducts grey, the tunnel dashed and the causeway sand-coloured. Paddock Isle is shown with its plot rows, circuit, footbridges and depots.

All numbers in this document come from the prototype scripts in this folder:

- `terrain.py` is the height function.
- `roadgeo.py` holds the road geometry and the checks.
- `network.py` holds the road control points.
- `pipeline.py` fits the roads and carves the terrain.
- `check.py`, `stats.py` and `render.py` produce the checks, figures and preview.

Run any of them with `.venv/bin/python <script>`. `perlin.py` matches Luau `math.noise`, so the height function ports to Luau line for line.

Coordinates throughout:

- x is east, z is north, Y is up.
- The north plot row is +z.
- Sea level is WATER_Y = -3.
- Every length is in studs.
- Speeds are in studs per second.
- Grades are rise over run.

## 1. The idea in one paragraph

Paddock Isle (the existing central complex) sits unchanged in the middle of a sheltered inner sea called the Sound. Around the Sound runs one massive ring-shaped island, 11,800 wide by 10,380 tall. Its main features are:

- A tall granite massif in the west (Stormcap).
- A volcano in the south (Mount Ashcrown) with a drivable crater.
- A long ridge in the east (Thornback).
- A high grassy plateau in the north-east (Mistral Downs).
- Beaches and lowland all round the Sound.

The ring is broken in two places, and each break is crossed by a giant red-orange suspension bridge:

- The Saltwind Narrows Bridge crosses the Sound's mouth in the north. Its main span is 2,000.
- The Glimmer Fjord Bridge crosses a fjord on the west coast. Its main span is 1,400.

Two road rings make the drive-forever structure:

- The Coast Road is the outer ring, 36,869 long including both suspension bridges and a causeway.
- The Sound Road is the inner ring, 21,640 long including the Saltwind Narrows Bridge.

Six mountain and link roads join the two rings:

- A pass road climbs over a col, then a summit road climbs a 9-U-bend face to 730 and drops back to the Sound.
- A spiral road winds once round the volcano into its crater.
- A tunnel road runs through Thornback Ridge.
- Three valley roads cross the lowlands.

Every road ends at a junction or closes on itself, so there are no dead ends. Cars never enter Paddock Isle. Free roam starts at two depots on the shore facing the isle, and pedestrians cross to them on four footbridges.

## 2. Ground rules kept

- **The central complex is untouched.** The hub occupies |x| ≤ 1,042 and |z| ≤ 934. No island terrain is ever written inside the hub water box (|x| ≤ 1,320, |z| ≤ 1,120); that box is open water.
  - In the prototype the highest terrain in the box is -17.4, and under the hub footprint it is -18.4.
  - The bed is -16 at the quay walls and drops to -30 within 80 studs.
  - Plot land, buy pads, tracks and the circuit are not touched.
  - No road, path or terrain crosses a plot footprint (|x| ≤ 1,000, 430 ≤ |z| ≤ 930), and the door check has no Y bound.
  - Open water lies behind both plot rows out to |z| = 1,120 and then continues as the North and South Sound. Harbour yachts (out to |z| 974.7) and fireworks (|z| 980) stay over water.
- **No terrain touches any hub part**, so there is no z-fighting, coplanar ground, gap or cliff at the hub edge. The only links between the island and the hub are four pedestrian footbridges (section 7).
- **Original work.** Jailbreak is a feel reference only. All names are invented. The bridges are Golden-Gate-style (red-orange suspension bridges) but copy no real bridge.
- **Roblox look.** Smooth Terrain plus procedural parts and SurfaceGuis, with no meshes and no external asset ids.
- **Paved roads are built from parts, not terrain**, because terrain ripple of 0.10 at a 4-stud wavelength throws F1 cars. Terrain under a road slab stays 1.0 below the slab top, and 0.6 below at the 6-stud shoulders.
- **Files not touched by this design:**
  - src/server/Build/Circuit.luau
  - src/server/Build/Decor.luau
  - src/shared/Config/Circuit.luau
  - WorldHub.luau. Only its sea and lighting sections may change, and they must be re-read before every edit.

## 3. Outline, size and sea

### 3.1 Land primitives

The outline is a union of signed-distance primitives. Each blends with a smooth max of radius 300, and the water primitives are cut out with a smooth min of radius 220. Coast noise is 260 × fbm(1,400) plus 60 × fbm(300). The noise is pinned to zero within 250 to 700 of the bridge abutments, the depots and the hub box.

**Land:**

| Primitive | Name | Geometry |
|---|---|---|
| ellipse | main body | centre (0, -150), semi-axes 5,350 × 4,980 |
| circle | north-west shoulder | centre (-4,700, 3,900), radius 900 |
| circle | north-east shoulder | centre (4,600, 3,700), radius 1,000 |
| capsule | Beacon Head | (-2,600, 3,550) to (-1,250, 3,500), radius 480 |
| capsule | Tern Head | (2,600, 3,550) to (1,250, 3,500), radius 480 |
| circle | Mount Ashcrown base | centre (200, -4,000), radius 1,300 |
| ellipse | Sunfoam lobe | centre (3,700, -3,150), semi-axes 1,750 × 1,250 |
| capsule | Lantern Point spit | (5,300, -2,900) to (5,250, -4,250), radius 260 |
| circle | Sundown Fells shoulder | centre (-5,250, -2,500), radius 700 |

**Water cut out of the land:**

| Primitive | Name | Geometry |
|---|---|---|
| ellipse | North Sound | centre (0, 1,950), semi-axes 2,050 × 1,250 |
| ellipse | South Sound | centre (0, -1,750), semi-axes 2,000 × 1,000 |
| rectangle | channels beside Paddock Isle | \|x\| ≤ 1,320, \|z\| ≤ 1,300 |
| capsule | Saltwind Narrows | (0, 3,000) to (0, 6,500), radius 1,250 (2,500 wide) |
| capsule | Glimmer Fjord mouth | (-7,000, -250) to (-4,700, -230), radius 900 |
| capsule | Glimmer Fjord inner reach | (-4,700, -230) to (-3,600, -150), radius 430 (head at x ≈ -3,200) |
| circle | Sunfoam Bay | centre (4,300, -3,900), radius 700 (shallow reef, bed no deeper than -9 to -10) |
| circle | Gannet Bay | centre (-5,750, 2,300), radius 700 |
| circle | Seaspray Cove | centre (6,150, 1,200), radius 600 |
| circle | Ashfall Bay | centre (-2,700, -4,950), radius 750 |

**Coast follows the ring road.** Land always reaches 330 ± 120 seaward of the Coast Road. This uses the term smax(d, 330 + 240 · fbm(900) - distance to the Coast Road, 160), and it skips the viaduct and bridge spans. Land also reaches 170 past any other ground road, and 240 round each bridge anchorage. As a result no ground road is ever over water: the check reports 0 studs over water on every road.

### 3.2 Measured result (20-stud grid)

**Size:**

- Main island: 76.07 million stud², spanning x -5,930 to 5,870 (11,800 wide) and z -5,550 to 4,830 (10,380 tall).
- Islets:
  - Puffin Rock: circle (0, 5,700), radius 160, 0.12 million stud².
  - Gull Rock: circle (-3,900, -5,900), radius 220, 0.18 million stud².
  - Seal Rock: circle (6,200, -1,800), radius 150, 0.01 million stud².
- Total land: 76.4 million stud².
- Coastline: about 74,500.

**Heights:**

- Mean land height: 136.
- Land above 50: 55.4 million stud².
- Above 100: 30.9 million stud².
- Above 200: 15.6 million stud².
- Above 400: 5.5 million stud².
- Above 600: 1.5 million stud².
- Above 800: 0.008 million stud².
- Highest point: Stormcap Peak, 830, at (-4,130, 2,050).

**Enclosed water at sea level** (scenery, no roads touch them):

- Sundown Lagoon: 0.25 million stud², x -4,730 to -3,890, z -3,570 to -2,990, bed -31.
- Seaspray Lagoon: 0.19 million stud², x 4,470 to 4,910, z 1,890 to 2,650, bed -19.
- Stormcap Tarn: 0.05 million stud², x -3,870 to -3,550, z 3,510 to 3,810, bed -12.

### 3.3 Sea

- **The Sound** is part of the open sea through the Saltwind Narrows. At z = 3,500 the water between Beacon Head and Tern Head runs from x -1,190 to 1,170 (2,380 wide). The Glimmer Fjord water at x = -5,000 runs from z -910 to 510 (1,440 wide).
- **Sea bed** = max(-4 + d · (0.05 + 0.25 · cliff), -deep), where d is the signed distance to land.
  - deep = 46 inside hypot(x, 1.1z) < 3,600 (the Sound and inner waters), and 58 outside.
  - The deepest generated bed is -58.
  - The Sunfoam reef keeps the bed no deeper than -9 to -10 under the causeway (minimum -10.0 in the check).
- **Terrain grid written:** x -7,000 to 7,000 and z -6,600 to 6,200. That is 14,000 × 12,800 = 179 million stud², or 3,500 × 3,200 voxel columns.
- **Open sea:** terrain water fill out to ±8,192, a 16,384 square, done as 64 FillBlock calls in 2,048 chunks.
  - Beyond the written grid the bed is flat at -60, with Sand at -64 to -60 and water from -60 to -3.
  - Open water reaches at least 2,200 past the furthest coast and 1,300 past the furthest islet.

## 4. Elevation, regions and the terrain recipe

### 4.1 Regions

Measured heights are local maxima on the 20-stud grid after roughness, faces and pads.

| Region | Character | Authored numbers | Measured |
|---|---|---|---|
| **Paddock Isle** | The existing hub, an island in the Sound | Untouched; water box \|x\| ≤ 1,320, \|z\| ≤ 1,120 | Bed -16 to -30 |
| **Paddock Shores** | Low ring round the Sound (beaches, lawns, the Sound Road) | Hills, uplands, mountains and cliffs scaled by low = smoothstep(200, 700, distance from the Sound); mountains get 0.35 + 0.65 · low | Sound Road terrain 6 to 113 |
| **Stormcap Massif** (west) | Granite massif; summit road and two stacked switchback faces | Main ridge crest x -3,950 from z 1,150 to 2,850, height 930, half-width 1,250; summit knob (-3,950, 2,050), height 1,000, radius 950, exponent 1.2 | Peak 830 at (-4,130, 2,050); south crest 739 at (-4,070, 1,370) |
| **Stormcap North Ridge** | Rounded headland ridge in the north-west | Peak (-4,400, 3,500), 420, radius 900; ridge from the crest (-3,950, 2,850) to (-4,400, 3,500), 440, half-width 700 | 449 at (-4,330, 3,390) |
| **Larchgate Col** | Saddle between Stormcap and Larch Horn, above the fjord head | Saddle (-2,800, -250) at 330, radius 560; col pad (-2,650, -250), radius 130, height 297 | Road 300 |
| **Larch Horn Uplands** (south-west) | Second peak and rolling uplands | Larch Horn (-3,700, -1,650), 720, radius 1,050, exponent 1.5; ridge from the col to Larch Horn, 480, half-width 750; uplands capsule (-4,100, 3,300) to (-3,700, -2,600), radius 1,500, height 200 | Larch Horn 662 |
| **Sundown** (south-west coast) | Low fells, lagoon, coves | Sundown Fells (-4,900, -3,000), 360, radius 900, exponent 1.6 | 303; Sundown Lagoon |
| **Glimmer Fjord** (west) | Deep fjord with cliff walls, bridged at its mouth | See section 3.1; cliff zones (-5,000, -1,000), (-5,000, 500) and (-4,300, -100) | Bed -58 |
| **Mount Ashcrown** (south) | Basalt volcano with a breach facing Paddock Isle, a crater floor and a lava lake | Section 4.2 | Rim 640 at (90, -4,370); notch 488; floor 476; lava 460 |
| **Cinder Flats** | Flat apron between the volcano and the South Sound | Sound Road junction (148, -2,900) | 30 |
| **Thornback Ridge** (east) | Long knife ridge, crossed by a tunnel | Thornback (3,300, -1,100), 700, radius 950, exponent 1.45; crest ridge (3,300, -1,100) to (3,100, 400), 500, half-width 520; south ridge to (3,500, -2,400), 360, half-width 600; uplands (3,700, -2,300) to (3,500, 1,200), radius 1,300, height 140 | Thornback 726 at (3,290, -1,110) |
| **Little Thorn** | North end of the ridge | (3,100, 400), 540, radius 750, exponent 1.5 | 535 |
| **Seaspray Hill** | Coastal hill in the east | (4,900, -1,700), 300, radius 700, exponent 1.7 | 289 |
| **Mistral Downs** (north-east) | High open meadow plateau | Capsule (3,700, 2,800) to (4,500, 3,300), radius 1,100, height 175 ± 18; edge blend 1,000 with 300 × fbm(1,300) | 182 at (3,870, 2,970) |
| **Gullhaven** | Fishing village on Sunfoam Bay | Village at (4,300, -3,150) | Road 26 to 98 |
| **Lantern Point** | Spit with a lighthouse at its tip | Lighthouse at (5,250, -4,250); beach zone (5,100, -3,950), radius 500 | |
| **Beacon Head and Tern Head** | Cliff headlands carrying the Saltwind Narrows Bridge anchorages | Cliff zones of radius 700 at (±1,560, 3,500); pads (±1,700, 3,500), radius 260, height 84 | Deck 90 |

### 4.2 Mount Ashcrown

| Item | Value |
|---|---|
| Centre | (200, -4,000) |
| Cone base radius | 1,150 (land base circle 1,300) |
| Rim radius | 380 |
| Rim height | 600, plus 60 toward azimuth 190 (south-south-west high point), ±14 noise |
| Breach | Azimuth 0 (north, facing Paddock Isle); a 45° smoothstep notch with drop 112, so the notch is at 488 |
| Outer cone | rim × (1 - t)^1.55, with t = (r - 380) / 770; exponent 1.2 under the breach (a gentler lava fan) |
| Crater floor | 476, flat to radius 230, rising to the rim at radius 380 |
| Lava lake | Centred on the crater, radius 55 to 115, floor - lava + 6 = 14 below the floor (lava surface 462; measured minimum 460) |
| Materials | Basalt cone; CrackedLava crater floor; a Neon orange lava disc 0.4 above the lava terrain with a PointLight (range 60, brightness 2, shadows off) |

### 4.3 Terrain recipe in order (`terrain.height`)

1. **Land signed distance** d: primitives, water, islets, coast noise and the hub water box.
2. **Road buffers** (section 3.1).
3. **Sea bed** (section 3.3).
4. **Plain:** -2 + 18 · (1 - e^(-d/260)) + 0.010 · d.
5. **Cliffs:** cliff · (70 + 60 · fbm(900)) · smoothstep(0, 70, d) · (0.25 + 0.75 · low). The cliff factor is 0.5 + 0.9 · fbm(1,800), with beach zones subtracting 1.2 and cliff zones adding 1.4.
   - Beach zones (centre, radius):
     - (3,700, -3,300), 1,300
     - (0, 0), 2,700
     - (-5,400, -1,900), 700
     - (4,600, 4,300), 600
     - (5,100, -3,950), 500
     - (-1,800, -2,600), 600
     - (1,900, -2,600), 600
   - Cliff zones (centre, radius):
     - (±1,560, 3,500), 700
     - (-5,000, -1,000), 700
     - (-5,000, 500), 700
     - (200, -5,300), 900
     - (3,800, 4,600), 1,200
     - (5,600, 400), 900
     - (-4,800, 4,400), 800
     - (-4,300, -100), 900
6. **Hills:** (40 + 60 · fbm(1,600)) · smoothstep(150, 900, d) · low.
7. **Uplands** (section 4.1).
8. **Mountains:** peaks H · (1 - r/R)^e and ridges H · (1 - dist/W)^1.5, combined with a smooth max of radius 60. Saddles pull toward their height. The result is multiplied by roughness (0.86 + 0.28 · ridged(700, 4 octaves)), by smoothstep(-40, 260, d) and by (0.35 + 0.65 · low).
9. **Mistral Downs plateau.**
10. **Switchback faces.** These are planes under the Stormcap stacks, blended over 420 outside each rectangle. Each runs between two z values:

    | Face | x range | z range | Height at the two z values |
    |---|---|---|---|
    | Stormcap spur (approach from the col) | -2,920 to -2,700 | 150 to 880 | 344 to 420 |
    | Stormcap Switchbacks | -3,850 to -2,850 | 950 to 1,700 | 464 to 712 |
    | Stormcap Stairs | -3,750 to -2,750 | 1,950 to 3,200 | 641 to 170 |

11. **Pads:** flats blended over 260.

    | Pad | Centre | Radius | Height |
    |---|---|---|---|
    | Bridge A anchorages | (±1,700, 3,500) | 260 | 84 |
    | Bridge B anchorages | (-5,000, 950) and (-5,000, -1,430) | 220 | 73 |
    | Summit car park | (-3,250, 1,760) | 150 | 727 |
    | Larchgate Col | (-2,650, -250) | 130 | 297 |

12. **Volcano**, joined with a smooth max.
13. **Detail:** (4 + 0.02 · h) · fbm(160).
14. **Road carve:**
    - Ground roads: the bed is road - 1.0 under the slab, with a 6-stud shoulder at road - 0.6. Beyond that, fill falls at 1:2 and cut rises at 1:1, with influence out to half-width + 406.
    - Bridges and viaducts: terrain at least 30 under the deck, rising 1:1 beyond 70.
    - Causeway: bed at -10 or lower within 30, rising at 0.3 beyond.
    - Tunnels: untouched.
15. **Hub water box clamp** (bed -16 to -30).

### 4.4 Materials

The voxel writer picks materials by height, slope and region:

- **Sand:** beaches from -3 to 8, slope below 20°.
- **Grass:** lowland from 8 to 160.
- **LeafyGrass:** forest mottling from 20 to 380.
- **Ground:** verges within 10 of a road edge, and trails.
- **Rock:** slopes over 40°, and land above 450.
- **Slate:** Stormcap above 600 and on the cut faces.
- **Snow:** Stormcap above 780, on the summit crag only. No road reaches 780; Snow stalls bikes.
- **Basalt:** the Ashcrown cone (radius under 1,150).
- **CrackedLava:** the crater floor.
- **Limestone:** cliff faces with cliff factor over 0.6 near the bridge headlands.
- **Asphalt:** under every road slab, so no green shows at the slab edges.

## 5. Road network

### 5.1 Classes

| Class | Paved width | Design speed | Minimum plan radius | Crest / sag Rv | Max grade, 300-stud sustained / short pitch | Notes |
|---|---|---|---|---|---|---|
| coast | 36 | 120 | 300 | 1,600 / 600 | 7% / 8% | Two lanes plus 3-stud shoulders. Fitted at 6.7% (0.96 headroom). |
| shore | 36 | 90 | 200 | 900 / 400 | 7% / 8% | |
| mountain | 28 (36 in U-bends) | 70 | 110 | 450 / 220 | 11.5% / 12% | U-bends r 125 at 8% max |
| crater | 28 | 60 | 100 | 450 / 220 | 11.5% / 12% | |
| link | 30 | 80 | 160 | 800 / 300 | 8% / 10% | |
| bridge | 63 | 160 | 1,000 | 60,000 crest | 2% | Deck profile from the bridge design |
| causeway | 36 | 160 | 1,500 | 3,200 / 1,200 | 3% | |

### 5.2 How each road is shaped

**Plan.** Each road is a polyline with circular fillets at every vertex. The sample spacing is 4.

**Profile.** Heights are fixed at:

- the bridge anchorages (90 and 79);
- the causeway ends (8);
- the two Paddock Gates (6);
- the Larchgate Col (300);
- the Stormcap Summit car park (730);
- the Ashcrown breach (486).

Junction ends take the parent road's fitted height. Every other height is fitted in four steps:

1. **Target.** The natural terrain is box-smoothed over 200 to 320 and floored at a minimum height: 10 for coast, mountain and crater roads, 6 for the Sound Road and 8 for link roads. The Summit Road is the exception: it uses straight grades between its fixed points (U-bends weighted at 8 / 11.5), and the Stormcap faces were then fitted to it. Tunnel and viaduct spans take a straight target between their ends.
2. **Grade envelope.** The target is clipped into the envelope the fixed heights allow at 0.96 × the class grade limit, computed with min-plus passes. U-bends are limited to 8%, starting 60 before the arc and ending 60 after it. The upper and lower grade-limited envelopes of the clipped target are then averaged.
3. **Vertical curves.** Parabolic curves are made by box-filtering the grade with the shortest window that meets the class crest and sag Rv (8 to 1,600 studs).
4. **Re-pinning.** The profile is pinned back to the fixed heights.

**Part ribbons:**

- Chord error at most 0.3, so a segment is at most √(2.4 R) long.
- At most a 1.5% grade fold per joint, so no air at any speed.
- At most 400 per segment.
- A straight segment is 1 slab part; a curved one is 3 (a Geometry.quad trapezoid).
- Plus 3 line parts per segment and guard rails on 40% of the length.

### 5.3 Totals

The network has 16 roads (13 ground roads, 2 suspension bridges and the causeway) and 88,520 studs of road:

- 80,975 of part-built ground road and viaduct deck;
- 5,240 of suspension-bridge deck;
- 1,350 of causeway;
- 955 of tunnel.

By class:

| Class | Length | Made up of |
|---|---|---|
| coast | 30,279 | Includes the 1,345 Gannet Viaduct |
| shore | 17,120 | |
| mountain | 14,695 | Larchgate 3,078 + Summit 11,616 |
| crater | 5,950 | Spiral 4,538 + Crater Loop 1,413 |
| link | 13,885 | Ash Run 1,464, Thornback 4,127, Downs 2,908, Gullhaven 3,395, Sundown 1,992 |
| bridge | 5,240 | |
| causeway | 1,350 | |

### 5.4 Every road at a glance

The tightest-radius column includes the U-bends. Its speed is √(21.9 × r).

| Road | Class | Width | Design speed | Length | Paved | Height range | Max grade (300-stud) | Tightest radius (speed at 1 g) | U-bends | Crest / sag Rv min | Cut / fill max | Ribbon parts |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| Coast Road (north-west) | coast | 36 | 120 | 7,379 | 7,379 | 48 to 134 | 6.7% (6.7%) | 300 (81 st/s) | 0 | 1,675 / 1,356 | 26 / 24 | 886 |
| Coast Road (south-west and south) | coast | 36 | 120 | 11,606 | 11,606 | 8 to 126 | 6.7% (6.7%) | 600 (115 st/s) | 0 | 1,819 / 1,896 | 35 / 23 | 810 |
| Coast Road (east and north-east) | coast | 36 | 120 | 11,294 | 11,294 | 8 to 153 | 6.7% (6.7%) | 300 (81 st/s) | 0 | 1,864 / 1,371 | 43 / 28 | 941 |
| Sound Road | shore | 36 | 90 | 17,120 | 17,120 | 6 to 113 | 6.8% (6.8%) | 500 (105 st/s) | 0 | 1,289 / 658 | 20 / 22 | 1,534 |
| Larchgate Pass Road | mountain | 28 | 70 | 3,078 | 3,078 | 6 to 300 | 11.0% (11.0%) | 125 (52 st/s) | 1 (r 125, 7.7% max) | 579 / 668 | 70 / 103 | 312 |
| Summit Road | mountain | 28 | 70 | 11,616 | 11,616 | 69 to 730 | 11.1% (11.1%) | 125 (52 st/s) | 9 (r 125, 7.7% max) | 504 / 3,815 | 89 / 39 | 1,602 |
| Ashcrown Spiral | crater | 28 | 60 | 4,538 | 4,538 | 30 to 486 | 11.0% (11.0%) | 110 (49 st/s) | 0 (r 110, 7.7% max) | 448 / 520 | 14 / 51 | 819 |
| Crater Loop | crater | 28 | 60 | 1,413 | 1,413 | 472 to 486 | 10.7% (3.1%) | 150 (57 st/s) | 1 (r 150, 7.7% max) | 867 / 266 | 3 / 6 | 419 |
| Ash Run | link | 30 | 80 | 1,464 | 1,464 | 45 to 138 | 7.7% (7.7%) | 500 (105 st/s) | 0 | 3,275 / 307 | 1 / 37 | 132 |
| Thornback Tunnel Road | link | 30 | 80 | 4,127 | 3,172 | 6 to 134 | 7.7% (7.6%) | 500 (105 st/s) | 0 | 833 / 836 | 84 / 26 | 354 |
| Downs Road | link | 30 | 80 | 2,908 | 2,908 | 27 to 167 | 7.7% (7.7%) | 600 (115 st/s) | 0 | 1,042 / 3,036 | 47 / 11 | 234 |
| Gullhaven Road | link | 30 | 80 | 3,395 | 3,395 | 26 to 98 | 7.7% (7.7%) | 400 (94 st/s) | 0 | 833 / 1,063 | 25 / 14 | 231 |
| Sundown Road | link | 30 | 80 | 1,992 | 1,992 | 25 to 106 | 7.7% (7.7%) | 600 (115 st/s) | 0 | 833 / 613 | 61 / 13 | 186 |

Bridge and causeway profiles (section 6) also pass:

- Saltwind Narrows Bridge: 3,120 long, 90 to 103.2, grades 1.1%, crest Rv 60,719.
- Glimmer Fjord Bridge: 2,120 long, 79 to 86.3 in the road model (82.9 at the towers), crest Rv 71,864.
- Sunfoam Causeway: 1,350 long, 8 to 11.9, grade 0.6%, crest Rv 4,044.

### 5.5 The roads, one by one

All control points are in the appendix.

#### Coast Road (outer ring)

The Coast Road has three parts: north-west (7,379), south-west and south (11,606), and east and north-east (11,294). Together with both suspension bridges and the causeway it forms a 36,869 loop.

- **North-west.** From Beacon Head (90) the road heads west along the Saltwind shore. It climbs to 134 over the Stormcap North Ridge shoulder at (-4,650, 4,420), then swings south down the west cliffs. It crosses the head of Gannet Bay on the **Gannet Viaduct**, then reaches the Glimmer Fjord Bridge north anchorage (79). Tightest bend: r 300 at (-5,000, 1,350), taken at 81.
- **South-west and south.** From the Glimmer Fjord Bridge south anchorage (79) the road crosses the Sundown coast, climbing to 126 at (-5,250, -3,250). It passes the Sundown Road junction (-3,200, -4,080, height 62), runs along the cliff tops under Mount Ashcrown (z ≈ -5,180 to -5,230, r 1,200), passes the Ash Run junction (1,648, -4,949, height 53) and drops to the Sunfoam Causeway at 8. Tightest bend: r 600, taken at 115.
- **East and north-east.** From the causeway east end (8) the road rounds Lantern Point (r 300). It passes the Gullhaven junction (5,300, -3,299, height 55) and runs straight up the east coast (x 5,300 to 5,450) past the Thornback junction (5,450, -351, height 66). It climbs onto Mistral Downs (153 maximum), passes the Downs junction (4,362, 3,792, height 144) and comes down Tern Head to the bridge (90).

The coast class sustains at most 6.7%. Its smallest crest Rv is 1,675 and its smallest sag Rv is 1,356.

#### Sound Road (inner ring, 17,120)

The Sound Road runs from the Beacon Head junction (-2,260, 3,500, height 92) south round the whole Sound to the Tern Head junction (2,260, 3,500, height 113). It stays on the low shore at 6 to 113, about 230 inland of the water. It passes:

- the West Paddock Gate (-1,560, 0, 6);
- Cinder Flats (148, -2,900, 30) at the volcano's foot;
- the East Paddock Gate (1,560, 0, 6).

Other numbers:

- Straights of 800 run along the channels with r 1,500 transitions.
- Tightest bend: r 500, taken at 105.
- Crest Rv 1,289; sag Rv 658.
- Seven junctions.

Closed through the 700 of Coast Road at each head and the Saltwind Narrows Bridge, it makes the 21,640 Sound Ring.

#### Larchgate Pass Road (3,078)

From the West Paddock Gate (6) the road climbs south-west and crosses a side valley on the **Larchgate Viaduct**:

- 613 long, from (-2,381, -622) to (-2,718, -1,128);
- deck 110.8 to 177.8;
- up to 99.7 above the valley floor.

It then turns through the **Larchgate Bend**, a U-bend of r 125 from (-2,800, -1,250) to (-3,100, -1,250) at 189 to 207. Finally it climbs north to the **Larchgate Col overlook** at 300, which looks over the fjord head on one side and Paddock Isle on the other. Grades are 11.0% sustained and at most 7.7% in the bend.

#### Summit Road (11,616), from the col over Stormcap to the Sound

- **The spur.** The road climbs the Stormcap spur from the col (300) to (-2,900, 950, height 423).
- **Stormcap Switchbacks.** Four legs of 850 run west and east at z = 950, 1,200, 1,450 and 1,700, each U-bend stepping north 250 (r 125). Leg-end heights are 423, 498, 512, 586, 600, 674 and 688, reaching the **Stormcap Summit car park** at (-3,250, 1,700, height 730).
- **Over the top.** The road continues east, making a U-bend at (-2,800, 1,700 to 1,950) (692, then 677).
- **Stormcap Stairs.** Six legs of 850 run west and east at z = 1,950, 2,200, 2,450, 2,700, 2,950 and 3,200. Leg-end heights are 677, 600, 585, 507, 492, 415, 400, 322, 307, 230, 215 and 118.
- **Down to the Sound.** The road leaves east to join the Sound Road at (-2,264, 3,148, height 69).

The road has 9 U-bends plus one 90° bend, all r 125, at 7.7% maximum. Legs run at 11.1%. Crest Rv is at least 504 and sag Rv at least 3,815. Cut is at most 89 and fill at most 39 against the shaped massif.

#### Ashcrown Spiral (4,538), Crater Loop (1,413) and Ash Run (1,464)

**Ashcrown Spiral.** It leaves the Sound Road at Cinder Flats (148, -2,900, height 30) as a climbing slip road. At its closest it is 96 from the Sound Road (centre to centre) and 25 above it, so it has a rail on its outer edge there. It then winds clockwise round the cone (north, east, south, west) from azimuth 30 to 317.5. The radius shrinks from 966 to 520, solved so the road sits on the cone surface, so cut is at most 14 and fill at most 51.

At the top, a r 110 turn at (200, -3,500) points it south through **the Breach** (488 notch) to the crater junction (200, -3,660, height 486). The grade is 11.0% sustained, crest Rv 448 and sag Rv 520.

**Crater Loop.** A closed loop round the lava lake at radius 200 from the crater centre, starting and ending at the crater junction. It runs at 472.5 to 486, 3.1% sustained, and r 150 at the entry and exit. Its closest point to the lava edge is 71 (lava radius 115, loop inner edge 186).

**Ash Run.** A link that forks off the spiral on the east flank at (1,001, -3,668, height 138), 1,203 along the spiral, and descends at 7.7% to the Coast Road at (1,648, -4,949, height 53). Together they make Mount Ashcrown a through route from the Sound to the south coast, plus a summit loop.

#### Thornback Tunnel Road (4,127)

From the East Paddock Gate (6) the road climbs east through a portal cutting (up to 72 deep) to the west portal (2,801, -50, height 100). The **Thornback Tunnel** runs 955 at a 1.6% grade to the east portal (3,747, -150, height 115), under 68 to 438 of rock. Then a portal cutting (up to 84 deep) and the descent to the Coast Road at (5,450, -351, height 66). Grade 7.7%, tightest bend r 500.

#### Downs Road (2,908), Gullhaven Road (3,395) and Sundown Road (1,992)

- **Downs Road:** from the Sound Road (2,233, 1,906, height 27) up onto Mistral Downs, joining the Coast Road at (4,362, 3,792, height 144). Grade 7.7%, crest Rv 1,042, cut at most 47.
- **Gullhaven Road:** from the Sound Road (2,035, -2,552, height 26) past the village at (4,300, -3,150) to the Coast Road (5,300, -3,299, height 55). Height 26 to 98.
- **Sundown Road:** from the Sound Road (-1,962, -2,570, height 25) south-west to the Coast Road (-3,200, -4,080, height 62). Height 25 to 106, cut at most 61 at a spur cutting.

### 5.6 Junctions

Each minor road end is snapped onto its parent road's centreline and takes the parent's height. Junction rules:

- Build a flat part-built junction pad: 60 × 60 (80 × 80 at the gates).
- The minor road's first 40 follow the major road's crossfall.
- No junction sits on a vertical curve tighter than its class.

| Minor road end | Joins | x | z | height |
|---|---|---|---|---|
| Sound Road (start) | Coast Road (north-west) | -2260 | 3500 | 91.6 |
| Sound Road (end) | Coast Road (east and north-east) | 2260 | 3500 | 112.8 |
| Summit Road (end) | Sound Road | -2264 | 3148 | 69.3 |
| Ashcrown Spiral (start) | Sound Road | 148 | -2900 | 30.5 |
| Ash Run (start) | Ashcrown Spiral | 1001 | -3668 | 137.6 |
| Ash Run (end) | Coast Road (south-west and south) | 1648 | -4949 | 53.2 |
| Thornback Tunnel Road (end) | Coast Road (east and north-east) | 5450 | -351 | 65.8 |
| Downs Road (start) | Sound Road | 2233 | 1906 | 26.6 |
| Downs Road (end) | Coast Road (east and north-east) | 4362 | 3792 | 144.4 |
| Gullhaven Road (start) | Sound Road | 2035 | -2552 | 26.3 |
| Gullhaven Road (end) | Coast Road (east and north-east) | 5300 | -3299 | 55.2 |
| Sundown Road (start) | Sound Road | -1962 | -2570 | 24.7 |
| Sundown Road (end) | Coast Road (south-west and south) | -3200 | -4080 | 62.3 |

There are also self-joins and end joins:

- The Crater Loop starts and ends at the crater junction (200, -3,660, height 486), where the spiral ends.
- The Larchgate Pass Road and Summit Road meet end to end at the col (-2,650, -250, height 300).
- The Larchgate Pass Road and Thornback Tunnel Road start at the two gates on the Sound Road (±1,560, 0, height 6).

### 5.7 Loops and drive times

These are flat-out lower bounds. Speed is the minimum of vmax and √(21.9 · r). Climbing costs up to 14% at a 12% grade, per the audit. Braking and acceleration are not counted, so add about 10%.

| Loop | Length | Rusty bike | Road bike | Rental kart | Racing kart | F4 | F3 | F2 | GP-1 |
|---|---|---|---|---|---|---|---|---|---|
| Coast Ring (outer loop, both suspension bridges and the causeway) | 36,869 | 15:16 | 13:19 | 12:31 | 9:29 | 6:58 | 5:39 | 4:47 | 4:05 |
| Sound Ring (inner loop round Paddock Isle over the Saltwind Narrows Bridge) | 21,640 | 8:54 | 7:46 | 7:18 | 5:32 | 4:03 | 3:16 | 2:46 | 2:22 |
| Stormcap Loop (West Paddock Gate, Larchgate, summit, Stormcap Stairs, Sound Road home) | 18,043 | 7:44 | 6:45 | 6:20 | 5:05 | 4:05 | 3:34 | 3:13 | 2:52 |
| Thornback Loop (East Gate, tunnel, Coast Road, Gullhaven Road, Sound Road) | 13,230 | 5:31 | 4:49 | 4:32 | 3:26 | 2:31 | 2:02 | 1:44 | 1:28 |
| Ashcrown Loop (Cinder Flats, spiral to the fork, Ash Run, Coast Road, Sundown Road, Sound Road) | 11,958 | 5:00 | 4:22 | 4:06 | 3:07 | 2:17 | 1:50 | 1:33 | 1:19 |
| Crater run (Cinder Flats to the lava lake loop and back) | 10,488 | 4:46 | 4:10 | 3:55 | 3:01 | 2:21 | 2:03 | 1:56 | 1:49 |

Vehicle vmax values used: Rusty bike 41, Road bike 47, Rental kart 50, Racing kart 66, F4 90, F3 112, F2 135, GP-1 170.

There are no dead ends. Every road ends at a junction, a gate or the Crater Loop. There is no forced turn-around anywhere: the Crater Loop turns cars round at the top of the volcano, and the Stormcap road is a through road.

## 6. Bridges, viaducts, tunnel and causeway

### 6.1 Saltwind Narrows Bridge (Bridge A)

- **Alignment:** east-west along z = 3,500, across the Sound's mouth. Main span 2,000; side spans 560.
- **Anchorages:** Beacon Head (-1,560, 3,500) and Tern Head (1,560, 3,500). Anchorage pads at (±1,700, 3,500), radius 260, height 84.
- **Towers:** at (±1,000, 3,500), in 52 to 58 of water. Tower height 346, from the bridge design.
- **Deck:** 63 wide, 3,120 long.
  - Heights: 90 at the anchorages, 96.0 at the towers, 103.2 at midspan.
  - Grades at most 1.1%; crest Rv 60,719.
  - Clearance over the water is 99 at the towers and 106 at midspan.
- **Look:** red-orange paint, with Art Deco tower portals as procedural parts.
- **Parts:** about 2,080.
- **Streaming:** a persistent silhouette model (tower boxes, two main cables, the deck edge; about 40 parts) so the bridge reads from anywhere on the island. The detail model streams normally.
- **Collision:** cables, suspenders and lamps have CanCollide, CanQuery and CanTouch all false.

### 6.2 Glimmer Fjord Bridge (Bridge B)

- **Alignment:** north-south along x = -5,000, across the fjord mouth. Main span 1,400; side spans 360.
- **Anchorages:** (-5,000, 820) and (-5,000, -1,300). Pads at (-5,000, 950) and (-5,000, -1,430), radius 220, height 73.
- **Towers:** at (-5,000, 460) in 24 of water, and (-5,000, -940) on the south shore rocks (ground 28). Tower height 264.
- **Deck:** 63 wide, 2,120 long.
  - The bridge design gives 79 at the anchorages, 83 at the towers and 90 at midspan. The road model gives 79, 82.9 at the towers (side spans 360) and 86.3 at midspan; use the bridge design's profile.
  - The Coast Road depends only on the anchorage height of 79.
  - Clearance over the water is up to 89.
- **Parts:** about 1,550, with the same silhouette and collision rules as Bridge A.

### 6.3 Gannet Viaduct

- **Where:** on the Coast Road (north-west), from (-5,450, 2,997) to (-5,341, 1,689), curving through r 800 at (-5,250, 2,250). Length 1,345.
- **Deck:** 36 wide, at 48.5 to 63.5, up to 62.6 above Gannet Bay (bed down to -58).
- **Structure:** a concrete box girder on 12 spans of about 112, with twin-column piers.
- **Parts:** about 120.

### 6.4 Larchgate Viaduct

- **Where:** on the Larchgate Pass Road, straight from (-2,381, -622) to (-2,718, -1,128). Length 613.
- **Deck:** 28 wide plus rails, at 110.8 to 177.8, on an 11% grade. Up to 99.7 above the valley floor, and 25.8 at the ends.
- **Structure:** 6 spans of about 102, with tall tapered piers (5 parts each).
- **Parts:** about 60.

### 6.5 Thornback Tunnel

- **Portals:** (2,801, -50) at 100 and (3,747, -150) at 115. Length 955, straight, 1.6% grade.
- **Cover:** 68 to 438 of rock.
- **Inside:** 36 wide by 26 high, with lamp strips every 30 (SurfaceLight, shadows off).
- **Parts:** 16 bays of 60, each 2 walls + roof + 2 lamp strips, plus 2 portals of 16 parts and the deck. About 125 in all.

### 6.6 Sunfoam Causeway

- **Where:** from (3,600, -3,950) to (4,950, -3,950). Length 1,350.
- **Deck:** 36 wide, at 8 to 11.9 with a crown at x 4,275. 11 to 15 above the water; the reef bed is at -10. Crest Rv 4,044.
- **Structure:** 15 spans of 90 on squat stone piers, with lamps every 100.
- **Parts:** about 120.

## 7. Joining the central complex

- **Cars never enter Paddock Isle.** There is no road into the hub water box.
  - Roads pass at |x| = 1,560 on the channel shores; the Sound Road edge is at 1,542. That leaves 222 of verge, shore and the open-water band between road and channel.
  - The circuit ends at |x| 960, and the plot back fences at |z| 930.
  - The quay walls stay as they are. Water runs from the quay walls out to |x| 1,320 (a 278 channel) and |z| 1,120 (186 to the north and south, then the open Sound).
- **Two free-roam depots**, West and East Paddock Gate:
  - Pads 160 × 140 at x ±1,360 to ±1,520, z -70 to 70, top at 6.0 (part-built, on terrain carved to 5.0).
  - Each pad meets the Sound Road at the gate junction (±1,560, 0, height 6), where the Larchgate and Thornback roads leave inland.
- **Four pedestrian footbridges**, 16 wide:
  - They start from the lawn strips at |x| 1,000 to 1,040 (walkable from the promenade).
  - They pass through the bollard gaps centred at z ±478, between the bollards at z ±458 and ±498 on x ±1,041.2 (38.8 clear).
  - They span the channel to x ±1,320, which is 280 long.
  - The deck rises from 0.2 at the hub edge to 9 at mid-channel (a low arch with 12 of water clearance) and lands at 6.
  - A shore path, 8 wide and about 490 long, leads to the depot.
  - Rails on both sides and bollards at both ends keep vehicles off.
  - The quay rail that blocks the promenade ends (|z| ≤ 430) is untouched.
  - No footbridge crosses a plot footprint: they start at |x| 1,040 and the plots end at 1,000.
- **Shoreline.** The shore inside the hub water box is open water only. Outside it, the shore strip is a 0.5% beach that rises from -3 at the water to 6 at the road, so there is nothing to fall into and no terrain near a hub part.

## 8. Free roam

- **Entry:**
  - The HQ garage gets a ROAM button beside GO TO RACE.
  - It spawns the selected car on the player's side depot: West for plots with x < 0, East for x > 0.
  - The server calls RequestStreamAroundAsync at the depot first, then places the car facing the gate junction.
  - The car runs in a new VehicleService mode, "Roam". Guard branches skip lap timing, the race head-up display and AI, and keep the speed guard (vmax × 1.35 + 20).
- **Way home:** the PADDOCK button returns the player to their plot and despawns the car. GO TO RACE goes to the race as now.
- **Reset (the R key on the client, and a server check):**
  - The car moves to the nearest RoadPath frame within 600, otherwise to the nearest depot.
  - It is placed 3 above the road and faces the road direction closest to its current heading.
  - RoadPath is every road centreline at 8-stud spacing: 11,065 frames carrying position, forward and road height.
- **Water reset:** when the chassis is below WATER_Y - 4 = -7 for 1.0 second, the car resets. Wheel casts ignore water, so without this cars would drive along the sea bed.
- **Bounds:**
  - Terrain-aware clampedWorld holds |x| ≤ 7,200, |z| ≤ 7,200 and keeps the car above terrain by raycast.
  - FLIGHT_CEILING rises to 1,200 absolute. The highest terrain is 830 and the tallest tower top 346.
  - A roam car that ends up inside the hub water box is reset to its depot.
- **PlotBuild:** a NOT_LAYERS entry for the island folder, so plot placement and raycasts ignore island terrain and parts.

## 9. Driving audit compliance

| Limit (driving audit) | Rule used here | Worst value in the network |
|---|---|---|
| Crest air: F1 at 155 gets no air at Rv 800, air at 400 | Coast ≥ 1,600, shore ≥ 900, link ≥ 800, mountain and crater ≥ 450 (design speeds 60 to 70) | Coast 1,675; Sound 1,289; links 833; mountain 504; crater 448 (within 2% of 450) |
| Sag scrape at R < 100 | Sag ≥ 220 everywhere | 266 (Crater Loop) |
| Convex fold per joint ≤ 0.035 (no air for any vehicle) | Parts break at a 1.5% fold | 1.5% |
| Steps < 0.05 | Continuous ribbons; junction pads flush; bevel on any step up to 0.4 | 0 |
| Climb: everything does 12% at ≥ 86% vmax | Sustained ≤ 11.5%, short pitch ≤ 12% | 11.1% (Summit), 11.0% (Larchgate, Spiral) |
| Hairpins (audit: r 40 to 50, width 40, ≤ 4%) | No hairpins below r 110; U-bends r 125 at 36 wide, ≤ 8%; GP-1 full-lock radius 23.4 | 7.7% at r 125 |
| Curve speed at 1.0 g: R = v² / 21.9 | Coast ≥ 300 (81), Sound ≥ 500 (105), links ≥ 400 (94) | See section 5.4 |
| Sand, Snow and Mud stall bikes | No paved road on terrain; trails on Ground or Rock at ≤ 20% | None |
| Braking: bikes cannot stop on 60% | Steepest road 12% | 12% |
| Terrain ripple throws F1s | All roads part-built; terrain 1.0 under the slab | |
| Nothing launches or traps cars | Guard rails on every U-bend outside, every fill drop over 6 and the spiral slip road; fill at 1:2 is drivable; cuts at 1:1 are walls, not pits | |

## 10. Terrain build, time and size

- **Port.** Port `terrain.height` to `src/shared/World/IslandHeight.luau`. It is analytic plus math.noise; perlin.py matches math.noise.
- **Road data.** Port `roadgeo`'s fillet and profile code, or better, export fitted profiles from the prototype as a data module. One height every 20 along each road is 4,426 numbers.
- **Carving.** Carving needs the road field. In Luau, evaluate it per 128-stud chunk from the road samples within 600 (a spatial hash of 8-stud samples) rather than a whole-map distance transform.
- **Voxel writing.**
  - Write 128-stud chunks with WriteVoxels. Use WriteVoxelChannels on shoreline chunks.
  - Occupancy is clamp((h - 2 - yb) / 4, 0, 1), so the surface lands at yb + 4o + 2.
  - Solid runs from -64 up.
- **Size.** About 330 million filled voxels:
  - about 234 million under land (76.4 million stud² at a mean 49 voxels per column);
  - about 48 million of sea bed;
  - about 45 million of water inside the grid;
  - about 78 million of open-sea water out to ±8,192.
- **Bake.** Bake into the place with an IslandVersion attribute on Workspace.Terrain. At server start, if the attribute matches, generation takes 0 seconds.
- **Runtime fallback** (attribute mismatch):
  - At 0.41 seconds per million stud² of mountainous terrain on the Mac, 76.4 million stud² takes 31 seconds on the Mac and about 63 seconds on a server. Typical is about half.
  - Add about 5 to 8 seconds for the sea bed and FillBlock water.
  - The fallback yields each chunk. Players spawn on Paddock Isle, which needs none of it. The ROAM button waits for an IslandReady attribute.
- **Place file.** 0.20 to 0.24 MB per million stud² of land gives 15.3 to 18.3 MB. With an assumed 4 to 6 MB for the flat sea bed and water, the total is about 20 to 24 MB.
- **Terrain memory** (3.2 to 6 MB per million stud²):
  - Server: 245 to 458 MB for the whole island.
  - Phone at a 1,024 target radius (3.3 million stud²): 10.5 to 19.8 MB.

## 11. Performance

### 11.1 Part budget for the island

Paddock Isle's existing parts are not counted.

| Item | Parts |
|---|---|
| Road ribbons (13 ground roads, from `Road.parts()`) | 8,460 |
| Junction pads and transitions (13 junctions, 2 gates, col, crater junction) | 300 |
| Saltwind Narrows Bridge | 2,080 |
| Glimmer Fjord Bridge | 1,550 |
| Gannet Viaduct | 120 |
| Larchgate Viaduct | 60 |
| Sunfoam Causeway | 120 |
| Thornback Tunnel | 125 |
| Footbridges (4 × 25) | 100 |
| Depots (2 × 60) | 120 |
| Points of interest: summit car park 60, col overlook 30, crater lookout and lava glow 40, lighthouse 80, Gullhaven village 110 | 320 |
| Street lamps: 315 on the Coast and Sound Roads every 150, 2 parts each; a light on every second lamp, range 40, shadows off | 630 |
| Signs (place names and junctions, words only, no abbreviations) | 200 |
| Trees: 1,600 procedural trees, 3 parts each | 4,800 |
| Rocks and boulders | 400 |
| **Total** | **about 19,400** (target 30,000) |

### 11.2 Parts near the busiest points

Road and bridge parts within 1,024:

- West Paddock Gate depot: 279.
- Stormcap Summit car park: 1,112.
- Saltwind Narrows Bridge midspan: 1,366.
- Glimmer Fjord Bridge midspan: 1,497.
- Ashcrown crater: 1,235.
- Thornback Tunnel east portal: 235.

Scenery adds about 300 within the same radius (trees average 63 parts per million stud²). The worst case is therefore about 1,800 parts in a phone's 1,024 radius.

### 11.3 Streaming and server start

- **Streaming settings:**
  - StreamingEnabled true.
  - StreamingMinRadius 256: 1.5 seconds of look-ahead for a GP-1 at 170.
  - StreamingTargetRadius 1,024.
  - StreamOutBehavior Opportunistic.
  - StreamingIntegrityMode PauseOutsideLoadedArea, so a car that outruns streaming pauses instead of falling.
- **Model streaming:**
  - Road chunks are Atomic models of at most 400 studs.
  - Bridge silhouettes are Persistent (about 40 parts each).
  - Trees are Nonatomic.
- **Server start time:**
  - Baked terrain: 0 seconds.
  - Island parts built at runtime: about 1 to 2 seconds for 19,400 parts. Baking them too makes it 0 seconds.
  - Runtime terrain fallback only: 31 to 63 seconds, yielding.

## 12. Sea and lighting notes

These apply to WorldHub.luau's sea and lighting sections only. Re-read the file before each edit and never revert others' changes.

- **Sea.**
  - Terrain water over the bed out to ±8,192, sea level -3.
  - WaterWaveSize 0.15, WaterWaveSpeed 8, WaterReflectance 0.6, WaterTransparency 0.35.
  - The Sound reads lighter over its 46-deep bed, and the outer sea darker at 58 to 60.
- **Lighting.**
  - Keep the current clock and sky.
  - Add an Atmosphere (Density 0.32, Offset 0.1, Haze 1.6, Glare 0.2), so the 10,000-stud vistas fade and far terrain levels of detail hide.
  - Bloom (Intensity 0.6, Threshold 1.4) lifts the lava and lamps at night.
  - The lighthouse gets a rotating SpotLight (range 60, angle 20) on a 6-second turn.

## 13. Risks and open items

- The prototype's profile fit must be reproduced exactly in Luau, or the fitted profiles exported (recommended).
- The U-bends at r 125 and 8% are outside what the audit measured, which was r 40 to 50 at 4%. Run a GP-1 and a Rusty bike through one before building all ten.
- The Summit Road, Larchgate Pass Road and Ashcrown Spiral run at 11.0 to 11.1% sustained. That is within the audited 12%, but bikes will climb at about 86 to 90% of vmax.
- The Glimmer Fjord Bridge deck profile needs reconciling. The bridge design says 79/83/90; the road model gives 79/82.9/86.3. Use the bridge design; only the anchorage heights of 79 are shared.
- The Glimmer south tower stands on shore rock (ground 28). If the bridge design wants both towers in water, widen the fjord mouth capsule from radius 900 to 1,000.
- The Stormcap faces are fitted to the current Summit Road profile. If the road changes, refit them; `stats.py` prints the plane fit.

## 14. Doc notes for README.md and DESIGN.md (not edited here)

- **DESIGN.md, World:**
  - The map is one ring island, 11,800 × 10,380, round the Sound, with Paddock Isle unchanged at the centre.
  - The Coast Road (36,869 loop) and the Sound Road (21,640 loop) are joined by mountain, crater and link roads.
  - Two suspension bridges: the Saltwind Narrows Bridge (main span 2,000) and the Glimmer Fjord Bridge (main span 1,400).
  - Mount Ashcrown has a drivable crater loop. The Stormcap summit is at 730 by road and 830 at the peak.
- **DESIGN.md, Free roam:**
  - The ROAM button, the two Paddock Gate depots, Roam mode, the R reset to the nearest road frame, the water reset below -7, and PADDOCK and GO TO RACE to return.
- **README.md, Features:**
  - "Drive forever round a massive mountain island: two giant suspension bridges, a volcano you can drive into, a 10-bend summit pass and a tunnel through Thornback Ridge."

## Appendix A: control points for every road

Heights are the fitted road surface at each vertex. A vertex marked "fixed" is a design constraint; for the two suspension bridges the middle vertex is the deck crown. Fillet radius "-" means a straight joint or an end.

**Saltwind Narrows Bridge** (bridge, 3,120 studs)

| # | x | z | road height | fillet r | height |
|---|---|---|---|---|---|
| 0 | -1560 | 3500 | 90.0 | - | fixed |
| 1 | 0 | 3500 | 103.2 | - | fixed |
| 2 | 1560 | 3500 | 90.0 | - | fixed |

Span: Saltwind Narrows Bridge (bridge) 3,120 long from (-1560, 3500) to (1560, 3500), deck or road 90.0 to 103.2, ground or water below as low as -58.0, highest clearance 106.2.

**Glimmer Fjord Bridge** (bridge, 2,120 studs)

| # | x | z | road height | fillet r | height |
|---|---|---|---|---|---|
| 0 | -5000 | 820 | 79.0 | - | fixed |
| 1 | -5000 | -240 | 86.3 | - | fixed |
| 2 | -5000 | -1300 | 79.0 | - | fixed |

Span: Glimmer Fjord Bridge (bridge) 2,120 long from (-5000, 820) to (-5000, -1300), deck or road 79.0 to 86.3, ground or water below as low as -58.0, highest clearance 89.3.

**Sunfoam Causeway** (causeway, 1,350 studs)

| # | x | z | road height | fillet r | height |
|---|---|---|---|---|---|
| 0 | 3600 | -3950 | 8.0 | - | fixed |
| 1 | 4275 | -3950 | 11.9 | - | fixed |
| 2 | 4950 | -3950 | 8.0 | - | fixed |

Span: Sunfoam Causeway (causeway) 1,350 long from (3600, -3950) to (4950, -3950), deck or road 8.0 to 11.9, ground or water below as low as -9.0, highest clearance 14.9.

**Coast Road (north-west)** (coast, 7,379 studs)

| # | x | z | road height | fillet r | height |
|---|---|---|---|---|---|
| 0 | -1560 | 3500 | 90.0 | - | fixed |
| 1 | -2260 | 3500 | 91.6 | - | fitted |
| 2 | -2950 | 3500 | 87.8 | 700 | fitted |
| 3 | -3700 | 4280 | 85.8 | 800 | fitted |
| 4 | -4650 | 4420 | 133.6 | 900 | fitted |
| 5 | -5300 | 3850 | 84.8 | 700 | fitted |
| 6 | -5480 | 3000 | 63.6 | 900 | fitted |
| 7 | -5250 | 2250 | 54.5 | 800 | fitted |
| 8 | -5450 | 1650 | 48.5 | 450 | fitted |
| 9 | -5000 | 1350 | 61.0 | 300 | fitted |
| 10 | -5000 | 1100 | 73.0 | - | fitted |
| 11 | -5000 | 820 | 79.0 | - | fixed |

Span: Gannet Viaduct (viaduct) 1,345 long from (-5450, 2997) to (-5341, 1689), deck or road 48.5 to 63.5, ground or water below as low as -58.0, highest clearance 62.6.

**Coast Road (south-west and south)** (coast, 11,606 studs)

| # | x | z | road height | fillet r | height |
|---|---|---|---|---|---|
| 0 | -5000 | -1300 | 79.0 | - | fixed |
| 1 | -5000 | -1650 | 69.8 | 600 | fitted |
| 2 | -5520 | -2400 | 75.4 | 800 | fitted |
| 3 | -5250 | -3250 | 126.3 | 800 | fitted |
| 4 | -4300 | -3850 | 75.5 | 900 | fitted |
| 5 | -3200 | -4080 | 62.3 | 1000 | fitted |
| 6 | -2000 | -4380 | 61.6 | 1000 | fitted |
| 7 | -1250 | -4720 | 54.3 | 900 | fitted |
| 8 | -250 | -5180 | 94.7 | 1200 | fitted |
| 9 | 700 | -5230 | 81.1 | 1200 | fitted |
| 10 | 1650 | -4950 | 53.2 | 1000 | fitted |
| 11 | 2600 | -4560 | 59.9 | 900 | fitted |
| 12 | 3250 | -4080 | 33.0 | 600 | fitted |
| 13 | 3600 | -3950 | 8.0 | - | fixed |

**Coast Road (east and north-east)** (coast, 11,294 studs)

| # | x | z | road height | fillet r | height |
|---|---|---|---|---|---|
| 0 | 4950 | -3950 | 8.0 | - | fixed |
| 1 | 5300 | -3950 | 27.1 | 300 | fitted |
| 2 | 5300 | -3300 | 55.2 | - | fitted |
| 3 | 5300 | -2700 | 55.4 | 700 | fitted |
| 4 | 5450 | -1700 | 68.6 | 900 | fitted |
| 5 | 5450 | -1000 | 66.7 | - | fitted |
| 6 | 5450 | -350 | 65.8 | - | fitted |
| 7 | 5450 | 300 | 88.2 | 900 | fitted |
| 8 | 5250 | 1300 | 65.4 | 900 | fitted |
| 9 | 5300 | 2200 | 68.5 | 800 | fitted |
| 10 | 5000 | 3100 | 115.3 | 800 | fitted |
| 11 | 4400 | 3800 | 146.2 | 900 | fitted |
| 12 | 3500 | 4150 | 95.8 | 700 | fitted |
| 13 | 2900 | 3500 | 94.7 | 700 | fitted |
| 14 | 2260 | 3500 | 112.8 | - | fitted |
| 15 | 1560 | 3500 | 90.0 | - | fixed |

**Sound Road** (shore, 17,120 studs)

| # | x | z | road height | fillet r | height |
|---|---|---|---|---|---|
| 0 | -2260 | 3500 | 91.6 | - | fixed |
| 1 | -2260 | 3150 | 69.6 | 500 | fitted |
| 2 | -2380 | 2650 | 43.7 | 600 | fitted |
| 3 | -2250 | 1900 | 26.2 | 800 | fitted |
| 4 | -1650 | 1000 | 21.3 | 700 | fitted |
| 5 | -1560 | 400 | 24.8 | 1500 | fitted |
| 6 | -1560 | 0 | 6.0 | - | fixed |
| 7 | -1560 | -400 | 23.5 | 1500 | fitted |
| 8 | -1650 | -1000 | 20.9 | 700 | fitted |
| 9 | -2200 | -1800 | 25.4 | 800 | fitted |
| 10 | -2050 | -2650 | 24.7 | 700 | fitted |
| 11 | -1000 | -2980 | 29.3 | 900 | fitted |
| 12 | -150 | -2880 | 27.8 | 1000 | fitted |
| 13 | 1350 | -2980 | 37.7 | 900 | fitted |
| 14 | 2100 | -2600 | 26.3 | 700 | fitted |
| 15 | 2250 | -1800 | 23.8 | 800 | fitted |
| 16 | 1650 | -1000 | 22.8 | 700 | fitted |
| 17 | 1560 | -400 | 24.4 | 1500 | fitted |
| 18 | 1560 | 0 | 6.0 | - | fixed |
| 19 | 1560 | 400 | 24.2 | 1500 | fitted |
| 20 | 1650 | 1000 | 22.1 | 700 | fitted |
| 21 | 2250 | 1900 | 26.6 | 800 | fitted |
| 22 | 2380 | 2650 | 57.0 | 600 | fitted |
| 23 | 2260 | 3150 | 91.7 | 500 | fitted |
| 24 | 2260 | 3500 | 112.8 | - | fixed |

**Larchgate Pass Road** (mountain, 3,078 studs)

| # | x | z | road height | fillet r | height |
|---|---|---|---|---|---|
| 0 | -1560 | 0 | 6.0 | - | fixed |
| 1 | -2100 | -200 | 67.8 | 350 | fitted |
| 2 | -2380 | -620 | 110.3 | - | fitted |
| 3 | -2720 | -1130 | 178.2 | - | fitted |
| 4 | -2800 | -1250 | 189.2 | 125 | fitted |
| 5 | -3100 | -1250 | 206.7 | 125 | fitted |
| 6 | -2650 | -250 | 300.0 | - | fixed |

Span: Larchgate Viaduct (viaduct) 613 long from (-2381, -622) to (-2718, -1128), deck or road 110.8 to 177.8, ground or water below as low as 73.2, highest clearance 99.7.

**Summit Road** (mountain, 11,616 studs)

| # | x | z | road height | fillet r | height |
|---|---|---|---|---|---|
| 0 | -2650 | -250 | 300.0 | - | fixed |
| 1 | -2780 | 300 | 359.5 | 500 | fitted |
| 2 | -2850 | 700 | 402.5 | 300 | fitted |
| 3 | -2900 | 950 | 422.7 | 125 | fitted |
| 4 | -3750 | 950 | 497.9 | 125 | fitted |
| 5 | -3750 | 1200 | 512.3 | 125 | fitted |
| 6 | -2900 | 1200 | 585.9 | 125 | fitted |
| 7 | -2900 | 1450 | 600.3 | 125 | fitted |
| 8 | -3750 | 1450 | 673.9 | 125 | fitted |
| 9 | -3750 | 1700 | 688.6 | 125 | fitted |
| 10 | -3250 | 1700 | 730.0 | - | fixed |
| 11 | -2800 | 1700 | 692.1 | 125 | fitted |
| 12 | -2800 | 1950 | 677.0 | 125 | fitted |
| 13 | -3650 | 1950 | 599.8 | 125 | fitted |
| 14 | -3650 | 2200 | 584.6 | 125 | fitted |
| 15 | -2800 | 2200 | 507.4 | 125 | fitted |
| 16 | -2800 | 2450 | 492.3 | 125 | fitted |
| 17 | -3650 | 2450 | 415.0 | 125 | fitted |
| 18 | -3650 | 2700 | 399.6 | 125 | fitted |
| 19 | -2800 | 2700 | 322.3 | 125 | fitted |
| 20 | -2800 | 2950 | 307.2 | 125 | fitted |
| 21 | -3650 | 2950 | 229.9 | 125 | fitted |
| 22 | -3650 | 3200 | 214.8 | 125 | fitted |
| 23 | -2700 | 3200 | 118.1 | 300 | fitted |
| 24 | -2264 | 3148 | 69.3 | - | fixed |

**Ashcrown Spiral** (crater, 4,538 studs)

| # | x | z | road height | fillet r | height |
|---|---|---|---|---|---|
| 0 | 148 | -2900 | 30.5 | - | fixed |
| 1 | 683 | -3163 | 79.5 | 676 | fitted |
| 2 | 835 | -3307 | 95.3 | 658 | fitted |
| 3 | 944 | -3479 | 116.0 | 635 | fitted |
| 4 | 1004 | -3667 | 137.6 | 609 | fitted |
| 5 | 1026 | -3854 | 158.3 | 587 | fitted |
| 6 | 1010 | -4035 | 178.2 | 567 | fitted |
| 7 | 958 | -4203 | 197.6 | 549 | fitted |
| 8 | 876 | -4352 | 216.1 | 534 | fitted |
| 9 | 769 | -4478 | 234.7 | 520 | fitted |
| 10 | 641 | -4575 | 252.3 | 507 | fitted |
| 11 | 500 | -4644 | 269.5 | 497 | fitted |
| 12 | 351 | -4681 | 286.3 | 488 | fitted |
| 13 | 200 | -4681 | 303.1 | 477 | fitted |
| 14 | 56 | -4648 | 319.0 | 464 | fitted |
| 15 | -72 | -4584 | 334.8 | 451 | fitted |
| 16 | -181 | -4496 | 350.3 | 438 | fitted |
| 17 | -263 | -4388 | 365.3 | 423 | fitted |
| 18 | -317 | -4269 | 379.4 | 408 | fitted |
| 19 | -345 | -4146 | 391.2 | 395 | fitted |
| 20 | -348 | -4024 | 403.1 | 384 | fitted |
| 21 | -327 | -3907 | 415.8 | 375 | fitted |
| 22 | -286 | -3799 | 426.8 | 368 | fitted |
| 23 | -228 | -3700 | 439.6 | 366 | fitted |
| 24 | -151 | -3617 | 452.0 | 200 | fitted |
| 25 | 200 | -3500 | 477.4 | 110 | fitted |
| 26 | 200 | -3660 | 486.0 | - | fixed |

**Crater Loop** (crater, 1,413 studs)

| # | x | z | road height | fillet r | height |
|---|---|---|---|---|---|
| 0 | 200 | -3660 | 486.0 | - | fixed |
| 1 | 240 | -3770 | 476.7 | 150 | fitted |
| 2 | 329 | -3847 | 476.9 | 180 | fitted |
| 3 | 388 | -3932 | 476.0 | 180 | fitted |
| 4 | 397 | -4035 | 472.5 | 180 | fitted |
| 5 | 353 | -4129 | 473.1 | 180 | fitted |
| 6 | 268 | -4188 | 475.0 | 180 | fitted |
| 7 | 165 | -4197 | 476.2 | 180 | fitted |
| 8 | 71 | -4153 | 475.9 | 180 | fitted |
| 9 | 12 | -4068 | 475.3 | 180 | fitted |
| 10 | 3 | -3965 | 478.8 | 180 | fitted |
| 11 | 47 | -3871 | 479.0 | 180 | fitted |
| 12 | 160 | -3770 | 476.6 | 150 | fitted |
| 13 | 200 | -3660 | 486.0 | - | fixed |

**Ash Run** (link, 1,464 studs)

| # | x | z | road height | fillet r | height |
|---|---|---|---|---|---|
| 0 | 1001 | -3668 | 137.6 | - | fixed |
| 1 | 1349 | -4040 | 99.0 | 500 | fitted |
| 2 | 1470 | -4539 | 59.8 | 500 | fitted |
| 3 | 1648 | -4949 | 53.2 | - | fixed |

**Thornback Tunnel Road** (link, 4,127 studs)

| # | x | z | road height | fillet r | height |
|---|---|---|---|---|---|
| 0 | 1560 | 0 | 6.0 | - | fixed |
| 1 | 2000 | 250 | 44.1 | 500 | fitted |
| 2 | 2500 | 250 | 80.7 | 500 | fitted |
| 3 | 2800 | -50 | 100.0 | - | fixed |
| 4 | 3750 | -150 | 115.0 | - | fixed |
| 5 | 4300 | -450 | 130.0 | 600 | fitted |
| 6 | 4900 | -350 | 84.0 | 600 | fitted |
| 7 | 5450 | -351 | 65.8 | - | fixed |

Span: Thornback Tunnel (tunnel) 955 long from (2801, -50) to (3747, -150), deck or road 99.3 to 114.8, ground or water below as low as 167.8, highest clearance -67.8.

**Downs Road** (link, 2,908 studs)

| # | x | z | road height | fillet r | height |
|---|---|---|---|---|---|
| 0 | 2233 | 1906 | 26.6 | - | fixed |
| 1 | 2750 | 2100 | 60.9 | 600 | fitted |
| 2 | 3250 | 2600 | 114.5 | 900 | fitted |
| 3 | 3550 | 3150 | 161.6 | 1200 | fitted |
| 4 | 4000 | 3450 | 162.1 | - | fitted |
| 5 | 4362 | 3792 | 144.4 | - | fixed |

**Gullhaven Road** (link, 3,395 studs)

| # | x | z | road height | fillet r | height |
|---|---|---|---|---|---|
| 0 | 2035 | -2552 | 26.3 | - | fixed |
| 1 | 2700 | -2950 | 77.9 | 600 | fitted |
| 2 | 3500 | -3050 | 87.9 | 700 | fitted |
| 3 | 4300 | -3150 | 37.5 | 600 | fitted |
| 4 | 4900 | -3250 | 45.7 | 400 | fitted |
| 5 | 5300 | -3299 | 55.2 | - | fixed |

**Sundown Road** (link, 1,992 studs)

| # | x | z | road height | fillet r | height |
|---|---|---|---|---|---|
| 0 | -1962 | -2570 | 24.7 | - | fixed |
| 1 | -2600 | -3050 | 84.8 | 600 | fitted |
| 2 | -2900 | -3700 | 80.9 | 600 | fitted |
| 3 | -3200 | -4080 | 62.3 | - | fixed |
