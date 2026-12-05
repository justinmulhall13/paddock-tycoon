# Grand Prix update: spec and module contracts

Status: locked 2026-11-14. This file is the contract between the modules below. If you must
deviate, keep the public names and shapes listed here, and record the deviation in your report.

## 1. What changed (user decisions)

- **Random drops are removed entirely.** No drop zones, drop models, DropService, Drops config,
  Drop Magnet pass or Cash Rain product.
- **There is a central Grand Prix circuit between the two plot rows.** It is a different, bigger
  layout than any plot track, and everybody shares it.
- **Races run every 15 minutes.** GO TO RACE opens one minute before lights out and takes the
  player to the race lobby behind the grid, where they pick which of their own ground cars to
  race. Every car, entrant or AI rival, starts from a random grid box. AI rivals fill a lone
  entrant's grid; two or more entrants race each other with no AI. Prizes are paid by finishing position; race cash replaces drop cash.
- **The circuit is only driven in races.** There is no practice; the flying car is kept off it.
- **Tyre traction wears as you race (round 3).** Under 60% traction the tyres go off and the team
  calls BOX BOX (with a lap still to go); stopping in your team's bay on the pit lane (an arrow
  points to it) brings out a crew of little mechanics who jack the car up and change the wheels
  in a 5-second stop, so pitting pays in a Grand Prix and a Feature, and the AI rivals pit too.
  See §10.
- **Driving is realistic and physics-based:**
  - raycast/spherecast suspension
  - a tyre slip model (Pacejka-style) with load sensitivity and a friction circle
  - engine torque curve, gearbox and RPM
  - aero drag and downforce
  - weight transfer (it emerges from the suspension)
  - surface grip
  - selectable assists (TC/ABS/stability)
- **An RPM (tachometer) HUD shows in the bottom-right corner while driving.** Bicycles show cadence.
- **Global leaderboards** are in the infield plaza:
  - MOST SEASONS (rebirths)
  - TOP EARNERS (money, i.e. lifetime cash)
  - FASTEST LAP (GP circuit)

  A big **LAP RECORD** board (all-time top 10 with car) stands beside the circuit's start/finish
  straight.

## 2. Units and scale

- `Vehicles.DISPLAY_SPEED_SCALE = 1.6`: the HUD shows km/h = studs/s × 1.6.
- **Vehicle dynamics use `VehicleSpecs.METERS_PER_STUD = 0.448`** (= 0.28 × 1.6), so a speed
  shown in km/h is physically consistent.
- All specs are in SI units (kg, m, N, N·m, W). Convert with S = 0.448: studs = m / S, and
  studs/s² = (m/s²) / S.
- **Cars feel real gravity: 9.81 m/s² = 21.9 studs/s².** The world gravity is 196.2, so the
  controller adds an upward counter-force of `AssemblyMass × (workspace.Gravity − 9.81/S)` on the
  chassis every frame while the car is driven. Characters keep world gravity.
- **Forces in Roblox units.** Compute an acceleration in SI, convert it to studs/s², then multiply
  by the assembly mass:
  - per wheel: `F_rbx = (F_SI / specMassKg / S) × AssemblyMass`
  - torques: `τ = Σ r_studs × F_rbx`

  The chassis box has car-like dimensions, so the yaw/pitch/roll inertia ratios stay plausible.
- **Car vmax (studs/s) in `Config/Vehicles.luau` stays the design ladder.** Gearing and drag in
  VehicleSpecs must give a top speed within ±5 % of `vmax` on flat ground, in a straight line, with
  Standard assists.

## 3. Ownership: who writes which files

| Builder | Owns (creates/edits) | Must not edit |
|---|---|---|
| A: physics core | `src/shared/Vehicle/VehicleSpecs.luau`, `src/shared/Vehicle/VehiclePhysics.luau`, `tools/test_physics.luau`, `tools/lib/rbxshim.luau` | anything else |
| B1: drive controller | `src/client/Controllers/DriveController.luau`, `DriveInput.luau`, `DriveCamera.luau`, `VehicleFX.luau` | shared/server |
| B2: HUD and race UI | `src/client/State.luau`, `src/client/UI/DriveHud.luau`, `src/client/UI/RaceHud.luau`, `src/client/Controllers/GhostCars.luau`, `src/client/Main.client.luau` | shared/server |
| C: circuit and world | `src/shared/Config/Circuit.luau`, `src/shared/Track/CircuitPath.luau`, `src/shared/Track/TrackPath.luau` (generalise only; keep `get`/`nearest`/`sample` behaviour), `src/server/Build/Circuit.luau`, `src/server/Build/WorldHub.luau`, `tools/dev/preview_world.luau` | services, client |
| D1: vehicles and races (server) | `src/server/Services/VehicleService.luau` (rewrite), `RaceService.luau`, `AIDrivers.luau`, `src/shared/Track/SpeedProfile.luau`, `src/shared/Config/Races.luau` (may append, e.g. AI names) | client, Build |
| D2: platform and services | `src/server/Services/Leaderboards.luau`, `Monetization.luau`, `RewardService.luau`, `src/server/Main.server.luau`; delete `DropService.luau` and `src/shared/Config/Drops.luau`; edit `Economy.luau` (drop leftovers), `DESIGN.md` | client, Build, D1 files |

These are already done and are binding:
- `Net.luau` (remotes)
- `World.luau` (layout constants)
- `Races.luau` (config + types)
- `Shop.luau` (PitWall pass, RaceDay product)
- `Rewards.luau` (race trophies)
- `PlayerData.DEFAULT` (`race`, `raceBoosts`, `settings.assists/gearbox/camera`)

## 4. World layout (C)

- **Plots.** Plot centres are at x ∈ {−680, 0, 680}, z = ±680 (`World.Plots`). Fences nearest the
  centre are at |z| = 430 (`World.ROW_EDGE`). The owner doors are unchanged in plot-local space
  (local x −235). `Plots.doorOutsideCFrame` lands at |z| ≈ 416, on the promenade.
- **Promenades: |z| 380..430, x −1040..1040.**
  - Paving, lamps with team banners, palms, benches, hedges (with gaps at doors) and the 4 food
    trucks.
  - Paved aprons at every door.
  - Promenade railings or low walls along |z| = 380, with gaps only at the bridge stairs.
  - Sea railings at the island ends.
