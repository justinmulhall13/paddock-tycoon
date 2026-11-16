# Driving on terrain — audit (island free-roam)

Read-only audit of `/Users/jmulhall/Documents/paddock-tycoon`. No repo file was edited, and no Studio tools were used.

**Method.** Every number below comes from an offline harness that runs the repo's own code under `luau`:

- The real `VehiclePhysics.step`.
- `VehicleSpecs` and `Config/Vehicles`.
- DriveController-style sphere casts, with the ray fallback.
- A VehicleService-style chassis (only the chassis collides; M = massKg·0.1).

Ground is either an exact polyline profile or a heightfield. The sim runs at 60 fps with a 240 Hz body step, Roblox gravity 196.2, and the car's counter-gravity, so it feels 21.9 studs/s² (1 g).

The harness and its outputs are in `/private/tmp/claude-501/-Users-jmulhall--claude-spares-spare-vLq9Zl/3c941854-5ec0-49c0-8b7d-ae98caed6b02/scratchpad/island/driving-audit/`:

- `rig.luau`: the harness.
- `run.sh`: bundles each script with the repo's `tools/clibundle.py`.
- `e_*.luau`: the experiments.
- `out/*.txt`: the raw results.

Units: studs (st) and st/s. 1 st = 0.448 m. Grades are given as % or degrees.

---

## 0. Headline rules (for the island builder)

| Rule | Value | Why (sections below) |
|---|---|---|
| Road surface | **Parts** (Asphalt/Concrete, top face continuous). Terrain only as a bed 0.5-1 st under the part top. Terrain Asphalt only for slow lanes and off-road. | Terrain ripple of ±0.14 st (8% grade) to ±0.27 st (30%), plus 4-24° normal flutter, throws bikes and karts at top speed into the air 30-46% of the time. ±0.27 bottoms out F1 (§6). |
| Max sustained grade | **10-12 %** | Bikes hold 35-37 of 41-47 st/s there; at 20% they drop to 30-39 (§3). |
| Max short pitch (≤ 150 st) | **15-18 %** (hairpin climbs up to 20%) | Everyone climbs it; bikes at 33-42 st/s. |
| Max descent grade | **12 %** for long runs | Downhill braking stays within +15% of flat. Bikes on grass or snow cannot stop from about 40-50% (§4). |
| Crest vertical curve | **R ≥ 2·v²/21.9** (keeps ≥ 0.5 g). Absolute minimum before liftoff: about v²/21.9 (bike/kart) or about v²/46 (F1). | §5 |
| Sag vertical curve | **R ≥ v²/21.9**; never a sharp sag over 0.05 rad at F-car speed | §5 |
| Joint fold between road parts | **≤ 0.025 rad (1.4°)** anywhere; ≤ 0.015 rad on F1 roads | Liftoff starts at a 0.035-0.05 rad fold at each class's top speed (§5). |
| Horizontal curve | **R ≥ v²/21.9** design (60% of grip) on asphalt; grass ×1.7; snow ×2.9 | Limit about v²/(1.7·21.9) for bikes and karts; downforce cars better at speed (§7) |
| Hairpin | **centreline R ≥ 30 st** | F-car lock radius is about 19-23 st at walking pace. |
| Lane width | **12 st** (F1 is 5.4 wide with wheels at 4.9 track); **2 lanes = 24-28 st**; **shoulder 4-6 st** each side | Existing tracks are 14-44 wide (§9). |
| Banking | **2-5°** general, **up to 10°** on ≤ 120 st curves | +10-15% speed per 5° (§7) |
| Edges and steps | **≤ 0.1 st** square step; anything taller needs a rounded ramp whose folds are ≤ 0.025 rad | A 0.2 st step launches bikes and karts for 0.07-0.23 s; 0.5 st launches them 0.6-2 s (§8). |
| Guard rails | Invisible `CarBarrier` collider **1.6 × 5 tall, CanQuery=false** (Circuit.luau convention) behind any visual rail | The chassis is the only collider; a bike's box sits 1.97-2.67 st up (§8). |
| Water | Needs a **reset to the last road point**. Cars float, and nothing resets them today (§10). | |

---

## 1. Vehicle geometry that matters on terrain

Taken from the specs and the VehicleService chassis build. T is the suspension travel. "Wade" is the water depth at which the wheel load reaches 0.

