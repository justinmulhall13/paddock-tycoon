# Paddock Grand Prix venue: art direction spec

Two builders implement this in parallel, without talking to each other:

- **Decor builder** owns `src/server/Build/Decor.luau`. WorldHub.luau call sites need no change; see section 6.1.
- **Circuit builder** owns `src/server/Build/Circuit.luau` and `src/shared/Config/Circuit.luau`.

This file is the source of truth. All paths are absolute or relative to the repo `/Users/jmulhall/Documents/paddock-tycoon`.
The tools live in `V = /private/tmp/claude-501/-Users-jmulhall--claude-spares-spare-vLq9Zl/3c941854-5ec0-49c0-8b7d-ae98caed6b02/scratchpad/venue`.

User request: "make the stadium look more like a real F1 stadium. The track is fine; the sponsors and stuff look like ass."

Hard rules (from the brief, restated so nobody has to look elsewhere):

1. **Brands.** Every sponsor is invented. No real brand, logo or team name. Don't copy the colour-and-shape combination or the typography of a real sponsor's mark. Teams are only colours (Red, Orange, Silver, Blue, Green, Pink).
2. **No abbreviations in visible text.** Write words in full. Brand names are fine. Banned in visible text: "GP", "F1", "TV", "VIP", "T1", "No.", "St.", "&". `gui_probe.luau` checks this.
3. **Leave the track alone.** Don't touch the racing surface, kerbs, gravel, racing line, barrier lines and colliders, pit lane geometry, CircuitPath, or the night lighting. The night lighting means `floodMast`, `lampBank`, `lapLights`, `laneLights`, `pitWallLights`, `fillGaps`, every Light, and the NightLight/NightNeon tags. `lights_diff.py` must print `UNCHANGED`. (Lifted by design in the fix pass, after the Studio preview found the Turn One braking zone nearly black: the circuit now has 69 lights and `lights_diff.py` prints `CHANGED`. See sections 7 and 10.)
4. **Roblox game look.** Bright, bold, readable at speed and from a distance. Use procedural parts and SurfaceGuis only: no meshes and no image assets.
5. **Clean geometry.** No z-fighting: no same-direction coplanar overlapping faces. Nothing floating, and nothing clipping into the track, the barriers or other parts. Supported parts sink 0.1 into what holds them (the house rule). The circuit sits far from the plots and streams with StreamingEnabled, so nothing may rely on client-side lookups at load.
6. **Budget.** See section 7.
7. **Workflow.** Don't use Roblox Studio tools. Don't run `tools/bundle.py`. Don't commit. Don't edit README, DESIGN or docs (doc notes are in section 9). selene must be clean on changed files. `luau tools/check_circuit.luau`, `tools/test_physics.luau` and `tools/test_progress.luau` must still pass.

---

## 1. What is built today, and why it looks cheap

### 1.1 Inventory (measured with the offline mock, `V/count.luau`, before any change)

| Section | Parts | SurfaceGuis | GUI instances | GUI pixels (Mpx) | What carries text |
|---|---|---|---|---|---|
| Barriers | 2,347 | 102 | 204 | 0.80 | 102 sponsor `Board`s |
| Grandstands | 1,404 | 77 | 154 | 1.07 | 25 `RoofFascia` pieces, 52 `BackBand` pieces |
| PitBuilding | 193 | 30 | 60 | 0.92 | 12 roof fascias, 6 headers, 6 panels, 6 paddock signs |
| PitLane | 479 | 24 | 48 | 0.42 | 20 pit wall pieces, 4 pit signs |
| Bridges | 162 | 8 | 16 | 0.18 | 8 girder pieces |
| Gantry | 35 | 2 | 4 | 0.06 | beam (2 faces) |
| Grid, Signs, RecordBoard | 70 | 21 | 93 | 0.69 | unchanged by this work |
| Surface, Kerbs, Gravel, Turf, Colliders, Floodlights, Marshals | 3,370 | 0 | 0 | 0 | none |
| **Total** | **8,060** | **264** | **578** | **4.14** | |

Fans add 437 `Fan` and 437 `FanHead` parts at 9% seat occupancy. There are 63 lights, all night lights.

### 1.2 Diagnosis

1. **Sponsor boards are a sparse picket of mismatched slabs** (`Circuit.luau:886-893`, `Decor.luau:107-123`).
   - Each board is a 14 x 2.2 x 0.3 slab, one every 44 studs, and only on walls longer than 60 studs. That covers about 32% of the wall.
   - `sponsorK += 1` per board (`Circuit.luau:890`), so every board shows the next sponsor in the list. No two neighbours match and the run never reads as one brand.
   - Every board floats 0.1 off the wall face. `clash_venue.py` reports all 102 boards as touching nothing.
   - Beyond the boards, 6,316 studs of perimeter wall are plain white concrete (`Circuit.luau:872`).
2. **The sponsors have no identity** (`Decor.luau:13-24`). Each sponsor is a name plus two colours, rendered as plain text: one font for all of them (TitilliumWeb Heavy Italic, `Decor.luau:9`), at 84% of the board height (`Decor.luau:90`), on a flat colour field.
   - There are no logo marks, stripes or lockups, so all ten brands look the same.
   - `TextScaled` makes short names huge and long names tiny, so the scale is inconsistent.
   - Some colour pairs were never checked against real marks. `TORQUA OIL` is dark green with pale gold, which is close to a famous watchmaker's pairing.
3. **One gold-on-black slogan covers every hero surface.** `TITLE = "PADDOCK GRAND PRIX"` (`Circuit.luau:48`), drawn in `GOLD` on `INK` (`:53-54`), is the only text on about 75 surfaces:
   - pit wall (`:1132`)
   - pit roof fascias (`:1345-1346`)
   - gantry (`:1408`)
   - grandstand back bands (`:1501`) and roof fascias (`:1510`)
   - footbridges (`:1559`)

   Nothing big carries a sponsor. Nothing tells you where on the lap you are.
4. **The pit wall looks like a stencil** (`Circuit.luau:1132`). It shows kerb-red text on white concrete at 10 pixels per stud, repeated 20 times.
5. **Tyre walls are unbranded rubber.** The belts alternate red and blue (`Circuit.luau:936`). On a real circuit the conveyor-belt covers are a prime sponsor surface.
6. **The grandstands look empty and random.**
   - Seat colours shift one team per row (`(b + r) % nb`, `Circuit.luau:1457`), which makes a diagonal rainbow.
   - Only 9% of seats have a fan (`:1466`).
   - The 25.6-stud back walls (`:1479`) and end walls (`:1515`) are blank white. Those end walls frame the spawn terrace, which is the first thing every player sees.
7. **The gantry is anonymous** (`Circuit.luau:1394-1435`). It is a plain ink beam with the gold title: no timekeeper branding and no header.
8. **The pit building is a white box.** It has no podium. The headers are plain text. The 30-stud paddock apron behind it (`:1282`) is empty concrete, with no team motorhomes.
9. **Real-venue furniture is missing.** No video screens, TV camera towers, flags or trackside hoardings exist anywhere on the circuit.

---

## 2. The look

Players should know instantly that this is a Grand Prix venue, and know which part of the lap they are on. The lap is cut into 11 **sponsor zones**. Each zone has one brand, repeated continuously on the walls and on every structure in the zone. The title sponsor owns the start/finish area. All tyre walls belong to the tyre partner.

### 2.1 Priorities

**P1: must do (the biggest wins, almost free in parts)**

- **Continuous wall wraps.** Every concrete wall piece takes its zone's brand colour, with logo lockups repeated along the track face. This replaces the 102 floating boards.
- **Tyre-wall belts** wrapped in white with the tyre partner's logo.
- **Pit wall.** Event-title lockup on the track face, title sponsor on the lane face.
- **Grandstands.**
  - Naming-rights brand per stand on the roof fascia, back bands and end walls.
  - Back walls in brand colour.
  - Seats in vertical team-colour blocks.
- **Pit building.**
  - Event-title roof fascia.
  - "PADDOCK CLUB" on the paddock side.
  - Team bands on the garage headers, panels and paddock signs.
  - A **podium balcony** at x = 0 with a step-and-repeat backdrop.
- **Start gantry.** Timekeeper-branded beam plus a header box above the track carrying the event title.
- **Footbridges.** One brand each on the girders.

**P2: should do**

- Two giant video screens: the Turn One infield and behind the chicane.
- Six team motorhomes in the paddock.
- Six TV camera towers.
- Team flags on the three main stand roofs.
- Hoardings behind the armco in the esses.
- Fuller crowd: occupancy up to 18-20%.

**P3: if budget and time allow**

- Roof-top brand panels on the four stands. These read from the air and depend on the Top-face orientation; see 5.2.
- Hoardings at Turn 13.
- Team-colour spans on the pit terrace glass.

### 2.2 Left out, and why

- **Painted run-off and stripes.** The user said the track is fine. These would sit flush beside kerbs, gravel and asphalt, a high risk of clipping and coplanar faces, for little gain at driver height. The wall wraps carry the colour instead.
- **Catch-fence mesh banners.** The mesh pieces are up to 100 studs long and 7 tall, so a readable banner would blow the pixel budget. The wall wrap sits right under the mesh anyway.
- **Timing tower (position pylon).** The LAP RECORD board already gives the main straight a leaderboard. The giant screens show team chips.
- **Pit-wall team gantries.** These would collide with the pit wall flood banks and posts, which must not move.
- **Crowd textures, LED animation, scrolling boards.** These need image assets or client scripts. Static GUIs only.
- **WorldHub restyling** (lobby arch, food trucks). Out of scope. The food trucks pick up the new identities automatically through the legacy sponsor list; see 5.1.

---

## 3. Brands

### 3.1 The twelve sponsors and the event

All names and marks are invented. The colour and mark combinations were chosen away from known motorsport sponsors:

- no yellow with black text and a red letter
- no red with yellow
- no green with gold or a crown
- no teal
- no yellow with red italic
- no green with a red star
- no black with a green claw
- no red script on white

All primaries are saturated or dark, so they never read as bare concrete, and they still read when used as text on white (the plot podium relies on this).

| id | Wordmark (+ tag) | Role | primary (field) | secondary (wordmark) | accent (mark, stripe) | accent2 | Font | Mark |
|---|---|---|---|---|---|---|---|---|
| `solvanta` | SOLVANTA | **Title sponsor** (energy and finance group) | indigo `#2B1D7A` | white `#FFFFFF` | sunrise orange `#FF7A1A` | | Roboto, Heavy, Italic | `sun` |
| `halcyra` | HALCYRA + TYRES | **Tyre partner** | graphite `#17181C` | white `#FFFFFF` | cyan `#18C3EB` | | RobotoCondensed, Bold, Italic | `tyre` |
| `fizzlo` | FIZZLO | Refreshment partner (soda) | green `#1E9E4A` | white `#FFFFFF` | pink `#FF5FA2` | | LuckiestGuy | `bubbles` |
| `novafuel` | NOVAFUEL | **Fuel partner** | royal blue `#0B4FC8` | white `#FFFFFF` | amber `#FFB31A` | | Michroma | `star` |
| `korvex` | KORVEX + LOGISTICS | **Logistics partner** | signal red `#D7263D` | white `#FFFFFF` | charcoal `#26282E` | | Oswald, Bold | `parcels` |
| `voltrix` | VOLTRIX | **Energy drink partner** | lime `#9BDC12` | deep purple `#2A0B5C` | purple `#7C2CFF` | | Bangers | `bolt` |
| `stratova` | STRATOVA | **Official timekeeper** | burgundy `#6E1530` | white `#FFFFFF` | silver `#CFD6DE` | red `#E63946` | Jura, Bold | `clock` |
| `torqua` | TORQUA + OIL | Lubricants partner | slate `#343C48` | white `#FFFFFF` | mint `#2FE3A6` | | Sarpanch, Heavy | `drop` |
| `pixelwave` | PIXELWAVE | Gaming and streaming partner | magenta `#B0237E` | white `#FFFFFF` | cyan `#29E0FF` | yellow `#FFE14D` | FredokaOne | `pixels` |
| `lumenta` | LUMENTA | Lighting and broadcast technology partner | sunflower `#FFC20E` | navy `#1E2A5A` | white `#FFFFFF` | orange `#FF7A1A` | Nunito, ExtraBold | `halo` |
| `brakewell` | BRAKEWELL | Brakes partner | safety orange `#FF6B00` | black `#141414` | white `#FFFFFF` | | RobotoCondensed, Bold | `disc` |
| `zephyra` | ZEPHYRA + AIR | **Airline partner** | petrol `#0A5A70` | white `#FFFFFF` | coral `#FF6F59` | | JosefinSans, Bold | `fin` |

**Event title:** **SOLVANTA PADDOCK GRAND PRIX**.
- "SOLVANTA" is in sunrise orange, set in the Solvanta wordmark font.
- "PADDOCK GRAND PRIX" is in white, set in `Decor.FONT` (TitilliumWeb Heavy Italic).
- The field is Solvanta indigo, led by a black-and-white chequer block.

`Circuit.Track.name` stays "Paddock Grand Prix", so the race UI is unchanged.

**Fonts.** Use `Font.new("rbxasset://fonts/families/<Family>.json", weight, style)`. Every family listed exists as a legacy `Enum.Font`, so the family files are certain to exist.
- Italic is only requested where the family has italics (Roboto, RobotoCondensed, TitilliumWeb).
- Where a family lacks a weight, Roblox picks the nearest one, which is acceptable.

### 3.2 Logo marks

Each mark is built inside a square box. The coordinates below are fractions of that box (0..1, origin top-left; `(cx, cy)` is a centre point). A circle is a Frame plus a `UICorner` of `UDim.new(0.5, 0)`. Rotation is `GuiObject.Rotation` in degrees, clockwise.

- **Simple** variant: at most 3 shapes. Used on wraps, belts and hoardings.
- **Full** variant: may add the extra details listed. Used on banners, screens, flags, the podium and the gantry.

| Mark | Simple | Full adds |
|---|---|---|
| `sun` | Horizon bar in secondary, rect x 0..1, y 0.66..0.80. A clip Frame (`ClipsDescendants`, x 0.1..0.9, y 0.06..0.66) holds a circle of diameter 0.8 in accent at (0.5, 0.66), so only the upper half shows. | Thin accent bar, y 0.86..0.92 |
| `tyre` | Circle 1.0 in secondary; circle 0.62 in primary; hub circle 0.28 in accent | 4 tread notches: rects 0.08 x 0.16 in primary at north, east, south and west on the outer ring |
| `bubbles` | Circles in secondary: d 0.56 at (0.36, 0.62) and d 0.22 at (0.30, 0.18). Circle in accent: d 0.36 at (0.74, 0.34). | Highlight dot d 0.1 in primary inside the big bubble |
| `star` | Square 0.62 in accent at rotation 0, plus the same square at rotation 45 (an 8-point star); centre circle 0.26 in secondary | none |
| `parcels` | Three squares of 0.36, stepping up and right at (0.0, 0.55), (0.32, 0.32), (0.64, 0.09) (top-left corners): secondary, accent, secondary | A 0.04 primary gap line on each square (UIStroke) |
| `bolt` | Three bars in accent: 0.22 x 0.62 at rotation 20, centre (0.58, 0.30); 0.50 x 0.14 at rotation -10, centre (0.50, 0.52); 0.22 x 0.56 at rotation 20, centre (0.42, 0.72) | none |
| `clock` | Circle 1.0 in accent; face circle 0.84 in secondary; one hand 0.07 x 0.40 in primary, rotated 50 degrees with one end on the centre | Hour hand 0.08 x 0.28 at -60 degrees; second hand 0.03 x 0.44 in accent2 at 150 degrees; centre dot 0.1 in accent2 |
| `drop` | Circle 0.62 in accent at (0.5, 0.64); square 0.44 in accent at rotation 45, centre (0.5, 0.42) (its top corner is the tip) | Highlight circle 0.12 in secondary at (0.38, 0.6) |
| `pixels` | Three squares of 0.3 at (0.0, 0.5), (0.35, 0.22), (0.7, 0.5) (top-left corners) in accent, accent2 and secondary | Two squares of 0.15 trailing to the right |
| `halo` | Circle 1.0 in secondary with a `UIGradient` from secondary to accent2 (Rotation 45); inner circle 0.62 in primary; centre dot 0.24 in accent | none |
| `disc` | Circle 1.0 in accent; hub hole 0.34 in primary; caliper rect 0.26 x 0.52 in secondary (UICorner 0.3), centred at (0.80, 0.50) | 4 vent holes d 0.09 in primary at 45-degree positions, radius 0.33 |
| `fin` | Tailfin rect 0.30 x 0.90 in accent (UICorner 0.3) at rotation 28, centre (0.55, 0.5); slash 0.12 x 0.70 in secondary at rotation 28, centre (0.40, 0.55) | none |

**Lockup** (left to right): mark square (height h), gap 0.22h, wordmark, and, if the brand has a tag, gap 0.18h then the tag.

- The wordmark is a `TextLabel`: `TextScaled`, the brand font, `TextXAlignment.Left`, height h, colour secondary.
- Width is `brand.aspect * h`, where `brand.aspect` is the wordmark's width-to-height ratio. Estimate it as `#name * k` with these values of `k`:

  | Font | k |
  |---|---|
  | Roboto Heavy Italic | 0.62 |
  | RobotoCondensed Bold | 0.48 |
  | LuckiestGuy | 0.72 |
  | Michroma | 0.88 |
  | Oswald Bold | 0.42 |
  | Bangers | 0.50 |
  | Jura Bold | 0.60 |
  | Sarpanch Heavy | 0.55 |
  | FredokaOne | 0.62 |
  | Nunito ExtraBold | 0.62 |
  | JosefinSans Bold | 0.58 |
  | TitilliumWeb Heavy Italic | 0.55 |

  Round up by 10%. `TextScaled` shrinks the text if it doesn't fit, so erring wide is safe.
- The tag is a `TextLabel` 0.55h tall, bottom-aligned with the wordmark, in accent. If accent is too close to primary, use secondary instead; Korvex uses white.
- **Invert** (used for tyre belts): the field is secondary; the wordmark and the mark's secondary parts are primary.

**Budget per lockup:** at most 8 GUI instances in simple mode, counting UICorners. Position everything with absolute scale coordinates; don't add a `UIListLayout` per lockup.

---

## 4. Placement plan

Lap distance `d` is measured in studs from the start line (`x = 0`, heading +X); the lap is 4,914.99 long.

2026-12-03: the sharp corners were eased (T1, T6-T9, T11-T12 and T13 opened to r 52-59; see DESIGN.md, World) and the lap is now 4,868.9. The `d` values in this section are the original plan's on the 4,915 lap; `Config/Circuit` holds the current ones, each moved to the same spot on the eased lap (by up to 45 studs, most by under 10).

Key arcs (from `CircuitPath.corners()`):

| Corner | Arc (d) | Corner | Arc (d) |
|---|---|---|---|
| T1 | 804-876 | T6-T9 (chicane) | 2764-2964 |
| T2 | 908-984 | T10 | 3160-3392 |
| T3 | 1136-1308 | T11-T12 (hairpin) | 3784-3920 |
| T4 | 1416-1516 | T13 | 4040-4144 |
| T5 | 1532-1640 | T14 | 4324-4392 |

Straights:
- Main straight `z = -310`, d 4392 → 804. On it, `x = d` for d < 804, and `x = d - 4913` for d > 4392.
- Back straight `z = 300`, d 1640-2764, `x = 760 - (d - 1640)`.
- West straight `x ≈ -885`, d 3392-3784.

