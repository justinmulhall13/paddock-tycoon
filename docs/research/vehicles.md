# Roblox vehicle and racing tech research (as of 2026-11-14)

## 1. Platform changes from 2025-2026 that affect this game

- **Server Authority shipped on 2026-07-09. It is opt-in.** It is turned on with `Workspace.AuthorityMode = Server`, which also forces five settings on: `NextGenerationReplication`, `PlayerScriptsUseInputActionSystem`, `SignalBehavior = Deferred`, `StreamingEnabled` and `UseFixedSimulation`.
  - How it works: the server owns the cars. The client predicts ahead and rolls back when it is wrong. The simulation code has to live in `RunService:BindToSimulation()` inside a ModuleScript that both client and server require.
  - Rules inside a simulation callback:
    - All simulation input must come through the Input Action System, not `UserInputService.InputBegan`.
    - Only properties marked "Simulation Access" can be used.
    - `Destroy()` cannot be called.
  - Limits: attributes replicate only for the first 64 per instance, with names and string values of 50 characters or fewer. `BindToSimulation` runs at 30 Hz by default and 60 Hz at most (`Enum.StepFrequency`).
  - Known issues: some BodyMovers and constraints drift, and mobile and console client updates lag desktop. Roblox publishes a **Racing Server Authority Template** and a Soccer template as examples.
- **Physics replication changed.** `Workspace.ImprovedPhysicsReplication` rolled out globally on 2026-06-15. It makes the final resting state of parts eventually consistent. Nothing needs doing; the `Disabled` opt-out is temporary.
- **RunService events were renamed.** `PreSimulation` replaces `Stepped` and `PreRender` replaces `RenderStepped`. `PostSimulation` and `Heartbeat` remain.
- **Fixed physics stepping is recommended for racing.** The adaptive-timestepping docs name racing games as a case for `Workspace.PhysicsSteppingMethod = Fixed` (240 Hz). This property can only be set in Studio, not from a script.
- **New APIs worth using:**
  - `BasePart:BindToCollisionSummaries(cb)`: per-frame contact data (Point, Normal, RelativeVelocity, Area). It only runs on the part's network owner, which is the driver. Useful for crash shake and sparks.
  - `TweenService:SmoothDamp(current, target, velocity, smoothTime, maxSpeed, dt)`: a critically damped spring for numbers, Vector2, Vector3 and CFrame. Good for camera smoothing.
  - `workspace:Spherecast(pos, radius, dir, params)`: smoother wheel contact than a single ray. It misses parts the sphere starts inside.
  - The **Input Action System** (`InputContext`, `InputAction`, `InputBinding`): cross-platform bindings. A context with `Priority = 2000` and `Sink = true` blocks the default PlayerScripts inputs, so Space no longer unseats the driver.
  - Audio objects (`AudioPlayer`, `AudioEmitter`, `Wire`).

## 2. Driving physics

### Options compared

| Approach | Feel at F1 speed (200–300 studs/s) | Problems found |
|---|---|---|
| VehicleSeat with Hinge/Cylindrical wheels and SpringConstraints. Roblox's Jan-2024 Racing template "dune buggy" works this way. | Fine at low speed, poor at high speed. | Hinge motors separate from their wheels at high speed (reported Jan 2025, still open Aug 2025). Side-to-side wobble around 200 studs/s; one thread fixed it by setting wheel `FrictionWeight` to 100. Mass-ratio and axle-scale problems. `MotorMaxAcceleration` defaults to inf (set it to 5–50). Wheel density 1.5–2 and friction 1–2 are suggested. Wheels catch on the seams between generated track parts. The template car was flung by the aerodynamics beta. |
| A-Chassis | Fine for road cars | Large and hard to customise; still in use in 2025 (v1.7.1). It is a Toolbox/community asset, so it is excluded by our rules. |
| **Custom raycast/spherecast chassis** (as in Jailbreak-style games; Sep–Nov 2025 tutorial) | Best for arcade handling. Wheels never physically touch the track, so seams don't matter. Grip, top speed and drift are all scripted. | Script forces update at frame rate while physics runs at 240 Hz, so the car bounces when the client drops below about 30 FPS. Fix: limit the time step and the forces, and use a damping ratio near 0.4 rather than 0.8 (see the code). |
| Server Authority with `BindToSimulation` | Exploit-proof | Much more complex (InputActions only, attribute limits, required streaming, mispredictions). The main benefit, stopping competitive cheating, matters little in a PVE game. |

