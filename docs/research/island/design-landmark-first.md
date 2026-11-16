# Emberfrost Island: landmark-first island design

Island designer, angle **landmark-first** (folder `design-vista`). I started from what a player should see from the paddock: mountain ranges framing the bay, a volcano on the skyline, two giant red-orange suspension bridges, beaches, cliffs and snow. Then I threaded the roads through so that every landmark can be reached by car.

Every number below comes from the prototype in this folder:
- height field: `terrain.py`;
- road network: `roads.py`;
- carving: `carve.py`;
- measurements: `island_numbers.py` and `loops.py`;
- renders: `render.py`.

Coordinates are studs, with x east, z north and y up. The central complex sits at Y 0 and is untouched.

Preview: `preview.png` (whole island). Close-ups: `zoom_west.png` (Frostcrown and Larkspur Pass), `zoom_east.png` (The Anvil and Kestrel Gorge) and `zoom_volc.png` (Mount Emberhold).

---------------------------------------------------------------------------------------------------

## 0. The island in one paragraph

**Emberfrost Island** is one C-shaped island, 11,520 × 11,168 studs (x -5,776..5,744, z -6,064..5,104), with 80.6 M stud² of land. The central complex stays a small island of its own in the middle of **Paddock Bay**, with water all round it.

- **North:** the bay opens through the 2,500-wide **Windward Strait**, crossed by the flagship **Windward Bridge** (2,000-stud main span, 346-stud towers).
- **South:** it narrows to the 1,840-wide **Emberline Narrows**, crossed by the **Emberline Bridge** (1,400 main span, 264 towers). **Mount Emberhold** stands right behind it: a 560-stud volcano with a lava lake you drive across.
- **West:** the **Frostcrown Highlands** rise to a 963-stud snow summit.
- **East:** a 400-stud sandstone mesa, **The Anvil**, sits under the 730-stud **Stormhorn Ridge**.

107,512 studs of road reach all of it (4.9 % of that length is suspension bridge):
- 63,980 studs of part-built paved road;
- 36,493 studs of terrain-asphalt road;
- 1,799 studs of gravel track;
- 5,240 studs of suspension bridge.

There are 52 hairpins in 8 switchback stacks. The ridges are crossed by passes, so the network has no tunnels. The longest loop is 41,906 studs: 7.5 minutes in an F1 car and 18.6 minutes in the slowest kart.

---------------------------------------------------------------------------------------------------

## 1. Views first: what the paddock sees

The lobby spawn at (-140, -404) faces north up the bay. The eye height is 5 and the bearing is 0 = north, 90 = east.

| From the lobby | Distance | Elevation | Bearing | What frames it |
|---|---|---|---|---|
| Windward Bridge, west tower top (346) | 3,998 | 4.9° | 348° | dead ahead across Paddock Bay |
| Windward Bridge, east tower top (346) | 4,067 | 4.8° | 16° | the pair of towers spans 28° of the view |
| Frostcrown summit (963) | 4,824 | 11.2° | 319° | left of the bridge, snow above 700 |
| Whitehorn (774) | 5,182 | 8.4° | 300° | left shoulder of the Frostcrown massif |
| Stormhorn (730) | 5,782 | 7.1° | 50° | right of the bridge |
| The Anvil cliff top (400) | 3,102 | 7.3° | 62° | sandstone wall along the east shore |
| Emberline Bridge, west tower top (264) | 2,025 | 7.3° | 196° | behind you, over the South Reach |
| Mount Emberhold rim (560) | 3,915 | 8.1° | 184° | rises right behind the Emberline towers |

From the hub centre (0, 0) the same targets are 3,640 / 4,628 / 5,122 / 5,420 / 2,804 / 2,452 / 4,329 studs away, at 5.4° / 11.7° / 8.5° / 7.6° / 8.0° / 6.0° / 7.3°.

The compass plan:
- **North:** the strait, with the Windward Bridge framed by Frostcrown and Glimmer Peak on the left and Gale Point and Stormhorn on the right. The Windward Ladder, a wall of 12 stacked switchbacks on Frostcrown's east face, is in view from the whole bay.
- **South:** the Emberline Bridge with the volcano's cone and smoke plume directly behind it.
- **East:** past the circuit, The Anvil's 130-stud sandstone cliffs and the eight turbines on its top.
- **West:** Larkspur Vale running up to the Larkspur Pass stacks, with Frostcrown above.

Everything a player sees from the paddock is somewhere they can drive to.

---------------------------------------------------------------------------------------------------

## 2. Outline, size and sea

**Island outline (LAND polygon, then Chaikin-smoothed, then 60 studs of fbm wobble).** Clockwise from the north-west side of the strait:

```
(-1250, 4550) (-1800, 4880) (-2600, 5080) (-3500, 5100) (-4300, 4800) (-5000, 4200) (-5500, 3300)
(-5750, 2200) (-5650, 1100) (-5820, 0) (-5650, -1100) (-5300, -2200) (-4800, -3200) (-4100, -4000)
(-3200, -4700) (-2300, -5300) (-1400, -5850) (-400, -6100) (600, -5950) (1500, -5500) (2400, -4950)
(3400, -4650) (4300, -4200) (5000, -3500) (5450, -2600) (5700, -1500) (5750, -400) (5650, 700)
(5750, 1800) (5500, 3000) (4900, 3950) (4000, 4550) (3000, 4800) (2000, 4750) (1250, 4450)
strait east shore (1250, 3950) (1250, 3350)
bay east (1650, 3050) (2050, 2450) (2150, 1750) (1850, 1150) (1420, 760) (1320, 300) (1320, -300)
(1450, -800) (1780, -1350) (1700, -1900) (1250, -2200) (920, -2330)
Ember Basin (980, -2480) (1400, -2600) (1800, -2800) (1700, -3100) (1000, -3220) (200, -3180)
(-600, -3150) (-1300, -3200) (-1850, -3000) (-1800, -2700) (-1350, -2550) (-960, -2470)
bay west (-920, -2330) (-1250, -2180) (-1700, -1880) (-1800, -1300) (-1480, -800) (-1320, -300)
(-1320, 300) (-1420, 760) (-1800, 1150) (-2100, 1750) (-2050, 2450) (-1650, 3050) (-1250, 3350)
strait west shore (-1250, 3950)
```

**Size.**

| Measure | Value |
|---|---|
| Main island | 11,520 × 11,168, 79.6 M stud² |
| All land | 80.6 M stud² (main island plus 6 islets) |
| Land above 100 | 28.5 M stud² |
| Land above 300 | 12.6 M stud² |
| Land above 500 | 2.7 M stud² |
| Snow line (above 700) | 0.6 M stud² |

**Water inside the island.**

| Water | Extent | Notes |
|---|---|---|
| Paddock Bay | the hub's own bay | |
| E/W channels | 278 wide | hub quay at \|x\| 1,042, shores at \|x\| 1,320 |
| Windward Strait | 2,500 wide | shores at x ±1,250, z 3,350..4,500 |
| South Reach | down to the Emberline Narrows at z -2,350 | |
| Emberline Narrows | 1,840 wide | shores at x ±920 |
| Ember Basin | z -2,450..-3,200 | at the volcano's north foot |
| Glasswater Lagoon | about 1,600 × 650 | x 2,550..4,150, z -4,050..-4,720; bed -9 |
| Kestrel Gorge | 140-220 wide, 1,500 long | an inlet cut into Kestrel Downs, east coast, z about 1,930..2,150 |

The gorge has sheer 28-stud walls to a bed at -9..-27, and its rims stand at about 50-60.

**Sea.**
- Terrain water fills |x|, |z| ≤ 8,192: 187.9 M stud² of water, top at WATER_Y -3 as now.
- Bed profile: -3 at the shore, -24 within 220, -46 by 1,400 out.
- The volcano's lava headlands keep their mass into the sea, dropping 30 within 200.
- Beyond 8,192 the Atmosphere haze takes over (section 12).