| Vehicle | vmax | Wheelbase | Track | Wheel r | T | Chassis box (w × h × l) | Belly clearance | Lock low/high (°) | Wade depth |
|---|---|---|---|---|---|---|---|---|---|
| RustyBike | 41 | 3.15 | – | 1.00 | 0.089 | 0.6 × 0.7 × 4.63 | 1.97 | 34/22 | 2.35 |
| RoadBike | 47 | 2.99 | – | 1.01 | 0.092 | 0.6 × 0.7 × 4.52 | 1.95 | 32/18 | 2.28 |
| RentalKart | 50 | 3.91 | 3.69 | 0.48/0.52 | 0.092 | 4.41 × 0.7 × 5.04 | 0.61 | 30/14 | 0.69 |
| RacingKart | 66 | 4.22 | 4.30 | 0.53/0.57 | 0.10 | – | 0.62 | 30/12 | 0.69 |
| F4 | 90 | 8.75 | 4.77 | 0.96/0.99 | 0.158 | 5.10 × 0.7 × 10.08 | 0.61 | 28/9 | 0.73 |
| F3 | 112 | 9.05 | – | – | – | – | 0.53 | – | 0.66 |
| F2 | 135 | 9.61 | – | – | – | – | 0.54 | – | 0.69 |
| F1 / AeroFormula | 160 | 10.93 | 4.86 | 1.09 | 0.152 | 5.38 × 0.7 × 12.24 | 0.50 | 25/6.5 (Aero 25/8) | 0.64 |

Key facts:

- **Suspension droop is tiny (T ≈ 0.09-0.16 st).** A wheel loses the ground as soon as the surface drops away faster than that, so crests and bumps matter far more than grade.
- **Contact needs normal·chassisUp > 0.45**, so the hit normal must be within 63° of the chassis up. Grade itself never kills contact before traction does.
- **Gravity felt by the car is 21.9 st/s².** VehicleService adds counter-gravity; Workspace gravity is 196.2.

## 2. Materials (asphalt baseline; 0 to 1000 st from rest, top speed reached)

Material is read from `RaycastResult.Material`, so terrain materials work. Grip and drag come from the `SURFACE_GRIP` and `SURFACE_DRAG` tables, or a part's `Grip`/`Drag` attributes.

**Material table:**

| Material | Grip | Drag |
|---|---|---|
| Asphalt | 1.0 | 1 |
| Basalt | 0.93 | 1 |
| Ground | 0.9 | 1.3 |
| Rock | 0.8 | 1.3 |
| CrackedLava | 0.8 | 1 |
| Grass | 0.6 | 1.6 |
| Sand | 0.45 | 3.0 |
| Mud | 0.4 | 3.0 |
| Snow | 0.35 | 2.2 |
| Water | 0.3 | 3.0 (never used: casts ignore water) |

**Top speed (st/s) and seconds from rest to 1000 st:**

| Material | RustyBike | RoadBike | RentalKart | RacingKart | F4 | F3 | F2 | F1 |
|---|---|---|---|---|---|---|---|---|
| Asphalt | 41.2 / 27.2 | 47.1 / 24.3 | 50.0 / 23.2 | 66.1 / 18.5 | 91.2 / 13.8 | 113.4 / 11.7 | 136.2 / 10.6 | 160.4 / 9.9 |
| Grass | 38.3 / 29.7 | 45.7 / 25.7 | 49.1 / 24.7 | 65.2 / 19.3 | 89.7 / 15.7 | 111.7 / 14.4 | 134.2 / 13.9 | 157.7 / 13.7 |
| Sand | 26.4 / 47.2 | 33.8 / 39.6 | 33.4 / 35.1 | 55.2 / 24.5 | 73.1 / 26.2 | 97.5\* / 28.4 | 99.5\* / 27.4 | 98.7\* / 26.4 |
| Mud | 20.9 / 64.4 | 26.0 / 51.1 | 33.4 / 36.2 | 55.1 / 26.7 | 72.8 / 32.6 | 68.9\* / 36.0 | 72.8\* / 34.3 | 74.7\* / 32.4 |
| Snow | 32.6 / 39.8 | 36.2 / 36.6 | 35.3 / 32.1 | 63.7 / 23.3 | 87.4 / 25.0 | 109\* / 26.5 | 112\* / 25.9 | 107.5\* / 25.3 |

\* still rising after 90 s; wheelspin-limited.

