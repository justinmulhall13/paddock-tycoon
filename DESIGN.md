# Paddock Tycoon — Game Design (working title)

Original F1-themed tycoon/simulator for Roblox. Fully PVE. Every plot is an original, fictional
F1-style team named for its colour (no real team names, sponsors, drivers or logos). The binding module contracts for
the Grand Prix update live in `docs/specs/grand-prix.md`.

## Locked decisions (from the owner)

| Topic | Decision |
|---|---|
| Teams | Six teams named plainly by colour: **Red, Orange, Silver, Blue, Green, Pink** (no made-up names or 3-letter codes; signs, flags and the HUD tag show the colour word). Internal ids (`Vesuvio`, `Kestrel`...) stay for saves and remotes |
| Start | Tiny, rough dirt track. Player runs laps **on foot** to earn first cash |
| Progression | Buy better cars, upgrade the track, upgrade the facility (floors, trophies, lighting...) |
| Length | ~3–5 h to max a plot, then **rebirth** (New Season) for a permanent multiplier |
| Driving | Realistic, physics-based handling. Cars are driven on the owner's **own track**, and on the shared **Grand Prix circuit** only in the server-wide race every 15 minutes |
| Grand Prix | A central circuit between the two plot rows, shared by everyone. **A race every 15 minutes**; prizes by finishing position. Random drops are removed entirely |
| Flying F1 car | Robux game pass, can fly **anywhere** on the map (still blocked by owner doors) |
| Shop | **Big shop**: game passes (flying car, 2x cash, VIP, auto-collect, exclusive car, Pit Wall, trails...) + dev products (cash packs, boosts, Race Day) |
| Owner door | Classic laser door on the facility; non-owners are bounced back; owner can whitelist friends |
| Passive income | Only after hiring **AI drivers (max 2)** who lap the track by themselves. Income per AI lap scales with the car, the track tier, **fans** and **sponsors**. Cash accrues into a **Team Vault** that the owner collects |
| Time of day | Day–night cycle (18 min: ~13 day, ~5 night). Floodlights, neon and LED screens matter at night |

## Tooling
- Code: Luau in a Rojo project (`src/`), synced into Studio with `rojo serve` + the Rojo plugin.
- Art: procedural geometry from code (tracks, circuit, buildings, scenery, and every vehicle).
  The 13 vehicle bodies are built part by part by `Shared/Vehicle/BodyKit` (lofted
  triangle-wedge bodywork, separable wheels, driver figure) and published to
  `ReplicatedStorage.Assets.Vehicles` at server start. Parts carry a `Paint` attribute
  (Primary / Secondary / Accent) so the team livery paints the body exactly; no baked text or logos.
- Testing: Studio MCP (`execute_luau`, `start_stop_play`, `screen_capture`, input simulation);
  plain `luau` for the economy sim and the physics test harness.

## Core loop
1. Join in the **race lobby** on the south promenade, right behind the starting grid. A claim
   screen offers the six team colours (taken ones show their owner; QUICK PICK takes the first
   free one); walking into a free paddock claims it too. Once claimed, TELEPORT TO MY PADDOCK
   (or the PADDOCK button in the top bar, any time off a race) puts you inside your owner door,
   facing your buy pads, and every respawn lands there. 6 plots per server.
2. Run laps of the Dirt Loop on foot. Every lap pays cash; sectors flash green/purple; clean laps
   build a streak (+5% per lap, max +50%). The **Running Shoes** unlock sprinting: hold Shift
   (gamepad L3, or the RUN button above jump on touch) for ×1.35 (`Progress.SPRINT_MULT`) while on
   foot, so 19 → 25.7 studs/s in Running Shoes and 25 → 33.75 in Carbon Spikes. The server's
   foot-lap floor and the economy model assume sprinted laps; Shift Lock is off so Shift is free.