**Islets** (centre, radius, top):

| Name | Centre | Radius | Top |
|---|---|---|---|
| Gull Rock | (620, 2,250) | 150 | 34 |
| Sentinel Stack | (-6,450, 900) | 260 | 150 |
| Little Sentinel | (-6,250, 150) | 130 | 95 |
| Petrel Isle | (6,450, -1,200) | 320 | 120 |
| Cinder Skerry | (-1,700, -6,650) | 230 | 70 |
| Northwind Rock | (3,100, 5,600) | 250 | 80 |

Gull Rock sits in Paddock Bay and makes a nice foreground for the Windward Bridge.

---------------------------------------------------------------------------------------------------

## 3. Elevation concept

The height field (`terrain.py`) is built in layers:

| Layer | What it adds |
|---|---|
| Base | beach strip of 0..6 in the first 150 studs inland, then rolling hinterland of 30..62 by 1,100 inland (5-octave fbm), plus 55-stud cliff coasts where a low-frequency noise says so |
| Mountains | ranges as peaks and ridge spines, combined by a top-two smooth max (k 60) so overlapping mountains merge into massifs without adding up, with 35 % ridged-noise erosion below 1,000 |
| Landforms | volcano, mesa, headland tables and the hollow, joined to the base by a polynomial smooth max (k 40) that adds nothing where a layer is absent |
| Water cuts | the lagoon and the gorge |
| Road shaping | stack faces and corridors (section 5.5) |

**Peaks and summits** (as measured on the final carved field):

| Peak | Where | Height | Notes |
|---|---|---|---|
| **Frostcrown** | (-3,320, 3,224) | **963** | snow cap; summit car park at 826 on its south shoulder, lookout trail to the top |
| Whitehorn | (-4,648, 2,152) | 774 | joined to Frostcrown by a 700-720 ridge |
| **Stormhorn** | (4,296, 3,304) | **730** | east range; ridge to Gale Point and a spur south-east to Kestrel Downs |
| Glimmer Peak | (-2,680, 4,120) | 564 | north-coast peak behind the Windward Ladder |
| **Mount Emberhold** (rim) | (-400, -4,650) | **560** | volcano, see below |
| Cairn Ridge | (-4,648, -1,496) | 500 | south end of the western range |
| Hollow Top | (-4,984, 872) | 428 | |
| Gale Point | (2,344, 4,152) | 404 | headland peak east of the strait |
| **The Anvil** | (3,400, 1,050) | **400 to 404** | mesa top |
| Saltback | (3,896, -1,944) | 356 | |
| Larch Knoll | (-2,840, 1,352) | 320 | lone hill in Larkspur Vale |
| Harrier Bluff | (5,048, -1,112) | 276 | |
| Sunrise Hill | (2,248, -3,800) | 208 | |
| Ash Cone | (-3,048, -3,160) | 153 | cinder cone |
| Smoke Cone | (-4,104, -2,648) | 127 | cinder cone |
| Kestrel Downs | (4,950, 2,050) | about 100 | broad downs that the gorge cuts through |

Inputs (x, z, height, radius, exponent):

| Peak | Inputs |
|---|---|
| Frostcrown | (-3300, 3250, 960, 1800, 1.3) |
| Whitehorn | (-4650, 2150, 780, 1300, 1.35) |
| Glimmer Peak | (-2550, 4300, 560, 900, 1.15) |
| Larch Knoll | (-2850, 1350, 360, 800, 1.5) |
| Hollow Top | (-5050, 650, 420, 820, 1.45) |
| Cairn Ridge | (-4650, -1500, 540, 1000, 1.4) |
| Ash Cone | (-3050, -3150, 170, 420, 1.0) |
| Smoke Cone | (-4100, -2650, 130, 380, 1.0) |
| Gale Point | (2350, 4150, 440, 800, 1.3) |
| Stormhorn | (4300, 3300, 720, 1100, 1.35) |
| Saltback | (3900, -1950, 380, 900, 1.5) |
| Sunrise Hill | (2250, -3800, 210, 700, 1.6) |
| Harrier Bluff | (5050, -1100, 300, 700, 1.5) |
| Kestrel Downs | (4950, 2050, 100, 1500, 1.1) |

**Ridges** (spine points (x, z, height), then half-width and profile exponent):

| Ridge | Spine | Half-width, exponent |
|---|---|---|
| Frostcrown to Whitehorn | (-3300,3250,900) (-3950,2700,700) (-4650,2150,720) | 520, 1.3 |
| Frostcrown to Glimmer | (-3300,3250,880) (-2900,3800,640) (-2550,4300,540) | 450, 1.2 |
| South ridge, which carries the Frostcrown ridge road | (-3300,3250,930) (-3450,2700,870) (-3560,2200,610) (-3760,1650,540) (-3950,800,470) (-3850,80,380) | 600, 1.0 |
| Larkspur Pass to Cairn Ridge | (-3850,80,380) (-4250,-700,440) (-4650,-1500,520) | 640, 1.0 |
| Whitehorn south | (-4650,2150,700) (-4850,1300,520) (-5050,650,400) | 480, 1.3 |
| Windward Spur, which the Ladder face replaces | (-3300,3250,900) (-2650,3330,450) (-2000,3420,95) | 520, 0.9 |
| Stormhorn to Gale Point | (4300,3300,660) (3300,3700,470) (2350,4150,420) | 450, 1.3 |
| Stormhorn south-east | (4300,3300,640) (4950,2500,380) | 420, 1.3 |

**Mount Emberhold (volcano).**
- Centre (-400, -4,650). Cone base radius 1,450, so its foot reaches the Ember Basin shore and the south coast. Flank profile rim × t^1.75 with 13 radial gullies.
- Rim 560 at radius 340.
- Crater: the inner wall falls to a floor at 462. The inner 50 % is a **lava lake at 458**.
- Two rim notches carry the road: the north notch at 478 (bearing 0°) and the south breach at 474 (bearing 180°).
- The Crater Road crosses on a basalt **causeway at 470**, 12 above the lava and 8 above the floor.
- A smoke plume rises from the lake.

**The Anvil (mesa).**
- Centre (3,400, 1,050). Ellipse with half-axes 900 × 620, rotated -10°.
- Top 400, dishing 3.5 % to the rim, ±6 noise.
- Sheer sandstone cliff 130 wide (in plan) on the west, north and south. A talus apron of 170 below the cliff reaches 0.55 of the half-axes beyond it.
- A gentle east dip slope runs down towards the east coast.
- The top carries the wind farm (8 turbines) and the **Anvil Brink** lookout at its west edge (2,640, 1,010, 405), facing the hub across the bay.

**Headland tables (bridge ends).**
- Windward West and East Headlands: (±1,900, 3,560), top 88, 300 × 230, 40-stud cliff, 60-stud apron.
- Emberline West and East Headlands: (±1,290, -2,350), top 77, 240 × 200, 40-stud cliff, 50-stud apron.
- The bridge anchorages sit on them. The road meets the deck at its own level, as on the reference type.
- Larkspur Hollow: (-4,700, -350), a 120-stud meadow table, 380 × 420, with a 200-stud falloff. The pass road crosses it on the way down to Driftwood Cove.

**Valleys, plains and coasts.**
- **Larkspur Vale:** a broad 40-60 valley between the bay and the western range. It is flat for 1,300 studs, then the east face of the pass rises at 50 %.
- **Brightwater Flats:** a 3,800-stud plain at 10-63 from the East Gate to the east coast.
- **Cinder Lands:** low lava plains at 8-35 with two cinder cones, between the western range and the volcano.
- **Beaches:** about 150 wide all round, where the base layer is under 14. The sand is drawn in the preview.
- **Cliff coasts:** where the cliff noise is above 0.15 (55 high), and at the volcano's lava headlands.

---------------------------------------------------------------------------------------------------

## 4. Regions (all names invented)

