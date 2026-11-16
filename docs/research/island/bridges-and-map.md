# Bridges and open-world map research: Paddock Tycoon island

Research for the "large mountain island" rebuild. Part 1 covers big suspension bridges; Part 2 covers open-world driving map design. Everything is turned into studs for this game. Calculations are in
`/private/tmp/claude-501/-Users-jmulhall--claude-spares-spare-vLq9Zl/3c941854-5ec0-49c0-8b7d-ae98caed6b02/scratchpad/island/understand/bridges-calc/calc.py`
(run it with `python3 -I calc.py`).

All names below are invented for this game. Jailbreak is used only as the reference for how open-world driving should *feel*. No layout, place, name or landmark is taken from it, and no real bridge is named or copied.

---------------------------------------------------------------------------------------------------

## 0. The game's own scale (read from the code): it drives every number below

| Fact | Value | Where |
|---|---|---|
| Physics scale | 0.448 m per stud. Real km/h = studs/s × 1.6. The car feels real gravity: g = 9.81 / 0.448 = **21.9 studs/s²** (workspace.Gravity stays 196.2; VehiclePhysics adds a counter-gravity term) | VehicleSpecs.luau:5, VehiclePhysics.luau:7 |
| Visual scale | Car models were built at about 0.28 m/stud and are 1.35-1.8x the real cars; a character is about 5 studs tall; a lane is 12-14 studs | VehicleSpecs.luau:8-11 |
| Top speeds (vmax, studs/s) | Rusty Roadster 41, Carbon Sprint 47, Rental Kart 50, Shifter Kart 66, Formula Junior 90, Formula 3 112, Formula 2 135, GP-1 160, GP-1 Evo 172, GP-1 Champion 185, Heritage '76 165, Apex Hypercar 175, Aero-Formula 160 | Config/Vehicles.luau |
| Tyre peak mu on asphalt | bikes about 1.7-1.85, karts 1.95, formula cars 1.5-1.84, hypercar 1.5. **Every vehicle holds at least about 1.4-1.5 g laterally before downforce** | VehicleSpecs.luau |
| Surface grip / drag multipliers | Asphalt 1.0 / 1.0, Concrete 0.97, Basalt 0.93, Ground 0.9 / 1.3, Rock 0.8 / 1.3, CrackedLava 0.8, Grass 0.6 / 1.6, Sand 0.45 / 3.0, Mud 0.4 / 3.0, Snow 0.35 / 2.2, Ice 0.15. A part's `Grip` / `Drag` attribute overrides these | VehicleSpecs.SURFACE_GRIP / SURFACE_DRAG |
| GP-1 geometry | 17 studs long, wheelbase 10.9 studs, wheel radius about 1.1 studs, ride height 0.45 studs, suspension travel about 0.15 studs, steering lock 25°, so full-lock radius at the rear axle is **23.4 studs** | Vehicles.luau h(), VehicleSpecs formula() |
| Wheel contact | Spherecast with the wheel radius, `IgnoreWater = true` | DriveController.luau:116-162 |
| Power on grades | The bikes and karts are overpowered for their weight. Steady speed on a climb (my model of their power, mass and drag): Rusty Roadster 41 flat → 37 at 10% → 34 at 15% → 31 at 20%. Rental Kart 50 → 46 → 42 → 39. **Grades up to 15% never stall anything** | calc.py |
| Guards | Plot cars must stay on their own plot. Circuit cars must stay on the circuit. Flying cars must stay inside `insideWorld()`: \|x\| ≤ WORLD_HALF_X (1160), \|z\| ≤ WORLD_HALF_Z (1090), Y ≥ -20, Y ≤ FLIGHT_CEILING + 20 (440, **absolute Y**). `clampedWorld` clamps Y to 10..420 | VehicleService.luau:1174-1190 |
| Plot Harbour upgrade | Superyachts are moored **in the sea behind every plot's back fence**: a quay at world \|z\| 934-944, yachts out to \|z\| ≈ 975, waterline y = -3, fireworks at y = 70 over \|z\| ≈ 980 | Trackside.luau:992-1050 |
| Quays and bollards | The quay walls (\|x\| = 1041, \|z\| = 933, Y -15..0) live in WorldHub `ground()`. That section is off-limits to this workflow, which may edit only `sea()` and `lighting()`. Bollards stand only beside the plots (\|z\| > 434), so **the four promenade ends (x = ±1041, z = ±380..430) are clear quay edge** | WorldHub.luau:90-125 |
| Sea fill today | FillBlock in 512-stud chunks with `task.wait()` after each one: water -3..-15, sand -15..-19, out to \|x\| 3000, \|z\| 2400 | WorldHub.sea() |

Consequences that shape the map:

1. **Keep open water behind the plots.** The north and south plot harbours need water from \|z\| 933 to at least about 1000, and 1100 or more to look right. The quay walls cannot be edited, so the hub should stay an island in its own water, with bridges from the promenade ends to the new land. (See 2.3.)
2. **Cars can get trapped in the sea today.** Wheels ignore water, and the "sank" test is Y < -20, but the sea bed is at -15. A car that drives into shallow water rolls along the bed at Y ≈ -14 and is never reset. Either add a reset for "chassis below WATER_Y - 4 and not over a part", or keep the sea bed at -24 or deeper wherever a road comes within 40 studs of water.
3. **Flight limits are absolute Y.** Mountains of 900 or more break FLIGHT_CEILING = 420 and the `clampedWorld` Y clamp. Make the ceiling about 420 above local ground, or about 1300 absolute. WORLD_HALF_X/Z must grow to the island (suggested ±4600 × ±3900).
4. Roaming the island needs a new car mode, because today a plot car is reset as soon as it leaves its plot. That is for the lead to decide.

---------------------------------------------------------------------------------------------------

## Part 1: Big suspension bridges

### 1.1 Real reference proportions

Golden Gate-class suspension bridge (official bridge district figures unless noted):

| Item | Real value | Ratio to main span L |
|---|---|---|
| Main span | 1,280 m | 1 |
| Side spans | 343 m each (suspended) | 0.27 |
| Total suspension length | 1,966 m; with approaches 2,737 m | |
| Tower height above water | 227 m | 0.177 |
| Tower height above roadway | 152 m | 0.119 |
| Clearance above high water | 67 m | 0.052 |
| Cable sag | 144 m (STRUCTURE magazine excerpt) | 1/8.9 |
| Main cable diameter | 0.92 m | 1/1390 |
| Suspenders | 250 pairs at 15.2 m (50 ft) spacing; cable bands every 50 ft | spacing = L/84 |
| Stiffening truss | 7.6 m (25 ft) deep, spans 15 m between suspenders; lateral bracing between the trusses added 1953-54 | depth = L/168 |
| Deck | 27 m wide; 19 m roadway between curbs; 3 m sidewalks; 6 lanes of 10-11 ft | width = L/47 |
| Tower leg base | 10 × 16 m per leg | |
| Anchorages | 60,000 tons each, massive concrete blocks, cables fixed in them at each end | |
| Deflection | 3.3 m down / 1.8 m up at midspan, 8.4 m sideways | |
| Paint | "International Orange", CMYK 0/69/100/6; closest stock paint is Sherwin Williams Fireweed SW 6328. Our in-game red-orange should be brighter (see 1.2) | |