3. Spend cash by **walking onto buy pads**, the classic tycoon button: a grid of up to 12 glowing
   discs on the paddock beside the spawn (two rows of six facing it), one per upgrade you can buy
   next, cheapest nearest. The price is painted on each disc (reading upright from the spawn) and
   the item name and price float above it; the disc and floating price are green when you can
   afford it and red when you can't. Pads keep their slot until
   bought (the next upgrade fills a free slot) and buying is edge-triggered from the owner's
   position, so a pad that appears under you never buys until you step off and back on. A pad
   you can't afford says how much more you need. The **HQ tablet** lists the same upgrades plus
   locked and next-season ones, and buys through the same server checks. Every purchase builds
   in with a staggered rise animation, sound and confetti.
4. Vehicle ladder: **on foot → Rusty Roadster → Carbon Sprint (bikes) → Rental Kart → Shifter Kart
   → Formula Junior → Formula 3 → Formula 2 → GP-1**, then GP-1 Evo (S2), GP-1 Champion (S3),
   Heritage '76 (S4). Robux: Apex Hypercar, Aero-Formula (flying). 13 vehicles in total.
5. Track ladder: Dirt Loop → Kart Circuit → Club Circuit → National Circuit → Championship Circuit (the shared Grand Prix circuit is separate).
   Each new layout pays more per second than the last, even before you upgrade the car.
6. Hire up to 2 AI drivers; they lap your track in your best car and pay into the Team Vault.
7. Once you own any vehicle, **race the Grand Prix** every 15 minutes for prize cash. The circuit
   is driven only in these races.
8. Complete the plot, pay the New Season fee, rebirth: +0.8x lap cash per season (additive),
   new gated content each season up to Season 4.

## Grand Prix
- **Schedule.** The first race starts 4 min after a server boots, then one every 15 min.
  **GO TO RACE** opens one minute before lights out (`Races.ENTRY_LEAD`): it takes you to the race
  lobby (a plot car is put away) and opens the car picker, where you choose which of your own
  ground cars to race; you can change it until the grid forms 17 s before the start (43 s of
  entries). The grid uses the picked car (or your fastest if it was lost since). The event is
  drawn by weight:

  | Event | Laps | Prize mult |
  |---|---|---|
  | Sprint Race | 2 | x1.0 |
  | Grand Prix | 3 | x1.4 |
  | Feature Race | 4 | x1.8 |
  | One-Lap Shootout | 1 | x0.8 |

- **Grid.** Up to 12 cars. Each entrant brings their fastest owned ground vehicle (bikes count;
  on foot cannot enter). Grid order is reversed by top speed, so slow cars start at the front.
  Fictional AI rivals fill small grids up to 8 cars, on cars one rung either side of the
  entrants'. Their pace adapts to the field: an entrant's skill is the ideal lap of the car
  their circuit best was set in over that best (0.8 before they have one), and the AI spread
  runs from 9% slower to 2% faster than the median entrant, inside 0.62-0.985 of the ideal
  profile. A driver who matches their best lap fights for the win; a newcomer is not lapped.
- **Start.** Cars are held on the grid (engines can rev), then five red lights come on one per
  second, hold for a random moment and go out. A jump start costs +5 s, and distance is tracked
  from the server's grid box, so a car that rolls or teleports off the grid early gains nothing
  (its first lap is void).
- **Race.** Progress is tracked in order along the circuit; a cut voids that lap for timing but
  does not change position. The pit lane has an 80 km/h limiter between the PIT LIMIT and END
  LIMIT lines (the drive controller cuts the throttle and brakes above it). Car-to-car contact
  is off on purpose: each car is simulated by its own driver's client, so contact between two
  client-owned cars resolves late and would let one player wreck another's race. A timing tower shows positions and gaps. When the winner finishes,
  everyone else finishes on their next line crossing (50 s grace).
- **Lap floor.** No lap counts faster than 0.8 of the car's ideal lap (`LapTimes.GP`; the flying
  car's old lap-board entries take the GP-1's; it can no longer race). The best racing line is about 0.86 of
  the ideal, so only a client moving its car gets under it. In a race such a car is disqualified: no prize, no fastest lap (it passes to the next best), no record
  bonus. The lap boards apply the same floor when they submit, load and read, so a faked lap
  never shows. Plot laps use 0.75 of `LapTimes.Plot`.
- **Classified** = took the flag, or still running with half the laps done when the race is
  called. The results card shows P<n> for both (CLASSIFIED in the time column) and DNF for the rest.