**Choice: custom spherecast chassis, run on the driving client, which owns the car's physics.** The server spawns the car, assigns ownership and checks its behaviour.

### Car assembly

- **Hull:** one flat box, CanCollide on, CollisionGroup "Car". Give it explicit `CustomPhysicalProperties` (density about 0.7, friction 0) and `RootPriority = 127` so it is always the assembly root.
- **Visual parts:** all `Massless = true`, `CanCollide`/`CanTouch`/`CanQuery = false`, welded to the hull.
- **Wheels:** visual only, attached by Motor6D. Each client animates spin and steer through `Motor6D.Transform`, which is local and does not replicate.
- **Per corner:** an Attachment for the strut origin, placed near the centre-of-mass height so the car doesn't roll too much or flip. Each has a VectorForce with `RelativeTo = World` and `ApplyAtCenterOfMass = false`.
- **Centre:** one VectorForce for drag, downforce and extra gravity in the air. An AlignOrientation with `AlignType = PrimaryAxisParallel` and low `MaxTorque` acts as an anti-flip helper without fighting yaw.
- **Mass:** read `root.AssemblyMass` and `AssemblyCenterOfMass` every frame, because the seated character adds mass.

### Core simulation (client, `RunService.PreSimulation`)

```lua
local MAXF = 4 -- max suspension force, in multiples of corner weight
RunService.PreSimulation:Connect(function(dtSim)
	local dt = math.min(dtSim, 1/20)                  -- limit lag spikes
	local M = hull.AssemblyMass; local mC = M / 4
	local w = 2 * math.pi * spec.freqHz               -- 2.0–3.0 Hz
	local k = mC * w * w
	local c = math.min(2 * spec.zeta * math.sqrt(k * mC), 0.5 * mC / dt) -- zeta ~0.4; damping capped for low FPS
	local cf, v = hull.CFrame, hull.AssemblyLinearVelocity
	local up, com = cf.UpVector, hull.AssemblyCenterOfMass
	local vF = v:Dot(cf.LookVector)
	local frac = math.clamp(math.abs(vF) / spec.vmax, 0, 1)
	local steer = input.steer * (spec.steerLow + (spec.steerHigh - spec.steerLow) * frac) -- 28° down to 6°
	local Fe = M * spec.accel                         -- accel ~40–90 studs/s^2
	local kd = Fe / (spec.vmax * spec.vmax) * (drsOpen and 0.85 or 1)
	local driveEach = input.throttle * Fe * (boosting and 1.35 or 1) / 2
	local grounded = 0
	for _, wh in wheels do
		local o = wh.att.WorldPosition
		local hit = workspace:Spherecast(o, spec.wheelR, -up * spec.rest, rayParams)
		local F = Vector3.zero
		if hit then
			grounded += 1
			local pv = v + hull.AssemblyAngularVelocity:Cross(o - com)
			local Fs = math.clamp(k * (spec.rest - hit.Distance) - c * pv:Dot(up), 0, mC * workspace.Gravity * MAXF)
			local wcf = wh.front and cf * CFrame.Angles(0, -steer, 0) or cf -- steer > 0 turns right
			local grip = spec.mu * (Fs + spec.dfGrip * vF * vF)             -- "virtual" downforce grip
			local vLat = pv:Dot(wcf.RightVector)
			local Flat = math.clamp(-vLat * mC / math.max(spec.latTau, dt), -grip, grip) -- latTau ~0.05–0.08 s
			local Flong = wh.front and 0 or driveEach
			if input.brake > 0 then
				Flong -= math.sign(vF) * math.min(spec.brakeF * input.brake, math.abs(vF) * mC / dt)
			end
			F = up * Fs + wcf.RightVector * Flat + wcf.LookVector * Flong
			wh.contact, wh.slip = hit.Position, math.abs(vLat)
		end
		wh.force.Force = F
	end
	aeroForce.Force = -cf.LookVector * kd * vF * math.abs(vF) - up * spec.realDownforce * vF * vF
		- (grounded == 0 and Vector3.yAxis * M * 60 or Vector3.zero) -- heavier when airborne
end)
```