- **The circuit zone is |x| ≤ 960, |z| ≤ 375.** This holds the track, runoff, barriers, catch
  fences, grandstands, pit building and infield.
- **Circuit layout.**
  - About 4,500–5,500 studs per lap. Width 44. Asphalt.
  - A long main straight on the south side heading +X with the start/finish line near x = 0.
  - A heavy braking zone into T1.
  - A mix of fast sweepers, a chicane and at least one hairpin.
  - Corner radii ≥ 35 studs.
  - Defined as fillet-polygon points `{x, z, r}` in world space (same format as `Tracks`).
  - Validate that the track never comes within `width + 2 × runoff` of itself except where
    intended, and that every corner radius fits.
- **Pit lane.**
  - Inside the main straight, separated by a pit wall, with entry before the last corner and exit
    after T1 or rejoining the straight.
  - 6 team garages in the team colours, in a pit building behind the pit lane.
- **Grid.** 12 grid boxes, painted, 2 per row (staggered), behind the start line.
- **Start gantry.** It spans the start line and carries 5 light pairs. Tag each light part
  `RaceLight` with attribute `Index` 1..5 (two parts per index is fine). Lights are dark red by
  default; the client lights them.
- **Infield plaza.** The plaza moves from the old boulevard into the infield centre and carries:
  - the trophy monument and dais
  - the Robux showroom with 2 turntables
  - the daily kiosk
  - flagpoles and planters
  - 3 leaderboards (see §9)
  - (the spawn moved to the race lobby on the south promenade: `LobbySpawn`, `World.Lobby`; on
    2026-12-03 it came back here as the hub, the spawn and race lobby in one: the RACE LOBBY pad
    and `HubSpawn` at `Circuit.Hub`, in front of the leaderboards)

  Keep the existing designs and their tags (DailyKiosk, ShowroomTurntable/ShowroomPlaque,
  NightLight/NightNeon, BigScreen, FireworkSpot, Leaderboard). Reposition them; don't redesign
  them unless they no longer fit.
- **Two pedestrian footbridges** connect the north and the south promenade to the infield.
  - Walkable by characters, with stairs or ramps at ≤ 35°.
  - Cars pass under with ≥ 16 studs clearance.
  - The south bridge also spans the pit lane.
- **Grandstands** (seated, with roofs and team-colour seats) line the main straight (south side,
  between the barrier and the promenade) and T1. At least one other stand goes in the infield.
- **Barriers.**
  - Tyre walls and armco, with catch fences on the straights.
  - Invisible `CarBarrier` colliders (CollisionGroup "CarBarrier") all round the drivable area.
  - Kerbs at every apex/exit with a `Grip` attribute of 0.9.
  - Grass runoff (`Grip` 0.55) and gravel traps (Material Pebble, `Grip` 0.45, attribute
    `Drag` 2.5) at the main braking zones.
  - Driving surfaces must be CanQuery = true and CanCollide = true. Decorative parts the wheels
    should not see get CanQuery = false.
- **The racing surface top is at y = 0.6** (`CircuitPath.SURFACE_Y`), matching the plot tracks.
- **No drop zones.** Remove `DropZones` from WorldHub.
- **Island and sea bounds:** `World.ISLAND_X` and `World.ISLAND_Z` (quays, sea fill, lawn).
- Day/night tags on every light source (NightLight on lights, NightNeon on neon).
- **The all-angle review rule applies.** Run zscan and screenshot every structure from at least 6
  angles plus aerial, and delete review sheets afterwards. Never let same-direction faces share a
  plane: offsets must be ≥ 0.1, or faces must be opposite-facing.

### CircuitPath API (C, shared, `src/shared/Track/CircuitPath.luau`)
```lua
CircuitPath.SURFACE_Y: number -- 0.6
CircuitPath.get(): TrackPath.Path -- cached; frames in world space, frame 1 on the start line,
	-- forward = direction of travel. path.track is a TrackTier-shaped table
	-- { id = "PaddockGP", tier = -1, name = "Paddock Grand Prix", width = 44, surface = "Asphalt",
	--   lapBase = 0, approxLength, points, sectors = { a, b } }
CircuitPath.gridSlot(i: number): CFrame -- grid box i (1 = pole), on the surface, facing forward
CircuitPath.contains(pos: Vector3, margin: number?): boolean -- inside the drivable circuit zone
	-- (track + runoff + pit lane), used by the server guard; margin grows the zone (+)
CircuitPath.onPitLane(pos: Vector3): boolean
CircuitPath.LIGHTS: Vector3 -- world position of the start gantry (for spectator camera / fx)
```
`TrackPath.nearest(path, pos, hint)` and `TrackPath.sample(path, distance, lateral)` must work on
the circuit path. Generalise `TrackPath` with `TrackPath.fromTrack(track, toWorld, startPoint)`
(or similar), and keep `TrackPath.get(origin, tier)` unchanged for plots.

## 5. Vehicle model built by the server (D1: VehicleService)

```
Model "Vehicle_<UserId>"   attributes: IsVehicle=true, VehicleId, OwnerUserId, TeamId,
                           Mode ("Plot" | "Race"), Flying (bool), Hold (bool)
  Chassis (Part, PrimaryPart) invisible, CanCollide, CollisionGroup "Car", RootPriority 127,
          Massless=false, CustomPhysicalProperties(density so mass is sane, friction 0.2,
          elasticity 0, frictionWeight 1, elasticityWeight 1). Size = (car width × 0.9,
          min(0.7, 2·(cogStuds − 0.15)), car length × 0.9) centred at the centre of mass
          position (from spec.weightFront between the axles, spec.cogHeight above ground).
    Attachment "COM" at the chassis centre
    VectorForce "Force" (Attachment0 COM, RelativeTo World, ApplyAtCenterOfMass true, Force 0)
    Torque "Torque" (Attachment0 COM, RelativeTo World, Torque 0)
    Attachment "Mount_<W>" one per wheel (W = FL, FR, RL, RR; bikes F, R) at the wheel centre
          in the modelled rest pose (wheel touching the ground), chassis-local.
          Attributes: Radius (studs), Width (studs), Steer (bool), Drive (bool), Front (bool)
  BodyRoot (Part) invisible, Massless, no collide/query/touch; Motor6D "BodyJoint"
          (Part0 Chassis, Part1 BodyRoot) so the client can add visual lean/pitch
  Body (Model)  visual parts (no wheels), welded to BodyRoot, Massless, CanCollide/CanQuery/
          CanTouch false, CollisionGroup "Car"
  Wheels (Folder) "Wheel_<W>" visual parts, Massless, no collide/query/touch, each with
          Motor6D "Joint" (Part0 Chassis, Part1 wheel) whose C0 = mount CFrame and C1 chosen so
          the joint frame is X = axle (towards car right), Y = up, Z = backwards.
          The client sets Joint.Transform = CFrame.new(0, offset, 0) * CFrame.Angles(0, steer, 0)
          * CFrame.Angles(spin, 0, 0) each frame.
  DriverSeat (Seat) welded to Chassis at the cockpit/saddle position, Massless, no collide
```
- **Wheels come from the asset** (`ReplicatedStorage.Assets.Vehicles.<asset>`): any part named
  `Wheel_FL`, `Wheel_FR`, `Wheel_RL`, `Wheel_RR` (bikes `Wheel_F`, `Wheel_R`). Otherwise use the
  4 parts whose names contain "wheel"/"tyre"/"tire", classified by position. If none are found,
  build placeholder cylinders from the spec. The axle axis is the wheel part's smallest size axis.