- **Prizes** are seconds of each driver's own income, with cash floors, so a race is worth the
  same effort at every stage: P1 2,400 s (40 min), P2 1,600, P3 1,200, P4 900, P5 720, P6 600,
  others 450, a started DNF 120. Fastest lap +360 s, a new all-time lap record +900 s. The Pit Wall pass adds
  50%; a Race Day product triples one race.
- **Closed between races.** No practice: only race cars use the circuit. The Aero-Formula may
  fly anywhere else, but it can't be got out on the circuit, and one that lands on it or flies
  low over it (inside the zone, under 46 studs) is lifted 60 studs clear in flight mode.

## Driving physics
- **Units.** The HUD shows km/h = studs/s × 1.6. Dynamics use 0.448 m per stud, so speeds on the
  HUD are physically consistent. Cars feel real gravity (9.81 m/s²) through a counter-force on
  the chassis; characters keep world gravity.
- **Model** (shared `VehiclePhysics`, simulated on the driver's client, forces applied to an
  invisible chassis): spherecast suspension per wheel; a Pacejka-style tyre model with load
  sensitivity and a friction circle; engine torque curve, gearbox and RPM; aero drag and
  downforce; weight transfer that emerges from the suspension; surface grip (kerbs 0.9, grass
  0.55, gravel 0.45 with extra drag).
- **Wheel contact.** Spherecast ignores parts it starts inside, so each wheel also casts a ray
  (cast length + radius) and takes whichever hit is nearer; without it a wheel whose sphere
  starts inside the road falls through to the ground below. Every 0.5 s a car that is upright
  and nearly still (< 3 studs/s) checks its chassis height over the road and lifts itself back
  to ride height if it sits more than 0.25 studs low (a spawn whose wheels landed underground).
- **Specs** are real-world-plausible (an F1-class car is ~800 kg, ~1000 hp, 8 gears, 4–5 g in
  fast corners; karts ~1.5–2 g; bikes ~0.8 g), tuned so every car's top speed matches the ladder.
- **Assists.** Full (traction control, ABS, stability, steering help, auto gearbox), Standard
  (TC + ABS) or Pro (none). Gearbox Auto or Manual.
- **Bikes** have two wheels on the centreline with a roll stabiliser and a visual lean; the
  "engine" is the rider at constant power and the HUD shows cadence.
- **Upshift backfires** on GP cars: a flash, flame particles and a short exhaust crack (the
  built-in explosion sample sped up ~2x and faded out after 0.14 s).
- **Server guard** at 4 Hz: plot cars stay on their plot, circuit cars stay on the circuit, and
  repeated over-speed resets the car. Speed strikes decay one per clean sample (bursts split by
  a slow sample still add up), and a circuit speed reset puts the car back where the run began
  (never forward, at most a quarter lap). A reset holds the car anchored while the server owns
  it, then hands it back to the driver. Getting out puts the driver upright beside the car in
  world space, so a car on its side or roof never drops them into the ground.
- **Plot barriers.** Each barrier's invisible collider starts at its visible track face (armco
  0.23, hay 1.1, foam 1.3, tyres 2.15 studs in from the barrier line), so cars stop at the
  barrier and never sink into it. Where armco runs into a deeper corner barrier, a 4-stud wedge
  over the last of the rails turns a sliding car in instead of letting it snag on the corner.
- **Streaming.** The place uses StreamingEnabled. A car is `PersistentPerPlayer` for its driver,
  and a spawn far from the character (the race grid) streams the area in first, so the driver
  never lands on track that hasn't loaded; the lobby and paddock teleports do the same. A spawn
  that pulls the driver out of another car (the race grid from a plot car) keeps asking the
  seat for 1.5 s, because a humanoid still leaving its old seat ignores the first Sit.

## HUD
- **Tachometer** in the bottom-right corner while driving: a 270° dial with a red zone, a large
  gear numeral, km/h, a 15-LED rev-light strip (green → red → blue, flashing at the limiter),
  throttle/brake bars and TC/ABS/assist and Auto/Manual indicators. Bikes show cadence (0–140).