| Region | Where | What is there |
|---|---|---|
| Paddock Bay | round the hub | the hub's own water; Gull Rock |
| Windward Strait | x ±1,250, z 3,350..4,500 | Windward Bridge |
| South Reach and Emberline Narrows | x ±920, z -930..-2,350 | Emberline Bridge |
| Ember Basin | z -2,450..-3,200 | bay head under the volcano; Ember Basin Road runs round it |
| Frostcrown Highlands | north-west | Frostcrown 963, Glimmer Peak, the Crown Stack, the Windward Ladder, snow |
| Whitehorn Wilds | west | Whitehorn 774, Hollow Top, ridges, no roads (a view from the pass) |
| Larkspur Vale and Larkspur Pass | west-centre | vale road, two pass stacks, the pass at 342 |
| Driftwood Cove | west coast (-5,480, -900) | beach, depot, end of the pass road |
| Cinder Lands | south-west | lava plains, Ash Cone and Smoke Cone, the Lava Track |
| Mount Emberhold | south | volcano, crater causeway, lava lake |
| Lava Coast | south coast under the volcano | Coast Road along black-sand beaches |
| The Anvil | east-centre | mesa, wind farm, Anvil Brink |
| Stormhorn Ridge | north-east | Stormhorn 730, Gale Point 404 |
| Northwind Coast | north-east coast | Coast Road East, Northwind Rock offshore |
| Kestrel Downs and Kestrel Gorge | east coast | gorge inlet with sheer walls, Kestrel Gorge Arch |
| Brightwater Flats | east | the long straight |
| Saltback Hills | south-east | Saltback 356, Harrier Bluff 276 |
| Sunrise Hill | south-east | Sunrise Road |
| Glasswater Lagoon | south-east coast | shallow lagoon (bed -9), causeway |
| Beacon Point | south-east cape (4,650, -3,700) | lighthouse |

No region or landmark is taken from any existing game. Every name is invented, and visible text uses full words, never abbreviations. These names were checked against the names used in other reports (Saltwind, Ember Strait, Stormcap, Mistral, Thornback, Sunfoam, Lantern Point, Redline) and avoid all of them. The bridges are not called "Gate" or "Golden" anything.

---------------------------------------------------------------------------------------------------

## 5. Roads

### 5.1 Rules used

| Rule | Value |
|---|---|
| Physics | g_eff 21.9 studs/s². A crest of radius R lifts a car off at v = √(21.9 R) |
| Paved roads (parts) | Bayshore 36 wide, Ember Basin 32, mountain roads 28 (hairpins widened to 36 on the inside). Grade ≤ 6 % on the ring roads, ≤ 10 % on mountain roads (11.2 % for 4 studs at one stack join). Hairpin centreline radius ≥ 45; the inside edge of a widened hairpin is at 27, more than the GP-1 lock radius of 23.4. Hairpin grade 4.5 % (Ladder 4 %). |
| Terrain roads (Asphalt terrain) | 26-32 wide. Grade ≤ 4-6.5 %. Bend radius ≥ 500 except in stacks. Used only where speeds are high and the ground is gentle (coast, flats); see risk 1. |
| Gravel track | 20 wide, Basalt and Ground terrain, ≤ 12 % allowed (the Lava Track peaks at 3.8 %) |
| Vertical curves | two box-filter passes. The length is set so that the crest radius R ≥ (1.3 × design speed)² / 21.9, and on any road with a design speed of 100 or more, F1's 185 studs/s never lifts. Ends keep their exact height and grade, so junctions are flush. |
| Junctions | a side road ends on the through road's own sample and takes its height. Checked: every pair of meeting roads agrees to within 0.1 stud. |
| Auto profiles | free vertices follow the ground (240-stud smoothing, +1), limited forwards and backwards to the road's grade with anchors pinned. Water gaps under 900 studs are bridged level. |

### 5.2 Junctions

| Id | Where (x, z) | Y | Meeting roads |
|---|---|---|---|
| AW / AE | (∓1,800, 3,500) | 89.5 | Windward Bridge west / east anchorage roads. AE also ends Coast Road East at (1,783, 3,473) |
| LB | (-1,918, 3,100) | 104.7 | Bayshore West and the foot of the Windward Ladder (Frostcrown Road) |
| WG | (-1,540, 0) | 8.0 | West Gate: Bayshore West and Larkspur Pass Road |
| EG | (1,545, -299) | 9.9 | East Gate: Bayshore East and Brightwater Road |
| AN | (2,331, 1,856) | 15.2 | Bayshore East and Anvil Road |
| BW / BE | (∓1,300, -2,350) | 66.0 | Emberline Bridge approaches and both ends of Ember Basin Road |
| CR | (-400, -3,424) | 34.7 | Ember Basin Road and Crater Road (north) |
| LT | (-2,083, -3,131) | 12.6 | Ember Basin Road and Lava Track |
| SR | (2,074, -2,987) | 44.2 | Ember Basin Road and Sunrise Road |
| PS | (-3,880, 110) | 342.1 | Larkspur Pass crest: pass road and Frostcrown Road |
| DC | (-5,480, -900) | 16.0 | Driftwood Cove: pass road and Coast Road |
| LC | (-3,050, -4,550) | 8.2 | Coast Road and Lava Track |
| CE | (296, -5,833) | 16.9 | Coast Road and Crater Road (south) |
| SC | (2,700, -4,600) | 6.9 | Coast Road, Coast Road East and Sunrise Road |
| BR | (5,305, -398) | 63.1 | Coast Road East, Brightwater Road and Anvil Descent |

### 5.3 The roads: control points

Control points are (x, z, y) with an optional fillet radius r. "auto" means the height follows the terrain within the grade limit; the value shown is the resulting design height. A bracketed name is a switchback stack (section 5.4).

**Windward Bridge** (63 roadway, design 140): (-1560, 3500, 90) → (-1000, 3500, 96) → (0, 3500, 106) → (1000, 3500, 96) → (1560, 3500, 90). A ±1 % crest with a vertical radius of 100,000.

**Emberline Bridge** (63, design 130): (-1060, -2350, 79) → (-700, -2350, 83) → (0, -2350, 90) → (700, -2350, 83) → (1060, -2350, 79). A ±1 % crest.

**Bayshore Road West** (paved 36, design 120, ≤ 6 %): (-1560, 3500, 90) → (-1800, 3500, 91, r 200) → (-1900, 3300, 102 auto, r 300) → (-1930, 2960, 98 auto, r 600) → (-2150, 2620, 87 auto, r 700) → (-2360, 2200, 95 auto, r 1200) → (-2330, 1800, 72 auto, r 1200) → (-2150, 1360, 45 auto, r 1100) → (-1850, 1000, 17 auto, r 800) → (-1620, 640, 8 auto, r 700) → (-1540, 300, 8, r 1200) → (-1540, -300, 9, r 1200) → (-1620, -800, 35 auto, r 900) → (-1960, -1300, 62 auto, r 850) → (-1990, -1850, 44 auto, r 550) → (-1660, -2210, 44 auto, r 450) → (-1300, -2350, 66, r 380) → (-1060, -2350, 79).

**Bayshore Road East** (paved 36, design 120, ≤ 6 %): (1560, 3500, 90) → (1800, 3500, 89, r 200) → (1900, 3300, 80 auto, r 300) → (2000, 3000, 61 auto, r 600) → (2300, 2680, 36 auto, r 700) → (2430, 2250, 12 auto, r 1200) → (2340, 1850, 15 auto, r 1200) → (2080, 1360, 21 auto, r 1100) → (1780, 990, 4 auto, r 800) → (1600, 640, 8 auto, r 700) → (1540, 300, 9, r 1200) → (1540, -300, 10, r 1200) → (1640, -820, 14 auto, r 900) → (2000, -1350, 8 auto, r 850) → (1990, -1900, 18 auto, r 550) → (1660, -2220, 44 auto, r 450) → (1300, -2350, 66, r 380) → (1060, -2350, 79).