- **Model pivot** = the ground point under the car centre, nose towards −Z.
- **Seated character parts** are set Massless while seated and restored on exit, so the driver
  doesn't move the centre of mass.
- **Spawn order:** build anchored → PivotTo → parent → Sit → unanchor → SetNetworkOwner(driver).
- `Hold = true` means the physics holds the car (brakes on, drive cut, engine can rev). It is used
  on the race grid until lights out and during a pit stop.
- **Race cars also carry the tyre and pit attributes** (RaceService writes them, `Config/Tyres`
  documents them): `TyreGrip` (tyre friction multiplier, `Tyres.grip(traction)`), `TyreWear`
  (100 − traction, %), `PitLimit` (pit-lane limit, studs/s), `PitTeam`, `PitCall` (BOX BOX),
  `PitState` (nil | "Lane" | "Wait" | "Service" | "Out"), `PitAt` (server time the stop started)
  and `PitServed` (set before PitState turns "Out": true with new tyres, false when abandoned).
- **Getting out.** The exit waits up to `EXIT_SEAT_WAIT` (0.5 s) for the seat to clear, then puts
  the driver upright beside the vehicle (otherwise the driver's own client puts them back inside
  it). An empty plot car is removed after 0.3 s. A **bike** (any mode) and a race car are parked
  instead: velocity zeroed and anchored where they stopped, a bike also stood upright on the
  ground under it (a down raycast up to 14 studs, ground with normal Y above 0.7), and the seat's
  `ProximityPrompt` "Reenter" is enabled: ActionText "Ride" on a bike ("Get in" on a race car),
  KeyboardKeyCode E, GamepadKeyCode ButtonY (bikes), HoldDuration 0, MaxActivationDistance 12.
  The client hides other players' Reenter prompts. A parked plot bike stays until its owner
  spawns something else or leaves; a race car waits `REENTER_SECONDS`.
- **The server guard** runs at 4 Hz per car:
  - Mode Plot: inside the own plot (`Plots.contains(plot, pos, -4)`).
  - Mode Race: inside `CircuitPath.contains(pos, 8)`.
  - Flying: inside world bounds and the flight ceiling. A Plot-mode flying car inside
    `CircuitPath.contains(pos, 6)` is lifted 60 studs above the surface in flight mode.
  - Speed check: ≤ 1.35 × vmax + 20 for 4 consecutive checks, else reset.
  - A reset for Plot puts the car back on the plot grid. For Race it uses the nearest
    track frame position (2 studs up, facing forward, velocity zero).
- **Server API (D1):**
  ```lua
  VehicleService.spawn(player, vehicleId): (ok, msg)      -- remote "SpawnVehicle" (plot grid / flying anywhere)
  VehicleService.spawnAt(player, vehicleId, cf, mode: "Race"): Model?
  VehicleService.despawn(player)
  VehicleService.active(player): Model?
  VehicleService.fastestGround(player): string?           -- highest vmax owned non-flying vehicle
                                                           -- (pass vehicles count if owned)
  ```
- **Remotes handled by D1:** SpawnVehicle, ExitVehicle, Flight (toggle Flying if the FlyingCar pass
  is owned), SetAssists (saves `settings.assists` and sets player attribute `Assists`). The player
  attribute `Gearbox` is set from `settings.gearbox` on load; the client may toggle the gearbox
  locally.

## 6. Physics core (A)

### VehicleSpecs (`src/shared/Vehicle/VehicleSpecs.luau`, pure Luau, no Roblox types)
```lua
VehicleSpecs.METERS_PER_STUD = 0.448
VehicleSpecs.G = 9.81
export type Spec = {
	id: string, kind: "Car" | "Kart" | "Bike",
	massKg: number, -- incl. driver
	cogHeight: number, -- m
	weightFront: number, -- static fraction on the front axle
	wheelbase: number, trackFront: number, trackRear: number, -- m (fallback geometry)
	wheelRadiusFront: number, wheelRadiusRear: number, wheelWidth: number, -- m
	engine: { idleRpm: number, redlineRpm: number, limiterRpm: number, torque: { { number } }, -- {rpm, Nm}
	          inertia: number, braking: number, powerW: number?, rider: boolean? },
	gearbox: { ratios: { number }, reverse: number, final: number, shiftTime: number,
	           upRpm: number, downRpm: number },
	drive: "RWD" | "AWD",
	tyre: { mu: number, loadSensitivity: number, lat: { B: number, C: number, E: number },
	        long: { B: number, C: number, E: number }, rolling: number },
	brakes: { torque: number, bias: number }, -- total max brake torque N·m, front share
	aero: { cdA: number, clA: number, balance: number }, -- m², m², front share of downforce
	suspension: { freqFront: number, freqRear: number, damping: number, travel: number, antiRoll: number },
	steering: { lockDeg: number, speedReduction: number }, -- lock at 0 km/h; fraction removed at vmax (keyboard assist)
	bike: { maxLeanDeg: number }?,
	flight: { thrust: number, lift: number, maxSpeed: number, turnRate: number }?, -- AeroFormula only
	sound: { kind: string, idlePitch: number, redlinePitch: number },
}
VehicleSpecs.get(id: string): Spec          -- every id in Vehicles.List
VehicleSpecs.SURFACE_GRIP: { [string]: number } -- Enum.Material name → grip multiplier
VehicleSpecs.SURFACE_DRAG: { [string]: number } -- Enum.Material name → rolling drag multiplier
VehicleSpecs.envelope(id: string, speed: number): (accel: number, decel: number, lateral: number)
	-- studs/s² at that speed (studs/s) on flat dry asphalt with Standard assists; used by
	-- SpeedProfile for AI/ghost speed profiles. Must agree with the simulation within ~10 %.
VehicleSpecs.topSpeed(id: string): number   -- studs/s, from the drag/power/gearing model
```
- **Every vehicle in `Vehicles.List` has a spec:**
  - RustyBike, RoadBike: kind Bike, `rider = true`, power-limited, cadence-based gears.
  - RentalKart, RacingKart: Kart, no suspension travel to speak of, no differential.
  - F4, F3, F2, F1, F1Evo, F1Champion: open-wheel.
  - Heritage76: 1970s, low downforce, manual H-pattern feel.
  - Hypercar: AWD, open-top prototype, four-wheel steering (the rear wheels turn against the
    front ones at low speed, Ackermann on every wheel), the fastest car at 200 studs/s.
  - AeroFormula: ground spec like F1 plus `flight`.