- **Race HUD:** a next-race chip (countdown only), and from one minute out the registration
  banner with GO TO RACE (CHANGE CAR once entered). The **car picker** lists your ground cars
  fastest first (name, class, top speed; SELECTED or SUGGESTED), a tap enters or switches car,
  WITHDRAW leaves; it closes when entries close. Then start lights, timing tower, lap panel (lap,
  current, last delta, best, purple flash on a race-fastest lap) and the results card. On touch
  screens the top panels stay at 0.75 scale where they fit, buttons keep a 44 px target and text
  12 px. While seated, the chip, podium toast and results card keep the normal scale so they stay
  clear of the touch pedals and toolbar.
- **Settings keys.** T (assists), G (gearbox) and C (camera) apply at once. A pending choice
  ignores older server echoes until the server confirms it, and only the latest choice is sent.
  Full assists never overwrite the saved gearbox choice.

## Leaderboards
- **Infield plaza:** MOST SEASONS (rebirths), TOP EARNERS (lifetime cash), FASTEST LAP (GP circuit).
  **LAP RECORD:** a big all-time top 10 with the car, beside the start/finish straight.
- Global lists live in OrderedDataStores (`LB_Seasons_v1`, `LB_Money_v1`, `LB_GPLap_v1`; laps are
  stored as `ms × 100 + vehicle order`, ascending). Every call is in pcall with a request-budget
  check. Reads refresh every 60 s, staggered (the lap board first, so the record is known early);
  seasons/earnings writes are debounced to 120 s per player; laps are written when they improve.
  Writes go through `UpdateAsync` and never replace a better stored value.
- Boards merge the global top 10 with live in-server values, so they update between reads and
  fall back to in-server data in Studio or when DataStores fail.

## Pacing (tools/sim.luau, greedy cheapest-first player at 82% efficiency)

Lap times come from the real physics: `Config/LapTimes.luau` holds the ideal SpeedProfile lap of
every ground vehicle on every plot tier and on the Grand Prix circuit (generated by
`tools/gen_laptimes.luau`; re-run it after changing VehicleSpecs, Tracks or Circuit, then
recalibrate). `Progress.incomeRate`, `AIDrivers` and `tools/econ_core` all use the same numbers.

| Milestone | Time |
|---|---|
| First purchase | 0:19 |
| First bike | 2:31 |
| First kart | 10:14 |
| First AI driver | 20:13 |
| Club Circuit | 30:07 |
| First single-seater | 34:24 |
| GP-1 | 68:18 |
| Season 1 complete | 96:17 |
| Seasons 2 / 3 / 4 | 64 / 54 / 52 min |
| Plot maxed | ~4.5 h |

Cash comes mainly from racing. A win pays 40 minutes of the driver's own income (2nd 27 min,
3rd 20 min, down to 7.5 min for any finisher), plus the fastest-lap and lap-record bonuses. The
sim's player enters half of the races once it owns a vehicle, finishing positions spread evenly
over an 8-car grid; even so, races are ~40% of its income from the first AI driver on (plot laps
~30%, AI drivers ~30% late in the season). A player who races every 15 minutes and finishes on
the podium earns well over half their cash from races (`luau tools/race_share.luau`).
Prices are generated by `tools/calibrate.luau` (anchor milestones → per-item prices, rounded to
friendly numbers) and written back with `luau tools/calibrate.luau | python3 tools/apply_prices.py`.
Always re-run `luau tools/sim.luau` after touching Tracks, Vehicles, Catalog, Economy or Races.

## World
- Two rows of three 640×500 plots face each other across the **Grand Prix circuit**. Each row's
  owner doors open onto a promenade (paving, lamps with team banners, palms, food trucks).
- The circuit (~4,500–5,500 studs, 44 wide) has a long south main straight, a heavy braking zone
  into T1, fast sweepers, a chicane and a hairpin; a pit lane with 6 team garages; a 12-box grid;
  a start gantry with five light pairs; grandstands; tyre walls, armco and catch fences.
- The **race lobby** (`World.Lobby`) is the spawn: a RACE LOBBY pad on the south promenade, a
  GRAND PRIX arch with a team-colour band over the opening in the promenade wall, and a paved
  viewing terrace with benches in the gap between the main grandstands, looking over the back of
  the grid.