Akashi Kaikyo (the longest of this type): main span 1,991 m, side spans 960 m, towers 282.8 m above sea, clearance 65 m, deck 35.5 m, cables 1.12 m, 1,737 lights (1,084 on the cables, red-green-blue sets, 28 patterns).

General design ratios (bridge engineering texts):

- **Sag/span** 1:8 to 1:12, preferred 1:9 to 1:11, average about 1:10.
- **Side/main span** about 1:4 with straight backstays, about 1:2 when the side spans are suspended. The range in practice is 0.17-0.5.
- **Stiffening truss depth** 1/60 to 1/170 of the span.
- The **main cable takes a parabola** under a uniform deck load, not a catenary. The difference is invisible at these sags.
- With the same horizontal pull and the same load per length, **side-span sag below its chord = f × (Ls/L)²**.

Art-deco tower language (bridge district pages):

- The rectangular tower portals get **smaller as they rise**, which stresses the height.
- The horizontal struts carry **non-structural chevron and stepped brackets** and **wide vertical ribbing** to catch the sun. The legs have **vertical fluting**.
- The concrete pylons at the bridge ends are **chevron-shaped** in plan and elevation and finish in staggered vertical tops.
- Roadway lamps are lean and angled (128 posts over 2.7 km). The railings use posts spaced far apart so drivers keep the view.

How the road reaches the deck: the deck height is set by ship clearance. Long bridges of this type span between **high headlands**, so the road meets the deck at its own level, with only short approach viaducts. The anchorages are set into the bluffs at the deck ends. Where the ground is low, the road climbs approach viaducts at 3-5%.

Night lighting on the reference:

- 24 low-pressure sodium sidewalk lights (6 per leg).
- Per tower: 12 × 400 W upward floodlights at sidewalk level and 12 more below the roadway. The architect wanted **less light at the top so the towers seem to soar** past the light.
- A 360° **flashing red aircraft beacon** on each tower top, plus red lanterns on the cables.
- Green and white navigation lights at midspan; red lights on the pier fender.
- Aviation practice: medium-intensity red L-864 flashes **30 times a minute** (20-40 allowed); steady red L-810 markers go part way up.

### 1.2 Proposed game bridges (studs)

Scale choice: at the visual scale (about 3 studs per real metre) a full-size bridge would be 3,800 studs between towers and 680 tall. That is too big for the island and above the flight ceiling. I recommend keeping the **real proportions at about 0.5x**: a 2,000-stud main span for the flagship and 1,400 for the second. These read as huge: the flagship tower is 69 characters tall above the water, and a GP-1 is 1/15 of the tower height above the deck. Both stay under a 420 ceiling.

| | Bridge A, flagship: "Saltwind Narrows Bridge" | Bridge B: "Ember Strait Bridge" |
|---|---|---|
| Main span (tower to tower) | **2,000** | **1,400** |
| Side spans (suspended) | 560 each (0.28 L) | 360 each |
| Anchorage to anchorage | 3,120 | 2,120 |
| Sag f (1/9) | 222 | 156 |
| Road at midspan / towers / anchorages | 106 / 96 / 90 (±1% crest; crest vertical radius 100,000) | 90 / 83 / 79 |
| Cable low point (8 above the road at midspan) | 114 | 98 |
| Cable saddle | 336 | 254 |
| Tower top above water | **346** (tower 250 above the road at the tower) | **264** |
| Cable slope at the tower: main side / backstay chord | 0.444 (24.0°) / 0.428 | 0.444 / 0.467 |
| Side-span cable sag below its chord | 17 | 10 |
| Suspender spacing | 40 (49 per plane in the main span, 13 per side span; 150 in total). 32 would read closer to the reference, for +25% suspenders | 40 (34 + 8; 100 total) |
| Suspender lengths | 8 → 222 | 8 → 153 |
| Cable segments (one per suspender gap) | 156; chord error 0.09 studs, invisible | 106; 0.13 studs |
| Water under it | Strait 2,400-2,500 wide; towers stand in the water 200-250 from each shore; side spans fly over the cliffs | Strait about 1,800 wide |

The two bridges use the same proportions, so they read as one family. Bridge B is smaller, and it could be painted a deeper red so the two can be told apart.

**Deck cross-section (Bridge A; Bridge B the same).** Studs from the centreline:

| Band | From - to | Notes |
|---|---|---|
| Median barrier | 0 - 1.5 (3 wide, 3 tall) | Concrete. Its sides are not flush with any slab edge |
| Two lanes | 1.5 - 25.5 | 2 × 12. Dashed white line between them; solid edge line at 25.5 |
| Shoulder | 25.5 - 29.5 | 4 |
| Traffic barrier | 29.5 - 31.5 (3.5 tall) | Concrete with a top rail in the bridge colour. Inset 0.2 from the slab edge so no faces are coplanar |
| Service strip | 31.5 - 40 | Grey deck plate |
| Cable plane / stiffening truss | 41 ± 0.75 | Suspenders land on the truss top chord |
| Walkway | 42 - 50, raised 1 | Jogs out to 52 - 60 round the outside of each tower leg, as pedestrians do on the reference |
| Outer railing | 50 - 50.6, 4.5 tall | Posts every 40, two rails |

Roadway is 63 studs between the barriers' outer faces. Total deck width is 101 studs (about L/20; the reference is L/47). A 2-lane version (1 + 1 lanes, 50 total) would look more slender if part count or looks matter more than racing four abreast.

Vertical layout of the deck: road slab 3 thick; stiffening truss hung **below** the road like the reference (top chord at road - 0.5, bottom chord at road - 12.5, so 12 deep ≈ L/168); bottom lateral bracing at road - 12.

**Towers (Bridge A).** Two legs centred at ±42 (under the cables), standing on a pier at Y 8.

| Section | Y from - to | Leg size (across × along) |
|---|---|---|
| Below deck | 8 - 86 | 16 × 24 |
| Portal 1 | 86 - 160 | 15 × 22 |
| Portal 2 | 160 - 222 | 14 × 20 |
| Portal 3 | 222 - 282 | 13 × 18 |
| Crown | 282 - 346 | 12 × 16, saddle housings on top |

- Leg inner face at the road is ±34, which clears the barriers by 2.5.
- Struts above the road: P1 at 152-162, P2 at 214-222, P3 at 274-282, and a top strut at 328-336. The portal openings shrink upward: 56, 52, 52, 46 tall. **The Aero-Formula can thread the portals.**
- Below the deck: a deck strut at 76-83.5, its top just under the truss bottom chord (road 96 - 12.5), so the deck sits on it. Add X-bracing between the legs from the pier to the strut.
- Detail: chevron brackets (two wedges at each strut end), three vertical ribs on each strut face, two fluting ribs proud by 0.5 on each broad face of every leg section. Each section steps in at least 0.5 per side, so no two faces are coplanar.
- Pier: concrete, 60 × 50 from the bed up to Y 8, with an 8-segment fender ring.
- Bridge B is the same at 0.7 scale: legs at ±42 (same deck), sections scaled in height (top 264).

**Anchorages.** One block per bridge end, about 140 wide × 90 long × 70 tall, dug at least 20 into the headland. The cables enter cable housings at the deck edges at about 6 above the road, and the road runs over the block. A pair of art-deco **chevron pylons** (about 70 tall, stepped tops) frame each bridge portal. These are the "gate" landmark at each end.