Side -1 is the left of travel (always the outside of the loop, the promenade side). Side +1 is the infield.

### 4.1 Sponsor zones

Put these in `Config/Circuit.luau` as `Circuit.BrandZones`. Each zone covers both sides, every wall, belt override excepted, hoarding and screen in its range.

| Zone | d from → to | Where (world) | Brand | Why |
|---|---|---|---|---|
| A | 4300 → 4743 | T14 exit; main straight x -521..-170; MainWest stand | `novafuel` | Fuel partner owns the run onto the straight |
| B | 4743 → 270 (wraps) | Lobby gap, MainEast stand (x -110..270), start line, grid | `solvanta` | Title sponsor around the line and the spawn view |
| C | 270 → 400 | South footbridge (x 330) | `zephyra` | Airline on the footbridge |
| D | 400 → 1000 | TurnOne stand (x 400..760), braking zone, T1, T2, Turn One screen | `voltrix` | Loudest colour at the heaviest stop |
| E | 1000 → 1680 | The esses (T2 exit to T5), east side | `torqua` | |
| F | 1680 → 2150 | Back straight x 720..250 | `korvex` | |
| G | 2150 → 2680 | Back straight x 250..-280, north footbridge (x 0) | `lumenta` | |
| H | 2680 → 3100 | Chicane T6-T9, Chicane stand, chicane screen | `fizzlo` | |
| I | 3100 → 3500 | T10 sweeper | `pixelwave` | |
| J | 3500 → 3960 | West straight and the hairpin approach | `brakewell` | Brakes brand at the hairpin stop |
| K | 3960 → 4300 | T13 and the run to the last corner | `stratova` | |

Neighbouring zones always differ in hue. In lap order: blue, indigo, petrol, lime, slate, red, yellow, green, magenta, orange, burgundy.

**Overrides (not zone-driven):**

| Item | Brand |
|---|---|
| Every tyre-wall belt | `halcyra`, inverted (white field, graphite logo) |
| Pit wall, track face | Event title |
| Pit wall, lane face | `solvanta` |
| Pit wall entry curve | `solvanta` colour only |
| Gantry beam faces | `stratova`, glowing |
| Gantry header | Event title on the approach face, `stratova` on the departure face |
| Pit building roof fascia | Event title (front); "PADDOCK CLUB" banner in `solvanta` (back) |
| Podium | `solvanta` deck banner; step-and-repeat backdrop |
| Footbridges | `NorthBridge` = `lumenta`, `SouthBridge` = `zephyra` |
| Grandstands (naming rights) | `MainWest` = `novafuel` "MAIN GRANDSTAND"; `MainEast` = `solvanta` "MAIN GRANDSTAND"; `TurnOne` = `voltrix` "TURN ONE GRANDSTAND"; `Chicane` = `fizzlo` "CHICANE GRANDSTAND" |
| Camera tower plates | `lumenta` (broadcast partner) |
| Motorhomes, garages, flags | Team colours |

### 4.2 Sites (all measured against the current dump)

**Screens.** Each is placed where its x-extent, including the header, stays at least 7 studs clear of every floodlight lens between it and its grandstand. Both footprints are empty of parts in the circuit and world dumps.

| name | centre (x, z) | faces | w x h | clearance | brand | Notes |
|---|---|---|---|---|---|---|
| `TurnOneScreen` | (553, -232) | -Z (toward the TurnOne stand) | 36 x 20 | 12 | `voltrix` | Sits in the gap between the main-straight infield mast banks: lens x 488..517 at (504, -266) and x 588..617 at (603, -274) |
| `ChicaneScreen` | (-490, 368) | -Z (toward the Chicane stand) | 30 x 16 | 12 | `fizzlo` | In the gap between the infield chicane masts' banks (x -543..-514 and -466..-437). About 9 studs behind the catch fence (z ≈ 358.4). Back faces the north promenade. Footprint z 367..370.2 keeps |z| ≤ 372. |

**Camera towers.** Candidates as `(d, side)`. Use `behindBarrier(d / lapLength, side, 10)` for each. Skip a candidate if any of these fail; don't move masts:
- `siteClear(p, 4)`
- `spotFree(p, 12)` against `taken`, after the floodlights so `taken` holds every mast
- at least 6 studs clear of either screen footprint
- at least 4 studs clear of any hoarding

Candidates:
1. (760, +1): inside, before T1, facing the braking zone
2. (1200, -1): outside the esses, behind the armco and hoarding
3. (2000, +1): back straight infield
4. (2780, -1): behind the chicane tyre wall (ChicaneScreen x ≥ -506 is 60+ studs away)
5. (3280, -1): outside T10
6. (3860, -1): outside the hairpin

**Hoardings:**
- (P2) Side -1, d 1000..1440 (outside the esses, zone `torqua`).
- (P3) Side -1, d 3980..4060 and 4120..4260 (zone `stratova`).

Only build where the barrier samples there are `armco` without a fence. Placement rules:
- Line 3.0 studs behind the barrier line (`out * 3.0`). Armco posts sit at 0.8; mast feet start at 4.2; marshal pads start at 6.
- Height 2.6 on turf (`y0 = TURF_Y`).
- Chords: start a new chord when it would exceed 60 studs, or when the barrier line deviates from it by more than 0.5. Extend each chord 0.2 past its ends so the angled joints overlap instead of gapping.

**Flags.** Six team flags (Teams order) per main stand (MainWest, MainEast, TurnOne) on the roof:
- Use gap index `g_i = floor((i - 0.5) * (nc - 1) / 6)` for i = 1..6, at x = `-L/2 + 0.8 + (g_i + 0.5) * colStep` (midway between ribs).
- Local z = `D + 1.3` (over the back column line), base y = `ry + 0.8` (the roof top). Height 8.
- `dir` = the stand frame's RightVector (all flags fly the same way).

**Podium:** x = 0, which is the bay divider between Silver and Blue.

**Motorhomes:** one per team, centred on the team's bay x, on the paddock apron. This leaves the plaza footpath at x -5..5 clear.

---

## 5. Decor API (exact)

`Decor.luau` keeps every existing export working:
- `Decor.FONT`, `Decor.MARKER`
- `Decor.SPONSORS`, `Decor.sponsor(i)`, `export type Sponsor = { any }`
- `Decor.label` (unchanged), `Decor.board` (same signature and geometry), `Decor.fan`, `Decor.person` (unchanged)

Current callers: Circuit, WorldHub (`foodTruck` uses `sp[1]`, `sp[2]`, `sp[3]`; `Decor.sponsor(i * 3)` for i = 1..4), Trackside, Base, Vault and TrackLayers.

Decor may `require(Shared.Config.Teams)`.

### 5.1 Brand data

```lua
export type Brand = {
	id: string, name: string, tag: string?, role: string,
	primary: Color3, secondary: Color3, accent: Color3, accent2: Color3?,
	font: Font, aspect: number, mark: string, -- mark: "sun" | "tyre" | "bubbles" | "star" | "parcels" | "bolt" | "clock" | "drop" | "pixels" | "halo" | "disc" | "fin"
}
Decor.BRANDS: { [string]: Brand }   -- the 12 brands of 3.1, keyed by id
Decor.ORDER: { string }             -- {"solvanta","halcyra","fizzlo","novafuel","korvex","voltrix","stratova","torqua","pixelwave","lumenta","brakewell","zephyra"}
Decor.EVENT: { sponsor: string, name: string, full: string }  -- { sponsor = "solvanta", name = "PADDOCK GRAND PRIX", full = "SOLVANTA PADDOCK GRAND PRIX" }
Decor.brand(id: string): Brand      -- asserts on an unknown id
-- legacy, derived from ORDER: { displayName, primary, secondary, id }, displayName = name .. " " .. tag when tagged
Decor.SPONSORS: { Sponsor }
Decor.sponsor(i: number): Sponsor   -- cycles ORDER; sponsor(3/6/9/12) = FIZZLO / VOLTRIX / PIXELWAVE / ZEPHYRA AIR (the 4 food trucks)
```

### 5.2 Faces

```lua
-- World direction of the canvas's +x (the viewer's right) and of its up, and the canvas size in studs.
Decor.faceAxes(part: BasePart, face: Enum.NormalId): (right: Vector3, up: Vector3, w: number, h: number)
```

| Face | right | up | w | h |
|---|---|---|---|---|
| Front (-Z) | -RightVector | UpVector | Size.X | Size.Y |
| Back (+Z) | RightVector | UpVector | Size.X | Size.Y |
| Left (-X) | -LookVector | UpVector | Size.Z | Size.Y |
| Right (+X) | LookVector | UpVector | Size.Z | Size.Y |
| Top | LookVector | -RightVector | Size.Z | Size.X |

The Top-face row follows the in-game-verified convention at `Circuit.luau:431`: a Top-face canvas's top edge points along the part's -X. Note that `Controllers/WorldFX.luau:142` assumes `(X, Z)` instead. Only the P3 roof panels depend on this. If they show up rotated in Studio, the fix is this one row.

### 5.3 Painters (GUI only; they never change Size, CFrame or collision)

```lua
export type WrapOpts = {
	pps: number?,         -- PixelsPerStud; default math.clamp(960 / max(w, h), 2, 16)
	hidden: number?,      -- studs of the face hidden at the BOTTOM (buried / behind a floor); layout uses the visible band only
	top: number?,         -- studs hidden at the top (default 0)
	invert: boolean?,     -- field = secondary, wordmark = primary
	glow: boolean?,       -- LightInfluence 0, Brightness 1.5 (LED); else LightInfluence 0.6, Brightness 1
	stripes: boolean?,    -- accent pinstripe along the top of the visible band (default true)
	keepPart: boolean?,   -- do not repaint the part
	maxDistance: number?, -- SurfaceGui.MaxDistance; default 700
	every: number?,       -- lockup spacing in studs (wrap only)
	name: string?,        -- SurfaceGui name
	cell: number?,        -- step-and-repeat cell height in studs (default 1.6)
}
```