- **Real-world-plausible numbers, scaled to hit the vmax ladder.** For example, the F1Champion is
  around 798 kg, ~1000 hp, 8 gears, ~4–5 g peak lateral with downforce, braking ~5 g from top
  speed. Karts are ~1.5–2 g lateral and bikes ~1.7 g (Rental Kart ~1.77 g).

### VehiclePhysics (`src/shared/Vehicle/VehiclePhysics.luau`)
Uses only Vector3, CFrame and math. Keep to this CFrame subset so that `tools/lib/rbxshim.luau`
can emulate it: `.Position .RightVector .UpVector .LookVector :VectorToWorldSpace
:VectorToObjectSpace :PointToWorldSpace :PointToObjectSpace * CFrame.new CFrame.Angles
CFrame.fromMatrix`.
```lua
export type Input = {
	throttle: number, brake: number, -- 0..1 (analog)
	steer: number, -- -1..1, + = right
	handbrake: boolean, hold: boolean?, -- hold = race grid (brakes on, drive cut, engine may rev)
	shiftUp: boolean, shiftDown: boolean, -- edge events this frame (manual gearbox)
	pitch: number?, lift: number?, -- flight only: -1..1
}
export type Mount = { name: string, offset: Vector3, -- chassis-local wheel centre at rest (studs)
	radius: number, width: number, steer: boolean, drive: boolean, front: boolean }
export type Body = { cframe: CFrame, com: Vector3, velocity: Vector3, angularVelocity: Vector3,
	mass: number, worldGravity: number }
export type Hit = { position: Vector3, normal: Vector3, distance: number, material: string?,
	grip: number?, drag: number? }
export type Cast = (origin: Vector3, direction: Vector3, radius: number) -> Hit?
export type WheelTelemetry = { contact: boolean, position: Vector3?, offset: number, -- studs, +up from rest
	compression: number, load: number, slipRatio: number, slipAngle: number, spin: number,
	angle: number, steer: number, skid: number, surface: string? }
export type Telemetry = { rpm: number, idleRpm: number, redlineRpm: number, maxRpm: number,
	gear: number, -- -1 R, 0 N, 1..n
	gearCount: number, speed: number, -- studs/s forward
	kmh: number, throttle: number, brake: number, steer: number, limiter: boolean,
	shiftLight: number, -- 0..1 fill of the rev-light strip
	tc: boolean, abs: boolean, grounded: number, flying: boolean, unit: "RPM" | "CADENCE",
	lean: number, -- radians (bikes: visual lean; cars 0)
	gForce: Vector3, -- chassis-local lateral/vertical/longitudinal g
	wheels: { [string]: WheelTelemetry } }
VehiclePhysics.new(spec: VehicleSpecs.Spec, mounts: { Mount },
	opts: { assists: "Full" | "Standard" | "Pro", gearbox: "Auto" | "Manual" }): Sim
Sim:step(dt: number, input: Input, body: Body, cast: Cast): (Vector3, Vector3)
	-- world-space force (at COM) and torque (about COM) in Roblox units for this frame,
	-- INCLUDING the counter-gravity term, suspension, tyres, aero and the bike roll stabiliser.
	-- Substep internally (wheel spin / tyre states) for stability at low and variable frame rates;
	-- clamp dt to 1/20.
Sim.telemetry: Telemetry
Sim:setAssists(level), Sim:setGearbox(mode), Sim:setFlight(on: boolean), Sim:reset()
Sim:setGripScale(k: number) -- tyre wear (TyreGrip, clamped 0.2..1.5): scales the tyres' peak
	-- friction and the Full-assist steering and yaw caps; 1 = fresh
```
- **Assists:**
  - Full: TC + ABS + stability (yaw damping) + steering help + auto gearbox forced.
  - Standard: TC + ABS.
  - Pro: none.
- **Auto gearbox:** shift up at `upRpm` and down at `downRpm`, with no shift during a slide.
  Reverse engages when the car is stopped and brake is held for 0.3 s; throttle goes back to 1st.
- **Bikes:** two wheels on the centreline. The roll stabiliser keeps the chassis upright, and
  `telemetry.lean` returns the visual lean (atan of lateral accel / g, clamped). The "engine" is the
  rider: constant power, cadence 0..130 rpm, `unit = "CADENCE"`. The rider keeps the bike on its
  line at every assist level (Pro included): a steering lock capped at the kinematic angle that
  uses `BIKE_LOCK_USE_FAST` 0.95 of the grip in fast bends and `BIKE_LOCK_USE_SLOW` 0.7 in slow
  hairpins (blended from 6 to 14 degrees, plus `BIKE_LOCK_SLIP` 0.1 of the peak slip angle; shared
  from VehicleSpecs so SpeedProfile uses the same cap), eased when the rear slip passes 0.5 or
  the front slip 0.8 of the peak; a yaw-rate controller towards the kinematic rate (gain 12, at
  most 40 rad/s², capped at 1.05·μ·g/v); traction control and ABS always on (combined slip 0.9);
  and a feed-forward brake cap (each tyre at 0.85 of what its cornering force leaves, the total
  limited by the braking pitch, `RIDER_BRAKE_PITCH` 0.8) so the rear never locks. Bike cornering
  tyres use Pacejka B 22 (peak slip about 5 degrees).