- `rayParams`: `FilterType = Exclude` with the car model, `RespectCanCollide = true`, and `CollisionGroup = "Car"`, so rays only hit what cars collide with.
- Top speed comes from the quadratic drag (drag balances engine force at vmax). DRS lowers drag by 15%, about +8% top speed.
- Example values: corner mass 30 RMU at 2 Hz gives k ≈ 4,700 and c ≈ 300. The Nov-2025 tutorial used 2500/250 with rest length 2 and wheel radius 1.5.

### Units and speeds
- 1 stud = 0.28 m, so km/h = studs/s × 1.008, roughly 1:1. mph = studs/s × 0.626.
- Default gravity is 196.2 studs/s².
- Suggested top speeds in studs/s: kart 60, junior formula 110, F3 160, F2 200, F1 260. Adding about 20% to the displayed speed is a fair way to boost the sense of speed.

### Network ownership and server checks
- **Spawn order:** spawn anchored, then `seat:Sit(humanoid)`, then unanchor, then `hull:SetNetworkOwner(player)`. A raycast car with no controller running drops onto its belly, so it stays anchored while parked.
- **Server check loop** (about every 0.1 s per active car):
  - The plot-local position stays inside the plot bounding box.
  - Distance moved divided by time stays at or below about 1.35 × (vmax with boost).
  - `hull:GetNetworkOwner() == player`.
  - `seat.Occupant` is the owner's humanoid.
- **Corrective reset:** `SetNetworkOwner(nil)`, zero both velocities, `PivotTo(lastValidCF)`, then after `task.delay(0.2)` give ownership back.
- Ownership docs warn that the owning client can fake `Touched` events. Never pay out from car-side Touched events.
- Under client ownership there is a high-player-count rubber-banding report for observers. It is tolerable in PVE because only observers see it.

## 3. Keeping cars on the player's own track (layered)

1. **Physical barriers.** Tyre walls, armco and hay bales scaled by track tier, plus invisible "CarBarrier" walls and a ceiling around each plot's driveable volume.
   ```lua
   for _, g in {"Car", "CarBarrier", "Character"} do PhysicsService:RegisterCollisionGroup(g) end
   PhysicsService:CollisionGroupSetCollidable("Car", "Character", false) -- cars never fling people
   PhysicsService:CollisionGroupSetCollidable("Car", "Car", false)
   for _, g in {"Default", "Character", "CarBarrier"} do PhysicsService:CollisionGroupSetCollidable("CarBarrier", g, false) end
   -- CarBarrier now collides only with Car
   ```
   - Assign groups with `part.CollisionGroup = "Car"`. `SetPartCollisionGroup`, `CreateCollisionGroup` and `CollisionGroupId` are deprecated.
   - There is a 32-group limit. Register groups once at server start, before generating geometry, because registration cost grows with the number of parts.
2. **Distance from the centerline.** The track is generated from a centerline polyline (plot-local points with cumulative distance `s[i]`) and a half-width. Each frame, search for the nearest segment within ±8 segments of the last one. If the distance exceeds half-width plus run-off for more than 1.5 s (client) or 2.5 s (server), reset to the nearest centerline point facing the track direction.
3. **Track-limits flavour.** Tag surfaces as TrackSurface or Runoff. If all four wheel hits are on Runoff, the client shows a warning and the lap is marked invalid ("lap deleted — track limits").
4. **Lifecycle:** leaving the seat despawns the car; the plot bounding-box check catches anything else.

## 4. Lap timing (on foot and in cars)