Unless `keepPart` is set, every painter sets `part.Color` to the field colour and `part.Material` to SmoothPlastic, so the colour still reads when the GUI is culled. Each call creates exactly **one** SurfaceGui (`SizingMode = PixelsPerStud`) on `face`.

**Canvas limits:**
- No canvas side may exceed 1024 px. Callers choose `pps` to keep it so.
- Visible text is at least 18 px tall.

**`Decor.paint(part: BasePart, id: string, invert: boolean?)`**
Colour and material only. No GUI.

**`Decor.logo(holder: GuiObject, id: string, opts: { simple: boolean?, invert: boolean?, markOnly: boolean? }?): Frame`**
Draws the lockup (3.2), scaled to fit `holder` and centred, and returns the transparent container. Use it for custom layouts.

**`Decor.lockupAspect(id: string, opts?: { markOnly: boolean? }): number`**
Lockup width divided by height.

**`Decor.wrap(part, face, id, opts?): SurfaceGui`**
The wall wrap.
- Field: primary (or secondary when inverted). An accent stripe, 7% of the visible band tall, runs along the top of the band.
- Simple lockups, 0.6 × band tall, are centred vertically in the band below the stripe.
- Spacing: `every = opts.every or lockupW + max(1.5 * band, 0.5 * lockupW)` and `n = floor(w / every)`.
  - If n ≥ 1, place n lockups centred at `(k - 0.5) * w / n`.
  - Otherwise, if `w ≥ 2.2 * lockupH`, place one mark-only lockup.
  - Otherwise draw field and stripe only.

**`Decor.title(part, face, opts?): SurfaceGui`**
The event lockup on Solvanta indigo, with an orange stripe on top.
- One line: chequer block (white rect plus 4 black squares, 2 rows by 4 columns), sun mark, "SOLVANTA" in orange, a gap of 0.35 × height, then "PADDOCK GRAND PRIX" in white `Decor.FONT`. The lockup is 0.62 × band tall and repeats like `wrap`.
- If the visible aspect `w / band < 9`, stack it instead: row 1 at 34% (chequer, sun, SOLVANTA), row 2 at 46% (PADDOCK GRAND PRIX).

**`Decor.banner(part, face, id, text: string, opts?): SurfaceGui`**
Naming-rights banner: brand field with an accent stripe on top.
- Wide faces: full lockup at 0.58 × band, starting at 3% of the width; an accent divider bar (0.12 × lockupH wide, 0.7 × band tall); then `text` in white (or secondary) `Decor.FONT` at 0.5 × band, left-aligned in the remaining width.
- If `w / band < 3` (square end walls), stack it: full lockup on the top 45%, an accent rule, then `text` on the bottom 35% with `TextWrapped`.

**`Decor.teamBand(part, face, team: Teams.Team, opts?: WrapOpts & { text: string? }): SurfaceGui`**
Team colour field.
- Text colour is whichever of `team.secondary` and `team.accent` has the higher contrast against `team.primary` (relative-luminance contrast ratio). A bottom stripe, 10% tall, uses the other colour.
- Text is `opts.text or string.upper(team.name)` in `Decor.FONT` at 62% height.
- One rotated square (45 degrees) in the stripe colour pokes in from each end.

**`Decor.spans(part, face, spans: { { a: Vector3, b: Vector3, color: Color3, text: string?, textColor: Color3? } }, opts?): SurfaceGui`**
Colour blocks positioned by **world** points. Each `a`/`b` is projected onto `right` from `faceAxes`, relative to the canvas's left edge (part centre minus right × w/2). Use it for team bays on long parts.

**`Decor.stepRepeat(part, face, ids: { string }, opts?): SurfaceGui`**
White field with a brick-offset grid. Rows are offset by half a cell, and the brand order shifts by one each row. Each cell is a rounded tile (brand primary, UICorner 0.18) of height `opts.cell or 1.6` studs, holding the simple lockup at 70% height.

**GUI defaults by use.** The Circuit builder passes these values.

| Use | Painter | pps | glow | maxDistance |
|---|---|---|---|---|
| Barrier walls | `wrap` | 10 | no | 700 |
| Tyre belts | `wrap` invert | 12 | no | 700 |
| Hoardings | `wrap` | 12 | no | 700 |
| Pit wall track face | `title` | 10 | no | 1600 |
| Pit wall lane face | `wrap` `solvanta` | 10 | no | 1600 |
| Pit roof fascias | `title` and `banner` | 12 | yes | 1600 |
| Stand roof fascias and back bands | `banner` and `wrap` | 12 | no | 1600 |
| Stand end walls | `banner`, stacked | 10 | no | 1600 |
| Stand roof panels (P3) | `wrap` Top | `min(2.6, 1000 / (L - 10))` | no | 3000 |
| Bridge girders | `wrap` | 12 | yes | 1600 |
| Gantry beam | `wrap` | 12 | yes | 1600 |
| Gantry header | `title` and `wrap` | 16 | yes | 1600 |
| Garage headers, paddock signs | `teamBand` | 16 | no | 1000 |
| Garage panels | `teamBand` | 10 | no | 1000 |
| Motorhomes | `teamBand` | 10 | no | 1000 |
| Podium deck | `banner` "PODIUM" | 20 | no | 1000 |
| Podium backdrop | `stepRepeat` | 14 | no | 1000 |
| Podium step numbers | `Decor.label` "1" / "2" / "3" | 20 | no | default |
| Terrace glass (P3) | `spans` | 5 | no | 1000 |

### 5.4 Props: geometry is a contract

The Circuit builder places these props and clash-checks them before the real Decor exists. The geometry below is therefore exact, and `V/decor_stub.luau` already implements it. The real module must produce **identical** `contract.luau` output to the stub (section 8).

In every prop, `cf` is a ground point (`cf.Y` = ground top) and -Z of `cf` is the facing direction. All parts are anchored.

**`Decor.hoarding(parent, p1: Vector3, p2: Vector3, height: number, id: string, opts: { facing: Vector3, thick: number?, sink: number?, maxPiece: number?, both: boolean?, name: string? }): { Part }`**

- Defaults: thick 0.4, sink 0.1, maxPiece 60. The ground is `y0 = p1.Y`.
- The horizontal line runs from a = (p1.X, p1.Z) to b = (p2.X, p2.Z) and has length `len`. If `len < 0.5`, return `{}`.
- Split into `n = ceil(len / maxPiece)` equal, exactly abutting pieces of width `w`.
- Piece k:
  - Size `(w, height + sink, thick)`.
  - Centre `a + dir * ((k + 0.5) * w)` at `y = y0 + (height - sink) / 2`, so the piece spans `y0 - sink .. y0 + height`.
  - CFrame `CFrame.lookAt(c, c + f)`, where `f` = `facing` flattened and made perpendicular to `dir`. The Front face therefore faces `facing`.
  - Name `opts.name or "Hoarding"`, colour brand primary, SmoothPlastic, collides.
  - `Decor.wrap(piece, Front, id, { hidden = sink })`, plus Back as well when `both` is set.

**`Decor.screen(parent, cf, w, h, opts: { clearance: number?, brand: string?, content: string?, name: string? }?): (Part, SurfaceGui)`**

c = `opts.clearance or 10`. Coordinates are in `cf` space.

| Part | Count | Size | Centre | Spans | Other |
|---|---|---|---|---|---|
| `ScreenFoot` | 2 | (3.2, 1.0, 3.2) | (±w/4, 0, 0.6) | | Concrete, colour (120,120,118) |
| `ScreenLeg` | 2 | (1.4, c + 1.4, 1.2) | (±w/4, (c + 1.4)/2 - 0.4, 0.6) | y -0.4 .. c + 1.0 | Metal, colour (70,74,80) |
| `ScreenFrame` | 1 | (w + 2, h + 2, 2) | (0, c + (h + 2)/2, 0.6) | z -0.4 .. 1.6 | SmoothPlastic, colour (20,22,26). If `brand`: `wrap(frame, Back, brand, {keepPart = true})` |
| screen panel | 1 | (w, h, 0.3) | (0, c + 1 + h/2, -0.5) | sunk 0.05 into the frame front | Name `opts.name or "BigScreen"`, colour (10,12,16). **The returned part.** One SurfaceGui on Front: glow, pps 16, maxDistance 2000 |
| `ScreenHeader` | 1, only if `brand` | (w + 2.4, 2.6, 2.4) | (0, c + h + 2 + 1.2, 0.6) | sunk 0.1 into the frame top | `wrap` on Front and Back |

Screen GUI content for `content = "event"` (the default):
- Field (10,12,16).
- Top 20%: Solvanta indigo bar with the one-line event title, and a red `#E5323E` rounded "LIVE" tile at its right end.
- Middle 58%: the `brand` (or Solvanta) primary panel with its full lockup at 55% of the panel height.
- Bottom 22%: six team chips (team primary rounded rects with the team name in the `teamBand` text colour), evenly spaced.

**`Decor.flag(parent, base: Vector3, height: number, color: Color3, opts: { dir: Vector3?, brand: string?, name: string? }?): Part`**

`dir` defaults to (1,0,0).
- **`FlagPole`:** cylinder, diameter 0.35, length `height + 0.2`, from `base.Y - 0.2` to `base.Y + height`. Metal, colour (150,156,162).
- **Flag:** Size (0.08, 2.4, 3.8). CFrame `lookAt(c, c + dir)` with `c = base + (0, height - 1.3, 0) + dir * 2.0`, so the flag spans 0.1..3.9 from the pole axis (it overlaps the pole) and y `height - 2.5 .. height - 0.1`. Fabric, no collision, name `opts.name or "Flag"`.
  - Team flags (`brand` nil): `color`, no GUI.
  - With `brand`: brand primary, and `wrap(flag, Left)` plus `wrap(flag, Right)` at pps 20 with full marks.