- **Flight (AeroFormula with Flying):** suspension and tyres are off. Thrust along the look vector;
  lift holds altitude; pitch, roll and yaw come from the inputs. Speed is capped by `flight.maxSpeed`
  and altitude by `World.FLIGHT_CEILING` (pass it in opts or use a constant 420).
- **Test harness:** `tools/test_physics.luau` runs under plain `luau` with `tools/lib/rbxshim.luau`
  (a Vector3/CFrame shim plus a simple 6-DOF rigid body integrator at 240 Hz, forces updated at
  60 Hz like Roblox, flat ground cast). It prints a table per vehicle and FAILS (non-zero exit /
  error) when:
  - top speed is outside ±5 % of vmax
  - 0–100 km/h (display) time is implausible
  - 100–0 braking distance is implausible
  - skidpad lateral g (radius 60 studs) is implausible
  - a 30 fps run diverges (NaN, flip, bounce > 0.5 studs at rest)
  - a bike skids (skid over 0.4) or spins on dirt: bends at r12-r29, and at Standard, Pro and
    Full assists full lock at 10-40 studs/s and brake stops from 20, 30 and 38 studs/s
    (straight, full lean, turn-in)
  - a 6-DOF tier-0 lap is outside 0.97-1.08 of `Config/LapTimes` (the table is stale)

  It also checks that `VehicleSpecs.envelope` agrees with the simulation.

## 7. Client drive controller (B1)

- Runs on the driver's client when its Humanoid sits in a `DriverSeat` whose model has
  `OwnerUserId == LocalPlayer.UserId`.
- **Each frame:**
  - on `RunService.PreSimulation`: build Body from Chassis (AssemblyMass, AssemblyCenterOfMass,
    velocities, CFrame)
  - cast with `workspace:Spherecast`, falling back to Raycast if the sphere starts inside. Params:
    exclude workspace.Vehicles, characters and ghost cars; `RespectCanCollide = true`. Read the
    hit part's attributes `Grip` and `Drag` and its Material name.
  - call `Sim:step`
  - write the result to `Chassis.Force.Force` and `Chassis.Torque.Torque`
- **Wheels and body:** each frame on `PreRender`, set the wheel `Joint.Transform` values from
  telemetry, and the `BodyJoint.Transform` for bike lean.
- **Input** (`DriveInput`) uses ContextActionService at high priority, sinking Space so jump does
  not unseat the driver.
  - Keyboard:
    - W/↑ throttle, S/↓ brake/reverse, A/D/←/→ steer (smoothed, speed-sensitive in Full/Standard)
    - Space handbrake, E shift up, Q shift down (on a bike: E gets off, Q does nothing)
    - C camera (chase/far/cockpit/bumper), R reset to track (3 s cooldown)
    - T cycle assists (Full → Standard → Pro) and call SetAssists
    - G toggle gearbox (Auto/Manual; Full forces Auto)
    - F flight (Aero-Formula only, fire Flight)
    - X exit (fire ExitVehicle; on a bike E does the same)
    - getting back on a parked bike is its "Ride" prompt (E)
  - Gamepad:
    - RT/LT analog throttle/brake, left stick steer
    - X handbrake, RB/LB shift, Y camera (on a bike: Y gets off, and the Ride prompt's Y gets
      back on), right stick click (R3) camera on every vehicle
    - B (hold 0.6 s) exit, D-pad up flight, D-pad down reset
  - Touch: on-screen steer left/right (or tilt toggle), analog throttle/brake pedals,
    handbrake, shift ± in Manual, exit, camera. Bikes: PEDAL / BRAKE only and GET OFF for exit;
    tap the Ride prompt to get back on.
- **Hold.** When the model attribute `Hold` is true, pass `hold = true`; the engine can still rev.
- **Tyres.** Each frame pass the model attribute `TyreGrip` (1 when unset) to `Sim:setGripScale`.
  Between the PIT LIMIT and END LIMIT lines the limiter holds `PitLimit`. Reset is off on the grid
  and during a stop (`PitState == "Service"`: "Reset is off during a pit stop").
- **Camera (`DriveCamera`):** a spring chase cam (TweenService:SmoothDamp or a hand-rolled spring),
  FOV widening with speed, slight look-into-corner, a cockpit cam at the seat, and collision-aware
  pull-in. Restore the default camera on exit.
- **FX (`VehicleFX`):**
  - Animates ALL vehicles under workspace.Vehicles. The local car uses telemetry. Remote cars
    estimate spin from velocity and steer from yaw rate, with a cheap suspension raycast.
  - Engine audio with pitch by rpm, using two layered loops from `Config/Sounds` (EngineLow,
    EngineHigh), cross-faded by rpm, with a limiter stutter. Bikes get no engine sound but a soft
    freewheel/wind.
  - Tyre squeal by skid, skid marks (Trails at the contact patches), tyre smoke (ParticleEmitter
    `smoke_main.dds`, Emit by slip), sparks on hard landings, and backfire pops on upshifts for GP
    cars (subtle). On loose ground a bike's speed-based dust term is capped below the skid-rig
    threshold, so only a real slide marks the dirt.
  - The bike rider (`Shared/Vehicle/RiderRig`): every seated rider, local or remote, is posed in
    PreSimulation after the Animator (Motor6D or AnimationConstraint joints) in the bike body's
    lean frame, so the rider leans with the bike and pedals with the crank. R15 gets pelvis, torso,
    head and two-bone leg and arm IK; R6 a simpler pose. Remote riders are estimated from the
    chassis velocity.
- **Public API for B2:**
  ```lua
  DriveController.init()
  DriveController.active(): boolean
  DriveController.vehicle(): Model?
  DriveController.spec(): VehicleSpecs.Spec?
  DriveController.telemetry(): VehiclePhysics.Telemetry?  -- latest frame
  DriveController.Changed: RBXScriptSignal  -- fires (model?) on enter / exit
  DriveController.settings(): { assists: string, gearbox: string, camera: string }
  DriveController.reset()  -- same as R
  ```

## 8. HUD and race UI (B2)

- `State.luau`: client mirror of the replicated profile (Sync/Patch). Exposes `State.data`,
  `State.get(key)`, `State.Changed` (key), `State.ready()` (yields until the first Sync), and fires
  `Ready` once UI is built.