Basalt, CrackedLava, Rock and Ground are within 1-2% of Asphalt on top speed and 0-1000 time. They differ in climbing and braking (§3, §4).

At cruise, the time per 1000 st is 1000/vmax:

| Vehicle | s per 1000 st |
|---|---|
| RustyBike | 24.4 |
| RoadBike | 21.3 |
| RentalKart | 20 |
| RacingKart | 15.2 |
| F4 | 11.1 |
| F3 | 8.9 |
| F2 | 7.4 |
| F1 | 6.25 |
| AeroFormula in flight (about 152 st/s) | 6.6 |
| On foot (16 base to 42.2 max: shoes 25 × sprint 1.35 × Turbo 1.25) | 62.5 to 23.7, regardless of slope or material (MaxSlopeAngle 89°) |

**AeroFormula in flight:**

- Turn rate 1.3 rad/s gives a turn radius of about 117 st.
- Climb rate up to about 61 st/s.
- `FLIGHT_CEILING` = 420 is an **absolute Y** in flightStep. It is not "above ground", so it is too low if peaks reach 500 or more (§11).

## 3. Climbing

**Maximum grade from rest / at speed.** "At speed" means starting at 0.8 vmax and still holding 0.2 vmax. Values in degrees.

| Material | RustyBike | RoadBike | RentalKart | RacingKart | F4 | F3 | F2 | F1/Aero |
|---|---|---|---|---|---|---|---|---|
| Asphalt | 30.3 / 32 | 28.8 / 31 | 31.2 / 35.6 | 46.5 / 49.2 | 45.5 / 56.7 | 43.6 / 62+ | 44.1 / 62+ | 44.1 / 62+ |
| Basalt | ≈ Asphalt | – | – | – | 43.4 / 55.2 | – | – | 42.1 / 62+ |
| CrackedLava | ≈ Asphalt | – | – | – | 38.5 / 49.9 | – | – | 38 / 62 |
| Rock | 28.1 / 29.8 | 26.6 / 28.8 | 28.8 / 33.2 | 44.8 / 46.5 | 39.5 / 49.2 | 37.3 / 56.2 | 37.8 / 58.6 | 38.3 / 62 |
| Ground | 28.1 / 29.8 | – | – | – | 43.8 / 52.8 | – | – | 42.6 / 62 |
| Grass | 24.9 / 26.4 | 24.5 / 26.4 | 26.4 / 30.5 | 38.5 / 41.9 | 27.4 / 39.5 | 25.7 / 43.4 | 26.2 / 44.3 | 26.6 / 46.7 |
| Sand | 4.4 / 6.5 | 6.1 / 8.2 | 14.3 / 18.2 | 14.3 / 27.9 | 7.8 / 22 | 6.5 / 20.6 | 7 / 21.1 | 7.8 / 21.8 |
| Mud | 1.7 / 4.1 | 3.1 / 5.6 | 9.9 / 16.7 | 10.2 / 24.5 | 4.8 / 18.4 | 3.9 / 16.5 | 4.1 / 17.2 | 4.8 / 17.9 |
| Snow | 5.8 / 8.5 | 7.3 / 9.4 | 13.3 / 21.6 | 13.3 / 23.5 | 8.5 / 21.6 | 7.5 / 21.1 | 7.8 / 22 | 8.5 / 22.8 |

- Bikes are power-limited at about 30° (58%) on asphalt.
- F-cars are grip-limited at about 44° (97%) from rest. At speed, downforce lets F1 hold 121-124 st/s on a 62° wall.
- **Sand, Mud and Snow act as barriers for bikes and F-cars above about 4-9° from rest.** That is useful for off-limits slopes, but a trap if a road crosses them.

**Steady speed on asphalt grades (st/s):**

| Grade | 5% | 8% | 10% | 12% | 15% | 20% | 25% | 30% | 40% | 50% | 70% | 100% |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| RustyBike | 40 | 38 | 37 | 35 | 33 | 30 | 27 | 25 | 22 | 19 | −8 | −38 |
| RoadBike | 47 | 46 | 44 | 43 | 42 | 39 | 36 | 34 | 30 | 23 | −13 | −40 |
| RentalKart | 50 | 49 | 49 | 48 | 45 | 38 | 35 | 33 | 24 | 23 | 6 | −37 |
| RacingKart | 66 | 65 | 65 | 65 | 65 | 63 | 59 | 48 | 44 | 42 | 35 | 27 |
| F4 | 91 | → | → | → | → | → | → | 89 | 83 | 73 | 58 | 52 |
| F3 | 113 | → | → | → | → | → | → | 111 | 110 | 110 | 106 | 91 |
| F2 | 136 | → | → | → | → | → | → | 134 | 133 | 132 | 129 | 116 |
| F1 | 160 | → | → | → | → | → | → | 158 | 157 | 156 | 155 | 145 |