**Ember Basin Road** (paved 32, design 90, ≤ 6 %): (-1300, -2350, 66) → (-1580, -2440, 65 auto, r 300) → (-1980, -2740, 36 auto, r 450) → (-2160, -3150, 13 auto, r 275) → (-1780, -3420, 12 auto, r 600) → (-1000, -3470, 22 auto, r 1500) → (-400, -3420, 35, r 2000) → (300, -3450, 17 auto, r 1500) → (1000, -3470, 9 auto, r 1200) → (1720, -3360, 14 auto, r 600) → (2120, -3000, 44 auto, r 300) → (2040, -2640, 44 auto, r 390) → (1640, -2430, 46 auto, r 300) → (1300, -2350, 66).

**Larkspur Pass Road** (paved 28, design 70, ≤ 10 %): (-1540, 0, 8) → (-1950, 40, 13, r 700) → (-2500, 60, 34 auto, r 1200) → (-2950, -120, 43 auto, r 500) → [Larkspur East Stack] → pass crest (-3880, 110, 342, r 90) → [Larkspur West Stack] → (-4700, -480, 110 auto, r 200) → (-4850, -800, 77 auto, r 500) → (-5200, -900, 43 auto, r 500) → Driftwood Cove (-5480, -900, 16).
- The crest is cut 25-38 into the 378 saddle: the "pass cutting".

**Frostcrown Road** (paved 28, design 70, ≤ 10 %): pass (-3880, 110, 342) → (-3960, 600, 390 auto, r 900) → (-3920, 1150, 412 auto, r 1200) → (-3810, 1650, 437 auto, r 900) → (-3504, 2028, 392 auto, r 200) → [Crown Stack] → summit car park (-3236, 3012, 826) → [Windward Ladder] → LB (-1918, 3100, 105).
- The ridge road runs along the south ridge in a cutting up to 78 deep.

**Crater Road** (paved 28, design 60, ≤ 10 %): CR (-400, -3424, 35) → [Crater North Stack] → north notch (-400, -4310, 478) → causeway (-400, -4650, 470) → south breach (-400, -4990, 472) → [Crater South Stack] → (80, -5760, 39 auto, r 250) → CE (296, -5833, 17).

**Anvil Road** (paved 28, design 80, ≤ 10 %): AN (2331, 1856, 15) → (2700, 1880, 51 auto, r 600) → (3300, 1890, 109 auto, r 900) → (3900, 1820, 155 auto, r 700) → (4357, 1801, 185 auto, r 200) → [Anvil Stack] → (4150, 1150, 399, r 300) → wind farm (3600, 1150, 400, r 500) → (3000, 1060, 404, r 500) → Anvil Brink (2640, 1010, 405).
- It runs under the north cliff in the talus apron, with a cutting up to 73 deep.

**Anvil Descent** (terrain 26, design 60, ≤ 10 %): (3900, 1100, 398) → (4165, 450, 403 auto, r 150) → [Anvil Descent Stack] → (5100, -200, 45 auto, r 300) → BR (5305, -398, 63).

**Coast Road**, west and south (terrain 32, design 100, ≤ 5 %): DC (-5480, -900, 16) → (-5450, -1500, 15, r 1200) → (-5100, -2350, 11, r 1500) → (-4550, -3250, 15, r 1200) → (-3850, -3950, 8, r 1200) → LC (-3050, -4550, 8, r 1200) → (-2300, -5050, 8, r 1000) → (-1500, -5560, 13, r 1200) → (-300, -5880, 38, r 1500) → CE (300, -5850, 17, r 1000) → (1200, -5450, 8, r 1200) → (2100, -4950, 8, r 1200) → SC (2700, -4600, 7). Every point except the ends is auto.

**Coast Road East** (terrain 32, design 110, ≤ 6.5 %): SC (2700, -4600, 7) → Glasswater Causeway (3100, -4380, 6, r 600) → (3500, -4330, 6, r 1500) → (3950, -4290, 5, r 800) → (4500, -3900, 3, r 1200) → (5000, -3200, 7, r 1500) → (5320, -2300, 8, r 1500) → (5450, -1300, 37, r 1500) → BR (5300, -400, 63, r 1500) → (5300, 600, 27, r 1500) → (5250, 1500, 53, r 1200) → (5330, 1850, 61, r 600) → Kestrel Gorge Arch → (5330, 2300, 47, r 600) → (5300, 2900, 26, r 800) → (5150, 3350, 22, r 600) → (4800, 3850, 23, r 700) → (4400, 4250, 10, r 900) → (3900, 4450, 3, r 1200) → (3300, 4600, 26, r 1500) → (2700, 4650, 36, r 1500) → (2100, 4600, 47, r 900) → (1750, 4300, 72, r 600) → (1700, 3900, 63, r 600) → AE (1783, 3473, 89). Every point from (4500, -3900) on is auto.

**Brightwater Road** (terrain 32, design 140, ≤ 4 %): EG (1545, -299, 10) → (2000, -420, 23, r 1500) → (2800, -500, 42, r 3000) → (3600, -540, 50, r 3000) → (4400, -500, 41, r 1800) → BR (5305, -398, 63). It is the top-speed road: 3,786 long, nearly straight, with crests of R ≥ 5,044.

**Sunrise Road** (terrain 30, design 90, ≤ 5 %): SR (2074, -2987, 44) → (1850, -3400, 44, r 500) → (1800, -3900, 53, r 600) → (2000, -4350, 31, r 500) → SC (2700, -4600, 7). It passes west of Sunrise Hill.

**Lava Track** (gravel 20, design 45): LT (-2083, -3131, 13) → (-2600, -3500, 30, r 400) → (-2850, -3800, 32, r 300) → LC (-3050, -4550, 8). It runs through the Cinder Lands between Ash Cone and Smoke Cone.

### 5.4 Switchback stacks (52 hairpins)

Each stack sits on a **planar face** that the generator writes into the terrain. The face is the stack rectangle plus a 24-stud margin, blended to the natural ground over 150 studs, and its slope matches the stack.

Six of the stacks are fitted to the natural slope: legs run along the contours, and the offset is chosen by least squares. The column "fit" is natural ground minus face plane, per leg. The two crater stacks are centred on the cone's north and south axes.

| Stack | Legs × length | Hairpins | Leg spacing (hairpin r) | Face slope | Y from → to | Fit | First leg start | Last leg end | First leg heading |
|---|---|---|---|---|---|---|---|---|---|
| Larkspur East Stack | 6 × 408 | 5 | 94 (47) | 50 % | 70 → 347 | -58..-24 | (-3272, -141) | (-3700, 53) | -114° (SSW) |
| Larkspur West Stack | 5 × 453 | 4 | 125 (63) | 43 % | 358 → 96 | 0..28 | (-3905, -80) | (-4555, -260) | -117° |
| Crown Stack | 9 × 445 | 8 | 90 (45) | 56 % | 375 → 826 | -32..46 | (-3424, 2188) | (-3236, 3012) | 19° (ENE) |
| **Windward Ladder** | **12 × 541** | **11** | 95 (48) | 63 % | 813 → 98 | -18..84 | (-3094, 3061) | (-2064, 3263) | 101° (N) |
| Crater North Stack | 9 × 480 (first and last legs half length) | 8 | 90 (45) | 60 % | 44 → 479 | ±20 | (-400, -3530) heading east | (-400, -4250) | 0° |
| Crater South Stack | 8 × 520 (first leg half length) | 7 | 90 (45) | 64 % | 472 → 40 | ±40 | (-400, -5050) heading west | (-160, -5680) | 180° |
| Anvil Stack | 5 × 431 | 4 | 90 (45) | 55 % | 174 → 416 | -41..0 | (4417, 1701) | (4423, 1139) | -50° |
| Anvil Descent Stack | 6 × 499 | 5 | 90 (45) | 63 % | 415 → 84 | -107..0 | (4285, 390) | (4615, 84) | 47° |