- Returns the flag part.

**`Decor.cameraTower(parent, cf, height: number, opts: { brand: string?, crew: boolean?, rng: Random?, suit: Color3? }?): Part`**

Let `H = 2 * max(2, floor((height + 0.4) / 2 + 0.5))` (TrussPart lengths are even), `top = H - 0.4`, and `dt = top + 0.3` (deck top).

| Part | Size | Centre | Other |
|---|---|---|---|
| `CameraTruss` (TrussPart) | (2, H, 2) | (0, H/2 - 0.4, 0) | Metal, colour (70,74,80) |
| `CameraDeck` | (4.4, 0.4, 4.4) | (0, top + 0.1, 0) | DiamondPlate |
| `CameraPost` | (0.3, 1.3, 0.3) | (0, dt + 0.55, -0.6) | No collision |
| `CameraBody` | (1.0, 1.0, 1.8) | (0, dt + 1.6, -0.6) | No collision. **Returned.** |
| `CameraLens` | Cylinder, length 0.9, diameter 0.7 | (0, dt + 1.6, -1.85), rotated 90 degrees about Y | Axis along Z |
| `CameraPlate` (if `brand`) | (3.6, 1.1, 0.3) | (0, top - 0.35, -2.25) | Brand primary; `wrap(plate, Front, brand, {pps = 24})` |
| Crew (if `crew`) | | | `Decor.person(parent, cf * CFrame.new(0, dt - 0.05, 1.1), opts.suit or (40,44,52), opts.rng or Random.new(7))` |

**`Decor.board(...)` (legacy)**
- Geometry, name and the number of SurfaceGuis stay exactly as today: 1 part, a Front gui, plus Back when `both`.
- New painting: brand field and a simple lockup at 70% of the height, centred. Glow when `led`.
- If `sp[4]` (the id) is nil, fall back to the old text label.

---

## 6. Split of work

### 6.1 Decor builder: `src/server/Build/Decor.luau` only

1. Brand data: `BRANDS`, `ORDER`, `EVENT`, `brand()`, and the legacy `SPONSORS` / `sponsor()` derived from `ORDER`.
2. `faceAxes`, `paint`, `logo` (all 12 marks, simple and full), `lockupAspect`.
3. Painters: `wrap`, `title`, `banner`, `teamBand`, `spans`, `stepRepeat`.
4. Screen GUI content.
5. Props: `hoarding`, `screen`, `flag`, `cameraTower`. **Copy the geometry from `V/decor_stub.luau`.**
6. Upgrade `board` painting. Keep `label`, `fan`, `person`, `FONT`, `MARKER` unchanged.
7. **WorldHub needs no change.** `foodTruck` keeps working with the tuple. Don't touch Trackside, Base, Vault or TrackLayers.

   Side effects of the derived `SPONSORS` list:
   - Plot boards and banners in Trackside get the new identities through `Decor.board`, with the same geometry.
   - Trackside's plot podium uses `sp[2]` as a text colour on white. All primaries are dark or saturated, except lime and sunflower, which read faint but legible.
   - Note both in the hand-off.
8. Tests: `contract.luau` diff against the stub, `gui_probe.luau` (no PROBLEM lines, every brand painted), and selene on `Decor.luau`. Extend `V/mock.luau` in your own copy if you need more Roblox globals. UDim, ColorSequence(Keypoint), NumberSequence(Keypoint), NumberRange and `Font.fromEnum` are already there.

Don't edit Circuit.luau, Config or WorldHub.

### 6.2 Circuit builder: `Circuit.luau` and `Config/Circuit.luau`

Develop against the stub (`check.sh <dir> stub`). Re-run without `stub` once the real Decor lands.

**Config/Circuit.luau** (pure data; `tools/check_circuit.luau` must pass):
- `BrandZones` (4.1, as `{ from, to, brand }`)
- `TYRE_BRAND = "halcyra"`, `TIMING_BRAND = "stratova"`
- `StandBrands`, `StandNames`, `BridgeBrands`
- `Screens` (4.2)
- `CameraTowers` (4.2, as `{ d, side }`)
- `Hoardings` (`{ from, to, side, height = 2.6, back = 3.0, priority }`)
- `FanOccupancy = { MainWest = 0.18, MainEast = 0.2, TurnOne = 0.18, Chicane = 0.12 }`
- `Podium = { x = 0, width = 24, depth = 8 }`
- `Motorhomes = { length = 34, depth = 10, front = -210 }`

**Circuit.luau:**

1. **Helpers.**
   - `zoneBrand(d)`: wraps around the lap; falls back to `Decor.EVENT.sponsor`.
   - `longBox` gains an optional `maxPiece` argument (default `MAX_PIECE`) and returns its pieces.
   - `signBand` becomes `signBand(parent, cf, length, height, depth, props, seg, paint: (piece: Part, k: number) -> ())`. Keep the segment lengths: pit wall 48, roof fascias 64/60, girders 60.
   - Delete `TITLE`.
2. **`barriers()`.**
   - Delete the board loop and `sponsorK` (`:780`, `:886-893`).
   - Add `d0`/`d1` to `Run` from the samples.
   - **Walls:**
     - Split at `WRAP_PIECE = 64`.
     - For each piece of length ≥ 12, call `Decor.wrap(piece, face, zoneBrand(mid d), { hidden = TURF_Y - foot, pps = 10 })`.
     - `face` is `Left` when `piece.CFrame.RightVector:Dot(out) > 0`, else `Right`. This is the track face.
     - Shorter pieces get `Decor.paint`.
     - Everything else about walls stays the same: variants, colliders, fences.
   - **Belts:** every belt gets `Decor.wrap(belt, trackFace, TYRE_BRAND, { invert = true, hidden = TURF_Y - 0.1 * v, pps = 12 })`. This replaces the red/blue alternation.
   - **Armco:** unchanged.
3. **`pitLane()`.** Curved pit wall pieces get the `solvanta` primary colour. On each straight piece:
   - `Decor.title(piece, Front, { hidden = 0.9, pps = 10, maxDistance = 1600 })`
   - `Decor.wrap(piece, Back, "solvanta", { hidden = 1.1, pps = 10, maxDistance = 1600 })`
4. **`pitBuilding()`.**
   - Headers: `teamBand(header, Front)`. Panels: `teamBand(panel, Front)`. Paddock signs: `teamBand(over, Back)`.
   - Front fascia pieces: `title(Front, { glow = true, pps = 12 })`.
   - Back fascia pieces: `banner(Back, "solvanta", "PADDOCK CLUB", { glow = true, pps = 12 })`.
   - End fascias: `paint` with `solvanta`.

   **Podium (P1).** Split `TerraceGlass` and `TerraceRail` into two pieces each, leaving x -12.2..12.2 open. Then add:

   | Part | Size | Centre | Spans | GUI |
   |---|---|---|---|---|
   | `PodiumDeck` | (24, 1.6, 8) | (0, 15.1, -266.4) | y 14.3..15.9, z -270.4..-262.4 (0.6 into the slab) | `banner(Front, "solvanta", "PODIUM", pps 20)` |
   | `PodiumStep` (1st) | (6, 3.1, 4) | x 0, z -267 | from y 15.8 | `Decor.label` "1" on Front, pps 20 |
   | `PodiumStep` (2nd) | (6, 2.1, 4) | x +6.6, z -267 | from y 15.8 | "2" |
   | `PodiumStep` (3rd) | (6, 1.3, 4) | x -6.6, z -267 | from y 15.8 | "3" |
   | `PodiumBackdrop` | (26, 8, 0.4) | (0, 19.5, -261.0) | sunk 0.1 into the slab top 15.6 | `stepRepeat(Front, {solvanta, stratova, zephyra, novafuel, halcyra, voltrix}, pps 14)` |
   | `PodiumGlass` (front) | (24, 1.5, 0.2) | (0, 16.55, -270.1) | | |
   | `PodiumGlass` (sides, 2) | (0.2, 1.5, 7.2) | (±11.8, 16.55, -266.5) | | |

   Second place is on +X, the crowd's left. Glass parts use the existing `GLASS` style.

   **Motorhomes (P2).** For team k with bay centre `bx`:

   | Part | Size | Centre (y) | Spans | Other |
   |---|---|---|---|---|
   | `Motorhome` | (34, 7, 10) | `bx`, 3.85, z -205 | y 0.35..7.35 | Team primary. `teamBand` on Front (faces the garages) and Back |
   | `MotorhomeUpper` | (32, 5, 8.6) | 9.75 | | Glass, colour (40,50,60), Transparency 0.25 |
   | `MotorhomeRoof` | (35, 0.8, 11) | 12.55 | | Team secondary |
   | `MotorhomeAwning` | (30, 0.3, 4.1) | 7.0, z -212.0 | | Team secondary |

5. **`gantry()`.**
   - Beam: `wrap(beam, Left/Right, TIMING_BRAND, { glow = true, pps = 12 })`.
   - Add `GantryHeader`: Size (1.8, 4.4, 30), centre (g.x, g.beamY + 4.1, STRAIGHT_Z), sunk 0.1 into the cap. Paint `title(header, Left, { glow = true, pps = 16 })` and `wrap(header, Right, TIMING_BRAND, { glow = true, pps = 16 })`.
   - Pods and race lights: untouched.