The 10-12% recommendation keeps bikes and the RentalKart above 85% of vmax.

**No hill hold.** Holding the brake at a standstill for 0.3 s selects reverse, and the brake pedal then drives backwards. Examples:

- F1 on a +20% grade reverses 78 st in 5 s while braking.
- Bikes on +20% reverse 56 st at −20 st/s.
- With hands off, the car rolls back: F1 38 st in 3 s on 20%, bikes 72 st.

On mountain roads every stop on a hill rolls the player backwards. A hill-hold is needed (§11).

## 4. Descending (stopping distance from 0.7 vmax, studs)

| Downhill grade | 0% | 10% | 20% | 30% | 40% | 50% | 60% | 80% |
|---|---|---|---|---|---|---|---|---|
| F1 Asphalt | 127 | 134 | 142 | 151 | 162 | 176 | 191 | 227 |
| F1 Grass | 206 | … | … | … | … | … | 403 | no stop |
| F1 Sand | 271 | … | … | … | … | 567 | no stop | no stop |
| F1 Snow | 339 | 387 | 455 | 553 | 708 | no stop | no stop | no stop |
| RustyBike Asphalt | 27 | 32 | 39 | 49 | 65 | no stop | – | – |
| RustyBike Grass | … | … | … | … | … | 88 | no stop | – |
| RustyBike Snow | … | … | … | … | no stop | – | – | – |
| RoadBike Asphalt | 34 | … | … | … | … | 106 | no stop | – |

Other classes:

- Karts on asphalt still stop at 80% (90-135 st); on snow they cannot stop from 50% down.
- F4, F3 and F2 on asphalt stop even at 80%; on snow they cannot stop from 40% down.

**Long downhills against the server speed guard** (vmax·1.35+20, 4 strikes):

| Vehicle | Guard (st/s) | Max reached, coast or full throttle down to −40% for 30 s |
|---|---|---|
| Bikes | 75 / 83 | 58-60 |
| RentalKart | 88 | 82 at −40%, closest to tripping |
| RacingKart | 109 | – |
| F4 | 142 | 114 |
| F3 | 171 | – |
| F2 | 202 | – |
| F1 | 236 | – |

No vehicle exceeds the guard. A **free fall** off a cliff does trip it after about (L² − v²)/(2·21.9) st of drop:

| Vehicle and speed | Drop before the guard trips |
|---|---|
| Bike at 41 | about 91 st |
| RentalKart | about 118 st |
| F1 at 160 | about 687 st |

The island will have drops over 100 st beside bridges and cliffs. Any fall that trips the guard is followed by a "speed" reset (§11).

## 5. Crests, sags and folds (liftoff)

**Sharp fold at a crest.** The table gives the largest fold with no liftoff (airtime ≥ 0.05 s counts as liftoff).

| Class | Largest safe fold | φ·v at the limit |
|---|---|---|
| Bikes | 0.07 rad at 30 st/s (brief zero load); 0.035 rad at 41 | 2.1 / 1.44 |
| Karts | 0.15 at 22; 0.10 at 30; 0.05 at 41-50; 0.035 at 50-66 | 1.75-3.3 |
| F-cars | 0.10 at 41-50; 0.07 at 66; 0.05 at 90; 0.035 at 112-160 | 3.9-5.6 (downforce helps) |

- At 0.1 rad, F1 at 160 flies **0.5 s / 76 st** and lands at the 12 g clamp. Bikes at 41 fly 0.27 s. At 30 st/s a 0.1 rad fold gives bikes 0.12 s of air.
- Theory: no liftoff while φ·v < √(2·g·T): about 2.0 for bikes and karts, about 2.6 for F-cars, plus downforce.
- This confirms the existing bike rule (fold < 0.07 rad at 22-30 st/s, from DESIGN.md and TrackLayers berms), but **that rule is not safe at top speed.** The universal rule is **≤ 0.025-0.03 rad**.

**Rounded crest: minimum radius before liftoff** (studs; faceting in 4-stud segments gives the same result):