- Legs climb at 10 %. Hairpins are semicircles built from two 90° fillets.
- Stack exits use a 70-stud fillet, so the 10 % is not squeezed into a short arc.
- Where a leg sits more than 20 above the face (the hairpin terraces), it gets a Slate retaining wall made of parts: about 240 parts across all stacks.
- Every leg has a guard rail on its downhill side.

### 5.5 Road statistics

Measured on the carved prototype. "Lift-off" is the speed at which the tightest crest unloads the wheels. Fill and cut are against the face-shaped ground before corridor carving.

| Road | Kind | Width | Design speed | Length | Max grade | Min radius | Tightest crest R (lift-off) | Tightest sag R | Y range | Total climb | Fill / cut max | Structures |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| Windward Bridge | bridge | 63 | 140 | 3,120 | 1.1 % | straight | 9,806 (463) | none | 90..106 | 15 | over water | suspension 3,120 |
| Emberline Bridge | bridge | 63 | 130 | 2,120 | 1.1 % | straight | 9,806 (463) | none | 79..90 | 10 | over water | suspension 2,120 |
| Bayshore Road West | paved | 36 | 120 | 7,079 | 5.9 % | 181 | 1,700 (193) | 1,684 | 8..106 | 133 | 54 / 30 | Larch Viaduct 400 |
| Bayshore Road East | paved | 36 | 120 | 7,152 | 5.9 % | 181 | 1,806 (199) | 3,363 | 4..90 | 108 | 61 / 23 | Gale Approach Viaduct 204 |
| Ember Basin Road | paved | 32 | 90 | 6,774 | 5.9 % | 275 | 741 (127) | 731 | 9..73 | 108 | 58 / 25 | Basin Viaduct 390 |
| Larkspur Pass Road | paved | 28 | 70 | 9,514 | 10.1 % | 47 | 395 (93) | 406 | 8..355 | 368 | 27 / 38 | |
| Frostcrown Road | paved | 28 | 70 | 15,826 | 9.9 % | 45 | 398 (93) | 421 | 99..824 | 555 | 25 / 78 | |
| Crater Road | paved | 28 | 60 | 11,116 | 10.2 % | 45 | 402 (94) | 404 | 17..478 | 452 | 24 / 25 | causeway in the crater |
| Anvil Road | paved | 28 | 80 | 6,519 | 11.2 % (4 studs) | 45 | 397 (93) | 428 | 15..413 | 419 | 20 / 73 | |
| Coast Road | terrain | 32 | 100 | 10,949 | 4.9 % | 1,000 | 2,546 (236) | 4,716 | 6..51 | 76 | 5 / 7 | |
| Coast Road East | terrain | 32 | 110 | 14,272 | 6.4 % | 521 | 1,557 (185) | 1,565 | 3..89 | 225 | 79 / 39 | Kestrel Gorge Arch 254, Glasswater Causeway about 1,100 (1,276 including wet beach) |
| Brightwater Road | terrain | 32 | 140 | 3,786 | 3.9 % | 1,500 | 5,044 (332) | 6,565 | 10..63 | 63 | 3 / 11 | |
| Sunrise Road | terrain | 30 | 90 | 2,174 | 4.9 % | 500 | 874 (138) | 883 | 7..54 | 24 | 15 / 18 | |
| Anvil Descent | terrain | 26 | 60 | 5,311 | 10.1 % | 45 | 402 (94) | 450 | 44..413 | 45 | 55 / 24 | Anvil Shelf Viaduct 140 |
| Lava Track | gravel | 20 | 45 | 1,799 | 3.8 % | 300 | 4,494 (314) | 2,195 | 8..34 | 22 | 3 / 0 | |

Totals:
- 63,980 studs paved, 36,493 terrain road, 1,799 gravel and 5,240 bridge: 107,512 studs in all.
- The mountain roads' tightest crests (lift-off 93-94) sit at hairpin entries, where the bend already holds speed to about 30 studs/s.
- On every road with a design speed of 100 or more, the tightest crest is 1,557 or more, so F1 at 185 studs/s keeps its wheels down.

**Terrain carving**, all in `carve.py`:

| Step | What it does | Measured |
|---|---|---|
| Stack faces | planar faces under the 8 stacks | raise the ground by up to 207 and lower it by up to 187 |
| Road corridors | ground under a paved road sits 1.5 under the deck top; under a terrain road it is the road. Shoulders are 6 wide. Cuts rise at 1:1, fills fall at 1:2, reach 260 | 57 M stud³ cut, 197 M stud³ fill, largest single cut 100 |
| Bridge clearance | terrain stays at least 25 under each deck, opening 0.8 per stud beyond 60 from the centreline | |
| Structures | wherever the road would be more than 40 above the ground for 40+ studs, it becomes a viaduct, or an arch over water | 5 structures (section 6.3) |

There are **no tunnels**. Every ridge is crossed by a pass or a stack. That keeps the roads in view (the point of this angle), avoids carving air through terrain and lining it with parts, and avoids a dark tube at 185 studs/s under PauseOutsideLoadedArea. An optional phase-2 shortcut is the **Gale Tunnel**: about 420 studs under the Gale Point to Stormhorn saddle near (3,300, 3,950), joining the Northwind Coast to Bayshore East. No loop needs it.

---------------------------------------------------------------------------------------------------

## 6. Bridges

### 6.1 Windward Bridge (flagship, Windward Strait)

| Item | Value |
|---|---|
| Axis | z 3,500, x -1,560..1,560 (3,120 anchorage to anchorage) |
| Main span | 2,000 (towers at x ±1,000) |
| Side spans | 560 each, suspended |
| Strait | shores at x ±1,250, so each tower stands 250 out in the water on a 60 × 50 concrete pier to Y 8 with an 8-segment fender ring |
| Road surface | 90 at the anchorages, 96 at the towers, 106 at midspan (±1 % crest, vertical radius 100,000) |
| Clearance | truss bottom chord at road - 12.5, so 96.5 above the water at midspan |
| Towers | top 346 (250 above the road). Twin legs at ±42 in four stepped art-deco sections: 16×24 below the deck (8..86); 15×22 at 86..160; 14×20 at 160..222; 13×18 at 222..282; crown 12×16 at 282..346. Portal struts at 152-162, 214-222, 274-282 and 328-336, with openings of 56, 52, 52 and 46 (the flyer can thread them). Chevron brackets and fluting ribs; every section steps in 0.5 per side, so nothing is coplanar. |
| Cables | saddles at 336, sag 222 (1/9), low point 114 (8 above the road), diameter 3.5. 156 segments ending exactly at cable bands (4.2 diameter). Suspenders every 40 (49 per plane in the main span, 13 per side span). |
| Deck | 101 wide. 63-stud roadway: 2 + 2 lanes of 12, median barrier 3 × 3, 4-stud shoulders and 3.5-tall barriers. Service strips, walkways at 42-50 that jog round the tower legs, and railings. Road slab 3 thick; 12-deep Warren stiffening truss below. Built in 200-stud deck sections. |
| Anchorages | blocks of 140 × 90 × 70 set at least 20 into the Windward Headlands (top 88), with chevron pylons about 70 tall framing each portal |
| Under the side spans | terrain ≤ deck - 25 (65 or lower): the headland cliff and beach |
| Paint | SmoothPlastic RGB (214, 74, 44); road Asphalt RGB (58, 60, 66); piers and anchorages Concrete or Limestone |
| Parts / lights | about 2,080 parts / 38 Light instances (Shadows off) plus Neon. Lights: aviation beacons flashing 30 a minute, a cable necklace of 80 Neon balls, tower uplights, 78 lamp posts, navigation lights |

### 6.2 Emberline Bridge (Emberline Narrows, volcano behind)