**Approaches.** Put each bridge between **cliff headlands about 85-95 high**, so the road meets the deck at its own level, as the reference does. Keep terrain at least 15 under the truss bottom chord below the side spans (terrain ≤ about 65 under Bridge A's side spans). The anchorage sits on the cliff top and the side spans fly over the cliff face and the beach.

- From the anchorage the road continues at deck level, or on a 200-500-stud approach viaduct (piers every 100, twin 5 × 5 columns plus a cap) over a gully at 1-3%.
- It then descends along the cliff at no more than 5-6%. From a shore road at Y 10 that is 80 studs of climb over 1,600-1,800 studs of road, with the bridge in view the whole way.
- Blend from the 5% approach grade into the 1% deck with a vertical curve of radius at least 1,800 (that is 72 studs long for a 4% change).

### 1.3 Geometry recipe (procedural parts)

Use x along the bridge from the near tower, and main-span length L.

```
cableY(x)      = saddle - 4*f*x*(L - x)/L^2          -- main span, 0 <= x <= L
sideCableY(u)  = lerp(saddle, anchorY, u/Ls) - 4*fs*u*(Ls - u)/Ls^2,  fs = f*(Ls/L)^2
roadY(x)       = roadMid - grade*abs(x - L/2)        -- ±1% crest (side spans keep the same grade)
suspender_i    = cableY(x_i) - bandRadius - (roadY(x_i) - 0.5)   -- vertical, on the truss top chord
```

- **Cable segments**: one cylinder from band point i to band point i+1. Roblox cylinders run along local X, so use `CFrame.lookAt(mid, b) * CFrame.Angles(0, math.pi/2, 0)`, or `Geometry.cylinder(parent, (b - a).Magnitude, 3.5, thatCFrame, props)`.
  - Segments **end exactly at the band points and never overlap**. Two same-diameter cylinders overlapping at a 0.6° angle would z-fight along the overlap.
  - The bend gap at each joint is about 0.02 studs, hidden under a **cable band**: a 4.2-diameter, 2.5-long cylinder at every suspender. The band is a different radius from the cable, so nothing is coplanar.
  - Main cable diameter is 3.5 studs, exaggerated from the real L/1390 (1.4) so it reads from a distance.
- **Suspenders**: one 0.8 × 0.8 block (or cylinder) per hanger, vertical, from the bottom of the band down to the truss top chord. Offset it 0.15 inboard of the truss face plane so no faces are coplanar.
- **Deck slabs**: pieces of at most 200 studs (the part size cap is 2048, and 200 gives streaming granularity). Each piece is rotated to its own chord of the ±1% profile; pieces share edges exactly. The kink per joint is 0.2%, far below anything the suspension feels.
  - Road markings are separate parts 0.05-0.1 thick sitting on the slab. A real height step means no z-fighting, and the wheel spherecast does not feel it.
- **Truss**: Warren pattern on the two outer faces only, one vertical and one diagonal per 40-stud panel per side. Members are 0.8 thick inside 1.6 chords, centred, so no faces are coplanar.
- **Tower**: blocks for the leg sections, wedges for the chevrons, thin blocks for the ribs (see 1.2).
- Split each bridge into models: Tower × 2, Anchorage × 2, one DeckSection per 200 studs (carrying its slab, barriers, truss, suspenders and the cable segments above it), and one Silhouette (see 1.6). Leave them **non-atomic**; anchored parts then stream part by part.

Collision and queries:

| Parts | CanCollide | CanQuery | CanTouch | CastShadow |
|---|---|---|---|---|
| Road slab, barriers, walkway, railings | yes | yes | | yes |
| Tower legs, struts, piers, anchorages | yes, so the flying car hits them | yes | | yes |
| Main cables | **no** | **no**, so wheel spherecasts and the camera ignore them | **no** | yes (long cable shadows across the deck look great) |
| Suspenders, cable bands, truss web, lamp heads, lights | no | no | no | **no** |

Materials:

- Steel in SmoothPlastic, about RGB (214, 74, 44). That is a brighter, more "Roblox" take on the reference's orange vermilion.
- Road: Asphalt (grip 1.0), RGB about (58, 60, 66). Walkway: Concrete. Barriers: light Concrete. Piers and anchorages: Concrete or Limestone.

### 1.4 Night lighting (fits Services/DayNight)

| Light | How | Count (Bridge A) |
|---|---|---|
| Aviation beacon on each leg top | Red Neon ball (diameter 4) on the crown. **Flashes 30 times a minute** (about 0.6 s on, 1.4 s off), all in sync from server time. Needs a new client tag (for example `AviationBeacon`); DayNight has no blink today | 4 |
| Steady red marker at mid-height | Red Neon ball, NightNeon | 4 |
| Cable "necklace" | Warm-white Neon balls (diameter 1.6) on every other cable band, about every 80 studs, NightNeon | about 80 |
| Tower uplight | Warm-white Neon strips on the inner leg faces at each portal (NightNeon), plus 2 upward SpotLights per leg at deck level (Range 120, Shadows off, NightLight). Keep the crowns dimmer, as the reference intends | 16 strips, 8 lights |
| Deck lamps | A lean angled pole and arm every 80 studs on each side, staggered, so there is a lamp every 40 along the bridge. Sodium-amber Neon head (RGB 255, 170, 80), NightNeon. A downward SpotLight on every other post (Range 60-80, Angle 100, Shadows off, NightLight) | 78 posts (234 parts), 38 lights |
| Navigation lights | Green and white Neon under midspan on both sides; red on the pier fenders | 6 |

Light Range now goes up to 120 (it was 60). Keep each bridge to **no more than 40 Light instances** with Shadows off. Light cost on phones scales with count and range.

### 1.5 Part counts and performance

calc.py tally for Bridge A:

| Group | Parts |
|---|---|
| Deck slabs, barriers, walkways, chords | 208 |
| Dashes and edge lines | 188 |
| Truss web | 312 |
| Railing posts | 156 |
| Lamps | 234 |
| Towers | about 2 × 180 |
| Anchorages | 2 × 40 |
| Cable segments | 156 |
| Suspenders | 150 |
| Bands | 150 |
| Beacons | 8 |
| Necklace lights | 78 |
| **Total** | **about 2,080 parts**, 38 lights |

**Bridge B: about 1,550 parts.** Building both takes well under 0.2 s of server time.

When a player is on Bridge A, about two thirds of it is inside the default 1,024-stud streaming radius, so about 1,400 parts are on screen. That is fine for phones (draw-call guidance is under 1,000 draw calls and 1M triangles; parts of one material batch).

**Far visibility: the important catch.** Roblox's automatic far-LOD (`Model.LevelOfDetail` = StreamingMesh, or the newer SLIM) does not help here:

- It is generated at publish time.
- It does not support models modified or created at runtime.
- The Model reference lists LevelOfDetail under the PluginOrOpenCloud capability, so game scripts are not meant to set it.

This game builds the world at server start, so **a runtime-built bridge simply vanishes beyond the streaming radius**. Terrain is different: the docs say distant terrain stays visible when not streamed.

So give every far landmark a **Persistent silhouette model** (`ModelStreamingMode.Persistent`; persistent models never stream out and always cost memory):

- Bridge A silhouette, about 70 parts: 2 towers as 4 leg blocks and 4 struts each, the 2 main cables as 12 + 2×4 coarse segments, the deck as 16 long blocks, 4 beacons and about 12 necklace lights per cable (NightNeon, so the bridge "necklace" shows across the water at night).
- All silhouette parts: CanCollide, CanQuery and CanTouch false; CastShadow false.
- The client hides the silhouette (`LocalTransparencyModifier = 1`) while the detailed section near that spot is streamed in. This avoids z-fighting between coarse and fine parts, since the coarse cable chords would poke out of the fine cable by up to 1.6 studs.

### 1.6 Other bridge types for variety (cheap and on theme)

- **Gate bridges** from the four clear promenade ends (x = ±1042, z = ±405) across a channel about 200 wide to the outer land. They are 50 wide, matching the promenade. Deck top Y = 0 meets the quay cap (top Y = 0) edge to edge, with no overlap. Each is a steel **through-arch**: 2 arches of 12 segments, 30 high, 10 hangers a side, about 80 parts. 4 bridges ≈ 320 parts.
- **Mountain viaducts** on the pass roads: concrete piers 60-200 tall every 120-160 studs, a box-girder deck 30 wide, 3.5-stud parapets.
- **Lava bridges**: short stone arches over glowing lava channels on the volcano flank.
- **A low causeway** (trestle at Y 4-6, about 1,000 long) over a shallow turquoise lagoon on the east coast, for the "driving on the sea" moment.

---------------------------------------------------------------------------------------------------

## Part 2: Open-world driving map design

### 2.1 What makes driving round a big island fun

Principles with sources, translated:

- **"If you can see it, you can drive to it."** This was a Criterion line about its open-world city. A compact map with a lot of drivable area beat Test Drive Unlimited's huge but empty map. *For us:* every landmark you can see, including the summit, the crater and the bridge decks, has a road or trail to it.
- **Something at every junction.** Density beats size. *For us:* a minor feature (a viewpoint, a sign, a small bridge, a reveal round a bend) every 600-1,000 studs of road. A major one (a landmark, a junction, a region change) every 2,000-3,000 studs. At GP-1 pace that is a big moment every 20-30 s; at kart pace every 50-70 s.
- **Paths, edges, districts, nodes, landmarks** (Lynch's city elements, applied to games by Upton and others):
  - Roads lead somewhere and never come to random dead ends.
  - Nodes (towns, car parks, viewpoints) sit along paths, with a landmark beside each node.
  - Terrain edges (ridges, straits, rivers) separate districts.
  - Districts differ in materials, flora and colour.
  - A study of open-world games found **landmarks and edges** are what players actually navigate by.
- **The triangle rule** (Nintendo's talk on its open-world terrain):
  - Build hills and mountains as triangles of **different sizes**. They pull the eye to their peaks, hide what is behind them, and reveal it bit by bit as you move. They also give a choice of over or round.
  - *For us:* separate peaks with gaps, not one continuous wall, so the hub and the bridges are glimpsed between them, and every road bend can uncover a view.
- **What the Jailbreak-style feel is made of** (feel only):
  - One seamless world with no loading.
  - Fast, forgiving vehicles on wide roads.
  - Very different biomes packed close together.
  - Big silhouettes on the skyline.
  - Many routes between any two places, so chases and races with friends branch.
  - Faint dirt trails that reward discovery (a hidden spot found only by a faint track and a smoke plume).
  - Spots where people park and show off cars.

Fun rules that come from our physics:

- **No launches.** A car leaves the road on a crest when v²/R_vertical > g. At GP-1 Champion top speed (185) that means any crest with a vertical radius under 1,563 studs. See the tables in 2.4.
- **No scraping.** A GP-1 floor (ride height 0.45, wheelbase 10.9) touches a sharp crest kink of 16.5% grade change, and its 3-stud nose overhang touches a sag kink of about 10-15%. Every grade change must be a vertical curve, with **no more than 1% grade change between adjacent road segments**.
- **Pave the roads with parts, not raw terrain**, at least where formula cars go. Their suspension travel is only about 0.15 studs, and 4-stud voxel terrain has facets and lumps. Raw terrain is for trails (bikes and karts). Terrain Asphalt roads could be tried for minor roads, but only after a test drive.
- **No traps.** Guard rails wherever a drop exceeds 4-6 studs. No holes. Beaches slope at 10% or less into water, plus the water reset from 0.2. Lava has a barrier and a reset back to the crater road. No ramps where trails meet roads (trail ends flush).

### 2.2 Island concept: a ring island round a central sound, with the hub in the middle

This layout meets the hard rules and the code constraints in section 0. The existing complex stays untouched at the centre, on its own quays, in open water:

- The **North Sound** keeps the north plots' yacht harbours.
- The **South Sound** keeps the south plots' yacht harbours.
- Channels about 200 wide on the east and west. **No terrain ever touches the part-built hub**, so nothing can poke through, z-fight or leave a gap there.
- Four gate bridges from the promenade ends carry players onto the **West Land** and the **East Land**.
- The two sounds open to the ocean through narrows. The two big suspension bridges span the narrows and close the island's ring road.

Every lap of the island crosses both big bridges over large water, the hub really is the crossroads in the middle, and there is water all round.

```
                 z
        +3900 ~~~~~ ocean ~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~ ocean
        +3300  headland ===[ Bridge A: Saltwind Narrows, main span 2000, towers 346 ]=== headland
               Stormcap Peak 930 (snow)  |                         |  Mistral Downs 240 (wind turbines)
               Summit Road loop          |       NORTH SOUND       |  Thornback Ridge 500-600
               Larchgate Pass 380        |   (yachts, big views)   |  Thornback Tunnel (Y 120)
         +933  West Shore Road ==========[  plot row N  (harbours) ]========== East Shore Road
         +405           gate bridges -> [ promenade  GP circuit  ] <- gate bridges
         -405           gate bridges -> [ promenade (race lobby) ] <- gate bridges
         -933                  =========[  plot row S  (harbours) ]==========
               Mount Ashcrown volcano    |       SOUTH SOUND       |  Sunfoam Coast beaches + causeway
               rim 560, lava lake 404    |                         |  Gullhaven harbour village
               Cinder Flats lava fields  |                         |  Lantern Point lighthouse 120
        -3150  headland =====[ Bridge B: Ember Strait, main span 1400, towers 264 ]===== headland
        -3600 ~~~~~ ocean ~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~ ocean
            x: -4000            -1240      -1042    0    +1042      +1240             +4000
```

| Element | Numbers |
|---|---|
| Hub (unchanged) | \|x\| ≤ 1042, \|z\| ≤ 933, ground Y = 0, quay walls down to -15 |
| East / west channels | \|x\| 1042 → 1240 (about 200 of water). Outer bank: rock revetment, or a part quay at Y 0 with terrain behind |
| North / South Sound | Water \|x\| < 1240 from \|z\| 933 to the narrows. North narrows at z ≈ +3300, 2,400-2,500 wide. South narrows at z ≈ -3150, pinched to about 1,800 wide by headlands at \|x\| ≈ 900. Bed -30 to -60 in mid-sound (deeper looks bluer; bed below -24 also makes the reset trip) |
| West Land / East Land | x ∈ ±[1240, 4000], z ∈ [-3000, +3000], with headlands to ±3300-3900 at the narrows. About 28M stud² of land in all: **1.6x as wide and about 2x the area of the roughly 5,000-stud Jailbreak-scale maps** (community estimate), and far taller |
| Ocean | Out to \|x\| ≈ 7600, \|z\| ≈ 7400. At least 3,000-3,600 beyond the coast, so atmosphere haze hides the world edge |
| Heights | Coast and cliffs 0-120. Shore roads 5-20. Mistral Downs plateau 220-260. Pass saddles 340-380. Volcano rim 560, crater floor 420, lava lake 404. Stormcap Peak 930, snow above about 780 |
| Flight | FLIGHT_CEILING about 1,300 absolute (or about 420 above local ground). WORLD_HALF_X/Z about ±4,600 × ±3,900 for the flying car |

Regions: eight districts. Each changes the terrain **material**, because `Terrain:SetMaterialColor` is global per material, so regions must differ by material rather than by tint. Each has one landmark.

| Region (invented name) | Character | Terrain materials | Landmark |
|---|---|---|---|
| Grand Prix Paddock (existing) | Hub on its quays | (parts) | Circuit floodlights at night; optional new "Paddock Spire" 300-350 tall (Persistent, about 40 parts, Neon beacon ring) |
| Stormcap Highlands (north-west) | Pine forest climbing to a snow peak | LeafyGrass, Rock, Slate, Snow | Stormcap Peak 930 with its summit car park and viewpoint |
| Larchgate Pass (west) | Switchback stacks over the west spine | Grass, Rock | A tall concrete viaduct |
| Mount Ashcrown and Cinder Flats (south-west) | Volcano, black flanks, lava | Basalt, CrackedLava, Rock | Crater glow and a smoke plume (Persistent puffs plus a close-up ParticleEmitter) |
| Saltwind Narrows (north) | Cliff headlands, bridge views | Limestone (white cliffs), Grass | Bridge A |
| Mistral Downs (north-east) | Rolling golden plateau, fast open road | Grass, Ground | 6 wind turbines, 150 tall (blades spun client-side) |
| Thornback Ridge (east) | Rocky ridge, tunnel and pass | Slate, Rock | Tunnel portals; a ridge-top lookout |
| Sunfoam Coast and Gullhaven (south-east) | Beaches, lagoon causeway, harbour village | Sand, Grass, Pavement | Lantern Point lighthouse, 120 tall (Persistent beacon) |
| Ember Strait (south) | Narrow strait, volcano behind | Basalt, Sand | Bridge B with the volcano framed behind it |

### 2.3 Road network: loops, never dead ends

Graph: two loops share the two bridges, the four gates tie the hub into both loops, and every mountain road is a through route.

| Route | Length (studs) | Notes |
|---|---|---|
| Coast Road, the outer ring incl. both bridges | **about 28,800** (23,500 of road + 5,240 of bridge) | Coastal cliffs, beaches, both bridges |
| Sound Shore Roads, west and east | about 7,000 each | Waterfront drive past the gates; climbs the last 1,600-1,800 to the bridge decks at no more than 5%. With the bridges these make the Sound Loop of about **19,000** |
| Larchgate Pass Road | about 9,500 | West gates → switchbacks → saddle 380 → down to the west coast |
| Summit Road | about 11,500 | From the pass saddle up the south face to Stormcap's summit car park (930), down the north face to the north Coast Road. A through route, not a spur |
| Crater Road | about 12,000 | South Coast Road → 1.5-turn spiral at 7-8% → rim notch (560) → causeway across the crater floor between lava pools → out through the breached west side → Cinder Flats descent at no more than 9% to the west Coast Road. You drive **over** the volcano |
| Thornback Pass and Tunnel | 7,000 + 3,500 (the tunnel itself 1,000 long at Y 120) | Two ways through the east ridge |
| Mistral Downs loop | about 3,500 | Fast plateau sweepers |
| Basin loops by the hub | 6,000-7,000 each | Shore road + a parallel foothill road at \|x\| ≈ 1,800, linked by two cross roads. **Short loops for karts and bikes** (GP-1 about 1 min, kart about 2.5 min) |
| **Core paved total** | **about 75,000** | Ring, bridges, shore roads, pass, summit, crater. The east extras add about 14,000 |

- Junctions every 1,500-3,000 studs on the ring.
- Every region has at least 2 exits.
- The furthest road point from a hub gate is about 9,000 studs of road: about 80 s in a GP-1 and about 3.5 min in a kart. The existing PADDOCK teleport stays the instant way home.

**Road classes.** v is the design speed in studs/s. Curve radius uses a comfortable lateral of 1.0 g, R = v²/21.9; every vehicle grips 1.4 g or more.

| Class | Paved width | Design v | Min radius | Grades | Crest / sag vertical radius | Banking |
|---|---|---|---|---|---|---|
| Coast Road, Shore Roads | 36 (2 × 13 lanes + 2 × 5 shoulders) | 120-140 on open sections, 80-100 rolling, 50-60 in towns | 660-900 open; 300-460 rolling; 115-165 towns | ≤ 6% sustained, 8% ≤ 300 studs | Crest ≥ v²/(0.5 g): 1,315 at 120, 1,790 at 140, **≥ 3,130 on any straight long enough to hit 185** | ≤ 6% |
| Mountain (Pass, Summit, Crater) | 28 (2 × 12 + 2 × 2), widened to 40-44 in hairpins | 60-90 on traverses, about 30 in hairpins | 165-370 traverses; **hairpin centreline R 40-50 (inside edge ≥ 30)**. The GP-1 needs 23.4 at full lock | 7-9%, ≤ 12% for ≤ 300 studs; **the hairpin turn itself ≤ 4%** | ≥ 330 at 60, ≥ 740 at 90 | 0 in hairpins (adverse camber makes cars slide) |
| Gate and avenue links | 50 at the gates, then 36 | 60-100 | ≥ 165-460 | ≤ 5% | ≥ 900 | 0 |
| Trails (terrain, bikes and karts) | 16-20 of Ground (grip 0.9, drag 1.3). Avoid Sand, Mud and Pebble on trails (drag 2.5-3.0) | 30-45 | ≥ 25 | ≤ 20%, 25% for ≤ 60 studs; cross-slope ≤ 10% | Smooth, no lips | n/a |

Curve radius and crest radius by speed (from calc.py):

| v (studs/s) | km/h | R at 1.0 g | R at 1.4 g | Crest radius where a car lifts off | Crest radius at 0.5 g unloading |
|---|---|---|---|---|---|
| 30 | 48 | 41 | 29 | 41 | 82 |
| 60 | 96 | 164 | 117 | 164 | 329 |
| 90 | 144 | 370 | 264 | 370 | 740 |
| 120 | 192 | 658 | 470 | 658 | 1,315 |
| 140 | 224 | 895 | 639 | 895 | 1,790 |
| 160 | 256 | 1,169 | 835 | 1,169 | 2,338 |
| 185 | 296 | 1,563 | 1,116 | 1,563 | 3,126 |

**Switchback stacks** (real reference: one famous Alpine pass climbs 1,808 m in 24.3 km with 48 hairpins, averaging 7.4%, max about 14%):

- Legs of 250-400 studs at 8% gain 20-32 studs each.
- Leg centrelines sit about 60-70 apart: 28 of road + a 1:1 rock cut + margin.
- 6-10 hairpins per stack.
- Never put a tight curve just after a crest.
- Gravel trails that cut **one** hairpin at a time are shortcuts at no more than 20% (Δh 32 over 160).

**Spiral volcano road.** The cone base is about 1,300 in radius and runs into the sea. The profile is concave: 10-15° low flanks rising to 30-35° near the rim (the shape of real stratovolcanoes). The rim circle is about 700 across and the crater 140 deep. The road is a benched terrace, with an uphill cut at 1:1 and a downhill fill at 1:2.

**"Drive forever up a mountain."** Coast (Y 10) → Summit (930) is 920 of climb at an 8% average, about 11,500 studs of continuous climbing: about 2.4 min in a GP-1 and 4.8 min in a kart. Add balcony traverses with views of the sound and the hub, a short half-tunnel gallery, and a snow shed near the top.

**Tunnels.**

- 32 wide (2 × 13 + 2 × 3), 24 to the crown, 400-1,000 long.
- Curved tunnels R ≥ 600 for sight lines; inside grade ≤ 5%.
- Neon light strips on both walls every 30; a PointLight every 90 (Range 60, Shadows off). Lit day and night.
- Art-deco portal frames echoing the bridge pylons.

**Viaducts.** Deck 30 wide; piers every 120-160; parapets 3.5. Viaduct ends sit flush with the road.

### 2.4 How long a loop takes

Average speed is taken as 0.66-0.90 of vmax: fast cars are corner-limited, slow ones barely slow down.

| Vehicle (vmax) | Coast Road ring, 28,800 | Sound Loop, 19,000 | Basin loop, 6,500 |
|---|---|---|---|
| On foot, Carbon Spikes sprint (33.75) | 15.8 min | 10.4 min | 3.6 min |
| Rusty Roadster (41) | 13.8 min | 9.1 min | 3.1 min |
| Carbon Sprint (47) | 12.0 min | 7.9 min | 2.7 min |
| Rental Kart (50) | 10.9 min | 7.2 min | 2.5 min |
| Shifter Kart (66) | 8.6 min | 5.6 min | 1.9 min |
| Formula Junior (90) | 6.7 min | 4.4 min | 1.5 min |
| Formula 3 (112) | 5.6 min | 3.7 min | 1.3 min |
| Formula 2 (135) | 4.9 min | 3.3 min | 1.1 min |
| GP-1 (160) | 4.3 min | 2.8 min | 1.0 min |
| Apex Hypercar (175) | 4.0 min | 2.7 min | 0.9 min |
| GP-1 Champion (185) | 3.9 min | 2.6 min | 0.9 min |

A grand tour (ring + pass + summit + volcano, about 51,000 studs) takes about 8-9 min in GP-1-class cars, 14 min in a Formula Junior and 23 min in a Rental Kart.

Targets to keep:

- **One full ring must fit inside the 15-minute Grand Prix cycle** for every engine vehicle. The current size does: 13.8 min worst case for the slowest bike.
- At GP-1 pace a ring is about a quarter of the 18-minute day, so night comes round about every 4 laps.
- The ring scales linearly: shrink the land to x ±3,600 to bring the ring to about 25,000 (GP-1 3.7 min, kart 9.5 min). Do not go above about 30,000.

### 2.5 Making the hub visible and reachable from everywhere

- **Bowl views.** Mountains stand 1,800-3,300 from the hub, so every ridge road looks down on the circuit. At 2,500 studs a 930 peak stands 20° above the hub's horizon, a dramatic skyline. Shape the mountains as separate triangles with gaps, so the hub is glimpsed between them from the far coasts.
- **Vistas.** Align the gate links and the shore roads so the hub, or the Paddock Spire, sits dead ahead on their long straights, the way avenues point at a monument.
- **Skyline.** From the hub, Bridge A's towers (346) stand about 6° above the horizon at about 3,300 away, beyond the north row. The volcano (560) and Stormcap (930) are terrain, so they stay visible at distance.
- **Persistent landmarks.** Bridge silhouettes, Paddock Spire, lighthouse, turbines and volcano plume, at about 300 parts in all. Night versions use NightNeon (necklace lights, beacons, the lighthouse lamp, crater glow).
- **Atmosphere.** Today it is Density 0.3, Haze 1.4. Test at 3,500 studs. I expect Density about 0.22-0.25 and Haze about 1.0 will be needed for the towers and the volcano to read from the hub. This is a `lighting()` edit.
- **Signs and the teleport.** Every junction sign has a "Grand Prix Paddock" line with an arrow. The PADDOCK and GO TO RACE teleports remain.

### 2.6 Signposting and names

Sign sizing comes from on-screen legibility. On a 1080-pixel-tall view with a 70° field of view, a stud at distance d covers about 770/d pixels. 16 px text therefore needs letters d/48 studs tall.

| Sign | Letter height | Size | Placement |
|---|---|---|---|
| Main junction gantry or roadside board on the Coast Road (read at 400, about 3 s at 120 studs/s) | **8 studs** | Board about 60 × 24, 1-3 lines | 300-450 before the junction, with a confirmation sign 100 after |
| Mountain roads (read at 150) | 3-4 studs | Board about 24 × 10 | 120-180 before the junction |
| Region welcome boards | 6-10 studs | Big stone or painted boards | "Welcome to Mistral Downs" at region edges |
| Viewpoint name boards | | | One per lookout, with a car park and a bench |
| Hairpin chevron boards | | Red and white | Round the outside of every hairpin and every curve tighter than its road's design radius |

Text rules:

- Text in a SurfaceGui TextLabel with TextScaled and the game's FredokaOne face; white on bold blue or green with a white border.
- LightInfluence about 0.2 so signs read at night (like retroreflective sheeting).
- PixelsPerStud about 20. **One SurfaceGui per sign.**
- Draw arrows from rotated Frames rather than relying on glyphs. No asset ids.

Naming rules:

- No abbreviations anywhere visible: "Mount", not "Mt."; "Point", not "Pt."; "Road", not "Rd"; "North", not "N"; no "km". Prefer arrows and names to distances. If distance is ever shown, write it in words, for example "2 minutes".
- Route names: Coast Road, Shore Road, Pass Road, Summit Road, Crater Road, Paddock Gate. Each route can carry a colour badge on its signs (Coast blue, Summit green, Crater orange, Paddock gold).
- The invented names proposed above:
  - Places: Redline Island (island), Saltwind Narrows Bridge, Ember Strait Bridge, North Sound, South Sound, Stormcap Peak, Stormcap Highlands, Larchgate Pass, Mount Ashcrown, Cinder Flats, Mistral Downs, Thornback Ridge, Thornback Tunnel, Sunfoam Coast, Gullhaven, Lantern Point.
  - Viewpoints: Narrows Lookout, Crater Rim Lookout, Summit Car Park.
- Avoid these:
  - Jailbreak's names: Rising City, Crater City, Mountainside Town, Trade Port, the Mansion, the volcano base, prison, cargo port, power plant, museum, casino, bank, jewellery store, military base.
  - Any real bridge or volcano name, and "Golden" anything near a bridge.
  - Real brands.
  - Names I checked and dropped for clashes: "Skyreach" (a dungeon in a well-known online game), "High Moor" (a fantasy-setting region), "Port Sorell" (a real town).

### 2.7 Terrain build numbers and the terrain/part join

**Volume.**

- Land is about 28M stud², or 1.75M voxel columns.
- A **surface shell** about 16-20 studs thick (4-5 voxels, more on steep faces) is about **9-13M voxels**.
- A fully solid island at an average height of about 120 above the bed is about **55-60M voxels**.
- Writes are capped at 4,194,304 voxels per Read/WriteVoxels call, and resolution must be 4, so at least 3 calls for the shell and at least 15 for solid. In practice use 256 × 256 chunks with a vertical band fitted to each chunk's height range.

**Timing** (DevForum anecdotes only, so measure with os.clock):

- One developer wrote 1k × 1k × 256 studs (4M voxels) in under a second. That suggests **about 3-5 s for the shell** and 15-25 s for solid, plus noise and heightfield time (2M columns × about 6 octaves of math.noise ≈ 1-3 s).
- Another found copy-and-paste of a TerrainRegion took about 5 s against 85 s for WriteVoxels on his map.
- So a pre-baked TerrainRegion pasted at start is the fast path if Studio work is ever allowed. Generating from a heightfield module at start fits the current runtime-build pattern.
- **Use the shell.** Nobody goes inside a mountain: tunnels are part-built tubes through the carved shell.

**Sea.** Ocean area is about 200M stud² at 12 deep, about 35-40M water voxels. FillBlock is engine-side and fast, but today's sea() yields once per 512-stud chunk: about 900 chunks for the new extent, about **15 s of waits at 60 Hz**. Use 2,048-stud chunks (about 60 calls, about 1 s). The sounds and straits should be deeper (bed -30 to -60).

**Shorelines.** Newer `WriteVoxelChannels` can write SolidOccupancy and LiquidOccupancy together, giving clean beaches where water and sand share voxels.

**Distant shores.** At distance, terrain LOD can make low land look flooded (a DevForum report of land overlapped by water far from the camera). Keep land within 20 studs of the waterline at least 4-8 above the water, and give beaches a clear rise.

**Joining terrain to parts** (roads, bridge abutments, gate quays):

- Part ground is **at least 3 thick**. Aim the terrain surface at **part top - 1.0 to -1.5** along and under the part.
- The terrain surface then passes *inside* the part's volume. It is hidden, and never coplanar with the top or bottom face. It meets the side faces in a clean line, with no ditch and no gap.
- Keep any terrain feature (rocks, sharp folds) 8 or more studs from the road edges, so voxel lumps (up to about a voxel) cannot rise through the top.
- Embankments: fill at 1:2, cut at 1:1 in rock.
- Trees: the trunk base 1-2 studs into the terrain (raycast after generation). Nothing floating.
- Shore roads run at least 6 above the water, with guard rails where the drop exceeds 4.

**Materials.**

- Built-in terrain materials only. MaterialVariants need texture asset ids, so they are out.
- Pick bright SetMaterialColor values per material (Roblox game look).
- Terrain.Decoration (animated grass) is global. Test its cost on phones over this area, and keep it off if in doubt.

### 2.8 Performance budget (new content)

| Item | Count | Notes |
|---|---|---|
| Paved road surface (core 75,000 studs; about 30-stud ribbon quads via `Geometry.ribbon`: 1 part on straights, 3 on arcs, 4 when twisted) | about 15,000-20,000 parts | About 0.2-0.27 per stud including centre dashes. Terrain verges instead of verge parts save about 40% |
| Guard rails (about 35% of road), posts and rails | about 4,000 | |
| Bridges A + B | about 3,600 | |
| Gate bridges | about 320 | |
| Tunnels (2 × 1,000 studs) | about 1,000 | |
| Signs | about 300 parts + about 150 SurfaceGuis | |
| Street and tunnel lights | about 1,500 parts | **≤ 40 Light instances inside any 1,024-stud circle** |
| Trees (procedural, 3-4 parts each, about 1,500) | about 5,000-6,000 | |
| Rocks and props | about 3,000 | |
| Persistent silhouettes | about 300 | |
| **Total new parts** | **about 35,000-40,000** | Server build about 1 s |
| Inside a 1,024 streaming circle | **about 3,000-5,000 parts** | Mobile-safe (one mobile game cited on the DevForum runs 13.5-14k parts in total) |

Terrain: shell of about 10-13M voxels written in about 3-5 s, plus ocean FillBlocks of about 1 s at 2,048-stud chunks.

**Target server start: under 10 s added** to today's.

**Streaming settings.**

- Keep StreamingTargetRadius at 1,024 (the default, recommended).
- With cars at up to 185 studs/s (5.5 s across the target radius) and client-simulated wheels that fall through ground that has not streamed in, consider **StreamingMinRadius 256-384** (default 64) with StreamingIntegrityMode **PauseOutsideLoadedArea** and StreamOutBehavior **Opportunistic**. Test on a phone at GP-1 Champion speed on the Coast Road straights.
- Floating-point precision: everything stays within ±7,600 studs. Float spacing at 8,192 is about 0.001 studs. DevForum reports of jitter start at about 8,000 or more, so the drivable land at ±4,000 is safe.

---------------------------------------------------------------------------------------------------

## 3. Checklist for the build agents

1. Hub untouched. Water stays behind the plot harbours (\|z\| 933 → 1,100 or more). The east and west channels stay about 200 wide. Gate bridges land on the clear promenade ends (x = ±1,042, z = ±380..430) with deck top Y = 0, edge to edge with the quay cap.
2. Water trap: add the server reset below WATER_Y - 4 (over no part), or keep beds at -24 or deeper near roads.
3. Raise FLIGHT_CEILING and the `clampedWorld` Y clamp; grow WORLD_HALF_X/Z; free-roam car mode.
4. Paved roads as part ribbons on Spline frames:
   - no more than 1% grade change per joint;
   - vertical curves per the table;
   - hairpins R 40-50 at no more than 4%;
   - no crest under 3,130 radius on top-speed straights.
5. Bridges per 1.2-1.5. Cables, suspenders and lamps have CanCollide, CanQuery and CanTouch false. Deck pieces of 200 or less. Persistent silhouettes with a client hide.
6. Night: NightNeon and NightLight tags as now, plus a new synced 30-per-minute `AviationBeacon` blink.
7. Signs: FredokaOne, no abbreviations, invented names only. Letters 8 studs on the Coast Road, 3-4 on mountain roads.
8. Measure and say the numbers: total parts, parts inside a 1,024 circle at the hub, on Bridge A and on the summit; terrain voxels written; server start time; phone FPS at GP-1 Champion speed.

## 4. Doc notes for README / DESIGN (for the lead to merge; not written to the docs)

- **World (new section).** Redline Island is a ring island round a central sound. The Grand Prix Paddock (six plots, the circuit, the lobby and the promenades) sits unchanged at its centre on its own quays at Y = 0. Four gate bridges from the promenade ends cross channels about 200 wide to the West and East Lands. The yachts of the Harbour upgrade moor in the North and South Sounds.
- **Bridges.** The Saltwind Narrows Bridge (main span 2,000 studs, towers 346 above the water, deck 106) closes the north of the ring. The Ember Strait Bridge (main span 1,400, towers 264, deck 90) closes the south. Both are art-deco style suspension bridges in red-orange, lit at night with cable "necklace" lights and flashing red tower beacons.
- **Regions.** Stormcap Highlands (snow peak 930), Larchgate Pass, Mount Ashcrown volcano (crater road over a lava lake, Cinder Flats), Saltwind Narrows, Mistral Downs (wind turbines), Thornback Ridge (tunnel and pass), Sunfoam Coast with Gullhaven and Lantern Point, Ember Strait.
- **Loops.**

  | Loop | Length | GP-1 | Rental Kart |
  |---|---|---|---|
  | Coast Road ring | about 28,800 studs | about 4.3 min | about 11 min |
  | Sound Loop | about 19,000 | about 2.8 min | about 7 min |
  | Basin loops | about 6,500 | about 1 min | about 2.5 min |

  Every mountain road is a through route. One ring fits inside the 15-minute race cycle on every vehicle.
- **Driving rules of the world.**
  - Paved roads are part-built.
  - Mountain grades are 7-9%, at most 12% for short pitches; hairpins have a radius of 40-50 studs.
  - No crest or ramp launches a car.
  - Off-road trails are terrain Ground for bikes and karts.
- **Performance.** About 35-40k new parts, about 3-5k inside the streaming radius. The terrain shell is about 10-13M voxels; persistent silhouettes keep the bridges, volcano plume, lighthouse and turbines visible beyond the streaming radius.

---------------------------------------------------------------------------------------------------

## Sources

- Golden Gate Bridge District, design and construction statistics: https://www.goldengate.org/bridge/history-research/statistics-data/design-construction-stats/
- Golden Gate Bridge District, colour and art deco styling, and lighting: https://www.goldengate.org/bridge/history-research/bridge-features/color-art-deco-styling/
- Golden Gate Bridge District, art deco on a grand scale: https://www.goldengate.org/exhibits/art-deco-on-a-grand-scale/
- Golden Gate Bridge District, hanging the roadway deck (25 ft trusses, 50 ft suspender spacing): https://www.goldengate.org/exhibits/hanging-the-roadway-deck/
- Golden Gate Bridge District, how the bridge spans the Golden Gate: https://www.goldengate.org/exhibits/how-the-bridge-spans-the-golden-gate/
- Wikipedia, Golden Gate Bridge (paint, deck, aircraft and navigation lights, fog horns): https://en.wikipedia.org/wiki/Golden_Gate_Bridge
- STRUCTURE magazine excerpt via Scribd (sag 144 m): https://www.scribd.com/document/705953328/The-Golden-Gate-Bridge
- Wikipedia, Akashi Kaikyo Bridge: https://en.wikipedia.org/wiki/Akashi_Kaiky%C5%8D_Bridge
- Suspension bridge preliminary design ratios (sag 1:8-1:12, side span 1:4 or 1:2, truss depth 1/60-1/170): https://www.scribd.com/document/453524705/DFSFSDF and https://lbcc.pressbooks.pub/structuraldesign/chapter/chapter-4-catenary-cables-and-arches-2/
- FAA obstruction lighting (L-864 at 20-40, now 30 flashes per minute; L-810 steady): https://www.faa.gov/documentLibrary/media/Advisory_Circular/150-5345-43J.pdf and https://flashtechnology.com/tower-lighting-guidelines
- Roblox instance streaming docs (terrain visible at distance, radii defaults, persistent models, integrity mode): https://create.roblox.com/docs/workspace/streaming
- Roblox SLIM docs (publish-time generation, no runtime-modified models): https://create.roblox.com/docs/en-us/workspace/streaming/slim.md
- Roblox streaming techniques (runtime-modified models unsupported for LOD, split big models): https://create.roblox.com/docs/en-us/workspace/streaming/techniques.md
- Roblox Model reference (LevelOfDetail is PluginOrOpenCloud only): https://create.roblox.com/docs/reference/engine/classes/Model
- Roblox Terrain reference (ReadVoxels/WriteVoxels limit 4,194,304 voxels, resolution 4): https://create.roblox.com/docs/reference/engine/classes/Terrain
- DevForum, new voxel channel API and shorelines: https://devforum.roblox.com/t/new-voxel-api-to-work-with-shorelines/2828798
- DevForum, WriteVoxels vs PasteRegion timings: https://devforum.roblox.com/t/writevoxels-vs-pasteregion/137293
- DevForum, terrain LOD thread (land overlapping water far away): https://devforum.roblox.com/t/terrain-level-of-detail-how-exactly-does-roblox-lod-work/1877015
- DevForum, part size cap 2048: https://devforum.roblox.com/t/robloxs-max-part-size/2175620
- DevForum, light ranges doubled to 120: https://devforum.roblox.com/t/extended-light-ranges-doubling-the-limit-to-120/3954367
- DevForum, floating-point issues far from origin: https://devforum.roblox.com/t/floating-point-reaching-very-early-under-10k-studs/2879723
- Roblox performance design (1,000 draw calls and 1M triangles baseline): https://create.roblox.com/docs/performance-optimization/design
- DevForum, part counts on mobile (one mobile game at 13.5-14k parts): https://devforum.roblox.com/t/is-this-too-many-parts-for-a-game-targeting-iphone-tablet-players/801360
- DevForum, map size discussion (Jailbreak-scale map about 5,000 studs, community estimate): https://devforum.roblox.com/t/is-a-50k-studs-x-50k-studs-map-too-big/1454280
- Criterion on its open-world city ("if you can see it, you can drive it"; condensed vs huge and empty): https://escapistmagazine.com/?p=51375 and https://www.gamespot.com/articles/15-years-ago-burnout-paradise-redefined-what-an-arcade-racing-game-could-be/1100-6510819/
- Game Developer, realism and legibility in open-world level design (Lynch's elements, landmarks and nodes): https://gamedeveloper.com/design/realism-and-legibility-in-open-world-level-design
- Wellesley, The Image of the Open World Game (landmarks and edges are what players use): https://cs.wellesley.edu/~pmwh/mvmap/papers/open_world_elements/open_world_elements.html
- Breath of the Wild triangle rule (CEDEC 2017 talk write-ups): https://www.nintendolife.com/news/2017/10/zelda_breath_of_the_wilds_ingenious_design_is_all_about_triangles_apparently and https://gmtk.substack.com/p/how-nintendo-solved-zeldas-open-world
- Stelvio Pass figures (48 hairpins, 1,808 m over 24.3 km, 7.4% average, about 14% maximum): https://www.cyclingweekly.com/routes/riding-sky-taking-passo-dello-stelvio-404645 and https://climbfinder.com/en/climbs/passo-dello-stelvio-val-mustair
- Mount Fuji crater and slopes (crater about 500 m wide and 250 m deep; 31-35° upper slopes, under 10° lower): https://www.britannica.com/place/Mount-Fuji and https://volcanoes.sdsu.edu/stratovolc_page.html
- Jailbreak fan and guide pages (only to list names to avoid): https://www.sportskeeda.com/roblox-news/top-5-worst-heist-locations-roblox-jailbreak and https://progameguides.com/roblox/best-locations-to-rob-in-roblox-jailbreak/