- **Don't use Touched.** It misses gates at speed and the owner can fake it.
- Use a gate-plane crossing test between consecutive position samples. It never misses and gives sub-frame timing:
```lua
-- gate = {p = centre, n = forward unit normal, r = right unit, halfW, halfH}
local function crossTime(g, p0, p1, t0, t1)
	local d0, d1 = (p0 - g.p):Dot(g.n), (p1 - g.p):Dot(g.n)
	if not (d0 < 0 and d1 >= 0) then return nil end
	local a = d0 / (d0 - d1)
	local rel = p0:Lerp(p1, a) - g.p
	if math.abs(rel:Dot(g.r)) > g.halfW or math.abs(rel:Dot(Vector3.yAxis)) > g.halfH then return nil end
	return t0 + (t1 - t0) * a
end
```
- **Shared code.** Put the gate maths and centerline maths in one shared module used by both sides:
  - **Client:** instant sector and lap HUD.
  - **Server:** sample the HumanoidRootPart or hull position on Heartbeat (one per plot), check gates in order (S1, S2, S3, finish) and pay rewards.
- **Anti-cut checks:**
  - Gates must be crossed in order.
  - Progress along the centerline must not jump forward by more than N segments. This catches infield shortcuts and also covers the flying car.
  - Lap time must be at least `trackLength / (maxSpeed × 1.15)`.
  - Speed between samples must be plausible.
- **On foot:** the server sets `Humanoid.WalkSpeed` from upgrades; the starting value is 16. Validate with the same minimum-lap-time formula using WalkSpeed, since an exploiter can raise WalkSpeed locally. The character must be on the ground and not seated.
- A starter loop of about 160 studs takes about 10 s per lap on foot.
- Store best laps and sector bests per car tier in the player's data.
- **Pickups:** use a server-side distance check (for example within 8 studs of the HumanoidRootPart). Don't trust client Touched.

## 5. Flying F1 car (game pass)

- **Ownership:** check `MarketplaceService:UserOwnsGamePassAsync` on the server, inside a pcall. It is cached and refreshes on `PromptGamePassPurchaseFinished`. Only the server spawns the Aero car.
- **Setup:** same hull, plus constraints that stay disabled until flight starts:
```lua
local lv = Instance.new("LinearVelocity")
lv.Attachment0 = hull.FlightAtt; lv.RelativeTo = Enum.ActuatorRelativeTo.World
lv.VelocityConstraintMode = Enum.VelocityConstraintMode.Vector
lv.ForceLimitMode = Enum.ForceLimitMode.Magnitude
lv.MaxForce = hull.AssemblyMass * workspace.Gravity * 4; lv.Enabled = false; lv.Parent = hull
local ao = Instance.new("AlignOrientation")
ao.Attachment0 = hull.FlightAtt; ao.Mode = Enum.OrientationAlignmentMode.OneAttachment
ao.Responsiveness = 25; ao.MaxTorque = 1e7; ao.MaxAngularVelocity = 8; ao.Enabled = false; ao.Parent = hull
-- client each frame while flying (suspension forces zeroed):
yaw -= input.steer * yawRate * dt
local target = CFrame.fromEulerAnglesYXZ(0, yaw, 0).LookVector * input.throttle * flySpeed + Vector3.yAxis * input.lift * climbSpeed
flyVel = flyVel:Lerp(softBounds(target, hull.Position), 1 - math.exp(-2.5 * dt)) -- inertia
lv.VectorVelocity = flyVel
ao.CFrame = CFrame.fromEulerAnglesYXZ(-input.lift * 0.25, yaw, -input.steer * math.rad(25)) -- pitch, yaw, bank
```
- **Bounds:** the CarBarrier box and ceiling contain it physically. `softBounds` turns velocity along the wall when near an edge. The server keeps the bounding-box and speed checks.
- **Lift controls:** a Direction1D action "Lift".
  - Keyboard E/Q, or Space/LeftShift if the DriveContext sinks Space.
  - Gamepad R1/L1 (turn off the Backpack CoreGui so those buttons aren't used for tools).
  - Touch: Up and Down UIButtons.
- **Avoid:** BodyVelocity and BodyGyro (deprecated) and `Workspace.FluidForces` (it flung the template car).

## 6. Camera, HUD, controls

**Chase camera (client):**
```lua
cam.CameraType = Enum.CameraType.Scriptable
RunService:BindToRenderStep("F1Cam", Enum.RenderPriority.Camera.Value + 1, function(dt)
	local cf = hull.CFrame; local frac = math.clamp(hull.AssemblyLinearVelocity.Magnitude / spec.vmax, 0, 1)
	local fl = (cf.LookVector * Vector3.new(1, 0, 1)).Unit
	camPos, camVel = TweenService:SmoothDamp(camPos, cf.Position - fl * (12 + 4 * frac) + Vector3.yAxis * (4 - frac), camVel, 0.08, math.huge, dt)
	t += dt; local amp = 0.04 * frac * frac + impact; impact *= math.exp(-6 * dt)
	local shake = Vector3.new(math.noise(t * 25, 1.7), math.noise(3.1, t * 25), 0) * amp
	cam.CFrame = CFrame.lookAt(camPos + shake, cf.Position + fl * 8 + Vector3.yAxis * 1.5)
	cam.FieldOfView += ((70 + 22 * frac + (boosting and 6 or 0)) - cam.FieldOfView) * (1 - math.exp(-5 * dt))
end)
hull:BindToCollisionSummaries(function(s) for _, c in s do
	local hs = math.abs(c.RelativeVelocity:Dot(c.Normal)); if hs > 20 then impact = math.max(impact, math.min(hs / 200, 0.6)) end
end end)
```
- On exit: unbind, set `CameraType = Custom` and `CameraSubject = humanoid`.
- Add a cockpit or T-cam toggle.
- F1 cockpit: hide the driver's body while seated (it can't be animated without an uploaded asset) and show a helmet built from parts.