| Item | Value |
|---|---|
| Axis | z -2,350, x -1,060..1,060 (2,120 anchorage to anchorage) |
| Main span | 1,400 (towers at x ±700) |
| Side spans | 360 each |
| Narrows | shores at x ±920, so the towers stand 220 out in the water |
| Road surface | 79 at the anchorages, 83 at the towers, 90 at midspan |
| Clearance | about 80 above the water |
| Towers | top 264, same design at 0.7 height scale (legs at ±42, same deck) |
| Cables | saddles at 254, sag 156, low point 98. Suspenders every 40 (34 + 8 per plane). |
| Anchorages | on the Emberline Headlands (top 77). Under the side spans terrain ≤ deck - 25 (about 55 or lower); the carved ground there is 34. |
| Paint | the same family in a deeper red, so the two bridges are told apart |
| Parts / lights | about 1,550 parts / 30 Light instances |

### 6.3 Other structures

| Structure | Where | Size | Build |
|---|---|---|---|
| Kestrel Gorge Arch | Coast Road East at x 5,330, z about 1,918..2,172 | deck 52-61, 55 above the water, 254 long, arch span about 200 | deck-arch of parts (two ribs, spandrel columns every 24): about 260 parts, 4 lights |
| Glasswater Causeway | Coast Road East, x 2,800..3,950, z about -4,350 | about 1,100 long, road at 5-6 over a -9 lagoon | terrain fill with rock-armoured 1:2 sides, plus a 120-stud low trestle (about 60 parts) mid-lagoon so the lagoon reads as one water body |
| Larch Viaduct | Bayshore West at (-2,345, 2,004) | 400 long | part deck on twin 5 × 5 piers every 100, caps, rails |
| Gale Approach Viaduct | Bayshore East at (1,896, 3,308), behind the east anchorage | 204 long | same |
| Basin Viaduct | Ember Basin Road at (-1,552, -2,432), off the west headland | 390 long | same |
| Anvil Shelf Viaduct | Anvil Descent at (4,133, 529) | 140 long | same |
| Crater causeway | Crater Road in the crater | 680 long, 470, 12 over the lava lake | terrain basalt embankment (1:2 sides) with part kerbs |

---------------------------------------------------------------------------------------------------

## 7. Joining the central complex

The complex is not touched:
- plots: |x| ≤ 1,000, 430 ≤ |z| ≤ 930, back fences at |z| 930;
- circuit: inside |x| ≤ 960, |z| ≤ 375;
- promenades: |z| 380..430;
- lobby;
- quay cap top 0 at |x| 1,040..1,042 and |z| 932..934, walls down to -15;
- QuayRail glass at x ±1,041 for |z| ≤ 430;
- bollards at x ±1,041.2 every 40 for |z| > 434.

Nothing is added inside |x| ≤ 1,042, |z| ≤ 934.

**Water all round.** No terrain touches the hub.
- Inside the footprint the generator writes only Air (as `sea()` does now).
- Outside, the bed is -16 at the foot of the quay walls (the walls reach -15) and falls to -24 within 60.
- Each E/W gate channel (between the hub quay at |x| 1,042 and the plaza quay at |x| 1,330, |z| ≤ 700) is -16 at both walls and -24 mid-channel.
- **Harbours:** behind both plot rows (|z| 934..1,060 and far beyond) Paddock Bay is open water, bed -24 to -46, so the superyacht harbours stay afloat.
- No terrain is ever coplanar with or within one voxel plus 2 studs of part ground.

**Gate Footbridges** (walkers only): four of them, each 16 wide and 288 long, from the hub quay cap at |x| 1,042 to the plaza quay at |x| 1,330.
- North pair at z +478, between bollards 458 and 498. South pair at z -482, between bollards -462 and -502.
- Deck top 0.0 at the cap, rising at 1.7 % to 5.0 at the plaza.
- The ends are butt joints against the cap and the plaza edge, with no overlap, so there are no coplanar tops.
- Glass rails 4 tall.
- Walkers reach them from the lawn strips at |x| 1,000..1,040.
- CarBarrier bollards (3, with 4-stud gaps) at each plaza end keep cars off.

**West Gate and East Gate plazas** (part-built):
- Extent: |x| 1,330..1,522, z -640..640.
- Deck top 5.0 at the quay edge, rising at a 1.6 % cross-fall to 8.0 at the Bayshore kerb (|x| 1,522). Slate quay wall from the deck down to -15. The terrain under the deck sits 0.8 below its top (4.2..7.2).
- **8 ROAM spawn bays** per plaza at |x| 1,440..1,500, z -140..140, every 40, facing the Bayshore.
- Plots 1 and 4 use the West Gate, plots 3 and 6 the East Gate. Plots 2 and 5 take the first free bay, west first.
- The Bayshore runs past both plazas at |x| 1,540 (y 8-10).

**Rules this keeps:**
- Cars never enter the hub.
- No road or flight route crosses a plot: the owner-door check has no Y bound, so the flyer gets a no-fly column over both plot rows (|x| ≤ 1,000, 430 ≤ |z| ≤ 930, all Y).
- The circuit, plot land, buy pads and tracks are unchanged.

---------------------------------------------------------------------------------------------------

## 8. Points of interest

| Place | Where (x, z, y) | What |
|---|---|---|
| West Gate / East Gate | (∓1,426, 0, 5-8) | ROAM spawns, depots, footbridges to the hub |
| Windward Bridge midspan | (0, 3,500, 106) | the postcard view: hub, bay, both ranges |
| Summit car park | (-3,236, 3,012, 826) | top of the Crown Stack and head of the Ladder; depot |
| Frostcrown Lookout | (-3,320, 3,224, 963) | stone lookout tower on the summit, footpath and stairs from the car park (240 across, 137 up), about 50 parts |
| Windward Ladder | (-3,094..-2,064, 2,950..3,620) | 12 legs, 11 hairpins, 715 vertical studs, visible from the whole bay |
| Larkspur Pass | (-3,880, 110, 342) | saddle in a cutting, views of Whitehorn and the vale |
| Driftwood Cove | (-5,480, -900, 16) | west beach, depot, small pier |
| Crater causeway | (-400, -4,650, 470) | drive across the lava lake; smoke plume; lay-by with kerbs |
| Lava Coast | (-1,500..1,200, -5,560..-5,880) | black-sand beaches under the cone |
| Cinder Lands and Lava Track | (-2,600, -3,500) | gravel track between the cinder cones |
| Anvil Brink | (2,640, 1,010, 405) | lookout at the mesa's west cliff, facing the hub |
| Wind farm | (3,000..4,200, 1,050..1,150, 400) | 8 turbines, rotors spun on the client |
| Brightwater straight | (1,545..5,305, -300..-540) | 3,786-stud top-speed run |
| Kestrel Gorge Arch | (5,330, 2,030, 55) | arch over the sheer-walled gorge |
| Northwind Coast | (2,100..4,800, 3,850..4,650) | cliff-top coast road, Northwind Rock offshore |
| Beacon Point lighthouse | (4,650, -3,700) | lighthouse with a rotating beam at night, depot |
| Glasswater Causeway | (2,800..3,950, -4,350, 6) | low causeway across the turquoise lagoon |
| Gull Rock | (620, 2,250) | islet in Paddock Bay |

---------------------------------------------------------------------------------------------------

## 9. Free roam: how the driving works

**Getting out.**
- The HQ garage gets a **ROAM** button. The server checks ownership, then `VehicleService` spawns the car in a free bay at the owner's gate plaza in a new **Roam** mode: no race rules or lap timing, same physics.
- **PADDOCK** (teleport home to the plot) and **GO TO RACE** (the existing flow) are the ways home.

**RoadPath** (new shared module).
- It rebuilds every road's centreline from the island config (the same fillet, stack and profile code as the generator), sampled every 8 studs as (x, y, z, heading). That is 13,440 samples.
- Uses: respawns, the minimap, the "nearest road" arrow and depot travel.

**Resets.**
- **Water:** wheel casts ignore water, so the client watches the chassis. If it is below WATER_Y - 4 (-7) for 1.5 s, or touching terrain water, the car respawns at the nearest RoadPath sample behind it, facing along the road at speed 0.
- **Lava:** CrackedLava in the crater lake does the same, back to the causeway. Lava is a reset, not a death.
- **Out of bounds:** |x| or |z| > 7,400, or y < -40.
- **Stuck:** a RESET button after 3 s stationary.