- **`DriveHud`:** a tachometer in the bottom-right corner while `DriveController.active()`.
  - 270° dial, ticks per 1000 rpm (labels ×1000), a red zone from `redlineRpm`, a smoothed needle,
    and a large gear numeral (R/N/1..8) in the centre.
  - Speed in km/h (`kmh`) below, an F1-style 15-LED rev-light strip above (green → red → blue,
    filled by `shiftLight`, flashing at the limiter), and throttle/brake bars.
  - TC/ABS/assist and A/M indicators, in a side panel that is off in a race car (the calm race
    screen below).
  - Bikes show CADENCE with a 0..140 scale, plus an "E  GET OFF" key hint (Y after gamepad input,
    hidden on touch). Hide it when on foot.
  - Use `Kit` fonts and colours; scale by `Kit.hudScale` (whole numbers: 1, or 2 from 2000 px
    tall), shrinking only for short windows and phones.
  - Tween in/out; no per-frame allocations.
- **`RaceHud`:**
  - **Registration banner** when RaceState = "Open": event name, countdown to `RaceAt` and a
    GO TO RACE button (GoToRace, then the car picker); entered players see their car and CHANGE CAR.
  - **Car picker:** one card per owned ground car, fastest first; a tap calls JoinRace(vehicleId)
    (also to switch); WITHDRAW calls LeaveRace. Closes when entries close.
  - **Next-race chip** (top-right) when Idle: "Next race 12:31".
  - **Start lights:** a small Carbon pill of 5 lamps (24 px, 176 × 40) at top centre, to entrants
    only while RaceState = "Lights" and lit is 0..5; it goes with the go (lit −1, all dark). Also
    light the world's `RaceLight` parts (Neon, red) for Index ≤ lit, and turn all off at −1.
  - **Timing tower** (top left, level with the lap panel, 272 × 162) during Racing/Finishing: five
    rows (`RaceCalm.towerRows`: the leader, then two ahead of you, you and one behind; near the
    front the first five): position, team colour bar, name, and gap.
  - **Lap panel** (top centre, 360 × 72): LAP x/y, current lap time, last lap delta and best lap,
    plus a purple flash on a race-fastest lap. Its sector strip is dropped in a race, so PitHud's
    TYRES gauge sits right under the timer.
  - **Results card** on RaceResult: position, time/gap, best lap, prize cash (count-up), fastest
    lap and record badges.
  - **Plot laps:** it also shows the plot-lap timing (Lap/Sector events) in the same lap panel
    when driving or running on the own plot.
- **`GhostCars`:**
  - Renders AI rivals during races. Read standings (RaceUpdate) and interpolate along
    `CircuitPath.get()` between updates using `SpeedProfile` speeds. Rivals are client-side
    anchored models, CollisionGroup "Ghost", spinning wheels and team-tinted bodies.
    A rival more than 1200 studs from the camera is taken out of the scene (model unparented,
    not posed, race state still running) and put back within 1100 studs.
  - Also renders the plot AI drivers (plot attributes AIDrivers/AIVehicle/AILapTime/AIEpoch/AITier)
    as ghost cars on their plot track using `SpeedProfile.build(TrackPath.get(origin, tier), vehicle)`
    scaled so the lap takes AILapTime. Only build these within 900 studs of the camera.