**HUD (ScreenGui, updated in `PreRender`):** speed in km/h (`vF × 1.008`, optionally scaled up), a simulated 8-speed gear and RPM bar, lap and sector times with deltas, best lap, a DRS/ERS meter, and a minimap drawn from the centerline as rotated Frames. The server-confirmed lap time replaces the client estimate when it arrives.

**Input (Input Action System; set `PlayerScriptsUseInputActionSystem = Enabled`):**
- Create a `DriveContext` from code under the LocalPlayer's PlayerGui (it can't be authored in Studio with Rojo). Set `Priority = 2000` and `Sink = true`, and enable it only while driving.
- Bindings:
  - **Throttle** (Direction1D): binding A has `Up = W` and `Down = S`; binding B has `KeyCode = ButtonR2` (analog 0..1); binding C has `Down = ButtonL2`.
  - **Steer** (Direction2D): `Left = A`, `Right = D`, `KeyCode = Thumbstick1`; read `.X`.
  - **Bool actions:** Boost/DRS (LeftShift, ButtonX, UI button), Exit (F, ButtonB, UI button), Camera (C, ButtonY).
- Poll analog inputs with `GetState()` every frame. The docs note that `StateChanged` fires only once while an analog input is held still.
- **Mobile:**
  - Hide the default controls while driving with `GuiService.TouchControlsEnabled = false`.
  - The docs only document UIButton bindings for Bool actions, so use Bool actions for the right-side GAS and BRAKE pedals.
  - For steering on the left side, use a drag zone read from UserInputService touch events (`steer = clamp(dx / 80px, -1, 1)`), with optional tilt steering. Analog touch steering isn't covered by InputActions.
  - Forum threads confirm the default thumbstick-to-VehicleSeat setup feels poor; that is why we use custom pedals.

## 7. Audio and effects

- **Engine sound:** two looping `AudioPlayer`s (low and high) per car, each wired with a `Wire` to an `AudioEmitter` on the hull. `Sound`, `SoundGroup` and `SoundEffect` are now "discouraged" in favour of audio objects.
  - Simulated gearbox: `gear = min(8, floor(frac × 8) + 1)`, `rpm = 0.35 + 0.65 × ((frac × 8) % 1)`.
  - `PlaybackSpeed` (range 0–20) = 0.7 + 1.2 × rpm.
  - Crossfade the two loops' volumes by rpm, scale volume with throttle, and dip the rpm briefly on shifts.
  - Code can't synthesise audio. The loops must be audio assets we upload or Roblox-licensed SFX from the Creator Store.