6. **`stand()`.** Use `StandBrands` and `StandNames`.
   - Seats: `Teams.List[b + 1]` (vertical blocks).
   - Fan occupancy from config.
   - `BackWall`: `paint`.
   - `BackBand` pieces alternate `banner(Back, brand, name)` and `wrap(Back, brand)`.
   - Roof fascia pieces alternate `banner(Front, brand, name)` and `wrap(Front, brand)`.
   - `EndWall`: `banner(face, brand, name, { hidden = 0.4, pps = 10 })`, where `face` = `Right` for sx = +1 and `Left` for sx = -1.
   - **Flags (P2):** per 4.2.
   - **Roof panel (P3):** `RoofBrand`, Size `(D + 1.3, 0.15, L - 10)`, CFrame `at(0, ry + 0.825, (roofBack + roofFront)/2) * CFrame.Angles(0, math.rad(90), 0)` (sunk 0.05 into the roof). Paint `wrap(Top, brand, { pps = min(2.6, 1000 / (L - 10)), maxDistance = 3000 })`.
7. **`bridge()`.** Girder pieces: `wrap(piece, sameFaceAsToday, BridgeBrands[b.name], { glow = true, pps = 12 })`.
8. **New section `"Venue"`, built after `"Floodlights"`.** It holds the screens, camera towers (`brand = "lumenta"`, `crew = true`, height 9) and hoardings. It must not add to `taken` or to `banks` before the floodlights run.
9. **Unchanged:** Grid, Signs, RecordBoard, Marshals, kerbs, surface, gravel, colliders and every light function.

### 6.3 Interface between the two builders

- The only coupling is section 5 and the brand ids in 3.1.
- The Circuit builder must not depend on GUI internals. The Decor builder must not change prop geometry.
- If the Decor builder finds that a prop cannot be built exactly as specified, the stub wins. Report the problem; don't change the geometry.

---

## 7. Budget

Before and Built figures are measured with `V/count.luau` (Built: the working tree after the fix pass, both Studio review rounds and the fixes from both rendered reviews in 10.8). "Expected" is the estimate from this plan.

| Metric | Before | Expected | Built | Target | Hard cap |
|---|---|---|---|---|---|
| Circuit parts | 8,060 | ≈ 8,950 (+11%) | 9,242 (+14.7%) | ≤ 9,300 (+15%) | 10,478 (+30%) |
| SurfaceGuis | 264 | ≈ 495 | 564 (520 before the short wall pieces took a canvas, 10.4) | ≤ 520 | |
| GUI instances under SurfaceGuis | 578 | ≈ 6,500 | 6,136 | ≤ 8,000 | |
| GUI pixel area | 4.14 million | ≈ 7.9 million | 9.19 million (8.82 before the first rendered-review fixes, 9.03 before the second) | ≤ 8.5 million (the fix pass allowed 8.5 to 9) | No canvas side > 1024 px (largest built: 966) |
| Lights | 63 | 63 | 69 (75 after the final screenshot pass added a small PointLight in each of the 6 garage bays) | 69 (63 plus an allowance of 6, granted in the fix pass) | `lights_diff.py` CHANGED, by design: 63 to 69 lights, every one named and tagged NightLight, Shadows off, Range 60 at most; night parts 480 to 509 |

The whole world (circuit, hub, promenades, lobby, food trucks) builds offline at 11,580 parts and 144 lights. The fix pass and the review rounds added the parts beyond the plan below: hoarding plinths and joint posts, TurnOne roof bank posts, motorhome windows, mullions, doors, steps and light strips, flag bands and the three Turn One masts.

Where the parts go:

| Change | Parts |
|---|---|
| Barrier boards removed | -102 |
| Wall split at 64 | ≈ +50 |
| Podium | +10 |
| Gantry header | +1 |
| Motorhomes | +24 |
| Screens | +14 |
| Camera towers with crew | +66 |
| Flags | +36 |
| Hoardings | ≈ +20 |
| Roof panels | +4 |
| Fuller crowd (+383 fans × 2) | ≈ +766 |

If parts run over, cut in this order:
1. Crowd: MainWest and TurnOne down to 0.15.
2. Camera crew.
3. P3 items.

On SurfaceGuis: the per-part guis are tiled. One gui per wall piece repeats the lockup along it; nowhere is a row of tiny guis standing in for one tiled gui. Walls under 12 studs get the field and accent stripe only (`Decor.field`, one canvas each, 44 pieces), and the culling distance is set per use (table in 5.3).

---

## 8. How to verify (tools in `V`)

| Tool | What it does |
|---|---|
| `check.sh <outdir> [stub]` | Bundles the repo (or the stub Decor) with `mock.luau`, dumps the circuit, prints the per-section counts, runs `lights_diff.py` (must print UNCHANGED; since the fix pass it prints CHANGED by design, 63 to 69 lights) and `clash_venue.py` on all new and changed part names. Required results: SAME-direction coplanar = none; unsupported = 0. The baseline is clean on both. |
| `count.luau` | Parts, SurfaceGuis, GUI instances and Mpx per section |
| `contract.luau` | Decor geometry contract. To compare against the real Decor: `python3 bundle.py REPO contract.luau out.luau && luau out.luau > contract_real.txt && diff contract_stub.txt contract_real.txt` must be empty. Check the props alone with `contract2dump.py` + `clash_venue.py`; the stub is clean. |
| `gui_probe.luau` | Paints every brand with every painter. Must end in `OK`: no canvas over 1024 px, no forbidden words. |
| `bundle.py ... --map module=file` | Replaces a repo module with a file (used for the stub) |
| `map.py dump.tsv out.png` | Top-down plan, with lap ticks every 250 studs |
| `runs.py dump.tsv` | Barrier kinds along the lap per side |
| Repo | `selene <changed files>`; `luau tools/check_circuit.luau`; `luau tools/test_physics.luau`; `luau tools/test_progress.luau` |

### 8.1 Review checklist (Circuit builder, after integrating the real Decor)

1. Counts are within section 7.
2. `lights_diff` prints UNCHANGED. (Since the fix pass: CHANGED, with exactly the 69 lights of section 10.)
3. No same-direction coplanar faces and no unsupported parts.
4. `map.py` shows the screens, towers and hoardings where section 4 puts them.
5. Every Config brand id exists in `Decor.BRANDS`.
6. No visible text contains a banned abbreviation.

---

## 9. Doc notes (for README / DESIGN later; builders must not edit docs)

- **Venue branding.** The Grand Prix venue is dressed with 12 invented sponsors in `Decor.BRANDS`, each with colours, a font and a GUI-built logo mark. The race is billed as the "SOLVANTA PADDOCK GRAND PRIX".
- **Sponsor zones.** The lap is split into 11 zones (`Config/Circuit.BrandZones`). Every wall, hoarding and screen in a zone carries that zone's brand. All tyre walls carry the tyre partner, Halcyra. The pit wall and gantry carry the event title and the timekeeper, Stratova.
- **New venue pieces:**
  - a podium balcony on the pit building
  - six team motorhomes in the paddock
  - two giant screens (Turn One infield, chicane)
  - six TV camera towers
  - team flags on the main stand roofs
  - hoardings in the esses
- **Unchanged:** the racing surface. (The night lighting changed in the fix pass: 69 lights; see section 10.)
- **Decor API.** Painters: `wrap`, `title`, `banner`, `teamBand`, `spans`, `stepRepeat`. Props: `hoarding`, `screen`, `flag`, `cameraTower`. The legacy `Decor.sponsor` / `Decor.board` stay, so plot boards and food trucks pick up the new identities.
- **Known uncertainty.** The Top-face SurfaceGui orientation (5.2) is taken from the grid-number convention. Check the roof-top panels in Studio. (Checked in the Studio review: the convention holds; each panel is now turned to read from its nearest promenade, see section 10.)

---

## 10. As built: what the fix pass and the Studio review rounds changed

The sections above are the plan. A Studio preview, a fix pass and two Studio review rounds changed the following. Where this section and the plan disagree, this section describes the code.

### 10.1 Text sizing (supersedes the TextScaled wordmark in 3.2 and the `k` table)