- The **infield plaza** holds the trophy monument, the Robux showroom (Aero-Formula and
  Hypercar on turntables), the daily kiosk and the three leaderboards. Two footbridges link the
  promenades to the infield over the track.
- Each plot: perimeter fence, team HQ at the promenade edge, pit lane, track, trackside props.
  The **owner door** (laser curtain in team colour) is the only way in, and a visitor who isn't
  allowed is put back on the boulevard facing away from the plot. Owner can set it
  Locked / Friends / Open. On Friends, a visitor is let in while the friend check is still
  running, and a failed check is retried after 10 s instead of being cached as "not a friend".
- Lighting: Future-style realistic lighting, Atmosphere, Bloom, ColorCorrection, SunRays, Clouds.
  Day–night cycle (18 min) runs client-side from server time so every client agrees.

## Systems
| System | Server | Client |
|---|---|---|
| Data | Session-locked DataStore (`SaveStore`), autosave 90 s, idempotent receipts, versioned migrations. Another server's fresh lock is waited on (up to 30 s) before it is taken; a rejoin waits for this server's own release; BindToClose waits for every release in flight. Every saved snapshot stamps lastOnline and play time | `Sync`/`Patch` replicated state |
| Plots | Assignment, ownership, door rules, teleport home | Door effects |
| Builders | Builds track/facility/props and the world deterministically from owned items | Build-in animations |
| Laps | In-order progress along the track spline (10 Hz), anti-cut, minimum lap time | Lap panel, sector colours |
| Vehicles | Builds the chassis model, spawns on the plot grid or circuit, network owner = driver, 4 Hz bounds + speed guard | Physics sim, input, camera, audio, tyre/smoke FX, tachometer |
| Races | Schedule, GO TO RACE entries with the picked car, grid, lights, standings (4 Hz), prizes | Race HUD, car picker, start lights, AI ghost cars |
| AI drivers | Lap timer per driver from a speed profile, pays into the vault | Ghost car along the track |
| Leaderboards | OrderedDataStores with budget checks, debounced writes, in-server fallback | World boards (SurfaceGuis) |
| Shop | ProcessReceipt, pass cache, boosts, Race Day | Live prices, shop UI |
| Retention | Trophies (laps, cars, tracks, seasons, races, podiums, wins), daily streak, playtime gifts | Panels and toasts |

## Robux shop
- Passes: Aero-Formula 999, 2x Cash 299, VIP 399, Apex Hypercar 499, Auto-Collect 199,
  Pit Wall 149 (+50% Grand Prix cash), Gold Livery 149, Neon Trails 99, Turbo Shoes 49.
- Products: income packs (10 min 29, 1 h 149, 6 h 599), 2x boosts (15 min 49, 1 h 129),
  Race Day Bonus 99 (triple one race's prize), Season Fee 299, Streak Save 49. A Streak Save
  bought ahead of time lasts until a missed day uses it; the shop shows STREAK SAVED while one
  is held. Shop and Rewards scroll on short phone screens instead of refusing to open, and
  gamepad B closes them before it can start the hold-to-exit.
- Robux vehicles earn the same per lap as the owner's best earned car: fun, not pay-to-win.
- Prices are read live with `GetProductInfoAsync`; the config price is only a fallback label.
  Ids in `Config/Shop.luau` stay 0 until the place is published; a 0 id is never sent to
  MarketplaceService. In Studio, set the workspace attribute `DevAllPasses` to own every pass.

## Art direction
- Clean, bright, readable; every team colour shows up on the HQ, kerbs, barriers and cars.
- Vehicles are procedural (`BodyKit`); everything else procedural from `Util/Geometry`.
- **Every model and build is screenshot-reviewed from all angles** (front, rear, both sides,
  top, low three-quarters, underside where visible) for z-fighting, gaps, floating parts and
  texture stretching before it ships. `tools/dev/zscan2.luau` finds coplanar faces that differ in
  look (exact for blocks, wedges and cylinder caps) and drops faces buried inside other blocks.
  The shipped vehicles, the world (hub, promenades, circuit) and a plot at every track stage up
  to a maxed Season 4 plot have no visible pairs beyond sub-0.01 stud² slivers at strip joints.