- **Tyre smoke:** a ParticleEmitter on a rear-wheel attachment with `Rate = 0`. Call `:Emit(n)` with n proportional to slip. `VelocityInheritance = 0` plus Drag makes it shed behind the car. The engine texture `rbxasset://textures/particles/smoke_main.dds` (not yet checked in Studio) avoids needing an asset.
- **Skid marks:** a Trail per rear wheel. Two attachments sit across the tyre width at the contact point, about 0.05 studs above it, so the trail lies flat. Settings: `FaceCamera = false`, `Lifetime` 4–6, dark colour, transparency fading to 1.
  - Enable only while grounded and slipping (lateral slip over about 12 studs/s, or hard braking above 40), or the trail draws in the air.
  - Run a cheap visual-only version for other players' nearby cars on each client, using replicated velocity and two raycasts.
- **Boost/DRS:**
  - DRS zones are ranges of centerline distance `s`; DRS closes on braking.
  - ERS battery charges under braking and drains for ×1.35 engine force, shown with flame particles and wider FOV.
  - The server speed check allows for the boosted top speed.

## 8. Spawning and despawning

- **CarFactory:** builds each tier's model from code once at server start into ServerStorage, then clones per spawn.
- **Spawn validation:** player owns the plot and the car, isn't already driving, 2 s cooldown.
- **Spawn steps:**
  1. Set `OwnerUserId` attribute, set CollisionGroups.
  2. Set `ModelStreamingMode = PersistentPerPlayer` and `car:AddPersistentPlayer(player)` (if streaming is on), anchored.
  3. `PivotTo(spawnPad)`, parent to `plot.ActiveCars`.
  4. `seat:Sit(hum)`, unanchor, `SetNetworkOwner`.
- **Seat:** use a plain Seat with `CanTouch = false`, so only the server's `Sit()` seats anyone and no stranger can hop in. Enter through a ProximityPrompt in the garage.
- **Despawn when:** the seat's Occupant changes to nil (after a 1 s grace), the player dies or leaves, the plot is unclaimed, the player swaps cars, or a hard violation happens.
- **Despawn steps:** teleport the character to the garage exit, then destroy the car and clean up connections with a Trove or Maid.
- **Streaming:** if on, make the owner's own track PersistentPerPlayer so the client's raycasts always have geometry.

## 9. Deprecated or superseded APIs to avoid

- **Body movers → constraints:** BodyVelocity → LinearVelocity, BodyGyro → AlignOrientation, BodyPosition → AlignPosition, BodyForce/BodyThrust → VectorForce, BodyAngularVelocity → AngularVelocity, RocketPropulsion → LineForce + AlignOrientation.
- **Part properties:** `BasePart.Velocity`/`RotVelocity` → `AssemblyLinearVelocity`/`AssemblyAngularVelocity`.
- **RunService:** `Stepped` → `PreSimulation`, `RenderStepped` → `PreRender`.
- **Collision groups:** `PhysicsService:CreateCollisionGroup`/`SetPartCollisionGroup`/`GetCollisionGroupId` and `BasePart.CollisionGroupId` → `RegisterCollisionGroup` plus the `BasePart.CollisionGroup` string.
- **Queries:** Region3/FindPartsInRegion3 and FindPartOnRay → `GetPartBoundsInBox`/`GetPartsInPart` and `workspace:Raycast`/`Spherecast` with `RaycastFilterType.Exclude`/`Include`.
- **Audio:** Sound, SoundGroup, SoundEffect are discouraged → AudioPlayer, AudioEmitter, Wire.
- **Vehicle input:** the engine `VehicleController` class is deprecated. Use VehicleSeat `ThrottleFloat`/`SteerFloat` rather than the integer `Throttle`/`Steer`; we bypass VehicleSeat entirely.
- **Server Authority only:** Camera InputAction replication is removed → `Player:GetCameraState()`.

## 10. Recommended implementation for our game

1. **Workspace settings:**
   - `PhysicsSteppingMethod = Fixed`, `PlayerScriptsUseInputActionSystem = Enabled`, `SignalBehavior = Deferred`, `FluidForces = Default` (off), `AuthorityMode` left at its default (not Server) for v1.
   - Turn `StreamingEnabled` on for mobile memory, using PersistentPerPlayer for the owner's track and car.
   - Non-scriptable properties (StreamingEnabled, PhysicsSteppingMethod, FluidForces) must be set once in Studio or baked by `rojo build`; `rojo serve` can't set them.