**Depots** (respawn and optional fast travel between discovered depots):
- West Gate, East Gate, Driftwood Cove, Summit car park, Anvil Brink, Brightwater junction (5,305, -398) and Beacon Point.

**Flying (the Robux flyer).**
- Bounds |x|, |z| ≤ 7,000; ceiling 1,200 absolute (the summit is 963, tower tops 346).
- No-fly column over the plot rows (section 7).
- Tower legs, struts and piers collide, so the flyer can thread the portals. The main cables do not collide and are not queried.

**Every vehicle can drive every road.**
- Hairpins have a 45 centreline radius, 27 at the widened inside edge, against the GP-1 lock radius of 23.4.
- Grades are ≤ 10 % on mountain roads and ≤ 6.5 % elsewhere.
- Nothing launches: lift-off speeds are listed in 5.5.
- Guard rails on every mountain leg's downhill side and on every viaduct and arch.
- Beaches shelve gently into the sea, and the water reset catches cars that go in.

**Loops and drive times.** Time is the sampled road length at the lowest of: the car's top speed, 1.15 × the road's design speed, and √(21.9 × 0.9 × bend radius). Then 8 % is added for acceleration.

| Loop | Length | 41 studs/s | 66 | 112 | 160 | 185 (F1) |
|---|---|---|---|---|---|---|
| Bayshore Ring (both bridges) | 19,471 | 8.5 min | 5.3 | 3.2 | 2.7 | 2.7 |
| Grand Coast Loop (West Gate, pass, south and east coasts, Windward Bridge, Bayshore) | 41,906 | 18.6 | 11.9 | 8.0 | 7.5 | 7.5 |
| Frostcrown Summit Run (West Gate, pass, Crown Stack, Ladder, Bayshore back) | 24,297 | 11.2 | 7.8 | 6.6 | 6.6 | 6.6 |
| Volcano Crossing (West Gate, Ember Basin, crater, Lava Coast, Sunrise Road, Emberline Bridge) | 27,827 | 12.6 | 8.4 | 6.6 | 6.4 | 6.4 |
| Anvil Run (East Gate, Anvil Road, plateau, Descent, Brightwater back) | 16,715 | 7.6 | 5.1 | 4.0 | 3.8 | 3.8 |
| Brightwater straight | 3,786 | 1.7 | 1.0 | 0.6 | 0.4 | 0.4 |

---------------------------------------------------------------------------------------------------

## 10. Terrain build, cost and baking

**Pipeline.** One module, run once at bake time:
1. Natural height field: base, mountains, landforms and water cuts, ported from `terrain.py`.
2. Stack faces.
3. Road profiles: fillets, auto profiles and vertical curves, ported from `roads.py`.
4. Road corridors: cuts and fills.
5. Bridge clearances.
6. Hub keep-out, gate channels and plazas.
7. Materials.
8. Water.

Surfaces are written with `WriteVoxelChannels`, using occupancy = clamp((h - 2 - yb) / 4, 0, 1) and shoreline voxels that hold both sand and water. Each write stays under the 4,194,304-voxel cap. The solid base below the surface band goes in with one `FillBlock` per 128-stud chunk.