- Every label on a pixel canvas gets an explicit whole-pixel TextSize; nothing there uses TextScaled. Roblox clears TextScaled when TextWrapped is set false after it, which in the first build left 945 of 1,021 TextLabels at the default 8 px.
- One line: the TextSize whose capitals are 0.607 of the nominal box height, smaller if the string would overrun the box width, at most 100, in a box exactly one line tall placed so the capitals stay centred. Wrapped text: the largest size whose lines fit within 94% of the width (`wrapFit`). A row that must match passes its smallest fit to all (the screens' team chips, so ORANGE no longer sets a bigger size than RED).
- Widths: `FONT_W` per character for `Decor.FONT` (from the Titillium Web Black file), each brand's `aspect` and `TAG_W` (measured from the Roblox font files plus 3%, replacing the `#name * k` estimates), and per-font capital height, capital centre and `scale` in `METRICS`. Where the game server can measure text (TextService), measured widths replace the tables, after a check that the event name measures as expected.
- TextScaled stays only for `Decor.logo` (laid out in lockup heights), fonts with no metrics, `Decor.label` and the record board, always with TextWrapped set first.
- Census on the circuit: 960 TextLabels, 892 at an explicit size, 68 TextScaled (41 on the record board, 27 from `Decor.label`), none at 8 px, 20 empty leaderboard cells. The smallest text draws at 14 px; 219 fixed-size labels draw under 18 px (wall wordmarks at 14 to 17 px, among them VOLTRIX at 14 px and KORVEX at 16 px), so the 18 px rule in 5.3 is not met (see 10.9).

### 10.2 SurfaceGui lighting (supersedes the `glow` comment in 5.3)

| Canvas | Day | Night |
|---|---|---|
| Brand canvas, side face | LightInfluence 0.1, Brightness 0.95 (`LIGHT_INFLUENCE`, `LIGHT_BRIGHTNESS`) | LightInfluence 0.05, Brightness 0.3 (`NIGHT_INFLUENCE`, `NIGHT_BRIGHTNESS`) |
| Brand canvas, Top face (roof panels) | LightInfluence 0, Brightness 0.95 | LightInfluence 0.05, Brightness 0.3 |
| `Decor.label`, side face | LightInfluence 0.1, Brightness 0.95 | LightInfluence 0.05, Brightness 0.45 (`LABEL_NIGHT_BRIGHTNESS`) |
| Glowing canvas (`glow`: screens, screen headers, gantry, pit roof fascias, footbridge girders) | LightInfluence 0, Brightness 1 (`GLOW_BRIGHTNESS`) | the client DayNight raises `LEDBoard` parts' guis by 45% |

- Every non-glowing canvas carries the `BrandCanvas` tag (labels also `BrandLabel`) and blends between its day and night values with the workspace `Daylight` attribute in 30 steps (`DAYLIGHT_STEPS`); a canvas built at night starts at the current step. At 10 steps every wall jumped about 7% at once through dusk.
- The server publishes `Daylight` about once a second, and through dusk it can fall 0.04 to 0.07 between updates, two or three steps at once. A change of more than one step now walks the steps in between over that second (`STEP_WALK`), one reshade per step, instead of jumping; a change that lands mid-walk retargets the walk.
- At the old 0.6 / 1 the high fascias overexposed by day and drifted off-brand (lime to yellow, royal blue to sky blue), and at night the floodlit walls washed out and shifted hue. The day values were confirmed in the Studio review (walls, fascias and the gantry match their brand). The night values and the 30-step dusk blend were fitted to the Studio night shots; the review rounds after that fit measured them but did not render them, so they still want a look in Studio.

### 10.3 Night lighting (supersedes hard rule 3)

69 lights (unchanged by the rendered-review fixes, which only dimmed two kinds): 47 lap masts (including three hand-placed `Circuit.FloodlightExtras` at lap distance 815, 862 and 930 on side -1, outside Turn One, placed before the coverage pass), 2 pit lane masts, 4 pit wall banks, 7 grandstand roof banks (`STAND_BANKS = { TurnOne = 4 }`: four 86.5-stud banks 2 apart; where a post would fall in a gap, each bank end there gets its own post 1.5 in from the end), 4 seat strips, 2 pit roof banks, 1 garage ceiling light and 2 footbridge lamps.

- Every bank uses Angle 180 (`BANK_ANGLE`). A SurfaceLight narrower than 180 is cast from a point behind its face, so most of a long bank went unlit.
- The four TurnOne banks share 1.5 times one bank's light (3.5 each) and the Chicane bank runs at 5, so their white and Silver seats and soffits no longer wash out at night.
- The pit wall's lamp bank stops short of the podium (2 studs either side), and the post at the gantry leg's west end stands 3.25 in from the bank end (`PIT_WALL_LEG_INSET`), so the grid sees the podium over the wall.
- The seat strips run at 1.0 (`STAND_SEAT_GLOW`, was 1.5) and the two pit roof banks at 3 (`PIT_ROOF_GLOW`, was 4): the Studio night shots (00:15, 18:40) showed the stand soffits, the concrete steps, the pit building front and the podium steps flat white, brighter than by day. For the same reason the grandstand `Roof` parts are mid-grey steel `(168, 174, 184)` (`ROOF_GREY`, was white: their undersides are the soffits over the seats) and the `PodiumStep` blocks light grey. The client's night exposure cut (DayNight `NIGHT_LOOK`, 0.5 to 0.25) is not in this change: it lives in `src/client/DayNight.luau`, on another branch (see 10.9).
- The second rendered review still measured the pit building (garage walls, canopy, glazed floor) and the podium steps near-white at night (steps `(206, 215, 237)` against `(129, 176, 207)` by day, garage walls 208 against 68). Those readings are blue-tinted (most likely the night sky light and exposure, not the warm floods), and the first round's cuts (pit roof banks 4 to 3, steps `(236, 238, 240)` to `(222, 224, 228)`) moved them by under 1%, so the lights stay as they are. The pit building's shell (`PitBuilding`: walls, slab, upper floor walls, roof) is now light grey `(210, 212, 216)` (`PIT_GREY`), the steps `(200, 202, 207)` (`PODIUM_STEP`), and each step's front face is a canvas: its number's `Decor.label` paints the step grey behind the number (`bg`), so face and number take the canvas night look together (Brightness 0.45 at night) and the dark indigo number keeps its contrast whatever lights the step. The garage walls and canopy still depend on the exposure cut.
- Studio confirmed Turn One, the braking zone, the Chicane north edge, the northwest sweep and the southwest hairpin lit edge to edge.

### 10.4 Walls, stands and roofs

- Barrier walls: the wraps' band stops at 3.0 on every wall variant, so the accent stripe and lockups run level across joints instead of stepping 0.1, 0.1 and back 0.2 every three pieces. Away from the stands, pieces under 12 studs (`WRAP_MIN`) take no lockup (a row of lone marks read as polka dots) but the wrap's field and accent stripe on a canvas of their own (`Decor.field`: the same canvas, field, stripe, `top`, `hidden` and 10 pixels per stud as the wraps). As bare brand-colour parts they read about a third darker than the neighbouring canvases by day and brighter and bluer under the floods (FIZZLO near (-366, 268): `(0, 107, 37)` against `(0, 158, 52)`). 44 pieces, 44 SurfaceGuis, 0.14 million pixels. Tyre belts are at 15 pixels per stud.
- Walls in front of a grandstand (`standWalls`): every unbroken stretch of one brand (pieces of the same run, or runs whose ends meet within 0.05) takes one wrap laid out along the whole stretch, and each piece draws its share of it (`Decor.wrap`'s `run = { from, length }`: the stretch length and where the piece starts on it, in studs, measured along the face's reading direction). The lockups keep one cadence over the joints, and the canvas clips a lockup that crosses a joint, so it continues on the next piece. Round a curve the barrier's pieces are its 6-degree chords (7.8 studs at the chicane): before this, 16 of the 19 pieces in front of the Chicane stand carried a plain field, with its only two lockups bunched on the one straight piece; it now carries 13 FIZZLO lockups about 11 studs apart. A stretch over the end of the run list (the main straight runs over the start line) stays whole.
- Repeats: a wrap's lockups are spaced the lockup's width plus its clear space, `max(1.5 × band, 0.5 × lockup width)`. A face that continues a wrap of the same brand edge to edge (barrier walls away from the stands, hoarding fronts and backs: `joined = true`) shows its one lone lockup only with 0.8 of that clear space left over, then the wordmark alone with the same margin, then the mark alone: the 11.3-stud boards in the esses had run the full TORQUA lockup into both ends, so neighbouring boards read as one long smeared word.
- Field colour: the parts under a brand canvas (walls, fascias, pit wall, banners, title boards, panels, emblems) take the brand's primary a quarter darker (`PART_SHADE`), so their sunlit tops and edges match the canvas, which takes a tenth of the light at 0.95 of its own; at the full colour the pit wall's top read vivid violet-blue over its indigo faces. Team bands and the step-and-repeat keep their colours. `Decor.paint` (a part with no canvas: the pit lane's curved walls, the pit roof's end fascias, the stands' back walls) keeps the full brand colour, as a bare face at the quarter shade read darker than the canvases beside it.
- Roof fascias: one treatment along the whole fascia, equal pieces of at most 40 studs (`FASCIA_PIECE`), each with the brand-and-stand-name banner, at 14 pixels per stud so the stand name stays at 18 px or more.
- Back walls: cut at every column. The stands that back onto a promenade (MainWest, MainEast, TurnOne: players walk and spawn behind them) hang a `BackBanner` the height of the bay, from 3 studs up (`BAY_LOW`) to 1.6 under the top: the stacked brand, rule and stand name (`Decor.banner`, 8 pixels per stud) in every other bay, the brand's full mark on its field (`Decor.emblem`, 6 pixels per stud) in the bays between. The 3.2-stud band alone had left the lower three quarters of every bay a blank brand-colour slab, its lockups 20 studs above the promenade's eye line. The Chicane stand keeps the 3.2-stud `BackBand`, alternating banner and wrap. Same parts and canvases as before.
- Stacked banners (back bays, end walls): the wordmark is 0.2 of the band tall (was 0.13), within 0.86 of the width, and the stand name's capitals at most 0.7 of the wordmark's, so the brand reads first; at 0.13 the wordmark came out about half the height of TURN ONE GRANDSTAND. Wrapped text now honours a maximum size.
- End walls: dark concrete (the inner faces read as structure, not a blank panel), with the banner on the outer face only (`keepPart`), at 8 pixels per stud (was 10; the wordmark draws at 31 to 41 px, the stand name at 25 px or more).
- Seats: a team colour close to the concrete steps (Silver) seats a shade darker, with every third row in the team's accent.
- Roof panel (`RoofBrand`): `D` by 0.15 by `L - 10`, laid on the roof ribs at roof height + 1.4 (0.1 into the rib tops, so no rib crosses the logo), behind the floodlight posts. It reads upright from the side facing the nearest promenade (`fromBack = s.z * s.fz < 0`): from the back for MainWest, MainEast and TurnOne, from the track for the Chicane stand. The lockup count is worked out in Circuit and passed as `every`, so the flags know where the lockups fall.

### 10.5 Props and sites (supersedes parts of 4.2, 5.4 and 6.2)

- **Flags** (`Decor.flag`): a 0.1 by 4.5 by 7 SmoothPlastic flag (Fabric read brown) on a 0.4 pole. `height` is the clear height under the flag, so the pole stands `height + 4.8` above its base (12.8 on the roofs, was 8); the hoist edge sits 0.1 inside the pole. Circuit adds a `FlagBand` in the team's second colour (Silver alone read as a blank sign). The six flags per roof fly in the bare stretches between the roof panel's lockups (`roofFlagSpots`, poles 10 apart within a group), with at least 12 studs of bare panel either side of a group (`FLAG_CLEAR`, was 20); a roof lays out one lockup fewer where they would not fit. At 20 TurnOne dropped to two VOLTRIX lockups and from the air its 350-stud roof read as a lime slab with 150 studs of bare field in the middle; at 12 it shows three (19 studs clear either side of each group). MainEast keeps two lockups and MainWest one, as their wordmarks are wide.
- **Camera tower plate**: 5 by 1.2 by 0.3 at 30 pixels per stud (was 3.6 by 1.1 at 24), showing the full LUMENTA lockup, 0.3 up into the deck's front edge.
- **Step-and-repeat**: whole tiles only. The rows take m tiles and m - 1 in turn, each row centred, so the short rows sit half a tile in at both ends and the long rows keep a gap clear of the edges; a tile may give up to 5% of its width, out of its padding, to fit one more in a row. The brands run in reading order, so every one shows and no two neighbours match (cut tiles at the edges had shown LTRIX and ZE). A tile that contrasts less than 2.2 to 1 with white gets a UIStroke in the brand's darkest colour, half the tile gap wide. The podium backdrop is painted at 20 pixels per stud with a 1.4-stud cell; its tiles take only the top of it (see Podium), in two rows of 3 and 2 tiles with five brands (SOLVANTA, STRATOVA, ZEPHYRA, HALCYRA, VOLTRIX; NOVAFUEL's lockup is the widest and would leave room for only two tiles in a row).
- **Screens**: TurnOneScreen is 48 by 27 (16:9) at (553, -271), clearance 12, level with the infield masts (feet at x about 504 and 603), so no mast crosses it from the stand or the braking zone. ChicaneScreen is unchanged (30 by 16 at (-490, 368)). On the event page the title is centred between the bar's left end and the LIVE pill, a quarter of the bar clear of each, and every team chip uses the one size that fits the widest name. The frame back is a brand panel at 10 pixels per stud; the header is a glowing wrap on both faces.
- **Hoardings**: `Circuit.Hoardings` rows are `{ from, to, side, height = 2.8, lift = 2.5, back = 3.0, priority }`. The branded board (0.5 thick) starts `lift` above the turf, clear of the double armco (rail tops 2.58), on a grey concrete `HoardingBase` plinth from 0.1 below the turf to 0.2 inside the board. Each board stops 0.1 short of its chord's ends, and a square `HoardingPost` 0.8 wide, 0.15 taller than the boards, covers each joint (the alternating thicknesses had made a sawtooth along the top). The back carries the same wrap at 8 pixels per stud (`HOARDING_BACK_PPS`); the front is `Decor.hoarding`'s 12. Both are `joined` (10.4), so a short curve board shows the TORQUA wordmark alone with clear space at both ends.
- **Podium**: `Circuit.Podium = { x = 31, width = 24, depth = 8 }`, centred on the fourth bay, half a bay off the start line, so the gantry's pit-side leg at x 0 is not in front of it from the start line or the middle of the main grandstand. The deck is 1.2 thick, its underside 0.1 above the slab's so the Blue garage header behind keeps its whole team band; PODIUM banner at 30 pixels per stud. Steps 3.6 / 2.8 / 2.2 tall, 0.5 in from the deck's front edge, numbered (`Decor.label` at 24 pixels per stud) in the upper half of each face. A 0.6-tall clear kick pane (Transparency 0.7) in front and 1.5-tall side panes (Transparency 0.4). The backdrop stands on the deck 0.5 behind the steps (front face z -265.4), 23.6 wide with its ends inside the side panes, from 0.1 into the deck to 0.1 into the roof; its tiles run 3.2 down from the roof glow strip's underside (y 24.7 to 21.5). On the terrace 4.7 behind the steps, step 1 hid it from the pit wall (31, 5, -288) right up to the roof and cut a tile from the grid. Checked by ray casts against the dump: from (31, 4.5, -315), (31, 9, -298), the back of the grid and the main stands (outside the gantry header's shadow) every tile shows whole; from (31, 5, -288) the top row shows whole and a third to two fifths of the second row's two tiles (before, 0 to 11% of the top row).
- **Motorhomes** (34 by 10, one per bay): the team band fills the lower 3.6 studs of each long side, with `MotorhomeWindow` bands above (tinted glass `(78, 98, 118)`, six panes between `MotorhomeMullion` bars in the team's second colour), a lighter glass `MotorhomeUpper` deck with mullions, a `MotorhomeDoor` over two `MotorhomeStep` blocks on the end toward the footpath, `MotorhomeGlow` strips under both roof edges in the brighter of the team's two colours and a warm `MotorhomeLights` strip under the awning's lip (both `NightNeon`).
- **Plot canvases** (Trackside): the plot stands' `BackBand` label and `RoofFascia` and the plot `PitWall` cap their pixels per stud so no canvas side passes 1,024 px (`capPps`), where they had run to 1,922 to 2,396 px, which Roblox draws at the capped resolution anyway (the plot pit wall now draws at about 3.4 pixels per stud).
- **Plot podium** (Trackside): text that contrasts less than 2.2 to 1 with the white wall (VOLTRIX lime, LUMENTA sunflower, Silver) draws in the brand's wordmark colour or the team's second colour, edged in the light colour.

### 10.6 Resolutions changed from the table in 5.3

| Use | Planned | Built |
|---|---|---|
| Tyre belts | 12 | 15 |
| Stand roof fascias | 12 | 14 |
| Hoarding backs | (none) | 8 |
| Screen frame back | default (16) | 10 |
| Podium deck | 20 | 30 |
| Podium backdrop | 14 | 20 |
| Podium step numbers | 20 | 24 |
| Camera tower plate | 24 | 30 |
| Stand end walls | 10 | 8 |
| Back-wall bay banners (promenade stands) | 12 (back bands) | 8 |
| Back-wall bay emblems (promenade stands) | 12 (back bands) | 6 |
| Trackside plot back band, roof fascia, pit wall | 12, 12, 8 | the same, capped at 1,024 px over the canvas width |

### 10.7 Checks at the end

- `selene src` is clean (0 errors, 0 warnings), and `tools/check_circuit.luau`, `test_physics.luau`, `test_progress.luau` and `check_tracks.luau` pass (rerun after the rendered-review fixes).
- `count.luau` after the second rendered-review fixes: 9,242 parts, 564 SurfaceGuis, 6,136 GUI instances, 9.19 million pixels, 69 lights (unchanged from the first round's, `lights_diff`), largest circuit canvas side 966 px. `gui_probe.luau` reports one problem, a night `Sign` expectation that HEAD reports the same way.
- `check.sh`: no same-direction coplanar faces and 0 unsupported parts on the circuit; nothing new on the track, run-off, pit lane or grid.
- `contract.luau` output is identical to `contract_stub.txt`, which was updated in the fix pass for the flag and camera plate geometry above (the only differences from the original stub).

### 10.8 Studio review

The first review (day, dawn and night) passed text, brand colours, hoardings, roof ribs, flags, camera towers, fascia cadence, the night lighting, the screens, the motorhomes, the podium, the south footbridge and clean geometry, and listed 13 problems. Round 1 fixed 12 of them; the roof panels' orientation was kept as an art call (read from the promenade side, they read upside down from the camera towers and the Turn One end). Round 1's re-check found 10 more, and round 2 fixed 9 of those; the TurnOneScreen header hidden from the TurnOne stand's back row was accepted (the panel itself shows whole, and lowering the screen enough to show the header put the catch fence rails across it). Round 2's re-check is the open list in 10.9.

A rendered review after round 2, prompted by the owner finding the sponsors poor, found three main problems (night soffits and steps burnt white, the blank back walls over the promenades, the Chicane stand's plain wall stretch) and a set of lows. The fixes are in 10.2 to 10.6. They were checked offline with the mock (counts, text sizes, lockup positions, clash scan) and have not been rendered in Studio yet.

A second rendered review found three leftovers: the short wall pieces bare next to the wraps after the quarter shade (NEW-1), the pit building and podium steps still near-white at night (N1) and the steps hiding the step-and-repeat (K1). The fixes are in 10.3 to 10.5, checked offline (counts, stripe and field colours on every wall piece, clash scan, `lights_diff`, the Decor contract, tile ray casts); not rendered in Studio.

### 10.9 Still open

The open items after round 2 are listed in `docs/STATUS.md`. The largest is that the per-font `scale` values in `METRICS` (TitilliumWeb 1.21, Oswald 1.3, Bangers 1.16, Roboto 1.06) were fitted to stale client TextBounds, so those fonts draw 9-24% smaller than their boxes, and the server measurement check compares against those scales and switches measuring off.

Left open by the rendered-review fixes:
- The client night exposure (DayNight `NIGHT_LOOK`, 0.5 to 0.25) is on another branch and needs merging; the night look as a whole wants a Studio render.
- The podium is still partly hidden from the back of the grid (accepted, as the review suggested).
- The pit building's shell is light grey, but its night look (garage walls, canopy) depends on the exposure cut; render the night look after merging it, and the short wall pieces' field and stripe by day and night.
- From the TurnOne stand's back row the TurnOneScreen header and title bar are still cut (accepted again: moving the screen back to z -250 lets the x 504 mast cross it from the straight, as it did at -232, and swapping its layout only moves the cut onto the team chips).
- The hub's flag offset (`WorldHub.luau`, 3.8 to 3.65) and the hub's `ShowroomFascia` canvas (1,176 px) are in `WorldHub.luau`, which this pass did not touch.
- MainEast and MainWest keep two and one lockups on their roof panels, as their wordmarks are wide.
- The GUI pixel area is 9.19 million and the SurfaceGuis 564, over the 8.5 to 9 million allowance and the 520 target: the 44 short wall pieces' canvases (0.14 million pixels).
- A few 13.7-stud TORQUA wall pieces and one 16.6-stud STRATOVA piece now show the wordmark alone, by the joined rule.