| Speed (st/s) | 22 | 30 | 41 | 50 | 66 | 90 | 112 | 135 | 160 |
|---|---|---|---|---|---|---|---|---|---|
| Bikes | 22 | 49-51 | 102 | – | – | – | – | – | – |
| Karts | 16 | 41-48 | 84 | 125 | 214 (RacingKart) | – | – | – | – |
| F4 | – | – | – | – | – | 213 | – | – | – |
| F3 | – | – | – | – | – | 241 | 317 | – | – |
| F2 | – | – | – | – | – | 265 | 359 | 451 | – |
| F1 | – | – | – | – | – | 266 | 362 | 458 | 552 |

- Bikes need about 1.3·v²/g and karts about v²/g.
- F1 needs only about v²/(2.1 g) because of downforce: plain v²/g would be 1169 at 160 st/s.
- **Design rule: R_crest ≥ 2·v²/21.9.** That keeps ≥ 0.5 g on the wheels. Examples:

| Design speed (st/s) | 30 | 50 | 90 | 160 |
|---|---|---|---|---|
| R_crest (st) | 82 | 228 | 740 | 2340 |

On F1-speed roads crests should be very gentle. An alternative is to cap the design speed of mountain roads at about 90.

**Sags.**

- Peak load ≈ 1 + v²/(R·g), plus overshoot and downforce.
- F1 bottoms out (belly hits) at R ≤ 100 at 135-160 st/s and at R ≤ 50 at 90-112, with peaks at the 12 g clamp.
- A sharp sag of 0.1 rad gives F1 at 160 zero load for 0.18 s, because it rebounds off the fold. At 0.2 rad it flies 0.27 s.
- Bikes are fine up to 0.2 rad at 30 st/s.
- **Design rule: R_sag ≥ v²/21.9** (90 → 370; 160 → 1170).

## 6. Voxel terrain against part roads

The terrain-tech measurements (terrain-tech.md) were fed into the harness:

- **Ripple:** ±0.14 st on an 8% grade, ±0.16 on 12%, ±0.27 on 30%, with a 4-stud period.
- **Normal flutter:** 2.3-8.5° on an 8% grade (true value 4.6°); 11.4-23.8° on 30% (true 16.7°).

Results over 600 st:

| Surface | Result |
|---|---|
| ±0.05 st facets (good parts) | Fine for everyone |
| ±0.14 st, cars at 50% vmax | 98-100% of wheels down |
| ±0.14 st, RoadBike at top speed | **64% wheels down**, 0.23 s airtime, speed 47 → 39 |
| ±0.14 st, RustyBike at top speed | 72% down, 0.18 s air, 41 → 33.8 |
| ±0.14 st, RentalKart at top speed | 69% down, 0.13 s air, 50 → 45.7 |
| ±0.14 st, RacingKart at top speed | **54% down**, 0.27 s air, 8 belly hits, 66 → 61.9 |
| ±0.14 st, F-cars at top speed | 99-100% down, but peaks of 6-8.5 g (harsh) |
| ±0.27 st (30% terrain), F1 at 160 | **46% down, 39% zero-load, 30 belly hits** |
| ±0.27 st, karts at top speed | 23-36% down, 0.6 s air |
| ±0.27 st, bikes at top speed | 43-52% down |
| Normal flutter ±4° / ±7° | Cars drift 0.3-8 st per 600; lateral noise 0.03-0.11 g rms. Bikes 0.17-0.37 g rms. |
| 8-stud egg-crate ±0.14 plus 4° flutter | **Bikes veer off course** (150-307 st drift, 30-178° yaw); cars drift 7-38 st |

**Conclusion:** roads must be parts, with a continuous top face and folds ≤ 0.025 rad. Terrain Asphalt or Ground is acceptable only for slow lanes, car parks and off-road tracks under about 25 st/s.

Follow terrain-tech's advice:

- Keep the terrain bed 0.5-1 st under the part top.
- Clear voxels within one voxel of the top, or they can bulge 2 st through the road.

**Never set `Grip`/`Drag` attributes on Terrain.** DriveController caches attributes per instance, so they would apply to all terrain.

## 7. Curves and banking

**Lateral grip.** The mechanical lateral limit is about 1.7 g on asphalt for every class. With downforce it rises: F4 2.7 g at 90; F3 2.8 g at 112; F1 about 3.5 g at 160.