2. **Vehicles:** a custom spherecast chassis simulated on the owner client in `PreSimulation`, applied through VectorForces.
   - Grip limited by friction, quadratic-drag top speed, speed-sensitive steering, virtual downforce grip.
   - Low-FPS guards: damping capped at 0.5·m/dt, dt capped at 1/20, suspension force at most 4× corner weight, damping ratio about 0.4.
   - Write `VehicleSim` as a pure function `(state, input, spec, dt) -> forces` in ReplicatedStorage so a later move to Server Authority and `BindToSimulation` is possible.
3. **Tiers in a `CarSpecs` table:** Kart → Junior Formula → F3 → F2 → F1 → Aero F1 (game pass), with vmax 60/110/160/200/260 and Aero flying at about 120.
4. **Containment:** physical barriers plus CarBarrier invisible walls and ceiling (collide only with Car), a centerline distance reset on client and server, a plot bounding-box check, and despawn when the driver gets out.
5. **Laps:** the shared `TrackGeometry` and `LapTimer` modules do gate-plane crossing, in-order sectors, centerline progress anti-cut and track limits. The server is the only authority for lap times and cash. Minimum lap time is checked against car vmax or WalkSpeed. Timing uses interpolated crossings for millisecond accuracy.
6. **Server checks** at about 10 Hz per active car: bounding box, speed, network owner, occupant. Correct with the ownership-reset routine. Never pay out from Touched.
7. **Client feel:** SmoothDamp chase camera, speed-based FOV, noise shake plus collision-summary impacts, InputAction DriveContext with custom mobile pedals, AudioPlayer engine loops pitched by simulated RPM, Trail skids and emitted smoke, DRS and ERS boost.
8. **Module layout:**
   - `Shared/Vehicle/{CarSpecs, VehicleSim, TrackGeometry, LapTimer}`
   - `Server/{CarService, LapService, CarFactory}`
   - `Client/{DriveController, ChaseCamera, DriveHUD, CarAudio, CarFX, MobileDriveControls}`

## Questions for the user (vehicle side)

- Should the flying car earn lap cash (it still has to follow the track to pass the anti-cut check), or is it free flight within the plot only?
- Arcade handling, which is assumed, or something closer to a sim?
- Should AFK or macro on-foot lap farming be allowed, as many simulators do?
- Mobile steering: drag zone, tilt, or left/right buttons as the default?
- Stay with client physics ownership for v1, as recommended, or opt into Server Authority now?