- **`PitHud`** (in a race, from the car's attributes): a compact TYRES gauge (180 × 28) under RaceHud's top stack
  (it measures the visible panels every frame), BOX BOX while `PitCall`, the bay arrow and the
  YOUR BAY edge pointer near the pit entry on the lap you are called in and on the lane, and
  PIT LANE / CREW BUSY / PIT STOP (progress) / GO GO GO (only when `PitServed`).
- **The calm race screen (`UI/RaceCalm`):** the racer (held by the race in Grid, Lights, Racing
  or Finishing, or seated in a race car without `RaceDone`) sees no name tags (GhostCars turns the
  AI rivals' off, makes no player-car tags and sets every other player's
  `DisplayDistanceType` to None on that client, restoring it after), no TopBar column (cash,
  2X BOOST, side menu), one toast at a time (Notify: Good/Gold held until the race lets go,
  `RaceNews`-tagged notifies dropped, `Race`-tagged, Bad and Info shown), no DriveHud side panel,
  the small lamp row and the five-row tower. A spectator, or a finisher let go at the leaderboards,
  keeps the tags and the menu.
- **`PitCrew`:** draws and animates every team's six mechanics on every client from
  `ReplicatedStorage.PitStops` (see §10), and hides the car's own wheels locally while they are
  off (an AI rival's ghost is found by its `GhostId`). **`GhostCars`** drives AI rivals down the
  pit lane (`PitLane.pose`) from the standings' `pit` and `v` fields, holds them in their box and
  lifts them on the jack.
- **`Main.client.luau`:** requires State, DriveController, DriveHud, RaceHud and GhostCars, calls
  `init()` on each in order, then fires `Ready`. Leave a clear hook for the later UI modules
  (shop, tablet, notifications; PitCrew and PitHud start last).

## 9. Leaderboards (D2)

- **OrderedDataStores:**
  - `LB_Seasons_v1`: rebirths.
  - `LB_Money_v1`: floor(lifetimeCash).
  - `LB_GPLap_v1`: `ms × 100 + vehicle.order`, ascending (smaller = faster).
- **Boards** are instances tagged `Leaderboard` with attribute `Stat` = "Seasons" | "Money" |
  "GPLap". Each has a SurfaceGui with `Title`, and `Row1..Row10` each containing TextLabels `Rank`,
  `Name`, `Value` (and optionally `Car`).
  - Plaza boards: MOST SEASONS / TOP EARNERS / FASTEST LAP.
  - Circuit board: LAP RECORD, which has `Car`.
  - Values are formatted: seasons as a number, money with `Format.cash`, laps with
    `Format.lapTime` + car name.
- **Writes:**
  - Each online player's Seasons/Money are written on change, debounced to ≥ 120 s per key.
  - GP laps are written when they improve.
  - Reads refresh every 60 s, staggered.
  - Names resolve via `Players:GetNameFromUserIdAsync`, cached.
  - All calls are in pcall with budget checks (`DataStoreService:GetRequestBudgetForRequestType`).
- **Fallback:** in Studio with no API access, or on errors, fill from in-server data.
- **API:**
  ```lua
  Leaderboards.init()
  Leaderboards.submitLap(player, seconds, vehicleId) -- GP circuit lap in a race
  Leaderboards.record(): { seconds: number, name: string, vehicle: string }? -- all-time best known
  ```

## 10. Races (D1: RaceService, SpeedProfile)

- **State machine** (workspace attributes): `RaceState` (`Races.States`), `RaceAt` (server time of
  lights out), `RaceEvent` (Event key), `RaceLaps`, `RaceId`, `RaceEntrants`, `RaceLit` (0..5,
  −1 = out).
  - Schedule: the first start is at `FIRST_DELAY`, then every `INTERVAL`, with a random Event
    weighted by `weight`.
- **GoToRace / JoinRace / LeaveRace** while Open (`ENTRY_LEAD` = 60 s before lights out, so
  `OPEN_SECONDS` = 43). GoToRace teleports the player on foot to the race lobby (`World.Lobby`,
  Lobby.teleport puts a plot car away first and streams the lobby in). JoinRace(vehicleId) takes an
  owned, non-flying car and can be called again to switch. The entrant list is player attribute
  `RaceEntered` = RaceId, with `RaceVehicle` = the picked car.
- **Grid** (state Grid):
  - Entrants exit any vehicle and get `VehicleService.spawnAt(p, picked car (fastestGround if it
    was lost since), CircuitPath.gridSlot(i), "Race")`
    with `Hold = true`. Every car draws a random grid box (`Races.gridSlots`).
  - AI rivals (`Races.aiFill`): a lone entrant races AI filling the grid to `AI_FILL_TO`; two or
    more entrants race each other with no AI (decided when the grid is drawn, so a field that
    drops to one before the lights races alone). An AI's car is drawn from
    the entrants' cars and their cash-ladder neighbours (`Races.aiVehicle`; a Robux car counts as
    the rung above the top, so only a Hypercar entrant's rivals drive Hypercars). AI names are fictional (Races.AI_NAMES, ≥ 16)
    with rival Teams.
- **Lights** (state Lights): RaceLights 1..5 every `LIGHT_INTERVAL`, a random hold, then −1, and
  `Hold = false` on every race car. A jump start (moved more than `JUMP_START_DISTANCE` before
  lights out) earns `JUMP_START_PENALTY`.
- **Tracking:**
  - 10 Hz on `CircuitPath.get()`. In-order progress means a cut invalidates the lap for timing
    (no fastest lap or record) but does not change position. The pit lane is part of the lap: a
    lap driven through it counts, its stop included.
  - Standings sort by distance. The gap is the time behind the leader at the same distance (record
    each car's time at every 50-stud checkpoint).
  - AI distance comes from `SpeedProfile.distanceAt(profile, t)` with a per-AI skill.
  - RaceUpdate is broadcast at 4 Hz to all clients (`Races.Standings`).
- **Finish:**
  - When the leader completes `laps`, the state is Finishing. Each other car finishes on its next
    line crossing.
  - At their own flag a player goes to the leaderboards (`sendToBoards`, owner 2026-12-03: "as soon
    as I finish race boot me back to the hub. Like where the leaderboards are"): the server streams
    in `Lobby.boardsCFrame()` (a spot within `Circuit.BoardsArrival.spread` of (76, 0) on the
    infield plaza, facing TOP EARNERS), removes the race car, moves the character there on foot and
    clears its velocity. They stay entered (`RaceEntered`) for the held finish moments and the
    results card, and the player attribute `RaceFinished` is set to the race's id: `Races.held` is
    then false, so the side menu, the shop, PADDOCK and getting a car out work again while the
    others finish (RaceHud drops their timing tower and FINISHED lap panel for the LIVE lap chip,
    so the side menu has the top-left corner back). Place, prize, stats and trophies are paid at the results as before.
    A driver still running when the race closes is sent there too.
  - After `FINISH_GRACE` (or `MAX_DURATION`), unfinished cars are classified by distance and marked
    not finished.
  - Results:
    - Prizes are paid with `PlayerData.incomeSeconds(p, seconds × event.prizeMult, floor × event.prizeMult)`.
    - Multipliers: PitWall pass × `Shop.PIT_WALL_PRIZE_MULT`; a RaceDay boost × 3 (consumes one
      `raceBoosts`). The fastest-lap bonus and the record bonus are added on top.
    - Stats: `data.race.*`.
    - RewardService.check. Celebrate "RaceWin" / "Podium". RaceResult goes to everyone.
- **Results** (state Results): after `RESULTS_SECONDS` (10), despawn race cars, clear `RaceEntered`
  and `RaceFinished`, and go back to Idle. Drivers at the leaderboards stay there (or wherever
  they have walked or driven since); only a driver still in a race car, on foot at the circuit, or
  classified and on foot away from their plot without having been sent to the boards goes home
  (`Plots.spawnCFrame`). QUIT RACE, retiring and a disqualification send the driver home at once.
- **Race laps** go to `Leaderboards.submitLap` when valid and update
  `data.race.gpBest/gpBestVehicle` (and clear `gpPriorSkill`, the pace a best on a retired layout
  showed, which the AI field reads until there is a best on this one; save version 6).
- **Disconnects:** an entrant who leaves is removed; their standing shows "DNF" until results.

### Tyres and pit stops (`Config/Tyres`, `Track/PitLane`, `Services/PitService`)
- **Wear.** Every race car's traction (100 % down to `Tyres.FLOOR` 50) wears at the 10 Hz tick:
  `Tyres.wear(distance, speed, curvature, bike)` = distance / 1000 × (`BASE_WEAR` 1.8 +
  `LOAD_WEAR` 13.7 × lateral g, capped at `LOAD_CAP` 5 g), × `BIKE_WEAR` 0 on a pedal bicycle
  (class Bicycle: no tyre attributes, so PitHud shows them no gauge and they never pit). The Grand
  Prix Motorbike (seat Bike, class Motorbike) wears, takes the car grip curve and pits like a
  single-seater, lifted `BIKE_LIFT` on its paddock stand.
  `Tyres.grip(traction, bike, vehicleId)` is 1 at 100, `GRIP_AT_KNEE` 0.9 at `KNEE` 75 and the
  floor at 50: `GRIP_FLOOR` 0.5, or `GRIP_FLOOR_BY_VEHICLE` (RacingKart 0.45, RentalKart 0.4)
  (bicycles 0.95 and 0.85). `syncTyres` writes `TyreWear` / `TyreGrip` (to 0.1 %) and `PitCall` =
  traction under `BOX_CALL` 75 in races of `AI_STOP_LAPS` 3+ laps, not on the final lap, not in
  Finishing and not while on the lane. The pit limit is `PIT_LIMIT` 62.5 studs/s (100 km/h)
  between `Circuit.Pit.limitIn` -300 and `limitOut` 290. Standings gain `tyre` (traction %), `pits`, `pit` (nil | "Lane" | "Wait" |
  "Service" | "Out") and `v` (studs/s).
- **Player stop.** On the lane (`CircuitPath.onPitLane`) PitState goes "Lane" and the team's crew
  come out (`PitService.ready`). In the box (`PitLane.inBox`, `BOX_SLACK` 2) under `STOP_SPEED`
  2 studs/s and seated, `PitService.begin` claims the crew ("Wait" if a team-mate holds it), then
  `Hold = true`, `PitAt`, PitState "Service" and `PitService.jack` (the server owns and anchors
  the car only while it is lifted, `JACK_LIFT` 0.45 / `BIKE_LIFT` 0.3, then hands it back).
  `STOP_TIME` 5 s later: traction 100, `PitServed = true`, "Out". Moving `LEAVE_DISTANCE` 3 or
  getting out: `PitServed = false`, "Out", "Pit stop abandoned: no new tyres". Leaving the lane
  clears PitState; one stop per visit. The timeline (`JACK_UP` 0.45-0.75, `WHEEL_OFF` 1.35,
  `WHEEL_ON` 2.55, `JACK_DOWN` 4.15-4.45, `SIGNAL` 4.55) drives the server jack and every
  client's crew.
- **AI rivals** (`planStops`): in races of `AI_STOP_LAPS` 3+ laps, every AI car except bikes
  stops once, at the end of the lap its traction falls under the call or at half distance,
  whichever is first (`AI_EARLY` 0.3 chance of a lap earlier), never on the last lap, team-mates
  on different laps. Its pit run brakes at `AI_BRAKE` 0.55 of its limit for the limit line and
  its box, waits up to 8 s for a busy crew (then leaves without tyres), and rejoins its profile.
  Its pace is `1 / Tyres.lapFactor(vehicle, grip)` (`Config/TyrePace`, generated by
  `tools/gen_tyres.luau`). No AI stop starts in Finishing.
- **PitService** publishes one Configuration per team under `ReplicatedStorage.PitStops`
  (`Bay`, `State` "Idle" | "Ready" | "Service", `Seq`, `At`, `Time`, `Car`, `Vehicle`, `Owner`,
  `Ghost`); a bay serves one car at a time. API: `ready`, `unready`, `begin`, `done`, `busy`,
  `holder`, `jack`, `cancelJack`, `reset` (race end). `PitLane` gives each team's `Bay` (box
  CFrame, edges, lap distance, garage), the lane `window()` (entry, limit lines, exit), `inBox`,
  `inLimit` and lane poses by lap distance.
- **Studio:** `ServerStorage.DevHook:Invoke("race", eventKey, seconds)` brings the next race
  forward (lights at least `ENTRY_LEAD` + 2 = 62 s out, Idle only); `Invoke("wear", pct)` sets
  the first player's tyre wear.

### SpeedProfile (`src/shared/Track/SpeedProfile.luau`)
```lua
SpeedProfile.build(path: TrackPath.Path, vehicleId: string, skill: number?): Profile
	-- forward/backward pass over curvature using VehicleSpecs.envelope; cached per path+vehicle+skill.
	-- skill < 1 (2026-12-03): the ideal lap / this lap; the time is lost mostly in the corners and
	-- braking (straights near top speed), the shape solved so the lap is exactly ideal / skill.
	-- A bend's speed is the lowest of the tyres' limit, the bike rider's steering-lock reach and the
	-- speed the drive can hold against the bend's tyre drag (VehicleSpecs.bendDrag); the forward
	-- pass runs twice round the lap; a dirt (Ground) track adds its rolling drag
export type Profile = { speeds: { number }, times: { number }, lapTime: number, length: number }
SpeedProfile.distanceAt(profile: Profile, t: number): number -- studs since the line, wraps laps
SpeedProfile.speedAt(profile: Profile, distance: number): number
SpeedProfile.timeAt(profile: Profile, distance: number): number
```
**AIDrivers (plot)** use `SpeedProfile.build(TrackPath.get(plot.origin, tier), vehicle).lapTime ×
Economy.AI_LAP_SLOWDOWN` as `AILapTime`. The payout per lap is unchanged.

## 11. Main server init order (D2)
```
Net.init()  Physics.init()
WorldHub.build(); WorldHub.lighting(); WorldHub.sea()   -- WorldHub.build also builds the circuit
Plots.init(workspace.Content (create if missing))
PlotBuild.init()  Purchases.init()  Laps.init()  RewardService.init()
VehicleService.init()  AIDrivers.init()  Leaderboards.init()  RaceService.init()
Monetization.init()
PlayerData.init()   -- last, so every Loaded listener is connected
```

## 12. Monetization (D2)

- **Passes:** `MarketplaceService:UserOwnsGamePassAsync` for ids ≠ 0, in pcall, on load.
  PromptGamePassPurchaseFinished → `PlayerData.setPass`.
- **Studio dev override:** if `RunService:IsStudio()` and `workspace:GetAttribute("DevAllPasses")`,
  every pass is owned.
- **ProcessReceipt:**
  - Idempotent via `data.receipts[PurchaseId]`, then force-save with `SaveStore.save`.
  - IncomeMinutes → cash (`incomeSeconds(amount × 60, 500)`).
  - Boost → `addBoost`.
  - RaceBoost → `raceBoosts += 1`.
  - SeasonFee → `Purchases.newSeason(p, true)` if the plot is complete, else `seasonCredit += 1`.
  - StreakSave → `RewardService.saveStreak`.
  - Return NotProcessedYet if the player's data isn't loaded.

## 13. Quality bar (all builders)

- `--!strict` and typed exports. selene clean (`selene <files>` in the repo root, which uses
  `selene.toml`).
- No per-frame Instance creation on hot paths and no per-frame table churn in physics.
- Every remote handler validates types and rate-limits.
- No real team, brand or sponsor names. Text must not look like garbled fake text.
- Everything visible must look clean from every angle (art rule above).