| Speed (st/s) | 15 | 30 | 41 | 50 | 66 | 90 | 112 | 135 | 160 |
|---|---|---|---|---|---|---|---|---|---|
| Min R, bikes/karts | 6-9 | 23-24 | 43-45 | 64-65 | 111 (RacingKart) | – | – | – | – |
| Min R, F-cars | 19-22 (steering lock) | 25-27 | 44-47 | 61-67 | 93-103 | F4 136, F3 159, F2 172, F1 168 | F3 205, F2 229, F1 226 | F2 284, F1 282 | F1 336 |
| Design R (60% of grip) | 10-12 | 38-44 | 72-79 | 102-112 | 154-186 | 227-265 | F1 377 | – | F1 561 |

- On asphalt the design radius is about v²/21.9, i.e. R ≈ v²/g.
- Multiply by 1.7 on grass (grip 0.6) and by 2.9 on snow (grip 0.35).
- **Hairpins:** F-cars cannot turn tighter than about 19-23 st even at walking pace, so the **centreline radius must be ≥ 30 st** (inner edge ≥ 24 for a 12 st lane). Bikes and karts manage 6-9 st.

**Banking.** The values are analytic, using the envelope μ: v² = R·g·(sinβ + μcosβ)/(cosβ − μsinβ). Limit speed in st/s; \* means capped at vmax (out/bank.txt):

| Vehicle, R | 0° | 5° | 10° |
|---|---|---|---|
| Bike / RentalKart, R 30 | 34 | 38 | 41\* / 43 |
| RacingKart, R 60 | 48 | 54 | 61 |
| F4, R 60 | 49 | 57 | 75 |
| F4, R 120 | 81 | 90\* | 90\* |
| F2/F1, R 120 | 71-72 | 83-84 | 112-116 |
| F2/F1, R 250 | 120-121 | 135\*/160\* | – |

- 5° of banking adds about 12-17%; 10° adds about 25-60%.
- At ≥ 15° the formula becomes singular for high-μ downforce cars (μ·tanβ ≥ 1). It is untested in the sim; do not rely on it.
- **Recommendation:** 2-5° as standard; up to 10° on tight mountain curves (R ≤ 120). Keep the bank's entry and exit twist gentle, since the edge-to-edge fold must stay ≤ 0.025 rad.

## 8. Steps, edges, shoulders, rails

**Square step up at speed:**

| Step height | Effect |
|---|---|
| ≤ 0.1 st | Harmless |
| 0.2 st | Bikes and karts airborne 0.07-0.23 s |
| 0.3 st | 0.2-0.57 s |
| 0.5 st | Bikes airborne 0.6-2 s, with about 35 g deceleration |

- A 0.5 st ramp over 4 st (7°) still launches bikes and karts for 0.25-0.63 s, because its top fold is 0.125 rad. **Ramps and shoulders need rounded transitions**, with each fold ≤ 0.025 rad.
- Step down of 0.5-1.0 st: small air (0.1-0.23 s).
- Shoulder-to-terrain edges must be **≤ 0.1 st**, or graded with the fold rule. Use the existing verge convention (4 st at about 8.5°, TrackLayers) only below about 30 st/s.

**Guard rails.**

- The chassis is the only collider. A bike's box spans 1.97-2.67 st above the road, and car boxes sit 0.5-1.2 st up.
- A low visual rail therefore will not stop a bike. Use the **invisible `CarBarrier` collider, 1.6 wide × 5 tall, CanQuery=false**, as in `Circuit.luau`.
- DriveController ignores `CarBarrier` parts as road, so they will not be driven over by the casts.
- Put rails on every bridge, on every drop over about 3 st, and on the outside of curves.

## 9. Road cross-section

- **Vehicle widths:** F1 is 5.4 wide (wheels at 4.9 track), F4 5.1, karts 4.4, bikes 0.6.
- **Existing tracks:** Dirt Track 14; tiers 18/26/34/42; GP circuit 44; Circuit pit lane 22.
- **Recommended:**
  - 12 st per lane.
  - Two-lane road 24-28 st.
  - 4-6 st shoulder each side, flush (≤ 0.1 st) and with the same material grip.
  - Bridge deck 28-32 st between barriers.
- Mountain roads with an F-car design speed of ≥ 90 need the crest and curve radii in §5 and §7. Otherwise cap mountain roads at about 50-66 st/s (kart and bike scale), which keeps R values practical: crest ≥ 230-400, curve ≥ 110-190.