**Cost** (rates from the terrain-tech report, applied to this island's 80.6 M stud² of land, of which 28 % is above 150):

| Item | Value |
|---|---|
| Generation on this Mac | 33 s at the all-mountain rate, about 21 s typical |
| Generation on a Roblox server (assumed 2x slower) | 66 s upper, **about 42 s typical**; the sea adds about 2.3 s |
| Surface-band voxels written | about 67 M |
| Place file, terrain | 16-19 MB (0.20-0.24 MB per M stud²), less with Expanded Terrain |
| Server memory, terrain | 258 MB (3.2 MB per M stud², measured) to 483 MB (6 per M stud², community reports) |

**Recommendation: bake.**
- Turn on Expanded Terrain, generate in Studio with a command script, and stamp an `IslandVersion` attribute.
- At boot, `IslandBuilder` compares the version and skips terrain. Server start then stays near today's 4.6-5.7 s plus about 1 s of part building.
- Runtime fallback, if the version is wrong:
  - sea and hub first;
  - land in 128-stud chunks, nearest the gates first, in 50 ms slices;
  - publish `IslandRadius` and then `IslandReady`.
  - ROAM stays locked until `IslandReady`. That is about 42 s typical on a server.
- Rojo's support for the Expanded Terrain property is unverified (risk 3).

**Materials** (Expanded Terrain slots allow tints with no asset ids):

| Material | Where |
|---|---|
| Grass and LeafyGrass | mixed by noise, below 200-420 |
| Meadow tint | 420-520 |
| Slate | 520-640 |
| Rock | slopes above 30-42° |
| Snow | above 690-760, reduced on faces steeper than 38° |
| Sand | beaches (under 14, within 160 of the shore) and the sea bed near shore |
| Basalt | volcano flanks, the crater causeway and the Lava Track |
| CrackedLava | ring round the rim; the lava lake gets a bright orange slot |
| Sandstone | Anvil cliffs and the top's rim; Ground on the mesa top |
| Limestone | headland cliffs under the bridge anchorages |
| Asphalt | under every paved road's deck (so roads read as dark lines from the summit even after the parts stream out) and on the terrain roads |
| Ground | under the gravel track |

---------------------------------------------------------------------------------------------------

## 11. Streaming, parts and lights (phones included)

**Workspace settings** (from the terrain-tech report):

| Setting | Value |
|---|---|
| StreamingEnabled | true |
| StreamingMinRadius | 128 |
| StreamingTargetRadius | 1,024 (about 5.5 s of look-ahead at 185 studs/s) |
| StreamOutBehavior | Opportunistic |
| StreamingIntegrityMode | PauseOutsideLoadedArea, with a styled "loading road" panel |
| PredictiveStreamingMode | Enabled |

Far LOD terrain keeps the whole island's silhouette on screen beyond 1,024. Runtime-built parts beyond 1,024 vanish, so the landmark silhouettes are a separate Persistent model (ModelStreamingMode Persistent) of about **300 parts**:
- both bridges' tower outlines and simplified cables;
- the turbines;
- the lighthouse;
- the summit lookout;
- the volcano plume emitter.

**Part budget** (segment model: a new deck part wherever the road would leave a straight chord by more than 0.25 studs or pass 64 studs).

Paved road segments: 4 parts each (deck, two edge lines, centre line), plus a guard rail and posts every 24 on mountain roads and viaducts, plus piers and caps on viaducts.

| Group | Parts |
|---|---|
| Bayshore Road West / East | 938 / 776 |
| Ember Basin Road | 720 |
| Larkspur Pass Road | 2,251 |
| Frostcrown Road | 3,866 |
| Crater Road | 2,806 |
| Anvil Road | 1,323 |
| Terrain roads and track (delineator posts every 64 a side, plus structure spans) | 1,229 |
| **Roads total** | **13,909** |
| Windward Bridge + Emberline Bridge | 2,080 + 1,550 |
| Kestrel Gorge Arch, causeway trestle | 260, 60 |
| Gate plazas (2) and footbridges (4) | 320 + 160 |
| Lighthouse, wind farm (8 × 14), summit lookout and car park, Anvil Brink, crater kerbs | 70, 112, 90, 40, 60 |
| Depots (Driftwood, Brightwater) and junction signs (18 × 4, SurfaceGui text) | 160, 72 |
| **Structures total** | **5,034** |
| Trees (1,200 × 3 parts: trunk and two ball canopies; Poisson disc on 51.7 M stud² of grass below 520 and under 25°, 24+ from roads; 23 per M stud²) | 3,600 |
| Boulders on slopes | 500 |
| Hairpin retaining walls | about 240 |
| **Island total** | **about 23,300**, plus 300 Persistent |

**Parts and lights inside one 1,024 circle** (what a streaming client holds; hub parts excluded):

| Place | Road parts | Structure parts | Trees and rocks | Total | Lights |
|---|---|---|---|---|---|
| West Gate | 232 | 160 | 99 | 491 (+ the hub) | 8 |
| Windward midspan | 0 | 1,365 | 0 | 1,365 | 38 |
| Summit car park (Crown Stack and Ladder) | 2,997 | 90 | 32 | **3,119** (the densest) | 4 |
| Crater causeway | 2,370 | 60 | 69 | 2,499 | 6 |
| Larkspur Pass | 2,144 | 0 | 124 | 2,268 | 0 |
| Anvil wind farm | 1,172 | 152 | 184 | 1,508 | 9 |

**Lights.** 119 Light instances in all, every one with Shadows off:

| Where | Lights |
|---|---|
| Windward Bridge | 38 |
| Emberline Bridge | 30 |
| Kestrel Gorge Arch | 4 |
| Gate plazas | 8 + 8 |
| Footbridges | 4 |
| Lighthouse | 2 |
| Turbine beacons | 8 |
| Summit | 2 + 2 |
| Anvil Brink | 1 |
| Crater lava glow | 6 |
| Depots | 3 + 3 |

No 1,024 circle holds more than 38, under the 40 cap.

---------------------------------------------------------------------------------------------------

## 12. Lighting and atmosphere

These go in the lighting section of WorldHub, the only place that may change. They are tuned so the towers and the volcano read at about 4,000 and the sea edge at 8,192 fades out.

| Atmosphere property | Value |
|---|---|
| Density | 0.24 |
| Offset | 0.10 |
| Haze | 1.0 |
| Glare | 0.3 |
| Color | (199, 214, 230) |
| Decay | (106, 130, 160) |

Other lighting:
- Day/night stays as now.
- Night uses the bridge lighting plan: flashing beacons, the cable necklace, deck lamps.
- The volcano plume is one ParticleEmitter with the built-in texture: Rate 6, Size 80-200, Lifetime 20, grey to dark. The rate is halved on low graphics quality.

---------------------------------------------------------------------------------------------------

## 13. Code plan (new files; forbidden files untouched)

| File | Purpose |
|---|---|
| `src/shared/Config/Island.luau` | every number in this document: LAND polygon, water cuts, islets, peaks, ridges, volcano, mesa, tables, road control points, stack definitions, bridges, junctions, depots, materials |
| `src/server/Build/Island.luau` | terrain generator (section 10) with the IslandVersion check and the runtime fallback |
| `src/server/Build/Roads.luau` | part roads from RoadPath through `Geometry.ribbon` and `Geometry.quad`, with rails, kerbs, viaducts and retaining walls |
| `src/server/Build/Bridges.luau` | the two suspension bridges, the Kestrel arch and the trestle (geometry recipe from the bridges report) |
| `src/shared/Util/RoadPath.luau` | centreline sampling (fillets, stacks, auto profiles, vertical curves) shared by builder, VehicleService and the client |
| `VehicleService` | Roam mode, gate-bay spawns, water, lava and out-of-bounds resets, depots |
| HQ garage UI | ROAM button |
| `WorldHub.luau` | **sea and lighting sections only**: extend the sea to ±8,192 with the bed profile and keep the hub Air clear; Atmosphere values from section 12. Re-read before every edit. |

Do not touch:
- `src/server/Build/Circuit.luau`, `src/server/Build/Decor.luau` or `src/shared/Config/Circuit.luau`;
- plots, buy pads or tracks.

Strict Luau, and selene clean on changed files. `tools/test_physics.luau`, `test_progress.luau`, `check_tracks.luau` and `check_circuit.luau` must keep passing. Add `tools/check_island.luau`, which asserts:
- junction heights agree;
- grade and radius limits hold per road;
- no terrain inside the hub footprint;
- bridge clearances hold;
- the harbour bed is ≤ -15.

---------------------------------------------------------------------------------------------------

## 14. Risks and tests

1. **Terrain-road normal flutter.** The terrain-tech report measured ±3-7° of hit-normal ripple every 4 studs on terrain slopes, which is 46 Hz at 185 studs/s. Coast, Coast East, Brightwater, Sunrise and Anvil Descent are terrain roads. **Test F1 at full speed on Brightwater first.** If it twitches, upgrade those roads to parts: about 36,500 studs at about 4 parts per 40 studs adds about 3,650 parts.
2. **Server start and memory.** Generating at runtime would take about 42-66 s and 258-483 MB. Bake (section 10).
3. **Expanded Terrain with Rojo** is unverified. Bake in Studio and confirm the property survives a sync.
4. **Summit shape.** The Crown Stack face and the Ladder face flatten the summit's south and east shoulders to about 786-830 around the 963 cone. Check from the bay that Frostcrown still reads as a peak. If not, lift the face top by narrowing the Crown Stack's top two legs.
5. **Hairpin terraces.** Fills reach about 40 at the hairpin ends and up to 107 under the Anvil Descent face. Use retaining walls and check them from the legs below.
6. **Slowest vehicles on 10 %.** Test the 41 studs/s kart up the Ladder (9,286 studs of stack) and the Crater North Stack.
7. **Streaming at speed.** Fast cars outrun full-resolution terrain more easily on the coast roads. Check PauseOutsideLoadedArea on a phone at 185 studs/s on Brightwater and the Bayshore.
8. **Water and lava resets.** Check the 1.5 s timer does not fire on the Glasswater Causeway (road 9 above the water) or in shallow beach water.
9. **Bridges.** Settled-raycast checks on deck joints and on cables (no query). The flyer must collide with towers.
10. **Prototype limits.** The prototype runs on a 16-stud grid; the real build runs at 4-stud voxels. Re-measure cuts, fills and fits after porting.

---------------------------------------------------------------------------------------------------

## 15. Doc notes (for README and DESIGN; I did not edit them)

- **README.**
  - New "Emberfrost Island" section: free roam with the ROAM button in the HQ garage; the two suspension bridges; Frostcrown and the Windward Ladder; the volcano crater crossing; The Anvil; the coast roads.
  - Gates and depots; PADDOCK and GO TO RACE take you home.
  - Lava and water reset the car.
- **DESIGN, World.** Island size, land area, sea extent, the hub kept as an island in Paddock Bay, gate plazas and footbridges, harbour water kept, no terrain in the hub footprint.
- **DESIGN, Roads.** The rules table (5.1), road list and lengths, stacks, structures, junction rule, "no tunnels" and why.
- **DESIGN, Streaming.** MinRadius 128, Target 1,024, Opportunistic, PauseOutsideLoadedArea, Predictive Enabled; Persistent silhouettes of about 300 parts; part and light budgets per 1,024 circle.
- **DESIGN, Terrain.** Baked with IslandVersion, Expanded Terrain, runtime fallback timings, materials.
- **DESIGN, Lighting.** Atmosphere values, bridge lighting, volcano plume.

---------------------------------------------------------------------------------------------------

## 16. Prototype files (this folder)

| File | What it does |
|---|---|
| `terrain.py` | height function: landforms, peaks, ridges, volcano, mesa, tables, water cuts, islets |
| `roads.py` | Road class (fillets, auto profiles, vertical curves, stats), stack and auto_stack, fall_line, junctions, the network |
| `carve.py` | stack faces, structure flags, corridor carving, bridge clearance, hub and plazas; writes `h16c.npz` |
| `render.py` | `preview.png` (`python render.py preview`) and the zooms |
| `island_numbers.py`, `loops.py`, `tables.py` | every number above (`numbers.json`, `numbers_out.txt`, `loops_out.txt`, `tables_out.txt`) |
| `diag.py`, `mis.py`, `prof.py` | checks for grade, radius and misfit |

Run everything with `.venv/bin/python` (numpy, scipy, matplotlib, pillow). A full rebuild of the height field takes about 8 s.