## Sources
- Server Authority full release (2026-07-09): https://devforum.roblox.com/t/full-release-ship-fair-and-competitive-games-with-server-authority/4727993
- Server authority docs: https://create.roblox.com/docs/projects/server-authority
- Server authority techniques: https://create.roblox.com/docs/projects/server-authority/techniques
- Racing Server Authority Template: https://www.roblox.com/games/134686834388911/Racing-Server-Authority-Template
- Server Authority tech deep dive: https://devforum.roblox.com/t/server-authority-tech-deep-dive-engineering-insights/4624565
- Improved physics replication: https://devforum.roblox.com/t/upcoming-improvements-to-physics-replication/4675512
- Physics replication rollout notice: https://devforum.roblox.com/t/heads-up-upcoming-rollout-of-improved-physics-replication/4618365
- Adaptive timestepping (Fixed recommended for racing): https://create.roblox.com/docs/physics/adaptive-timestepping
- RunService (PreSimulation, BindToSimulation): https://create.roblox.com/docs/reference/engine/classes/RunService
- StepFrequency enum: https://create.roblox.com/docs/reference/engine/enums/StepFrequency
- Workspace properties: https://create.roblox.com/docs/reference/engine/classes/Workspace
- Network ownership: https://create.roblox.com/docs/physics/network-ownership
- Mover constraints: https://create.roblox.com/docs/physics/mover-constraints
- LinearVelocity: https://create.roblox.com/docs/reference/engine/classes/LinearVelocity
- AlignOrientation: https://create.roblox.com/docs/reference/engine/classes/AlignOrientation
- Collisions, collision groups, collision summaries: https://create.roblox.com/docs/workspace/collisions
- PhysicsService deprecations: https://create.roblox.com/docs/reference/engine/classes/PhysicsService
- WorldRoot (Spherecast, GetPartBoundsInBox): https://create.roblox.com/docs/reference/engine/classes/WorldRoot
- Input Action System: https://create.roblox.com/docs/input/input-action-system
- VehicleSeat: https://create.roblox.com/docs/reference/engine/classes/VehicleSeat
- Seat: https://create.roblox.com/docs/reference/engine/classes/Seat
- Model streaming modes: https://create.roblox.com/docs/reference/engine/enums/ModelStreamingMode
- TweenService (SmoothDamp): https://create.roblox.com/docs/reference/engine/classes/TweenService
- Audio objects: https://create.roblox.com/docs/audio/objects
- AudioPlayer: https://create.roblox.com/docs/reference/engine/classes/AudioPlayer
- Trails: https://create.roblox.com/docs/effects/trails
- ParticleEmitter: https://create.roblox.com/docs/reference/engine/classes/ParticleEmitter
- GuiService: https://create.roblox.com/docs/reference/engine/classes/GuiService
- MarketplaceService: https://create.roblox.com/docs/reference/engine/classes/MarketplaceService
- Roblox units: https://create.roblox.com/docs/physics/units
- In Depth Scripted Car Physics (2025 tutorial): https://devforum.roblox.com/t/in-depth-scripted-car-physics/3915628
- VectorForce suspension unstable at low FPS: https://devforum.roblox.com/t/vectorforce-suspension-unstable/3150586
- Editable, stable raycast suspension thread: https://devforum.roblox.com/t/trying-to-create-ray-cast-suspension-editable-open-stable-and-optimized/3494597
- Raycast suspension wheel module: https://devforum.roblox.com/t/raycast-suspension-wheel-module-an-alternative-to-standard-physics-based-wheels/2170837
- HingeConstraint unstable at speed: https://devforum.roblox.com/t/hingeconstraint-becomes-unstable-after-a-certain-speed-cant-figure-out-why/3414130
- Wobble at high speed (FrictionWeight fix): https://devforum.roblox.com/t/car-keeps-turning-by-itself-wobbling-at-high-speed-vehicleseat-constraints-system/3919692
- Constraint vehicle mechanics guide: https://devforum.roblox.com/t/how-to-implement-vehicle-mechanics-using-constraints/3575431
- Axle scaling and steering: https://devforum.roblox.com/t/why-your-vehicles-steering-might-be-failing-on-larger-builds/3842408
- Studio Racing template (2024): https://devforum.roblox.com/t/new-studio-racing-template/2805745
- A-Chassis alternatives: https://devforum.roblox.com/t/car-chassis-better-than-a-chassis/2177621
- Mobile VehicleSeat buttons: https://devforum.roblox.com/t/mobile-buttons-for-vehicleseat/1791563
- Stop thumbstick controlling VehicleSeat: https://devforum.roblox.com/t/how-to-stop-thumbstick-from-controlling-vehicleseat/3028100
- L2/R2 affecting VehicleSeats: https://devforum.roblox.com/t/how-do-you-stop-buttonl2-and-buttonr2-from-affecting-vehicleseats/3265886
- Touched misses fast parts: https://devforum.roblox.com/t/part-going-too-fast-for-touched-event-to-fire/1916773
- Hit detection for fast objects: https://devforum.roblox.com/t/hit-detection-for-fast-moving-objects/1943799
- FOV from vehicle speed: https://devforum.roblox.com/t/fov-based-on-vehicle-speed/1284190
- Realistic car camera: https://devforum.roblox.com/t/realistic-car-camera/694606
- Skid marks code design: https://devforum.roblox.com/t/skid-marks-code-design-structure/89094
- Particle emitter at high speed: https://devforum.roblox.com/t/how-do-i-make-a-particle-emitter-keep-up-at-high-speeds/2492073
- Turning a hover car: https://devforum.roblox.com/t/how-do-you-turn-a-hover-car/3192548
- Vehicle rubber-banding at high player counts: https://devforum.roblox.com/t/severe-vehicle-rubber-banding-experienced-during-high-player-count-sessions/3381709