## 10. Water

- **Casts set `IgnoreWater = true`**, so terrain Water is never "felt": the Water grip 0.3 and drag 3.0 values are dead code.
- Wheels follow the seabed until the floating chassis lifts them.
- **The chassis floats.** Its density is massKg·0.1/volume (F1 1.73, kart 1.06, bike 4.89), but VehicleService's counter-gravity makes its effective weight 1/9 of what Roblox buoyancy assumes:
  - Floating draft: F1 0.135 st, kart 0.083, bike 0.38.
  - **Wheel load reaches 0 at a water depth of 0.64-0.78 st for cars and karts, and 2.3-2.4 st for bikes** (sim: 0.66-0.78 and 2.34-2.42).
- After that there is no drive and no steering. The car drifts on its momentum, slowed only by aero drag plus Roblox's water drag, which is unknown. In the sim F1 is still moving after 5 s at about 42 st/s, and the cars cover 800-2400 st in 40 s.
- **Nothing resets it:**
  - The Y < −20 "sank" guard never fires, because the car floats.
  - insideWorld applies to flyers only; ground cars are checked by `Plots.contains`, which in plot mode would kick them.
  - The R reset sends a plot car back to its plot path.
- The flyer can escape by toggling flight.
- **This contradicts terrain-tech.md ("cars sink to the bed").** Verify in Studio, because the harness cannot model Roblox's buoyancy of Massless / CanCollide=false visual parts.
- **Needed:** a water reset after 1-2 s with no wheel load, plus water above 0.6 st, returning the car to the last road point. Alternatively, add a "wet" sensor that teleports the car to the nearest shore road.

## 11. Code issues for free roam (not fixed: read-only audit)

| # | Where | Issue | Suggested fix |
|---|---|---|---|
| 1 | VehicleService guard | Ground cars must stay inside `Plots.contains` (plot mode). Free roam on the island would trigger resets. | New `FreeRoam` guard mode: island bounds plus the water check. |
| 2 | VehicleService `insideWorld` | Hard-coded \|X\| ≤ 1160, \|Z\| ≤ 1090. | Derive from the island radius, plus a margin for flyers. |
| 3 | VehiclePhysics flightStep | `FLIGHT_CEILING` = 420 is absolute Y (the comment says "above ground"). Peaks of 500 or more would be above the ceiling. | Make it ground-relative, or raise it above the highest peak + 100. |
| 4 | VehicleService guard | The Y < −20 "sank" reset never fires in floating water. | Water reset (§10). |
| 5 | DriveController | Braking at a standstill means reverse, and there is no hill-hold. Cars roll back 38-78 st on a 20% grade. | Hold the brake at v < 1 st/s on a slope (grade × g·M), and select reverse only on a fresh press. |
| 6 | DriveController R reset | Goes to the nearest frame of the plot path; a flyer more than 150 st away is reset in place +2. | Nearest road node, or the last known on-road CFrame. |
| 7 | VehicleService speed guard | A cliff fall trips the guard after 91-687 st of drop (§4). | Exempt vertical velocity, or check horizontal speed only. |
| 8 | DriveCamera | Boom pitch is referenced to the horizon (F1 about 12.7°, kart 15.7°, bike 26°). On a downhill steeper than about 20% (F-cars) the boom hits the slope and pulls in; on steep uphills the look target goes into the hill. | Blend the pitch with the chassis slope. |
| 9 | Terrain attributes | Grip/Drag attributes on Terrain would apply to all terrain. | Never set them; use materials. |
| 10 | Specs | Water grip and drag never apply (IgnoreWater). | Leave as is, or detect water separately. |

## 12. Caveats

- The harness is an approximation:
  - No Roblox water drag and no hydrodynamics. Post-entry bobbing is undamped, so only the traction-loss depth and draft are reliable.
  - Bumps use a tangent-plane sphere approximation on the heightfield.
  - Chassis contact with walls is not modelled (heightfield only), so step results above belly clearance are wheel-only.
  - Buoyancy of the Massless, CanCollide=false visual parts is unknown.
- The DriveController cast and the VehiclePhysics step are the repo's own code, and the vehicle numbers come from the live specs.
- Before locking the road spec, verify in Studio: water behaviour, a 0.025 rad joint at F1 top speed, and one 10-12% ramp.
