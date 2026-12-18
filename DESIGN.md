# Paddock Tycoon — Game Design (working title)

Original F1-themed tycoon/simulator for Roblox. Fully PVE. Every plot is an original, fictional
F1-style team named for its colour (no real team names, sponsors, drivers or logos). The binding module contracts for
the Grand Prix update live in `docs/specs/grand-prix.md`; the build spec for Emberfrost Island, the open world round
the centre, is `docs/specs/island.md`.

## Locked decisions (from the owner)

| Topic | Decision |
|---|---|
| Teams | Six teams named plainly by colour: **Red, Orange, Silver, Blue, Green, Pink** (no made-up names or 3-letter codes; signs, flags and the HUD tag show the colour word). Internal ids (`Vesuvio`, `Kestrel`...) stay for saves and remotes |
| Start | Tiny, rough dirt oval (300 studs, like a worn running track: owner, 2026-11-20, replacing the 583-stud motocross layout, since you start out running and biking). The tracks get funkier tier by tier. Player runs laps **on foot** to earn first cash |
| Progression | Buy better cars, upgrade the track, upgrade the facility (floors, trophies, lighting...) |
| Length | ~3–5 h to max a plot, then **rebirth** (New Season) for a permanent multiplier |
| Driving | Realistic, physics-based handling. Cars are driven on the owner's **own track**, and on the shared **Grand Prix circuit** only in the server-wide race every 15 minutes |
| Open world | A massive mountainous island round the centre, with sea all round: open driving up mountains, over a volcano and across huge suspension bridges (**Emberfrost Island**: drive out of your paddock gate onto the promenade road and over a car bridge, no button). The plots, circuit and hub stay unchanged in the middle |
| Grand Prix | A central circuit between the two plot rows, shared by everyone. **A race every 15 minutes**; prizes by finishing position. Random drops are removed entirely |
| Flying F1 car | Robux game pass, can fly **anywhere** on the map (still blocked by owner doors) |
| Shop | **Big shop**: game passes (flying car, 2x cash, VIP, exclusive car, Pit Wall, trails...) + dev products (cash packs, boosts, Race Day) |
| Owner door | A purchase (Owner Door, $400): until then a rusty gate open to everyone; after, a classic laser door that bounces non-owners and their cars back; owner can whitelist friends |
| Buying | Upgrades are found by walking round the paddock and bought only on their pads. The HQ button only picks the vehicle to drive |
| Pit stops | In the Grand Prix, tyre traction wears down as you race; stopping in your team's bay (an arrow points to it) brings out a crew who change the wheels in about 5 s |
| HUD | Kept small and pushed to the screen edges: always visible, never in the way |
| Passive income | Only after hiring **AI drivers (up to 5, from the Kart Circuit on)** who lap the track by themselves. Income per AI lap scales with the car, the track tier, **fans** and **sponsors**. It pays **straight into cash** as each AI lap is done (no vault to collect, 2026-11-22), and neither the HUD nor the shop shows a per-second income until a driver is hired |
| Time of day | Day–night cycle (18 min: ~13 day, ~5 night). Nights are dark and moonlit; headlights, floodlights, the paddock's Yard Lights, neon and LED screens carry them |

## Tooling
- Code: Luau in a Rojo project (`src/`), synced into Studio with `rojo serve` + the Rojo plugin.
- Art: procedural geometry from code (tracks, circuit, buildings, scenery, and every vehicle).
  The 13 vehicle bodies are built part by part by `Shared/Vehicle/BodyKit` (lofted
  triangle-wedge bodywork, separable wheels, driver figure) and published to
  `ReplicatedStorage.Assets.Vehicles` at server start. Parts carry a `Paint` attribute
  (Primary / Secondary / Accent) so the team livery paints the body exactly; no baked text or logos.
  One exception (2026-12-02, the owner: "Try a mesh body"): the Grand Prix Motorbike's bodywork
  and wheels are meshes, still made from code. `Shared/Vehicle/MeshKit` lofts, lathes and
  extrudes triangle meshes (native `vector` maths, so the same code runs under plain `luau` for
  the tests) and bakes each colour channel at server start into a MeshPart through an
  EditableMesh and `AssetService:CreateDataModelContentAsync` (no asset upload, nothing stored in
  the place); `Shared/Vehicle/MotoMesh` is the bike's shape. The baked parts carry the same
  `Paint` tags, so liveries, garage ghosts and previews recolour them like parts. This needs the
  experience's Allow Mesh / Image APIs setting (the owner turns it on before publishing); without
  it, or offline, BodyKit builds the round-7 part body instead.
- Testing: Studio MCP (`execute_luau`, `start_stop_play`, `screen_capture`, input simulation);
  plain `luau` for the economy sim, the physics test harness and the island checks (the island
  part count runs on a mocked Roblox runtime, `tools/lib/rbxmock.luau`).

## Core loop
1. Join at the **hub** on the infield plaza: the RACE LOBBY pad between the trophy monument and
   the three leaderboards, facing them (owner, 2026-12-03: the spawn, the race lobby and the place
   with the trophies and leaderboards are one spot; `Circuit.Hub`). A claim screen offers the six team colours (taken ones show their owner; QUICK PICK takes the first
   free one); walking into a free paddock claims it too (or landing in one: flying high over it does not). Once claimed, TELEPORT TO MY PADDOCK
   (or the PADDOCK button in the side menu, any time off a race) puts you on the spawn mat 9
   studs off the Dirt Track's edge by the start line, facing along the main straight with the camera behind
   you, so the first thing to do is run. Every respawn lands there (`Config/Land.spawn`; on the
   pit lane from the National Circuit on). 6 plots per server, so the published place's server size
   (Roblox place setting `maxPlayerCount`) is 6; a 7th player is kicked with "This server is full".
   Then, the first time a save plays, **how-to-play cards** (`UI/Tutorial`, words and rules in
   `UI/TutorialSteps`; 2026-12-01, the owner: "it should give a brief tutorial on how to play"):
   five short cards, EARN CASH (run laps of your own track, every lap pays cash, clean laps in a
   row pay more), BUILD YOUR PADDOCK (buy pads build the paddock and unlock vehicles), GET HOME
   FAST (PADDOCK teleports you back from anywhere on the island), GRAND PRIX (a race every
   `Races.INTERVAL`, read from the config, never written in; NEXT RACE counts down top right;
   GO TO RACE, then pick a car) and HQ AND SHOP (one sentence each). NEXT / SKIP (the red X is
   SKIP too), LET'S GO on the last card; Return or gamepad Y is NEXT, gamepad B is SKIP. While
   a ProximityPrompt on the same key is on screen (the bike's Ride and the garage's Take to
   track are gamepad Y) the card leaves that key to the prompt and its picture leaves the button.
   Finishing or skipping saves `tutorialSeen` (the `TutorialDone` remote), so it shows once.
   Saves from before it get false from the reconcile and see it once too (the game is not
   launched; the owner asked to be told these things; SKIP is one press; no version bump). A
   player who leaves mid-way sees it again next join; an admin reset (or SHOW TUTORIAL,
   `/tutorial`) plays it again. It never covers the claim screen or its TEAM ... IS YOURS
   confirmation: it waits for a paddock, then 1.5 s of quiet (no OpenPanel, not driving, not in
   a race under way, no results card or celebration), and makes way for any of those later,
   coming back on the same card. In unpublished Studio Play nothing is saved, so it shows on
   every Play there.
2. Run laps of the Dirt Track on foot. Every lap pays cash; sectors flash green/purple; clean laps
   build a streak (+5% per lap, max +50%). The **Running Shoes** unlock sprinting: hold Shift
   (gamepad L3, or the RUN button above jump on touch) for ×1.35 (`Progress.SPRINT_MULT`) while on
   foot, so 19 → 25.7 studs/s in Running Shoes and 25 → 33.75 in Carbon Spikes. Round the Dirt
   Track's bends the server caps a runner's speed (`Track/FootPace`, worked out by `Services/Laps`
   and put on the Humanoid as the `PaceCap` attribute, `Progress.PACE_ATTR`; `Controllers/Sprint`
   runs at `Progress.runSpeed(walk, canSprint, held, cap)`, so the walk or sprint speed never goes
   past it): v = √(16 r) studs/s, with r the radius of the runner's own line,
   so the inside of a tight bend is the slow way round on foot; it slows a runner before a bend at
   up to 40 studs/s² and lets the speed back at 20. The server's foot-lap floor and the economy
   model assume sprinted laps; the economy pays them from the generated centreline foot laps
   (`LapTimes.Foot`, through `Progress.footLapTime`). Shift Lock is off so Shift is free. There is
   no stamina: a held Shift sprints steadily. (Until 2026-11-22 the server wrote the cap into
   WalkSpeed and guessed whether you were sprinting from your speed; under the cap the two run at
   the same speed, so in Studio, where the walk speed arrives at once, the guess flipped tick to
   tick round the bends and a held Shift surged in and out. `tools/test_sprint.luau` keeps the
   old way as the record and checks the new one runs steadily.) Buying the shoes in play shows one
   Info toast for the input in use: "Hold Shift to sprint" on a keyboard, "Press in and hold the
   left stick to sprint" on a gamepad, nothing on touch, where the RUN button shows
   (`Controllers/Sprint`, `tools/services/sprint_hint.luau`). Laps count only one way round: a
   runner or driver who goes a quarter of a lap backwards on the track gets an Info toast "Wrong
   way! Laps count the other way round", at most every 30 s (`Services/Laps`).
3. Spend cash by **walking onto buy pads**, the classic tycoon button. Pads stand where each
   upgrade belongs, so buying means walking round the yard and into the buildings
   (`Config/Land.padLayout`): running shoes at a janky wooden shoe cart by the start line
   (`Land.SHOE_CART`, Dirt Track to Club Circuit; the trailer's shoe shelf after), the reserve
   driver at the trailer desk, each car in the mouth of its own garage bay (`GarageSlots.PAD_Z`
   -174, toward the garage lane) and each bike on the track side of its stand (`Land.vehicleHome`,
   from `Config/GarageSlots`), tools under the gazebo, pit-side kit by the
   track, track pieces on their own trackside spots, the next land at the edge of the land you
   own; later stages put them in the workshop and the factory hall. On the Dirt Track the track and land pads are spread round the yard so the
   next one takes a walk to find (`Land.DIRT_HOMES`): Clear the Junk among the infield junk at
   (8, -96), the start line and then the Kart Circuit by the spawn at (8, -145), the cones and
   then the hay out past the east bend at (78, -70), the Back Field pad on the back lawn at
   (-40, -17), the West and East Lots in the corners either side of the start straight at
   (-110, -150) and (108, -156), and the chairs and sponsor board on their Builder spots. Every
   pad is kept clear of the yard's dressing (`Land.nearDirtProp`). A pad's spot depends only on
   the track tier and HQ stage, never on what else is owned, so nothing shuffles under you. Only
   upgrades you can buy next show, except vehicles: every vehicle you don't own has its pad from
   the start in its own spot, so the whole ladder can be found; only one you can buy next glows
   (red / green) in front of a see-through ghost of itself, and one still locked is a plain grey
   disc with no ghost, no neon and no price on it (2026-11-22, the owner: the empty bays looked
   messy). A vehicle pad's card has the name, TOP SPEED in km/h and a bottom row
   of a dark VEHICLE tag beside the price; a locked one's card shows within 22 studs, has a grey pill and says what it needs
   first ("REQUIRES FORMULA 3", "UNLOCKS IN SEASON 2", wrapped), and stepping on it says so
   in a toast. Pad cards are compact (2026-11-22, the owner: "icons are too big"): every line is
   14 px (the price 16 px on a 20 px pill, a Robux card's title 18 px), and each card is only as
   wide as its words (90 to 140 px of text, measured with TextService on the server; longer
   names wrap), so the Rusty Roadster's card went from 204 x 106 to 136 x 69 and Running
   Shoes' from 160 x 72 to 118 x 53; Robux cards from 162 x 84 to at most 144 x 75. The price is painted on each
   disc and a white card with the name and a green / red price pill floats above it (client `PadFX` shrinks far cards in a few
   fixed steps, down to 0.65 of full size, so a field of pads doesn't cover the screen, and hides
   a card while a solid part stands between the camera and it: a wall, a bay pillar, the
   workshop's front seen from the paddock; rays on a 5 x 3 grid over the card, a few cards per
   0.05 s, vehicles never count). Buying is
   edge-triggered from the owner's position, so a pad that appears under you never buys until
   you step off and back on; a pad you can't afford says how much more you need. The pads are
   the only way to buy a cash upgrade: the HQ tablet has no buy buttons, and the server refuses
   the client's `Buy` remote ("Walk onto its pad in your paddock to buy it"). Every purchase
   builds in with a staggered rise animation, sound and confetti.
   **Pad guide** (2026-12-02, `docs/TIME_TO_MAX.md` fix 4: cut the time to find and walk to the
   next pad in half, keeping walk-over pads; on demand since 2026-12-03, the owner: the always-on
   trail was too much). Nothing shows until the player presses **FIND NEXT** (a yellow side-menu
   button with a down arrow, after REWARDS; DPadLeft on a gamepad, and the button is selectable
   with the gamepad's menu navigation; DPadLeft passes on to the menu while a panel or the
   how-to-play cards are open or the gamepad's menu selection is on a button, where it moves the
   selection, so it never starts a lead hidden behind a panel or toasts over the shop). A press leads to the next pad they can pay for: a trail of
   yellow lights on the ground leads from them to it, a chasing light running along it toward the
   pad, and the pad gets a pulsing yellow ring and a bouncing yellow arrow over its card (drawn
   through walls, fixed pixel size, so it reads across the plot and on a phone), and the button
   wears its white outline. The lead ends once walking onto that pad buys it (or the pad leaves
   the server's list), on a second press, after 60 s, when nothing on the plot is affordable any
   more, and on entering a race; the next pad never lights up by itself. With nothing affordable
   a press draws nothing and one Info toast says "You need $x more for the next buy pad" (the
   cheapest pad; never worded "Need $x more", which is the failed-buy toast that brings up a cash
   pack). Off the plot it says to go back to the paddock; with no paddock, to claim one; in a race,
   to finish it first. A press right after a walk-on buy (before the server's updated pad list
   arrives) leaves that pad out of the whole lead, so it leads on to the next pad instead of
   back to the one underfoot (`PadGuidePick.without`). Which
   pad (`Controllers/PadGuidePick`, tested by `tools/test_pad_guide.luau`): only one the player can
   afford now (a red pad would not buy when they got there), never a locked vehicle or a Robux pad;
   an affordable pad within 16 studs on their floor first, else the one already led to while it
   stays affordable, else the cheapest (cheapest first grows income fastest). The route is
   PathfindingService's, so it goes round the garages, in at the HQ's door and up the stairs to a
   pad on an upper floor; with no path (from inside a car, or the far floor not streamed in yet) a
   straight line along the ground (laid on the ground and roofs under a flying car). It is worked
   out again on a new pad, when the plot is laid out again and the pad moves, 10 studs off the
   route (at most every second) and every 4 s. The trail shows the next 36 lights (3.5 studs apart), each
   sat on the surface under the route (once per route, a short ray from 1.5 studs above to 4
   below): the path follows the stairs' invisible ramp, so lights at its height sank into the
   treads, and it starts at the player's waist, so the first lights hung in the air. The arrow
   marks the pad beyond. The arrow is the Kit look (chunky yellow, a solid 3 px dark outline), a
   screen overlay (ScreenGui, DisplayOrder 1, under every HUD and window) placed over the pad each
   frame, its tip at least 54 px above the card's centre so even at the bottom of its bounce it
   clears the tallest card's name (Studio review 2026-12-02: it covered RUSTY ROADSTER; an
   always-on-top BillboardGui also never showed in Studio's screenshots, so nobody could check
   it). Like the pad labels, it hides while its box on screen would overlap the side menu, and
   while the pad is behind the camera. The server sends the owner's unlocked item pads (plot-local spot and
   price) as `PadSpots` on every change and on Ready (`Services/BuyPads`), so a pad streamed out
   on the client is still found. While a lead is on it hides while a panel is open and off the
   player's own plot (and comes back while the lead lasts); shown on foot and in a vehicle. A pad buys only on the edge, walked onto on foot with the cash, so the guide
   stays (its ring round the player's feet) after driving onto the pad and hopping out, when the
   pad turns affordable underfoot, and when the next pad of a chain comes up underfoot: each
   needs a step off and back on. "On it" is 3.2 studs, inside BuyPads' 3.4. Client-only parts, no
   collisions or ray hits, a 0.1 s update and one `BulkMoveTo` (with no lead on, only the pad
   underfoot is checked). The how-to-play BUILD YOUR PADDOCK card names FIND NEXT and rings it.
   Tested by `tools/test_pad_guide.luau` and `tools/services/pad_guide.luau` (the real controller).
   **HQ and Team Office.** The HQ button (or B) opens the garage only, titled HQ GARAGE with no
   tab strip: a Robux strip on top (2X CASH, VIP PASS, FLYING CAR, only the passes not owned yet,
   as many as fit one row; nothing in the garage sells for cash), then the vehicles you own with
   DRIVE (spawns or swaps the car), a DRIVING / LAST DRIVEN tag, a NEW ribbon until a new car is
   first driven, the next cash car up the ladder as one locked card that says where to find its
   pad (FIND ITS PAD only shows a hint), the Robux cars with their Robux buy button, and the
   assist and gearbox settings. The HQ badge counts only cars bought since the garage was last
   opened and not driven yet. In a car the garage opens once the car is under 5 studs/s (8 km/h),
   so you can swap cars without getting out (KEEP DRIVING closes it), and it closes again past 12
   studs/s; it never opens in a race. TEAM (the 2x Cash / VIP strip, owner door, LAP CASH, AI
   drivers, Grand Prix stats, lap records) and SEASON (the New Season) moved to the **Team Office**, a walk-up
   kiosk inside the HQ with a "Team Office / Open" prompt (E, 8 studs, line of sight from the body, your own
   plot only, hidden while seated; it closes once you walk 16 studs from the kiosk): a filing cabinet and old monitor on the trailer's back wall
   at stage 0, a steel pedestal with a wall screen between the workshop bays at stage 1, a white
   podium under the team banner in the factory hall from stage 2. Nothing in the office sells an
   item; AI drivers are hired on their pad in the HQ. LAP CASH shows what one clean lap of the
   plot track pays now in your best ride (`Progress.lapPayout`) and, once a driver is hired, their
   passive rate; LAP RECORDS lists the record of every plot track you have reached (per track,
   whatever the vehicle, with the vehicle that set it). Escape is left
   to the Roblox menu (close with the close button, gamepad B, a tap outside or HQ again).
   **Garage displays** (`Services/Garage`, slots in `Config/GarageSlots`). Every vehicle you own
   stands on show in its own fixed spot on your plot (`GarageSlots.forVehicle`), the same spot
   at every HQ stage, with its name floating above it. The **garage row** is ten bays 14 wide
   along the HQ's track side (X -70..70, Z -200..-170, ladder order from the middle outward:
   Rental Kart 7, Shifter Kart -7, then 21, -21, -35, 35, -49, 49, 63 and the Apex Hypercar at
   -63). Later stages add bays round the earlier ones, never move them. What stands in a bay
   depends on the stage: at the camp the Rental Kart's old shipping container and tarp carports
   (the pallet deck only under a bought car); in the workshop (its four middle bays) or a steel
   lean-to outside it a low scissor lift (deck top 2.3); in the factory every bay is a pit garage with a raised scissor
   lift (deck top 4.4), a name board under the bay beam and on the header, a tool chest, tyres
   and a tool board. Lift and pallet decks are 11 x 20 (`GarageSlots.DECK_W/L`), sized for the
   unscaled Apex Hypercar (10.1 x 19). A lift is built only with its car, so no lift stands empty. A bay the
   building doesn't cover yet (at the camp and the workshop) is staked out from the start (all but
   the Hypercar's, a Robux car with no pad there; the factory builds its bay with no lift):
   painted lines on the ground and a hand-painted name board on two stakes. Once a car can be
   bought (requirements met) its ghost (`Garage` ghosts: the template, colourless and see-through, nothing solid,
   no prompt) stands where it will park, on the bay's floor or the ground, and its buy pad in
   the bay's mouth (on the ground at the camp, the hall floor after, the lean-to's floor when the
   Second Garage Bay stands: `GarageSlots.vehiclePadY` / `vehicleGhostY`, one rule for both). Bikes
   stand on a rack by the start line (X -22 and -33, noses to the paddock, a BIKES board over
   them, pads on the track side) up to the Club Circuit, then on stands in front of the HQ's
   promenade face (X 25 and 36), each with its pad until bought (and its ghost once buyable)
   (`GarageSlots.standsFor`). The pads' rims stay 2 studs short of the armco line and the sponsor
   boards (track edge - 5): on the Club Circuit's wider track the rack stands 2 studs further back
   (nose Z -160) with its pads at Z -149.5 (`STANDS_CLUB`). The Robux cars stand in the **Robux
   corner** with the Robux pads, never in front of the garages: the Aero-Formula on a turntable
   plinth at (95, -238), the Apex Hypercar west of it at (77, -237.5) (`GarageSlots.HYPER_CORNER`).
   One you don't own stands locked there with a Robux card that opens its pass; the bought
   Hypercar parks in its factory bay (on the floor), or stays in the corner before the factory.
   A spot the built plot can't take sends its vehicle to the overflow row at Z -244 (camp and
   workshop rows by the HQ, the east row from X 134, past the Robux corner), only until that spot
   passes again: every layout tries the vehicle's own spot first, so it goes home as soon as it
   can, and nothing but the Robux cars ever stands in the Robux corner
   (`GarageSlots.ROBUX_CORNER`, X 70..118). A parked car keeps clear of the buy pads that can still
   appear on the ground; the next storey's and the rooftop's pads stand upstairs over the bays and
   don't count (play-test 2026-12-01: the next storey's pad above X 42 kept the GP-1 out of its
   bay). **The drive chooser** (2026-12-02, the owner: "when you click e on a car it should
   prompt take to track of take outside for a drive"): every vehicle you own on show has one
   prompt, "Drive" ("Ride" on a bike; E, the gamepad's prompt button or a tap) and a click does the
   same. **Prompt line of sight** (2026-12-02): Roblox's own test casts from the camera, and a
   camera behind the HQ lobby's glass hid the bike rack's prompts; every gameplay prompt (the
   garage displays, the Team Office, the Daily Reward kiosk) turns it off and client
   `Controllers/PromptSight` measures from the body instead: a prompt shows while a line from the
   character's head or waist to it meets nothing the character collides with (floors, walls, glass
   walls, the roof; not the vehicles or the plot's other displays), whichever way the camera
   faces, so a bike upstairs never offers itself to the bay below. The team fence takes no rays
   (car barriers the character walks through, and a walker wall that takes no queries), so a
   prompt on a plot also hides while the character's waist is outside that plot's fence: nothing
   in the Robux corner, on the plinth or in the overflow rows offers itself (or a Robux pass)
   through the fence to the promenade. It takes nothing out: it opens a small card in the middle of the screen (`UI/DriveChoice`,
   a Kit window in the racing trim, titled with the vehicle's name, the red X) with two big
   buttons: **TAKE TO TRACK** (green, a chequered flag) puts you on your track's start line as
   before (`VehicleService.spawn`); **DRIVE OUTSIDE** (orange, ">>>"; RIDE OUTSIDE on a bike) puts
   you in it on the paddock road facing the gate (`VehicleService.driveOut`, Plot mode; leaving
   the plot box hands it over to free roam): a car in its own bay of the garage row on the garage
   lane in front of the bay, nose along the lane to the west, the way to the gate
   (`Land.driveOutSpot`); every other vehicle (the bike rack and the stands, the overflow rows, the
   Robux corner, the Aero-Formula's plinth) in the driveway's throat behind the gate, nose to the
   gate (`Land.GATE_SPOTS`: three lanes side by side, the first with no vehicle standing in it;
   each holds the Apex Hypercar inside the throat, between the gate posts and clear of every pad
   and keep-out, tested at every tier and stage). Keyboard: 1 or 2, or the arrows and Return (the
   picked button wears a yellow outline, key caps show the numbers); gamepad: the first button
   is selected, A picks, B closes. It closes on a pick, the X, Escape, B, walking out of the
   prompt's reach, the display going, dying, getting into any vehicle, entering a race or another
   panel opening (it holds OpenPanel while open). No Robux on it. The pick goes back on the
   GarageDrive remote, checked again by `Garage`: a known choice, your own plot, the display
   still there and unlocked, within the prompt's reach (and 6 studs), not seated and not in a race,
   one pick per 0.6 s. No choice is remembered. The Sky Shuttle keeps a single "Fly": it only ever
   takes off from its helipad, and the roof is already outside. A locked Robux car keeps "Buy with
   Robux". The display hides while you drive it (one copy at a time). A bike you leave parked goes
   back to its stand once you are 40 studs away for 20 s. The prompts show only for the plot's
   owner (`Controllers/GarageGate`).
   **Land.** A fresh plot owns only the 240 × 240 Starter Yard round the Dirt Track and the camp;
   the rest is wasteland (dead grass, weeds, rocks, an old wire fence, LAND FOR SALE boards with
   the name and price). Six land items in the Track branch move the team fence out:
   Back Field $150, West Lot $450, East Lot $600, Old Farm $30,000, Hillside $200,000, The Whole
   Estate $700,000 (`Config/Land.luau` holds the rects). Each bigger circuit and the far HQ
   annexes require their land (Kart Circuit needs the East Lot, Club the Old Farm, National the
   Hillside, Championship the Whole Estate). Land resets with the season; old saves get the land
   their tracks imply written in on load.
4. Vehicle ladder: **on foot (Running Shoes, the first buy) → Rusty Roadster → Carbon Sprint (bikes) → Rental Kart → Shifter Kart
   → Cigar Classic → Formula 3 → Formula 2 → Grand Prix Motorbike → GP-1**, then GP-1 Evo (S2),
   GP-1 Champion (S3),
   Heritage '76 (S4). Robux: Apex Hypercar, Aero-Formula (flying). Off the ladder: the Sky Shuttle
   helicopter on the rooftop helipad (see **Sky Shuttle helicopter** under Driving physics), $100B,
   a late-game goal (owner, 2026-11-23); its pad names the price and the cash so far ("You have
   $60B so far"), never "Need $x more", so no cash pack is offered against it. A New Season takes
   it away with the rest of the plot, so the "Plot complete!" toast fires only on the buy that
   completes the plot (and in the final season says so instead of pointing at a New Season).
   15 vehicles in total.
   The Grand Prix Motorbike (owner, 2026-12-01: "I want at the end as well moto bikes, add it
   before GP-1"; `Moto`, class Motorbike, $1,800,000) is on sale with the Formula 2 and the
   National Circuit, and the GP-1 needs it (`v_F1` requires `v_Moto` and `t_gp`). Saves that
   already own a GP-1 or later get it free on load (`SaveMigrate.grantMotorbike`, no cash), so
   their plot stays complete. Its lap pay (x37) and laps sit between the Formula 2's and the
   GP-1's; once owned it is the best car until the GP-1, so the AI drivers race it. It parks on
   its own paddock stand in front of the HQ at every tier (see **Grand Prix Motorbike** under
   Driving physics). The leaderboards' lap codes are a fixed table (`Vehicles.LAP_CODE`), so the
   new ladder order never re-labels a stored lap.
   The Aero-Formula drives on every plot track but the Kart Circuit (`Vehicles.offTracks`,
   `Vehicles.allowedOn`; owner, 2026-11-20): its r12-r18 hairpins are too tight for its GP-size
   body even at a crawl, so it sits that tier out ("Too big for the Kart Circuit" on the
   Tablet) and comes back with the Club Circuit. It still races the Grand Prix and roams the island.
   The Apex Hypercar sat the Kart Circuit out too until its four-wheel steering (2026-12-03, see
   Driving physics) gave it a tighter circle than the Rental Kart's: it drives every plot track
   now, and the 6-DOF bot laps the Kart Circuit in 23.2 s at most 1.2 studs off the centreline.
   The Cigar Classic is on sale with the Kart Circuit and the Shifter Kart and laps the Kart
   Circuit (owner, play-test 2026-12-01: "let the cigar car be available on the cart track";
   `minTrackTier = 1`). Its 14-stud body turns a 16.5-stud full-lock circle, inside the r21 outer
   edge of the r12 hairpins on the 18-wide track, and the 6-DOF bot laps it in 27.60 s at most 6.6
   studs off the centreline (the karts 29.50 / 30.45 s). Bought there, it is the best car, so the
   AI drivers race it too. The Formula 3 and up need the Club Circuit: the Formula 3 requires it
   as well as the Cigar Classic, so no car is ever for sale before a track it may drive
   (`tools/test_progress.luau` checks every car's requirements against its `minTrackTier`).
   `tools/test_physics.luau` laps every allowed car on the Dirt Track and the Kart Circuit (the
   Cigar Classic included) and fails if one runs its centre past the track edge.
5. Track ladder: Dirt Track → Kart Circuit → Club Circuit → National Circuit → Championship Circuit (the shared Grand Prix circuit is separate).
   Each new layout pays more per second than the last, even before you upgrade the car.
6. Hire up to 5 AI drivers (owner, 2026-12-01; `Economy.MAX_AI_DRIVERS`). The Reserve Driver
   unlocks with the Shifter Kart (Rental Kart + Kart Circuit); the second, third, fourth and fifth
   each need only the one before, so all five are for sale from the kart days on and their pad
   is one spot in the HQ (Land ROLE `driver`, a strict chain). They are spread evenly round the
   lap, driver k `Economy.aiStagger(k, n)` = (k-1)/n of a lap ahead (`Services/AIDrivers` pays
   and `Controllers/GhostCars` draws on that one clock; `tools/check_tracks.luau` keeps five
   ghost cars at least 40 studs apart on every tier). On another player's plot the client works
   out the lap path and speed profile from 1,400 studs, then brings the cars in one a frame within
   900 (each posed the frame it appears, staggered by the final driver count); past 1,000 they
   leave the scene (no engine voice) and come back as they were, and only past 1,800, a changed
   driver count or a removed plot are they destroyed. At most one piece of this work runs a frame
   (2026-12-02, outdoor audit PERF-5: the lap, the pace and all five cars came in one frame, a
   hitch for each plot along the promenade). Prices are hand-tuned with `tools/sim.luau`
   so early drivers help without collapsing the season (the plot maxes 14% sooner than with two).
   The Reserve Driver is $4,000 (was $11,000 until the 2026-12-02 pacing pass, `docs/TIME_TO_MAX.md`
   fix 1): passive income is what brings young players back, so it comes right after the Kart
   Circuit, before the Shifter Kart:

   | Driver | Price | Greedy sim hires at | One driver's pay then | Pays back in |
   |---|---|---|---|---|
   | Reserve | $4,000 | 9:03, Kart Circuit, with the Rental Kart | $31 a second | 2.2 min |
   | Second | $60,000 | 23:27, Club Circuit, with the Cigar Classic | $280 a second | 3.6 min |
   | Third | $400,000 | 36:27, National Circuit | $989 a second | 6.8 min |
   | Fourth | $3,000,000 | 48:42, Championship Circuit, just before GP-1 | $4.6K a second | 11 min |
   | Fifth | $20,000,000 | 70:34, the season's last buy | $7.7K a second | 43 min |

   Real players (`tools/sim_players.luau`, median): a casual kid hires the Reserve Driver after
   0:26 of play on about day 4 (was 0:45, day 7), a regular after 0:19 on day 1.

   A save from before 2026-12-01 (save version under 5) whose plot is complete once the Third,
   Fourth and Fifth Drivers are counted is given them on load (`SaveMigrate.grantDrivers`, no
   cash), so a finished plot keeps its New Season; a save still short of other items hires them
   like anyone else.

   They lap your track in your best car and pay each lap straight into
   your cash (`Services/AIDrivers`; there is no Team Vault any more: a balance an old save held
   is paid into cash once on load). Their rate, `Progress.aiRate` (drivers x AI lap cash / the
   car's lap x 1.15), is the cash panel's "+$x/s" and the only per-second figure on the HUD; it
   does not show before the first driver. Offline they earn 25% of it for up to 8 hours, paid in
   on join once the game-pass check is done (2x Cash and VIP count; at most 30 s extra wait).
   **Lap cash from upgrades.** Every upgrade with fans, sponsors or prestige points (the junk
   clearing, cones, hay, Yard Lights, start line, chairs, signs, bleachers, kerbs and the rest,
   land and HQ upgrades too) adds its points as a percentage to every lap's cash, player and AI
   (`Economy.lapCash`). Points add up, so each upgrade is a fixed step: its pad shows it as a
   green "+$x PER LAP" line under the name (`Progress.lapGain` in your best way round the current
   track, without a timed boost; in Season 1 the Dirt Track ones are +$2 to +$8 a lap on a $62 to
   $160 lap).
   **Lap records** on the plot tracks are kept per track, whatever the vehicle or on foot
   (`bestLaps[trackId]`, `bestLapCars[trackId]`; save v4 merged the old per-car bests, keeping
   the fastest). The lap panel's BEST, the purple sectors, the timing tower and TRACK RECORD all
   use the track's record, so swapping car never resets it; beating it plays a small toast.
   Laps are judged, stored and sent in the whole milliseconds the HUD shows (`Util/LapRecord`):
   a lap is a record only when it moves the shown best by at least 0.001 s (play-test
   2026-11-23: a lap a fraction of a millisecond quicker showed TRACK RECORD while the saved best
   on screen stayed the same).
   Only a **clean** lap (never past the edge, `Services/Laps` CLEAN_MARGIN) can set a lap record
   or a sector best: the insides of the bends are open, and a lap cut across the kerbs and grass
   still pays (without the streak) but its time is not kept, so shortcut laps cannot hold the
   record. A lap that went round but was not counted puts the clean streak on the lap panel
   back to 0.
7. Once you own any vehicle, **race the Grand Prix** every 15 minutes for prize cash. The circuit
   is driven only in these races.
8. Complete the plot, pay the New Season fee, rebirth: +0.8x lap cash per season (additive),
   new gated content each season up to Season 4. Seasons 5 to 10 add no items; each of those New
   Seasons unlocks a season trim and its season trophy instead ("Daily challenges and season trims").

## Grand Prix
- **Schedule.** The first race starts 4 min after a server boots, then one every 15 min.
  **GO TO RACE** opens one minute before lights out (`Races.ENTRY_LEAD`): it takes you to the hub,
  the race lobby on the infield plaza (a plot car is put away; already on the plaza, nothing
  moves) and opens the car picker, where you choose which of your own ground cars to race; you
  can change it until the grid forms 17 s before the start (43 s of entries). The grid uses the picked car (or your fastest if it was lost since). The event is
  drawn by weight:

  | Event | Laps | Prize mult |
  |---|---|---|
  | Sprint Race | 2 | x1.0 |
  | Grand Prix | 3 | x1.4 |
  | Feature Race | 4 | x1.8 |
  | One-Lap Shootout | 1 | x0.8 |

- **Grid.** Up to 12 cars. Each entrant brings their fastest owned ground vehicle (bikes count;
  on foot cannot enter). The whole starting order is drawn at random every race, in every event:
  every entrant and every AI rival draws a box anywhere from pole to the back, with no order by
  car speed, entry order or skill (`Races.gridSlots`; owner, play-test 2026-11-23: "the player
  always starts first"; 2026-12-03: "make the starting position in the races random". Until then
  the AI filled the boxes left over from the front back, slowest car first). Fictional AI rivals
  keep every field full at 8 cars: AI = 8 minus the players who entered (`Races.aiFill`; owner,
  2026-12-05: "i want the race full always"). The rivals drive on cars one rung either side of the entrants' on the cash ladder
  (`Races.aiVehicle`). A Robux car counts as the rung above the top: a rival drawn round a Hypercar
  entrant drives the GP-1 Champion or a Hypercar, so no rival ever drives a Robux car its entrant
  is not in.
- **AI rivals' pace** (owner, 2026-12-03: "make the other npcs better drivers"; `Races.AI_*`).
  An entrant's skill is the ideal lap of the car their circuit best was set in over that best
  (0.86 before they have one). Each rival draws a pace from 7% slower than the median entrant's
  skill to 2% quicker than it (`AI_SKILL_SPREAD`), as a share of the ideal lap of the entrant's car
  it was drawn round, and drives that lap time in its own car (`Races.aiSkill`, inside 0.62-0.985
  of its own ideal), so a rival a rung up is not out of reach and one a rung down is no pushover.
  Its speed profile loses the time where a driver does: in the corners and the braking for them,
  a little everywhere, with the straights close to the car's top speed (`SpeedProfile.build` with
  a skill under 1: at 0.85, 91-94% of the ideal's top speed and 68-81% of its slowest corner
  speed). It reacts to the lights in 0.12-0.3 s and launches (and leaves its pit box) on 97% of
  the car's acceleration. Until 2026-12-03 the spread was 9% slower to 2% faster in whatever car
  it drew (a rival a rung up was out of reach), 0.8 for a newcomer, every profile frame was
  scaled (a rival on 0.8 drove the straights at 80% of its top speed), the reaction 0.18-0.45 s and
  the launch at the skill's share of the acceleration. `tools/test_race_ai.luau` races both rules
  on the real circuit (3-lap Grand Prix, 8 cars, 400 races a row, no tyre wear); the player's win /
  podium share and mean place, old then new:

  | Player | GP-1 old | GP-1 new | Hypercar old | Hypercar new | Rental Kart old | Rental Kart new |
  |---|---|---|---|---|---|---|
  | newcomer, no best, racing at 0.84 | 94% / 100% / 1.05 | 1% / 31% / 4.14 | 100% / 100% / 1.00 | 6% / 66% / 3.10 | 5% / 55% / 3.34 | 2% / 35% / 4.08 |
  | decent, best 0.90, racing at 0.88 | 4% / 56% / 3.42 | 2% / 36% / 4.11 | 16% / 79% / 2.62 | 10% / 68% / 3.01 | 2% / 31% / 4.16 | 4% / 35% / 3.95 |
  | decent on a good day, racing at 0.90 | 24% / 88% / 2.28 | 12% / 77% / 2.76 | 42% / 96% / 1.81 | 33% / 92% / 2.10 | 2% / 44% / 3.77 | 16% / 82% / 2.57 |
  | fast, best 0.95, racing at 0.94 | 12% / 72% / 2.84 | 6% / 55% / 3.39 | 34% / 90% / 2.11 | 18% / 84% / 2.49 | 2% / 36% / 3.98 | 6% / 61% / 3.28 |

  Every GP-1 and Hypercar row is harder than before, and every driver still wins some. The Rental
  Kart's old field put rivals in the Racing Kart (an ideal lap 17% quicker) out of reach whatever
  the player did (3.8-4.2th on average from 0.88 to 0.94); now the kart race turns on how you drive.
  A first cut (2026-12-03) topped the window at the median entrant's best, which left anyone with a
  circuit best a field no harder than before (a decent GP-1 driver on a good day won 80%); the
  review raised the top to +2%. The Hypercar columns are the regenerated 320 km/h Hypercar
  (integration, 2026-12-03); its rivals drive the GP-1 Champion or a Hypercar (`Races.aiVehicle`),
  and in the old column every ground car including the Robux ones was on the ladder.
  `tools/test_race_launch.luau` runs RaceService's own `prepareAI`
  and `pitStep` on the real circuit (reactions, launches and pit exits on `AI_LAUNCH`).
- **Start.** Cars are held on the grid (engines can rev), then five red lights come on one per
  second, hold for a random moment and go out. Holding is only enforced by the driver's client,
  so the server watches each car from its grid box through the whole 12-second grid wait and the
  lights: moving more than 2.5 studs across the ground is a jump start and costs +5 s, with the
  penalty toast shown at once (during the grid wait if that is when the car moved). Distance is
  tracked from the server's grid box too, so a car that rolls or teleports off the grid early
  gains nothing (a big move voids its first lap). A reset by the server's own guard (a car that
  fell through track that had not streamed in yet is put back on the centreline, 8 studs from its
  box, and stamped `ResetAt`) is not the driver's doing: the reference moves with the car, so it
  never counts as a jump start and does not void lap 1.
- **Race.** Progress is tracked in order along the circuit; a cut voids that lap for timing but
  does not change position. The pit lane is part of the lap, so a lap through it counts (the
  stop's time included). It has a 100 km/h (62.5 studs/s) limiter between the PIT LIMIT and END
  LIMIT lines (`Circuit.Pit.limitIn` -300, `limitOut` 290, round the boxes only) (the drive controller cuts the throttle and brakes above it; the server publishes
  the limit as the car's `PitLimit` attribute and has no speeding penalty). Car-to-car contact
  is off on purpose: each car is simulated by its own driver's client, so contact between two
  client-owned cars resolves late and would let one player wreck another's race. A timing tower shows positions and gaps. When the winner finishes,
  everyone else finishes on their next line crossing (50 s grace). The race closes as soon as no
  player is still running, so nobody is kept waiting; AI cars on track take the flag at the
  moment their run would cross the line, if that falls inside the grace. If the last player
  retires or leaves before anyone has the flag, the server first runs the AI field through the
  rest of the race at once, on the same 10 Hz model as the live race (tyre wear, pit stops, the
  flag, the 50-second grace and the 9-minute cap from lights out), so the results show the race
  the AI would have run rather than a field frozen part-way. That run-out is silent (no toasts,
  no standings updates), every AI stop in it goes ahead without waiting for a busy crew, and an
  AI lap in it can beat the retired player's fastest lap and so take the fastest-lap bonus from
  them. **Back to the hub at the flag** (owner, 2026-12-03: "as soon as I finish race boot me
  back to the hub. Like where the leaderboards are"): the moment a driver takes the chequered
  flag the server streams in the hub on the infield plaza, in front of the three leaderboards
  (`Circuit.Hub`: a random point within 6 studs of (76, 0) on the RACE LOBBY pad, facing TOP
  EARNERS, clear of the monument's flags and the planters, checked by `tools/check_circuit.luau`;
  the same spot as the spawn and the race lobby), removes the race car (the client's drive camera
  lets go), and puts them there on foot with no velocity (`RaceService` sendToBoards,
  `Lobby.spawnCFrame`). They stay entered until the race ends, so
  the held finish moments (UI/Celebrate) and the results card work as before;
  place, prize, trophies and stats are paid at the results exactly as before. Once they stand at
  the boards the race lets them go (the player attribute `RaceFinished` = the race's id;
  `Races.held` is false): the side menu, the shop, the rewards panel, PADDOCK, the tablet and getting
  a car out (VehicleService's free-roam refusal) work again while the others finish, instead of up
  to a minute (the 50 s grace and the 10 s results) standing locked at the plaza (2026-12-03
  review). The timing tower and the FINISHED lap panel give that corner back to the side menu
  (RaceHud shows the LIVE lap chip, as for anyone watching); the held finish moments and the
  results card still come. A car taken out then is the player's own and cleanup leaves it alone. When the race closes
  (the grace runs out, the cap, or the last runner finishes), anyone still running in their race
  car goes to the leaderboards the same way. The results show for 10 s (`Races.RESULTS_SECONDS`),
  then cleanup sends home to their paddock anyone still in a race car, on foot at the circuit or
  in the pits, and every classified driver on foot away from their plot who was not sent to the
  leaderboards (until 2026-12-03 this sent every finisher home from the plaza too); a driver at the
  leaderboards stays there. A driver who quits, retires or is disqualified goes home to their
  paddock as before, and one who already left in another vehicle is left alone (owner, play-test
  2026-11-23).
- **Tyres and traction** (`Config/Tyres`). Every race car's traction starts at 100% and wears
  at the 10 Hz race tick, mostly from distance and a little from cornering load: 4.9% per 1,000
  studs plus 0.75% per 1,000 studs per g of lateral load (capped at 5 g). Since 2026-12-03 (owner:
  "theres not benefit to pitting right now make it more necessary once you get like under 60%
  traction and make other AI drivers pit as well") that is 24-25% a lap in a kart and 25-27%
  in a single-seater or the Hypercar at 0.62-0.95 of the ideal profile, the same strategy for
  every class: a One-Lap Shootout ends near 75%, a Sprint goes under 60% late on its final lap
  (47-51% at the flag, no stop), a Grand Prix and a Feature reach the pit entry of lap 2 under
  60%, by 3 points or more on distance alone, so even the slowest driver is called a fifth of a
  lap before it (a first cut at 4.3% plus 1.5% per g left distance alone at 60.9% there, and a
  slow kart could miss its only stop). (Until then 0.72% plus 5.5% per g: 9-18% a lap, from 2026-11-19 when the owner found the
  old rate too fast.) Traction never falls below 40%.
  Pedal bicycles don't wear (no gauge, no call, no stop): a bicycle has to stay planted. The
  Grand Prix Motorbike is no bicycle: it wears, takes the car grip curve below and pits like a
  single-seater (on its paddock stand), so over a race it stays between the Formula 2 and the
  GP-1 as its lap does (RaceService keys the rule on the Bicycle class, not the Bike seat). Grip follows
  traction on a curve (`Tyres.grip`): close to new down to 60% traction, where the car keeps 95%
  of its grip (a GP-1 about 2 s a lap slower), then falling away to 45% at the 40% floor (25% on
  the Racing Kart, 20% on the Rental Kart: karts lose little time per unit of grip, so theirs go
  further off for a stop to pay). A GP-1 at 0.85 loses 1.3 s a lap at 70%, 1.8 s at 60%, 6.8 s at
  55%, 13 s at 50% and 36 s at the floor. The drive controller reads the car's `TyreGrip` attribute every frame and
  passes it to `Sim:setGripScale`, which scales the tyres' peak friction and the Full-assist
  steering and yaw caps. Under 60% traction the team calls **BOX BOX** (`PitCall`) in any race
  while a stop can still come before the final lap (this lap's pit entry is still ahead, or the
  next lap is not the last), and not once the leader has taken the flag: in practice on lap 2 of
  a Grand Prix and laps 2-3 of a Feature, never in a Sprint or the One-Lap Shootout.
- **Pit stops.** Each team has one box in front of its garage on the pit lane and one crew of six
  mechanics in team colours (`Services/PitService`, drawn by `Controllers/PitCrew` on every
  client). Driving into the pit lane brings the crew out to your box; stopping in it (2 studs of
  slack, under 2 studs/s, still in the car) starts a 5 s stop (`Tyres.STOP_TIME`): the car is
  held, the server jacks it up 0.45 studs (a bike 0.3 on a stand) from 0.45-0.75 s, the old
  wheels come off at 1.35 s and the new ones go on at 2.55 s (the car's own wheels are hidden
  locally meanwhile), the car comes down at 4.15-4.45 s, the lollipop goes up at 4.55 s and the
  car is released at 5 s on 100% traction (GO GO GO). Moving more than 3 studs or getting out
  cancels it ("Pit stop abandoned: no new tyres"); reset is off during a stop. One stop per
  visit to the lane, and one car per crew at a time (CREW BUSY while a team-mate is served).
  The car pulls out forward and across to the fast lane, so the crew wait clear of that path
  and walk back in once it has gone; crews are built within 480 studs of the camera, animated
  within 360 and not redrawn once they stand settled in the garage. A stop costs 9-10 s in a kart and 13.5-15 s in
  a single-seater or the Hypercar (from the lane entry until back on the profile: the limited
  lane, braking into the box, 5 s and back up to speed; measured on RaceService's own pitStep by
  `tools/test_race_launch.luau`). From the pit entry under 60% with the final lap still ahead a
  stop gains 4-39 s (more the lower the traction); with tyres that stay above 60% to the flag it
  loses its whole cost. Over a whole race at 0.85 the planned stop (end of lap 2) gains 21 s in a
  Rental Kart, 18 s in an F2 or GP-1 and 10 s in the Hypercar over a Grand Prix, and 34-60 s over
  a Feature; a stop in a Sprint loses 8-11 s. In the Feature only lap 2 works: a stop at the end of
  lap 1 or 3 leaves a three-lap stint that runs into the floor and gains 26-29 s less (20-22 s
  less in the Hypercar). A player sliding about on worn tyres loses more
  than the ideal profile does, so for them the stop pays more.
- **AI rivals pit too.** In any race each AI car (not AI bicycles) plans one stop by the players'
  rule (`Tyres.stopLap`): at the end of the first lap whose pit entry it reaches under 60%, if
  that is not the final lap; 25% of them a lap early and 15% a lap late, team-mates on different
  laps, but only onto a lap whose stop loses at most 3% of a lap more on worn tyres than its best
  (`Tyres.AI_SPREAD`, `Tyres.raceLoss`). So the whole field stops in a Grand Prix (team-mates split
  between the end of lap 1 and of lap 2, which differ by 0.1-0.6 s) and a Feature (all at the end
  of lap 2, team-mates together), none in a Sprint or the Shootout. Until 2026-12-03 only in
  races of 4 laps. It drives the pit lane at the limit to its own box. If the crew are busy with
  a team-mate as it reaches the pit entry, it goes a lap later when that lap is as close to its
  best, otherwise it goes in and queues 26 studs short of its box until they are free (up to 8 s,
  then leaves without tyres; a review of the first cut found that moving the Feature's lap-2 stop
  to lap 3, like a variety roll to lap 1 or 3, put the car on floor grip for most of a lap). At
  the box it waits for a busy crew (up to 8 s, then leaves without tyres), sits lifted for 5 s with its crew working and rejoins its profile. Its pace
  follows its traction (`Config/TyrePace`, generated by `tools/gen_tyres.luau`). No AI stop
  starts after the leader takes the flag. RaceUpdate standings carry `tyre` (traction %),
  `pits`, `pit` (the stop phase) and `v`, so GhostCars drives rivals down the lane and lifts
  them on the jack.
- **Lap floor.** No lap counts faster than 0.8 of the car's ideal lap (`LapTimes.GP`; the flying
  car's old lap-board entries take the GP-1's; it can no longer race). The best racing line is about 0.86 of
  the ideal, so only a client moving its car gets under it. In a race such a car is disqualified: no prize, no fastest lap (it passes to the next best), no record
  bonus; the race car is removed and the driver sent home, as QUIT RACE does. The lap boards apply the same floor when they submit, load and read, so a faked lap
  never shows. Plot laps use 0.75 of `LapTimes.Plot`.
- **Classified** = took the flag, or still running with half the laps done when the race is
  called. The results card shows the place for both (CLASSIFIED in the time column) and RETIRED for
  the rest; the timing tower shows OUT for a retired car.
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
  0.55, gravel 0.45 with extra drag; the Dirt Track's dirt and its berms carry a `Grip`
  attribute of 1.0, against 0.9 for plain Ground, and the 1.3 rolling drag still applies).
- **Wheel contact.** Spherecast ignores parts it starts inside, so each wheel also casts a ray
  (cast length + radius) and takes whichever hit is nearer; without it a wheel whose sphere
  starts inside the road falls through to the ground below. Every 0.5 s a car that is upright
  and nearly still (< 3 studs/s) checks its chassis height over the road and lifts itself back
  to ride height if it sits more than 0.25 studs low (a spawn whose wheels landed underground).
- **Hitch-safe suspension** (2026-11-20, the owner: "rubber bandy... it glitches when I drive
  fast", seen as the picture stuttering). Measured in Studio Play on the plot, in free roam and in a
  Grand Prix at up to 160 studs/s: the driver always owns the car, streaming never pauses it and
  no server code moves it. The stutter was long frames (up to 246 ms; Roblox then simulates at
  most 1/15 s in that frame), and each one also bounced the car: the suspension's frame-rate
  stability cap (`STAB_K`) scaled the whole spring, so on a long frame the static compression
  that holds a fast car up against its downforce lost most of its force, the car sank and then
  bounced (a GP-1 at 2.7 studs/s vertical and 0.26 rad/s pitch after four 1/15 s frames). Now the
  cap acts on the spring's swing about a compression tracked over 0.25 s (`XREF_TAU`), and the
  static part takes the cap of a frame time tracked over 1 s (`DT_SLOW_TAU`): a short hitch keeps
  the full support (GP-1 0.34 studs/s, 0.05 rad/s), a lasting low frame rate is capped as before,
  and at a steady frame rate nothing changes (every `test_physics` number is the same).
  `test_physics` checks every vehicle through such a hitch at 75 % of vmax. In Studio (GP-1 at
  146 studs/s, four 70 ms frames injected) the old code bounced at 2.48 studs/s and 0.56 rad/s, the
  new code 0.77 and 0.05.
- **Phone frame rates** (2026-12-02; phones sit at 15 to 24 fps in the open world). The sim's
  frame time is capped at 1/20 s (`MAX_DT`), raised toward 1/15 s (`MAX_HELD_DT`) only while a low
  frame rate lasts (`dtSus`, the frame time tracked over 1 s, `DT_SUS_TAU`): Roblox holds a frame's
  force for up to 1/15 s, and a 1/20 s sim under-predicted it, so the Motorbike porpoised 2.9
  studs and lost a fifth of its top speed at 15 fps. A short hitch keeps the 1/20 s cap.
  The rest of the suspension rules:
  - The stability cap is `STAB_K` 1.0 (was 1.6, which let the karts' short stiff suspension go
    unstable under drive torque at 20 to 24 fps: all four wheels left the road on a cycle).
  - A wheel's compression rate is its patch's velocity into the contact plane over up's share of
    the contact normal, not the velocity along the car's up: along up, a car pitched at speed read
    its forward speed as the wheels moving, and the damper put load on or took it off.
  - The 12 x static load cap holds the spring and bump stop part only, and the damper acts on top.
  - The bump stop gives back only 10 % of its force while the wheel extends again
    (`BUMP_RETURN`, faded in over 0.5 m/s of extension speed, `BUMP_FADE`, so a car that downforce
    holds in the stop never chatters).
  - The downforce the cap leaves the spring short of is fed straight in, like the preload
    (`aeroShare`: each wheel's share of its axle's downforce). At a lasting low frame rate the
    static part takes the cap too, which is far under 1 once the bump stop's stiffness counts, and
    a Grand Prix car's downforce (about 3 x its weight at top speed) sank it through its travel
    onto its chassis box: a GP-1 at 20 fps scraped its floor along the road 79 % of the time and
    lost about 2 % of its top speed to the box's friction. Now every car stays close to its 60 fps
    ride height at 15 to 30 fps (GP-1: 0.40 studs of chassis clearance at 60 fps, 0.31 at 15) and
    keeps its full top speed.
  - A hard landing: a wheel that goes past its whole travel between two frames, or will pass it
    within this frame even at the 12 x cap, is on its hard stop, which Roblox's collision of the
    chassis box takes mid-frame. Until it is back inside its travel it lifts its corner out at no
    more than 1 m/s a frame (`LAND_RETURN`; a closing speed counts as stopped by the chassis).
    The spring held for a whole 1/24 s frame after the chassis had stopped the fall threw a car
    dropped 10 to 20 studs back up 1.2 to 5.3 studs at 15 to 24 fps.
  `test_physics` checks every vehicle flat out at a steady 30, 24, 20, 17 and 15 fps on the
  asset-length chassis box (no hop, no wheel off the road, top speed within 1 % of 60 fps', the
  chassis box never on the road and at least 0.1 studs off it), on a folded road (the slope turns
  by 0.015 every 27 studs, like the open-world road) at 30, 20 and 15 fps (the box never under the
  road), and dropped 3 to 20 studs at 60, 30, 24, 20 and 15 fps (under 0.35 studs of rebound, no
  tipping).
- **Resync** (`Sim.resync`): when the car keeps its speed through a change the sim did not see
  (the client's safety net lifting it out of a streaming hole, a snap it did not stop for, play
  resuming after a streaming pause), the tyres and springs start fresh but the wheels roll at the
  road speed and the automatic box takes the gear that suits it, with the engine at the matching
  speed (the manual box keeps the driver's gear). `reset()` left it in first with the wheels
  stopped, so a Motorbike at full speed sat in first for 3 s. A server move stops the car, so it
  still resets.
- **Specs** are real-world-plausible (an F1-class car is ~800 kg, ~1000 hp, 8 gears, 4–5 g in
  fast corners; karts ~1.5–2 g; bikes ~1.5 g, the Rental Kart ~1.77 g), tuned so every car's top speed matches the ladder.
- **Assists.** Full (traction control, ABS, stability, steering help, auto gearbox), Standard
  (TC + ABS + a grip-limited steering lock) or Pro (none). Gearbox Auto or Manual.
- **Assisted grip** (Full and Standard, cars; 2026-11-19, the owner: "super grippy, no skidding
  unless I press the handbrake"). The lateral tyre force is `ASSIST_LAT_GRIP` (1.3) times the
  real tyre's, capped at 85 % of the static rollover limit (half track over CoG height), so the
  narrow karts keep their real tyres and never tip over (`VehicleSpecs.assistGrip`). The
  envelope uses it too, so AI pace, the lap-time tables and the economy match. Pro and bikes keep
  the real tyres.
- **Grip-limited lock** (Standard and Full, cars). The front wheels point a slip allowance past
  the way the front axle is actually moving (from the body's own motion, so no tyre lag; the
  first version fed the cap from the lagged tyre slip and wobbled). It clamps the lock, so a
  part-way stick still steers what it asks for. Standard's allowance is 0.85 of the peak slip
  (`spec.steering.slack`), just under where a tyre squeals and marks (0.9), so a held lock never
  skids; Full holds 0.85 too. **Stability control** (Standard, cars except karts, off while the
  handbrake is held): yaw past the kinematic rate is damped (`CAR_STD_YAW_*`). **Traction
  control** on Full and Standard reads the friction circle and the driven tyres' combined slip,
  holding it under 0.85 of the peak (`CAR_TC_RHO`), so the unloaded inside rear never spins up out
  of a bend. A kart's solid axle scrubbing its inside rear makes no squeal or marks. The handbrake
  still slides the car (GP-1 rear slip about 38 degrees on a flick at 40 % of top speed).
  Open-wheelers have 8 % more lateral grip on the rear tyres and karts 20 % (`tyre.rearBias`).
  `tools/test_physics.luau` holds full lock at 35/55/75 % of top speed, at a steady speed and flat
  out on W: no spin, the GP-1 family at least 1.7 g (measured 2.3-4.0 g) keeping 85 % of its speed,
  a steady yaw rate, and no skid (at most 0.15). Pro is unchanged.
- **Apex Hypercar** (2026-12-03; the owner: it turns too wide, and "they are paying for that car,
  it should be ridiculously over powered"). Why it turned badly: 26 degrees of front lock on a
  10.9-stud wheelbase (the GP cars' length) gave a 24.7-stud circle at a crawl, 2.6 times the
  Rental Kart's 9.5, and at speed it was the heaviest top car (1250 kg) on the least grippy tyres
  (mu 1.5, and its CoG height capped the assisted grip at 1.3) with the least downforce for its
  weight, so it cornered like a Formula 2 (2.06 g on the 60-stud pad, 2.66 g in fast bends). Now:
  - **Four-wheel steering** (`spec.steering.rear`, `VehicleSpecs.rearSteer` / `wheelSteer`): the
    rear wheels turn against the front by 0.65 of the front angle up to 20 studs/s, easing to
    straight at 55 (so a fast bend is the front wheels' alone, as before), 40 degrees of front lock,
    and every wheel points round the one turning centre (Ackermann; parallel wheels at that lock
    scrubbed and stalled it). Full-lock circle (CoM path, Standard, keys) 8.6 / 8.8 / 9.1 studs at
    6 / 10 / 16 studs/s against the Rental Kart's 9.5 / 9.6 / 9.7 (was 24.7 / 25.1 / 25.8). The
    yaw-rate assists take the front angle less the rear as the kinematic steering. VehicleFX turns
    the rear wheels too (on other players' screens from the car's yaw rate). No other car changes.
  - **Grip, power, brakes:** 1050 kg, 1100 kW through all four wheels, tyre mu 2.1, CoG 0.27 m
    (the assisted grip back to the full 1.3), downforce clA 6.0 on stiffer springs (3.3 / 3.5 Hz,
    so it keeps the GP cars' ride height at 15 fps), brakes 6.5 g, steering 40 degrees at rest to
    10 at top speed. Top speed 200 studs/s (320 km/h), past the GP-1 Champion's 185.
  - Measured (`tools/test_physics.luau`, against its old numbers and the GP-1 Champion): 0-100 in
    1.50 s (was 2.25; Champion 2.52), 100-0 in 16.8 m (24.6; 19.4), the 60-stud pad 3.00 g at 63
    studs/s (2.06 at 52; 2.47 at 57), the old fast radius (246 studs) 7.2 g at 196 studs/s (2.66 at
    121; 5.1 at 165), held full lock at 75 % of top speed 4.8 g (2.9). Every stability check (held
    lock flat out, slalom, hitch, 15-30 fps, drops) passes: no spin, no skid, no wobble.
  - It laps every track quickest (`Config/LapTimes`, regenerated): Grand Prix circuit 46.5 s
    against the Champion's 50.9 (48.3 and 53.0 before the corners were eased, 2026-12-03). It earns like your best earned car, never more: per lap its
    multiplier is that car's, scaled down by how much quicker it laps that track
    (`Progress.lapMult`), so per second it earns what your best car would (it used to earn up to
    17 % more a second on the Dirt Track for lapping faster at the same per-lap pay).
  - AI rivals race it only against a Hypercar entrant: the Grand Prix AI ladder (`RaceService`
    ladder) holds the cash cars only and a Robux car counts as the rung above its top
    (`Races.aiVehicle`), so a Heritage '76 entrant never meets an AI Hypercar that would lap them,
    and a Hypercar entrant's rivals drive the GP-1 Champion or a Hypercar at a pace drawn round
    theirs (`Races.aiSkill`). Integration 2026-12-03: the Hypercar lane's first rule (the top of
    the cash ladder only) left a Hypercar entrant's rivals capped at a GP-1 Champion's best lap,
    slower than a decent Hypercar driver, which undid the race lane's harder field (a decent
    driver on a good day won every race in `tools/test_race_ai.luau`).
  - The body is narrower where the centre tub runs between each pair of wheels (`BodyKit`
    hypercar: the tub's half-width there comes from the inside wheels' full-lock angles, 52 degrees
    front and 36 rear, plus 0.12 of air), so a full-lock U-turn shows no tyre in the tub;
    `tools/test_wheel_clearance.luau` turns every wheel to full lock and checks it.
- **Hill-hold** (`DriveController`, every mode, ground vehicles; added for the island's 10 %
  climbs). A car stopped on a slope (under 1 stud/s, ground more than 0.5 % off level, so an idle
  car holds on the 1.55 % gate plazas too) with no throttle holds on its brakes through the existing `hold` input; it lets go if it still slides
  faster than 6 studs/s. A brake held since the car was moving keeps the hold; after 1.5 s of
  that, once a session, a toast says "Hill hold is on. Let go of the brake and press it again to
  reverse." A fresh press at a standstill reverses, as before. With the manual gearbox in neutral or reverse
  nothing holds. `VehiclePhysics` is unchanged.
- **Bikes are not cars.** Two wheels on the centreline with a roll stabiliser and a visual lean;
  the "engine" is the rider at constant power (`VehicleSpecs.RIDER_DRIVE_PITCH` keeps the front
  tyre steering under hard pedalling, and `RIDER_BRAKE_PITCH` 0.8 keeps the rear loaded under
  hard braking). Rusty Roadster tops out at 41 studs/s (66 km/h), Carbon Sprint at 47
  (75 km/h): faster than any sprint on foot, slower than the Rental Kart (50) in a straight
  line. On the 300-stud Dirt Track oval the 6-DOF laps (`tools/test_physics.luau`, which checks
  the order) are Rental Kart 9.15 s, Carbon Sprint 9.35 s, Rusty 9.63 s, against 10.74 s for the
  quickest clean Carbon Spikes sprint (10.45 s with Turbo Shoes). The ideal laps the economy pays
  by (`LapTimes.Plot[0]`) are Rusty 9.44 s, Carbon Sprint 9.06 s and Rental Kart 9.12 s: the
  SpeedProfile envelope ranks the Carbon a hair ahead of the kart there, the real physics does
  not, and the kart pays x4 a lap regardless. The Rental Kart also out-laps both bikes on the
  Kart Circuit; from the Club Circuit on, the Carbon Sprint is the quicker of the two round a
  lap. Bike tyres corner hard (Rusty ~1.52 g, Carbon ~1.56 g; trimmed on 2026-11-20 from 1.74 /
  1.69 so the kart's grip still beats the bikes' quicker launches round the short oval) with
  longitudinal peaks of 1.45 / 1.52 g, so braking stays endo-limited.
- **Bike traction.** A bike holds its line: on the Dirt Track's dirt the Rusty corners at
  1.2-1.5 g (19 studs/s at r12 to 32 at r29) with no tyre skid at all, and full lock, hard
  braking and braking in a bend never slide or spin it. The rider does it, at every assist
  level, Pro included:
  - the steering lock is capped at the kinematic angle that uses 0.95 of the tyre grip in fast
    bends and 0.77 in slow hairpins (blended between 6 and 14 degrees), plus 0.1 of the peak slip
    angle; full brake takes 0.7 off the grip it may use, and the lock (whichever binds, the grip
    cap or the bars' own lock) eases back when the rear slip passes 0.5 or the front slip 0.8 of
    its peak. Both bikes' bars turn 1.1 times further in tangent (`VehicleSpecs.BIKE_MECH_TIGHTEN`),
    so since 2026-11-22 their tightest circles are about 9% smaller at 6 to 18 studs/s, with the
    same no-skid limits (`tools/test_physics.luau` checks the circles against the old ones);
  - a yaw-rate controller holds the bike to the steering's kinematic yaw rate (capped at 1.05
    of the tyre friction);
  - traction control and ABS are always on, acting on the combined slip at 0.9 of the limit;
  - the brakes are capped ahead of time (each tyre at 0.85 of what its cornering force leaves,
    and the total so the braking pitch never unloads the rear past that), so the rear never
    locks;
  - the cornering tyres are stiff (Pacejka B 22, peak slip about 5 degrees).

  The same lock constants feed SpeedProfile (`VehicleSpecs.BIKE_LOCK_*`), so the ideal laps
  match the ride. A planted bike makes no squeal, marks or smoke on loose ground (VehicleFX
  caps the bikes' speed-based dust term below the skid thresholds); a real slide still does.
  `tools/test_physics.luau` checks bends for skid, and full lock and brake stops at Standard,
  Pro and Full.
- **Grand Prix Motorbike** (2026-12-01). A modern prototype racer, kind "Bike" like the bicycles
  but with an engine (no `engine.rider`): an inline four, 190 kW, 17,500 rpm redline, six gears
  shifted by a quickshifter (always the automatic box, like the bicycles), slicks (mu 2.05),
  winglet downforce (clA 0.5) and 62 degrees of lean. Top speed 151 studs/s, 0-100 2.5 s, 100-0
  in 22.5 m, 2.1 g on the 60-stud skidpad and 2.5 g in fast bends; between the Formula 2
  and the GP-1 round every plot track it may use (6-DOF bot: National Circuit 36.1 s against
  36.6 / 36.1, Championship 39.0 against 39.3 / 38.4). What changed for it, with the bicycles
  bit-for-bit the same (their `clA` is 0 and the rider keeps its own rules): the rider's grip
  limits count the downforce, the braking envelope uses the bike brakes' 0.85 share and a stoppie
  limit, the bend reach counts the downforce, and the 1-degree lock floor is made speed-aware
  (`BIKE_LOCK_FLOOR_USE`, at most half the grip; a bicycle never reaches the speeds where it
  binds) so a full-lean stop at 135 studs/s no longer skids. `tools/test_physics.luau` rides it
  at every assist level: full lock at 20-100, brake stops from 45 / 90 / 135 straight, at full
  lean and turning in, and laps every allowed plot track. On the HUD it keeps the tacho, the
  gears and the rev lights (the bicycles' panel is for a pedalling rider only); the touch gas
  button reads GAS. Its voice is a screaming four (redline pitch 2.5, past every car but the GP-1
  Champion, with some rasp), far from the Formula 4's mellow one, and it pops on upshifts like
  the GP cars. Body (`BodyKit` moto, an original design, no number or logo; redone 2026-12-01
  after the owner's play-test, "it needs to look like a moto gp bike like super techy", as a
  sculpted-aero factory prototype, polished from three concepts, then reworked six times against
  the critic's lists; round 7 made bold against the round-6 critic, who still read "a sci-fi or
  anime cyber-bike"): long, low and forward-leaning. The fairing is lofted from few, wide panels:
  every station of the nose shares fixed face angles (35, 80 and 113 degrees) and a shared rake,
  so neighbouring stations make planar quads and the shell lights as smooth broad panels, not a
  coarse faceted egg. The nose is a narrow, tall, pointed beak raked forward over a crisp carbon
  chin, with a ram-air slot at its tip inside a sharp body-colour surround (nothing hangs under
  it: no splitter, no pin, no outline, no "eyes", no V notch at its top) and a Secondary stripe
  on the beak's top; a smoked bubble screen rises from the beak's top to a crown at its open back
  edge, with a matte dash under it (no glow); the clip-ons end in carbon bar-end sliders with
  alloy levers tucked inside the fairing's outline (no lever guard). Aero: a stacked wing box
  either side of the nose, three carbon aerofoils that each taper in chord from 15-17 cm at the
  root to 9.5-11.5 cm at the tip behind a thicker rounded leading edge, pitched 8, 16 and 24 degrees, swept back 12
  and drooping 9 degrees, their tips tied by one carbon end plate, so it reads as one cambered
  wing box rather than a comb of planks (round 7: no Gurney tabs, which read as gold pins; no
  lower box). One continuous side fairing runs from the beak to a raked trailing edge behind the
  rider's knees with a Secondary side flash and arrow, a recessed hot-air outlet with four
  carbon-weave louvres, a row of five gills, a raised Secondary side pod with an LED strip on a
  carbon ground-effect shelf, a carbon side panel low on the fairing and a carbon belly pan with
  four weave ribs (round 7: no tape, so no trim underline, carbon shut line, void diagonal or knee
  insert); behind it the frame's dark side plates, the swingarm pivot bolts and the rear shock's
  gold spring, and a closed seat unit (carbon side covers with a dark vent). The top line falls
  from the screen over a narrow tank hump (fixed face angles and a ridge, no knee pads or airbox
  cover) and rises again along a long tail wedge to a sharp tip: carbon underneath, Primary sides
  with a Secondary flash, three plain carbon "stegosaurus" fins along each lower flank, a blank
  race panel, three dark outlets, a camera pod, a dark GPS dome, an LED strip along its crease and
  a flush red light under the tip.
  Mesh body (2026-12-02, owner: "Try a mesh body"): the shapes above are now smooth meshes
  (`MotoMesh`, baked at server start, 11 body channels and 5 per wheel, about 32k body and 10k
  wheel triangles): a Catmull-Rom loft for the fairing with crease lines at the chin, the widest
  line and the beak ridge, shoulders flared to 0.23 m so the fork tops, top clamp and clip-ons sit
  inside it; a lofted tail; a double-faced smoked bubble; three NACA winglets a side, staggered,
  drooped 12 degrees and swept 20, tied to a leaning carbon end plate with an LED strip, on a
  lofted root pod; raised Secondary flashes, a Trim pinline, carbon louvres, gills and outlets as
  thin patches on the shell; a lathed titanium can with a burnt tip. The wheels are mesh slicks,
  split seven-spoke rims with a "Light" pinline, steel discs and gold carriers; forks, calipers,
  clip-ons, swingarm, shock, frame plates, hub and sprocket stay parts, and the rider is
  unchanged. Grips, pegs, seat, axles and the footprint are round 7's (pinned by
  `tools/test_moto_mesh.luau`). If the mesh APIs are off the part body below is built.
  Livery: a Primary body with a few deliberate Secondary graphics (the beak stripe, the side flash,
  the side pods, the tail flash) and no pinstripes (round 7: the yellow pinstripes and the frame
  and swingarm pins went). Every team reads on it through channels `BodyKit.paint` works out from
  the three team colours: "Light" LEDs (Neon) in a team colour that stands out on the body (the
  Secondary when it is bright and far from the Primary, else the Accent: white on Red, red on
  Blue, sky blue on Orange, teal on Silver, gold on Green, white on Pink), on the light strips and
  on the rims' thin pinline, so the wheels carry the team colour too; "Tone" on the lower flanks,
  a lighter shade of a dark body (navy to royal blue, black to gunmetal), the body colour itself
  on a bright body; and "Carbon" on the chin, belly, side panel, wing boxes, tail underside,
  swingarm and covers: a dark neutral SmoothPlastic (33, 34, 38), lifted only a little (42, 44,
  50) under a dark body so it never reads as grey primer. Gold upside-down forks down to black
  axle clamps, gold radial calipers, a slim carbon brake scoop tucked against each caliper (two
  parts, raked nose-down; round 6's big duct read as oversized), a carbon mudguard hugging the
  front tyre, fender winglets; twin 355 mm floating front discs (a bright steel ring 24 mm deep
  round a dark carrier and a gold boss, three parts a disc), rounded slicks on seven split-spoke
  dark rims; a carbon swingarm under a body-colour aero cover with a Secondary flash, four carbon
  weave ribs behind it and a small winglet, the carbon "spoon" ahead of the rear tyre between
  carbon cheeks, the rear caliper on a hanger; a short, fat titanium can out of a carbon shroud
  under the tail with an alloy ring, a carbon end cap and a heat shield. The rear disc and
  sprocket sit between the spokes' and the hub's faces inboard of the swingarm. The AI rider
  figure (`motoRider` in BodyKit) keeps the round-5 joints (a real rider's proportions, about
  1.75 m standing) in a full race tuck: hips back on the seat pad, a flat back along the tank,
  the helmet tucked behind the screen's crown, elbows inside the fairing's width, knees on slider
  pucks, boots on the pegs. Round 7 builds it from smooth ellipsoids (a SpecialMesh sphere per
  segment, matte, tapered at the ends) instead of round cylinders, so the limbs read as padded
  leathers rather than pool noodles, and dresses it in a Secondary suit with Primary shoulder and
  upper-arm blocks and a Primary helmet with a Secondary stripe, so the rider stands apart from
  the bike (round 6's red suit blurred into the red bike). **Part budget: about 898** (895
  visible on the bike, the rider 24 more, 922 together; concept B came in at 805, the first
  polish 706, round 2 773, round 3 807, round 4 881, round 5 956, round 6 926; round 7 came in 28
  under: the front discs went from twenty segments and five bobbins to three parts each, the tape
  decals, pins and Gurney tabs went, the brake duct became a two-part scoop, and the wing boxes'
  end plates and the beak stripe came in). It stays under the hypercar (965) and it is one vehicle
  per player; faces nobody sees (under the tank hump, under the seat pad) are culled. Anything
  new on the body comes out of that budget. It is 6.67 long, 3.24 tall (the screen's crown) and 1.93 across the bar ends (so the collision
  chassis is about 1.7 wide). The rider's feet stay on the pegs (CrankRadius 0, no crank) and
  RiderRig pitches the torso down to the low clip-ons, the tuck. A ghost or AI motorbike leans to
  its spec's 62 degrees (a bicycle's ghost 34). Parked: its own paddock stand in front of the HQ,
  12 studs east of the Carbon Sprint's, nose to the building (`GarageSlots.STANDS_MOTO`, X 48,
  nose Z -229.3, pad Z -232.6 under the bike, its rim clear of the glazing) at every track tier
  and HQ stage, never an overflow row; the MotoStand layer builds front and rear paddock stands
  either side of it (outside its clearance box), ground rails and its name plate.
- **Riding a bike.** No handbrake, no gears, no engine sound; W pedals, S brakes, A/D steer
  (touch: PEDAL and BRAKE only). **E gets off** (gamepad Y, the touch GET OFF button; X still
  works): the bike parks where it stopped, anchored and stood upright on the ground under it
  (`VehicleService` standParked, so it never hangs mid-air off a jump), and its **Ride** prompt
  (E, gamepad Y or a tap; 12 studs, no hold, shown only near your own parked bike) puts you
  back on. A parked plot bike stays until you spawn something else or leave. The exit waits up
  to 0.5 s for the seat to clear before it moves you to a clear spot beside the bike (picked as
  for every vehicle, under Server guard), so your own client doesn't pull you back inside it.
- **Getting out of a car** works the same way (since 2026-11-22): **E gets out** (X too, gamepad
  B held, the touch GET OUT button at the screen edge; a GET OUT key hint sits over the tacho).
  **Flight controls card** (2026-11-23): in a car that can fly (the Aero-Formula) or the
  helicopter, a dark card left of the tacho lists the keys for the mode you are in. On the ground,
  F FLY (helicopter: F START ROTORS). In the air, E CLIMB, Q DIVE, UP / DOWN NOSE UP AND DOWN,
  F DRIVE. With the rotors turning, E CLIMB, Q DESCEND, W FORWARD, S BACK, F STOP ROTORS. With a
  gamepad it shows the platform's button pictures (D-pad up, RB / LB, RT / LT, right stick). It is
  hidden on touch, where the FLY / CLIMB / DIVE buttons are labelled. Its last row is SPACE GET
  OUT (gamepad A); the tacho's E hint is off in these two.
  **Space or gamepad A gets out of the Aero-Formula and the Sky Shuttle** (owner, 2026-11-24),
  on the ground or in the air (E keeps climbing in flight). In the air the server
  (`setDownForExit`) first sets the vehicle down on the ground straight under it (flight off,
  facing the way it flew, anchored and parked as any other), then the driver steps out beside it
  onto that ground or pad, parked along the slope (up = the ground's normal, so neither end is
  buried in a hill). It refuses over water ("Fly over land to get out") and on ground too
  steep to stand on (normal Y 0.7 or less). Any other vehicle got out of high in the air (no
  ground within 14 studs under it: a car off a jump or a bridge, the Aero-Formula dropping after
  LAND) is set down the same way first ("Land first to get out" over the sea), and one its driver
  leaves up there (a death in flight) is set down when it goes vacant, or sent back when there is
  no ground to stand it on, so nothing is left anchored in the sky. A flyer left without the exit
  (a reset or a death) parks with its flight off, rotors stopped and wheels back, on the pad too. The set-down and parking rays
  see what a car collides with, never another vehicle, and go through the invisible CarBarrier
  walls along the rails. These two have no Space handbrake (gamepad X still
  is); in every other vehicle Space is the handbrake and A stays sunk.
  The car parks where it stopped, anchored, stood back on its wheels only if it was tipped past
  0.8 upright or left in the air, with a **Drive** prompt (Get in on the race grid) to get back
  in; Garage puts a parked plot car back in its bay after 20 s away, as with bikes. In flight E
  and Q climb and dive and E does not get you out (Space does, above); in a race E, X and
  the button do nothing before the flag ("Use QUIT RACE to leave the race"), both checked on the
  server too. Manual shifting moved to Left Shift / Left Control (Q still shifts down on the
  ground; gamepad R1 / L1). The gamepad camera is the right stick click on every vehicle (Y too
  in a car).
- **Engine voices** (`Vehicle/EngineVoice`, the `sound` profile in every `VehicleSpecs` spec).
  Every engine vehicle plays the two engine loops already in `Config/Sounds` three ways: the
  low loop, the high loop cross-faded in up the revs, and an edge layer (the high loop again an
  octave up, or down for the Hypercar's sub rumble). The profile sets the PlaybackSpeed curve
  from idle to redline, the cross-fade, the edge, an Equalizer, Distortion (the rasp), PitchShift
  (the engine's size) and a Tremolo chop (a few big cylinders' putt at low revs), and the level.
  Karts are small, buzzy, raspy and quiet (the Rental Kart a putting single, the Racing Kart a
  two-stroke); F4 to F2 get smoother up the ladder, the GP cars scream higher up it (the Champion
  highest), the Hypercar is the deepest and biggest; the bikes are silent.
  The six voices go to the nearest engines within 300 studs: cars with a driver in them (a parked
  car is switched off: VehicleService stamps `Parked` on it while nobody sits in it; a helicopter
  is heard while its rotor spools down) and the AI rivals and plot AI drivers (GhostCars, their
  revs from the speed they lap at). Another player's tyres squeal from their slip angle against the
  tyre's peak, on the same mapping as your own car's physics, so a corner taken at the limit
  sounds the same on every screen.
  `tools/test_engine_sound.luau` checks every profile's ranges and that each car is at least 3
  just-noticeable steps from its ladder neighbours.
- **Free-look camera** (`DriveCamera`) on every vehicle: a right-mouse drag, the right stick or,
  on touch, a drag that starts on the right half of the screen (not on or just beside a drive
  button, or on the thumbstick; one finger at a time, `Controllers/FreeLook`) swings the chase
  camera round and up or down at any time, and once let go it eases back to a fairly high rest
  view behind the vehicle (karts sit 7.8 studs up, not low behind the bumper). A touch turns the
  view only after 8 px of movement, so a resting thumb neither jitters it nor holds it, and a
  350 px swipe looks straight back. The drag-look finger never presses a button, so a look
  passing over GET OFF or GET OUT never gets you out. CAMERA, RESET, TILT, FLY, GET OFF / GET OUT and
  the gear buttons only take a touch that starts on them. A touch that starts just beside a
  pedal, steer button or the handbrake (a 12 design px margin, so a thumb in the gap between
  BRAKE and GAS presses the nearer one) presses it, and a finger on one of those can slide onto
  another (rocking from GAS to BRAKE). Whether a button's press is the touch's start is decided
  from the touch's history (did it start on open screen, has it moved), not from the live input
  state, which deferred signals can leave reading Change or End for a quick tap. Losing window
  focus or opening the Roblox menu releases held buttons. `tools/test_touch_look.luau` checks
  all of this offline with mocked input, including deferred delivery.
- **Chase camera follow** (2026-12-02). The chase views follow the car's horizontal position
  exactly and smooth only what is relative to it: the heading, the height (a soft spring, so
  suspension bumps don't shake the view) and the look target, held as an offset from the car in
  the camera's heading frame (ahead, the lean into corners, up). A spring on world positions
  lagged the car's speed x its time constant behind it, and that lag changed with every change in
  frame time: at full speed the car shimmered on screen and the view lurched after a hitch. Now
  the car sits still in the picture at any speed and the same distance away at any frame rate.
  `tools/services/drive_camera.luau` (in test_services.sh) checks it on the real source.
- **The rider** sits on the saddle with feet on the pedals and hands on the grips, leans with
  the bike and pedals with the crank: `RiderRig` poses R15 (pelvis, torso and head with the
  lean, two-bone IK legs on the pedals and arms on the grips) and R6 (a simpler pose) avatars
  procedurally every frame on each client, so other players' riders lean and pedal too (their
  lean and cadence are estimated from the chassis velocity). The pose is solved in the bike
  body's lean frame and written in PreSimulation after the Animator, for Motor6D and
  AnimationConstraint joints alike; no animation assets. Sound is tyre roll and wind, a
  freewheel tick while coasting and chain ticks while pedalling. The bike chase camera sits
  closer and just above the rider's head. An authored bike must carry the rider points
  (`RiderSaddle`, `RiderBarL/R`, `RiderCrank`, a `Crank` model with `PedalL/R`) or it falls back
  to the lean-only seat.
- **Upshift backfires** on GP cars: a flash, flame particles and a short exhaust crack (the
  built-in explosion sample sped up ~2x and faded out after 0.14 s).
- **Server guard** at 4 Hz: plot cars stay on their plot, circuit cars stay on the circuit,
  free-roam cars stay on the island (their rules are under **Emberfrost Island**), and
  repeated over-speed resets the car. Each speed sample is the distance over the time since the
  last sample (a tick that skips the check, or a reset or mode switch that starts a new sample,
  never reads as double the real speed). Speed strikes decay one per clean sample (bursts split by
  a slow sample still add up), and a circuit speed reset puts the car back where the run began
  (never forward, at most a quarter lap). A reset holds the car anchored while the server owns
  it, then hands it back to the driver. Getting out (or off a bike) puts the driver upright
  beside the vehicle in world space. The spot is the first clear one to the vehicle's left,
  right, behind or ahead, then the same four further out. A spot needs floor no more than 1 stud
  above the ground under the vehicle (a lower floor, up to 4 studs down, is accepted), room for a
  character, and a clear path from the vehicle's centre line, checked at standing height and 1.2
  studs up, so when a clear spot exists the driver does not land on a garage display or a wall,
  and is not moved through a thin wall or a narrow display they parked against. Only parts a
  character collides with count: cars, ghost cars and the barrier colliders characters walk
  through never block a spot. The old spot (left of the vehicle's heading, 2.5 studs above its
  centre) is used when no spot is clear (a steep slope such as a berm can rule them all out),
  and when the floor found under the vehicle is more than 1.5 studs below the vehicle's own
  ground level (its model pivot): the vehicle is in the air (a flying car at any height, a jump),
  a car is on its side or roof (the pivot turns with the car, so it ends up about 2 studs above
  the floor).
  The old spot has no floor, room or path checks, so it can be on a display or against a wall.
  A car on its side or roof nearly always gets it: what keeps that driver out of the ground is
  the old spot's upright, world-space placement, not the wall and display checks. Solid props
  (the tabletop, crates, the gate box, rocks) are seen by every check: Roblox only honours
  CanQuery = false on parts that don't collide, so they carry CanQuery = true to say so.
  Terrain (the ground beside a Roam car on Emberfrost Island) is checked by the rays only: the
  floor ray stands the driver on it, the path rays meet a bank or rock between the car and the
  spot, and a head-room ray (from 0.5 to 5.3 studs over the floor) meets an overhang. The room
  box leaves the terrain out, so a spot on open island ground never depends on how a bounds query
  treats the voxels under it. Water is never a floor (the rays pass through it). Across a hillside
  the uphill spots are more than 1 stud up and ruled out, so the driver gets out on the downhill
  side.
- **Plot barriers.** Each barrier's invisible collider starts at its visible track face (armco
  0.23, hay 1.1, foam 1.3, tyres 2.15 studs in from the barrier line), so cars stop at the
  barrier and never sink into it. On the Dirt Track a barrier steps in towards the track (never
  nearer than the straights' line) wherever its back would come within 5 studs of a buy pad's
  centre (the bike rack, the start line's pad, the yard's pad homes), so no hay bale stands on a
  pad's disc or price. Where armco runs into a deeper corner barrier, an 8-stud wedge
  (about 13 degrees into a tyre wall) over the last of the rails turns a sliding car in instead
  of letting it snag on the corner. Every car stop in the game (CarBarrier: plot and circuit
  barriers, tyre markers, fences, guard rails, parapets) is frictionless and dead
  (`Geometry.carBarrier`: friction 0, bounce 0, both weighted 100 to the chassis' 1), so a car
  touching a wall slides along it; with Plastic's grip and bounce a slow touch used to catch a
  chassis corner and spin the car (owner, 2026-11-20). Cones never collide: a slow car rolls through them, a fast one still scatters them (Breakable props).
- **Streaming.** The place uses StreamingEnabled. A car is `PersistentPerPlayer` for its driver,
  and a spawn far from the character (the race grid) streams the area in first, so the driver
  never lands on track that hasn't loaded; the hub and paddock teleports do the same. A spawn
  that pulls the driver out of another car (the race grid from a plot car) keeps asking the
  seat for 1.5 s, because a humanoid still leaving its old seat ignores the first Sit. A vehicle
  can also reach a client in pieces (a first spawn just after joining), so the server stamps the
  counts it built on the model (`Mounts`, `Joints` and `RiderPoints`). The drive controller waits
  up to 5 seconds for every wheel mount before it starts the drive, and if fewer than two have
  come by then it tries again as each one arrives. `VehicleFX` waits up to 5 seconds for the
  mounts, joints and rider points before it builds the wheel, crank and rider visuals, so on the
  driver's own vehicle, the one that can arrive in pieces, they can show up to 5 seconds late.
  Other players' vehicles normally arrive whole (for everyone but its driver a car streams as one
  Atomic unit), so they are not delayed. A first spawn after joining no longer leaves a bike
  stuck on its belly. The drive controller, `VehicleFX` and `GarageGate` wait for
  `workspace.Vehicles` with a timeout argument (`WaitForChild("Vehicles", math.huge)`), and a
  wait with a timeout never prints an Infinite yield warning, so keep that argument. The server
  also makes the folder first thing at boot, before the remotes and the world build, which only
  keeps that wait short.
- **Aero-Formula transform** (2026-11-20, the owner: a car/plane hybrid that "drives as a normal
  car" and whose wheels "flip sideways and become propellers"). On the road it is the GP-1 on its
  four normal wheels. FLY (F, gamepad D-pad up, the touch FLY button) flips it: each wheel swings
  90 degrees about the car's length on a hinge at its inner top edge, outward and up, over 0.8 s
  (mirrored left and right), and lies flat beside the bodywork with its axle vertical, its top at
  about the airbox. Past 0.6 of the swing the tyre opens into a **ducted fan**: the tyre's outline
  stays as the duct, and a hub and five pitched blades spin inside it (about 2 turns a second
  hovering, more on the throttle; diagonal pairs turn opposite ways). As the swing finishes a
  carbon arm from each upright and a spindle into the fan hub show under every rotor. LAND (F
  again) plays it backwards while the car drops to its wheels. Flight itself is unchanged and
  manual (the owner's choice): the car hovers where it is when the rotors come out, E / Q (CLIMB /
  DIVE) climb and dive, W flies forward. No jet bodies or hover discs: the body stays the GP-1.
  Code: `BodyKit` builds the fan parts hidden into each Aero-Formula wheel (`rotors`, attribute
  `Fan`, 16 duct segments alternately 0.02 narrower so their overlaps share no face);
  `VehicleFX` animates every client's view from the model's `Flying` attribute (wheel joints,
  the tyre and fan swap, the rotor spin, and the arms as local parts placed every frame), so
  other players see it too. Reviewed in Studio from the front, side, top and below, mid-swing
  and landed.

- **Sky Shuttle helicopter** (2026-11-22, the owner: "a helicopter pad on the roof with a price
  for a helicopter that actually works but with a price so high that no one will ever be able to
  get"). An original light helicopter (`BodyKit` helicopter: rounded cabin with a glass canopy and
  door windows, slim tail boom, stabiliser, a swept fin over a two-blade tail rotor on the right,
  tubular skids on bent cross tubes, a four-blade main rotor 20 across on a cowled mast, accent
  stripes and blade tips in the team livery; no real make). Vehicles `Helicopter` (class `Helicopter`,
  `flying`, `heli`, length 22, vmax 110 studs/s); `Catalog` `v_Helicopter`, Team branch, needs the
  Rooftop Helipad, **$100,000,000,000** ($100B, owner 2026-11-23; was $999T) in cash, never sold
  for Robux (`luxury`: left out of the plot's completion, the season gate, the sim and the price
  calibration). Its buy pad (the VEHICLE card) stands on the helipad's deck
  13 from the centre (`GarageSlots.helipadPad`) once the helipad stands, and only then; walking
  onto it says what it costs without offering a cash pack. Admin `/grant`, grant-all and DevHook
  unlock it like everything else. Owned, it parks on the helipad (`GarageSlots.forVehicle`: a
  `roof` slot, its rotor mast over the H, nothing on the ground below counting against it; the
  parked box is its cabin, so the deck stays walkable under the rotor) with a "Fly" prompt, and
  every spawn puts it there (`VehicleService.spawn`; "Build the Rooftop Helipad first" without
  one). Not owned, its ghost stands there once the helipad is built.
  Flight (`VehiclePhysics` heliStep, `VehicleSpecs` heli): F / FLY starts the rotors and they spool
  up on the pad (about 4 s, the thrust held under the weight until then); E / Q (CLIMB / DESCEND)
  climb at up to 8 m/s and come down at up to 6, slowing to under 1 m/s just over the ground; let
  go and it holds its height. W / S pitch it forward and back (up to 0.3 rad, a top speed near 49
  m/s, 177 km/h), A / D yaw it and it banks into the turn (up to 0.6 rad), and it slows back to a
  hover when let go. The attitude is a stiff controller round level that never lets it flip; its
  cabin box and tail boom collide with the world. LAND (F again) in the air lands it where it is,
  then the rotors spool down (6 s). E gets out only standing on its skids with the rotors off.
  The camera follows behind and above (26 back, 10 up, looking down 16 degrees). `VehicleFX`
  spins the rotors from the rotor speed and fades the blades into a faint disc at speed (the
  disc takes the hub's own frame, whose X axis is the mast, so it lies flat in the rotor's plane); its
  voice (EngineVoice `TurbineRotor`, the engine samples already in the place: the rotor's chop
  held under the turbine's whine) rises from silence as it spools. The HUD shows its height in
  whole metres in the bezel over METRES (a longer probe past the flight model's 80-stud one, so
  it keeps counting up to the ceiling). Its Tablet card shows the class Helicopter and lap cash
  None; buying it celebrates "NEW HELICOPTER ON THE ROOF". It never laps (no lap cash), races, joins the AI drivers or the Grand
  Prix car picker, and has no LapTimes row; it flies over the whole island like the Aero-Formula.
  `tools/test_heli.luau` checks the flight offline (parked, spool-up, climb, hover, descent,
  touchdown, autoland, top speed, turning, never flipping at four frame rates) and the price
  rules; `tools/test_facility` parks the model on the helipad at every stage.

## HUD
- **Compact, at the edges.** The play HUD is small and sits tight against the screen edges, so
  the middle of the view stays clear while you drive or run. Every piece is drawn at a
  whole-number scale, `Kit.hudScale` = max(1, floor(viewport height / 1000)) (1 up to 1999 px
  tall, 2 on 4K-class screens), so text lands on whole pixels at 14 px or more. The fonts are
  loaded before the HUD is built (`Kit.preloadFonts`), so labels sized from their text never
  clip. Sizes below are at scale 1. Modal windows (Shop, Tablet, Rewards, the claim screen, the
  Starter popup, the car picker, the results card) keep their sizes.
- **Phones draw the corner HUD smaller** (2026-12-18, the owner on a Galaxy A16: "that is wayyyy
  too much of the screen ... Maximize screen space"). On a phone (`Kit.isPhone`: a touch screen
  under 600 px tall, so tablets and desktops are unchanged) the side menu column (cash panel,
  2X BOOST, the buttons, MORE) and the toasts are drawn at `Kit.cornerScale` = 0.8, so the 14 px
  captions render at 11.2 px, and the column sits 4 px from the left edge and the top bar (8 px
  elsewhere). The NEXT RACE chip goes up into the Roblox top bar's row, top right, at 0.7 (its
  16 px caption at 11.2 px) while you are on foot; seated it keeps its old place under the bar.
- **Window titles** are white FredokaOne with the solid dark stroke on every plate colour (yellow
  and silver included), as the owner's game had them; never dark ink (`Kit.window`, the Tablet).
  Captions follow the same rule: no small grey caps. A caption is cut when its value says it (the
  car picker has no TOP SPEED, the results card no PLACE or DRIVER heads); the ones that stay
  (LAST, BEST, TIME, BEST LAP, PLACE, PRIZE, CLOSES IN, ASSISTS) are white and heavy.
- **Claim screen** (`UI/Lobby`): CHOOSE YOUR TEAM on a yellow pit-header plate, white (no
  close X before a claim, so its carbon end-cap holds only the chequered flag), then the team
  cards in their colours, each with two raked livery slashes in the team's secondary and accent
  colours top right (only while the card is wide enough to keep every name and motto whole) and
  a white CLAIM pill with ">>>" in the team colour (grey on Silver; none on a TAKEN card).
  Under them "4 OF 6 FREE" with six 18 px grid-slot plates in the team colours (grey once
  taken), beside it or under it, and QUICK PICK in orange with white ">>>". The confirmation, TEAM
  ... IS YOURS!, is a second window in the team colour whose red X is STAY HERE; TELEPORT TO MY
  PADDOCK carries white ">>>". Both are 13 px taller for the kerb (`Kit.windowBodyTop`); the
  claim page scrolls its cards down to 261 px tall, so the cards keep the same room.
- **Big windows and the corners.** The Shop, the HQ tablet and Rewards sit right of the side menu
  when that leaves them roomy (700 px for the Shop and Rewards, 760 for the HQ; on narrower
  screens they centre as before), and the NEXT RACE chip and the registration banner step out while one of them is open
  (LocalPlayer attribute OpenPanel), so nothing peeks out cut off beside a window or over its
  header (the banner's top showed as a dark sliver above the Rewards and Shop headers).
- **Shop and HQ racing trim** (`UI/Shop`, `UI/Tablet`): the pit header plate is your team colour
  (yellow before a claim; navy and racing green fall back to a brighter livery colour), with the
  tabs on the dark stretch after the speed slashes and the red X in the carbon end-cap. Every
  shop card has a white raked title band ending in a carbon end-cap with a 5 × 2 chequer strip; the
  Starter Pack and Aero-Formula banners get a raked pink or yellow title plate. Ribbons perch on
  the card tops (Attention "none"), on the Tablet's pass strip too, inside the card's right end and
  clear of the price pill; every Robux button stays green and still. The Tablet's card
  heads are raked plates in the head colour with one white slash. The HQ's cash pill hugs its
  numbers (at most 188 px; the cash centred when there is no rate line). 2X is written in capitals
  everywhere (2X CASH, 2X Boost). Rewards' Daily tab: each day tile has a 3D lip and its day on a
  chunky pill (yellow, grey once claimed), and the tiles grow to fill the page (up to 90 px taller),
  so the page has no empty bottom third; the help line is "Claim every day. Rewards grow for 7
  days." (the wait shows on the button as NEXT REWARD IN h:mm:ss). Under it, the daily challenges
  ("Daily challenges and season trims").
- **Tachometer** in the bottom-right corner while driving, 286 × 188: a 164 px 270° dial with
  a red zone (numbers every 2000 rpm when 1000 would need more than 11), a large gear numeral
  with x1000 under it, km/h, a 15-LED rev-light strip (green → red → blue, flashing at the
  limiter), throttle/brake bars and THROTTLE, BRAKE, TRACTION, ANTI-LOCK and AUTOMATIC / MANUAL
  indicators (whole words, one a row; that side panel is off in a race car, where the racer gets
  the dial and the rev lights alone). Windows shorter
  than 600 px shrink it to fit. Bikes get their own 216 × 80 panel instead: a bike icon, a big
  km/h number, one PEDAL / COAST / BRAKE bar (held for 0.3 s through a gear change so it never
  flickers) and CADENCE, with an "E  GET OFF" key hint above its top-right corner (Y after
  gamepad input, hidden on touch).
- **Side menu** (top left, `UI/TopBar`, 8 px from the edge under the Roblox top bar): a 192 × 52
  cash panel (it widens when the cash or the rate needs it) with two livery slashes in your team
  colours on its right end (yellow and white before a claim) and a red and white kerb tape across
  its bottom edge, the team and season chips on its top edge, a +$x float and, once an AI driver
  is hired, their passive "+$x a second" under the cash (none before: the cash sits centred), a 30 px 2X
  BOOST pill (Robux), then up to 3 columns of 44 px square buttons with dark caption tags, count
  badges and small green Robux price pills that hang under the caption tag (2026-12-02: across
  the button's top edge they hid half the icon): PADDOCK, HQ, REWARDS and FIND NEXT (the pad guide,
  yellow, a down arrow) first, then SHOP, the STARTER
  countdown while the offer runs, 2X CASH / VIP / FLY CAR (each hides once owned). No
  pulsing or shine on the Robux buttons, and the Starter Pack popup waits 10 minutes, not 90 s
  (2026-11-19, the owner: the buttons were too big and the Robux too in your face). It keeps
  the bottom 40% of the screen clear for the on-foot thumbstick and scrolls instead; while it
  scrolls, a small Carbon MORE pill under it says so (a tap scrolls one row; hidden once the last
  row is in view; 2026-12-18, the owner's pick: on a short phone only the first row showed). The
  menu shows whole rows only, the scroll step is measured in screen px (CanvasPosition is after the
  UIScale), and where MORE would reach the thumbstick it sits beside the visible row instead.
  `TopBar.button(name)` hands out a side button (nil while it or the menu is hidden) for the
  how-to-play rings.
- **How-to-play card** (`UI/Tutorial`, DisplayOrder 7: over the side menu, under toasts and
  every panel): a 400 px wide Kit.window with the pit header (the title on a team-colour plate
  raked at one width, 238 px, on every step, so the longest title, BUILD YOUR PADDOCK, takes a
  smaller whole size; a small carbon end-cap holding the red X) and the kerb under it, 16 px body
  copy, a white FredokaOne STEP n OF 5 counter and SKIP / NEXT buttons (white ">>>" on NEXT while its text clears
  them; the gamepad's own Y and B pictures beside them after controller input). It sits beside what it talks about (right of the side menu, below the
  next-race pill), clear of RaceHud's top panels and the toasts, above the bottom 40% of a touch
  screen, and draws a 3 px yellow ring that softly fades in and out round the real element (the
  cash panel, PADDOCK, FIND NEXT, NEXT RACE, HQ and SHOP); a target that is hidden gets no ring. No world
  dim, no gamepad selection: you can walk, run and jump with a card up. While the cards are due
  or showing the LocalPlayer attribute `TutorialOpen` is true; the Starter Pack popup and the
  NOT ENOUGH CASH card wait for it.
- **Race HUD:** a NEXT RACE chip top right (38 px tall, at most 300 px: the caption on a raked
  yellow plate, five toy-bulb start lamps (unlit in a lighter dim red, so they read as off) that light one a minute over the last five minutes,
  then the time; during another race the plate turns red with LIVE and LAP n/n),
  and from one minute out the 480 × 80 registration banner with GO TO RACE (CHANGE CAR once
  entered), in the racing trim: RACE OPEN (green YOU'RE IN once entered) on a raked plate with a
  white speed slash across its top left, and a red and white kerb tape across its bottom edge. The **car picker** lists your ground cars
  fastest first (name, class in white, the top speed alone in km/h; SELECTED or SUGGESTED), a tap enters or switches car.
  Its footer's big button, bottom right, is the free one: ENTER RACE (your fastest car), then
  READY (closes the picker); WITHDRAW (red, smaller) takes the left once entered, and before that
  the Race Day offer is a small blue Robux button on the left (x3 PRIZE and the price, 136 × 34,
  never where enter belongs; never green, which on the race screens means the free action: a
  Robux car's card has the plain outline and a small Carbon price tag, not the SELECTED green). It closes when entries close. While you are entered in a race (picker, grid,
  lights, racing) or the results card is up, the side menu folds its Robux away: the 2X BOOST pill
  and the 2X CASH, VIP, FLY CAR and STARTER buttons hide and the free buttons close up under the
  cash. Rivals' name tags are small chunky Kit plates (owner 2026-12-03: "the floating names were way
  too big"): a solid plate in the team colour (navy and racing green lifted to a brighter shade),
  the 2 px dark outline and a 2 px lip, the name in 14 px FredokaOne, white or dark ink by the
  plate, as wide as the name: 22 px tall and 52 to 104 px wide, sized in pixels so it never grows
  as a car comes close, drawn out to 160 studs. An AI rival's tag says its surname ("Ashcombe"),
  another player's their display name; on a player's race car their own Roblox overhead name is
  hidden while they drive it, so every car in the race reads the same. Tags that would cross on
  screen sort themselves every frame, nearest first: a farther one steps up a row (its height and a
  3 px gap), else hides until clear. These tags are for spectators: **the racer's own screen is
  calm** (`UI/RaceCalm`; owner 2026-12-03: "Theres too much going on on the screen during races
  ... Get rid of name tags while racing and the start lights are way too OD"). From the grid to
  the flag (entered and not yet let go at the leaderboards, or sitting in a race car the race has
  not let go of) there is no name tag over any car and no Roblox overhead name over any other
  player; the cash panel, 2X BOOST and the whole side menu (Robux offers and FIND NEXT included)
  slide out; one toast at a time, with money and celebration toasts (Good, Gold) held until the race
  lets go, race news for everyone (the chequered flag, a new circuit record) dropped, and penalties,
  retirements, abandoned stops and refusals shown. QUIT RACE, the flag and the leaderboards, the
  race car going or a respawn bring it all back. The results toast
  says the place in words ("3rd place in the Grand Prix", never "P3"; the podium band reads
  "2ND PLACE"), and a driver who retired gets only the "You retired from the race" toast when it
  happens, not a second one with the results. The results card's Race Day strip is small and
  right-aligned under CLOSE (292 × 42: TRIPLE NEXT PRIZE and a 96 × 32 blue Robux price). On the grid and in the race a small quiet QUIT RACE
  (120 × 28, a Carbon button with a red outline and red text; solid red once armed) top right under the next-race pill (tap, then CONFIRM QUIT within 3 s) retires you,
  removes the race car and sends you home (`LeaveRace`). A driver whose race is over early (quit,
  disqualified, or the race car removed) is off the entry list at once, so free roam, the shop, the
  rewards, the HQ and the claim panel open again; the results still list and pay them. A driver who
  quits on the grid is never put back in a race car by the grid retry and does not count as a start. Then the start lights (a small Carbon pill of five 24 px lamps, 176 × 40, shown only while they light in sequence: not on the grid, and gone with the go when all five go dark; it was a 352 × 156 START SEQUENCE panel with a yellow beam, a kerb and five pods of two big bulbs, repeating the world gantry), the timing tower (top left,
  level with the lap panel, 272 × 162, five rows: the leader, then the run around you, two ahead
  and one behind (near the front simply the first five; it listed the whole grid, 344 px tall),
  24 px rows on a 26 px pitch: a raked team plate and
  a small chequer on top, the plate blank but for FINAL LAP and CHEQUERED FLAG since the lap
  panel beside it has the lap count; gold, silver and bronze position plates, a raked
  team band per row, gaps that never count down the order (each car at least a thousandth behind
  the one ahead), your row yellow, a purple BEST pill), the 360 × 72 lap panel at the top
  centre (the lap number on a raked team plate, current time, a green, yellow or purple delta
  pill, a BEST pill that turns purple once there is a best lap, purple flash on a race-fastest lap; its 20 px sector
  strip shows on plot laps and is dropped in a race) and the results card. On touch
  screens the top panels stay at 0.75 scale where they fit, buttons keep a 44 px target and text
  12 px. While seated, the chip, podium toast and results card keep the normal scale so they stay
  clear of the touch pedals and toolbar.
- **Pit HUD** (`UI/PitHud`, in a race): a compact TYRES gauge (180 × 28, 16 px text: tyre grip %,
  coloured as it falls; it said TRACTION, the same word as the traction-control lamp) right under the lap panel, and BOX BOX ("Pit this lap for new tyres") under it while the
  team calls you in. From the last 320 studs before the pit entry on the lap you are called in,
  and on the pit lane, a bobbing arrow in team colours stands over your box, turned to face the camera, with a YOUR
  BAY board (within 400 studs) that fades out where it would sit under the HUD, and a YOUR BAY pointer at the screen edge shows where it is while it
  is off screen. On the lane: PIT LANE ("Stop in your box"), CREW BUSY, PIT STOP with the crew's
  progress, then GO GO GO ("Fresh tyres") only when the stop fitted new tyres (`PitServed`).
  While you drive down the lane to your box and while you wait in it (CREW BUSY), the TYRES
  gauge is hidden, so PIT LANE or CREW BUSY sits right under the lap panel; the gauge comes back
  for PIT STOP and shows the new tyres. The arrow settles lower as you near the box and is kept
  below the HUD panels on screen: every frame its height is capped so the top of its shaft
  clears any panel it lines up with, and it eases to the new height, dropping quickly and rising
  gently, but its tip never goes lower than about 5.5 studs over the box, which clears a GP-1 and
  its driver. On a desktop window, very close to the box only the top of the shaft may pass
  under the panels; on a phone the whole arrow can go under the lap panel in the last 15 to 30
  studs. On a short screen (a phone, or a desktop window about 520 px tall or less), where even
  the arrow's lowest chevron would sit behind PIT LANE, PIT LANE stays hidden for the run down
  the lane, so
  the arrow only has to clear the lap panel. That is decided at least 30 studs from the box and
  held until the pit state changes; CREW BUSY, PIT STOP and GO GO GO still show (on a phone the
  tip can bob under CREW BUSY while you wait in the box). On a desktop window 600 px tall or more
  PIT LANE always shows.
- **Toasts and celebrations.** Toasts (`UI/Notify`) are 236 × 50 white cards top right under the
  next-race pill, 20 px in from the right edge with 12 px between cards, two lines of 14 px text, with a kind-coloured plate down the left end raked off
  at 20 degrees (blue i, green +, red !, a gold diamond) and a timer bar in the same colour. Everyday moments (`UI/Celebrate`: Purchase, Trophy,
  Daily, Record, FirstLap) play as a 64 px outlined strip at the top centre under the lap panel, as wide as
  its text (220 px to 40% of the screen), for at most 2.4 s with a little confetti (one waits while
  a window is open, OpenPanel, and plays when it closes, so it never sits over a window header); a new lap
  record (plot track or Grand Prix circuit) is a purple strip with no confetti and a quiet chime
  (owner, 2026-11-22: the full-screen record band was too much). The first lap a save ever
  completes (`Services/Laps` when stats.laps reaches 1, so once a save; always on the Dirt Track,
  where every team starts) is a cash-green strip, "PAID $62" over "FIRST LAP!", with confetti and the
  cash register; the lone First Lap trophy strip that would follow it within 30 s is dropped.
  Season, RaceWin and Podium keep
  the full-width band. Trophies are saved the moment they are earned, but the player hears about a
  burst of them once (2026-12-02: three "Trophy unlocked" toasts stacked up on a race's first lap):
  `RewardService` waits until 4 s pass with no new trophy (at most 10 s after the first) and sends
  one Trophy moment with its count (the highest tier names the strip, "+2 MORE"); there is no
  trophy toast. A race entrant's trophies (the grid to the results) go out at once instead, with
  any burst still waiting: `UI/Celebrate` holds them through the race and merges them into one
  strip, and the payout's Podium and Race Winner, sent in the frame of RaceWin, join it before it
  plays on the results (held 4 s, they came after it as a second strip). The not-enough-cash card (`UI/Offers`) is 232 × 94 beside
  the cash panel; when that would cover the registration banner it sits under the banner, right
  of the side menu. Pad labels are 160 × 72 (vehicle pads 172 × 102, 132 while locked; Robux
  pads 154 × 84) and hide while they would draw under the side menu.
- **Chat** uses the new Roblox chat (`TextChatService`, set in `default.project.json`) with its
  window in the top-right corner, so it never sits under the cash panel or the side menu. On a
  desktop screen RaceHud drops the next-race pill (and QUIT RACE under it) and the podium toast
  10 px below the chat window and its input bar while they show (checked 4 times a second);
  touch layouts keep their slots. A place still on the legacy chat gets the same corner: the
  client moves the legacy chat window's frame there and puts it back whenever the chat moves it
  (owner, 2026-11-23).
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
- A save the admin tools have given cash, items or passes (`adminTested`, set by AdminService and
  the Studio DevHook, cleared by an admin reset) never reaches MOST SEASONS or TOP EARNERS, here or
  in the stores: a written entry can never go down again. Its GP laps still count.
- Boards merge the global top 10 with live in-server values, so they update between reads and
  fall back to in-server data in Studio or when DataStores fail.

## Pacing (tools/sim.luau, greedy cheapest-first player at 82% efficiency)

Lap times come from the real physics: `Config/LapTimes.luau` holds the ideal SpeedProfile lap of
every ground vehicle on every plot tier and on the Grand Prix circuit, and `LapTimes.Foot` the
Dirt Track's centreline foot laps under the server's bend cap (generated by
`tools/gen_laptimes.luau`; re-run it after changing VehicleSpecs, Tracks, Circuit or FootPace,
then recalibrate). SpeedProfile's bend speed counts the drive a bend costs (the tyres'
slip-angle drag, `VehicleSpecs.bendDrag`) and, for bikes, the rider's steering-lock reach, so
the 6-DOF physics bot laps the Dirt Track within about 1% of the table; `tools/test_physics`
fails if a tier-0 lap drifts outside 0.97-1.08 of it. `Progress.incomeRate`,
`Progress.footLapTime`, `AIDrivers` and `tools/econ_core` all use the same numbers.

| Milestone | Time |
|---|---|
| First purchase, the Running Shoes ($25), then the Rusty Roadster ($40, needs the shoes) | 0:12 |
| Back Field / West Lot / East Lot | 1:36 / 4:26 / 5:26 |
| Carbon Sprint Bike | 4:58 |
| First kart | 7:31 |
| Kart Circuit | 8:20 |
| First AI driver | 9:03 |
| Shifter Kart | 14:03 |
| First single-seater | 18:16 |
| Club Circuit | 21:18 |
| Second AI driver | 23:27 |
| Third AI driver | 36:27 |
| The Whole Estate | 41:12 |
| Grand Prix Motorbike | 47:23 |
| Fourth AI driver | 48:42 |
| GP-1 | 49:58 |
| Fifth AI driver, season 1 complete | 70:34 |
| Seasons 2 / 3 / 4 | 46 / 38 / 35 min |
| Plot maxed | 3.19 h in `tools/sim` (2026-12-02 pacing pass; 3.62 h before it, with five AI drivers and the motorbike; 3.60 h before the fastest-lap fix, 3.59 h before the motorbike, 4.19 h with two drivers) |

The 2026-12-02 pacing pass (`docs/TIME_TO_MAX.md` "What to change" 1, 2, 3 and 5) made the
start cheaper so young players get a vehicle, the Kart Circuit and passive income sooner: Rusty
Roadster $90 to $25 (then the very first buy; since the owner's 2026-12-03 order the Running Shoes
are first at $25 and the Roadster, which now requires them, second at $40), East Lot $1,200 to $600,
Hand-Painted Sponsor Sign $1,500 to $800, Carbon Spikes $2,000 to $1,000, Rental Kart $2,200 to
$1,200, Kart Circuit $5,500 to $3,000, Reserve Driver $11,000 to $4,000, Shifter Kart $20,000 to
$12,000 and Cigar Classic $60,000 to $35,000. They are hand-set, so `tools/calibrate.luau` would
undo them. Before it the greedy player had the first kart at 10:48, the Kart Circuit at 12:14,
the first AI driver at 19:32, the GP-1 at 61:28 and season 1 done at 82:04. Prices are the same
in every season (each New Season multiplies lap cash instead), so later seasons get the same
cheaper start.

The Grand Prix Motorbike (2026-12-01) was priced with the sim: $1.2M / $1.5M / $1.8M / $2.2M put
the GP-1 at 60:56 / 61:05 / 61:15 / 61:28 and the plot maxed at 3.59 / 3.60 / 3.60 / 3.61 h;
$1.8M keeps it a real purchase (a minute of income at that point) without moving the GP-1 by more
than 20 s. `tools/calibrate.luau` would put it at $1.7M.

The Cigar Classic is on sale on the Kart Circuit (2026-12-01). At $35,000 the cheapest-first
player buys it before the Club Circuit ($45,000), on the Kart Circuit, where it earns about 1.9
times the Shifter Kart's lap cash a second; the Club Circuit with it still pays about 1.8 times
more again.

Cash comes mainly from racing. A win pays 40 minutes of the driver's own income (2nd 27 min,
3rd 20 min, down to 7.5 min for any finisher), plus the fastest-lap and lap-record bonuses. The
sim's player enters half of the races once it owns a vehicle, finishing positions spread evenly
over an 8-car grid; even so, races are ~40% of its income from the first AI driver on. With five
AI drivers the passive share grows through the season: at the end of season 1 plot laps are ~18%,
AI drivers ~41% and races ~42% (with two drivers it was 31 / 28 / 41). A player who races every 15 minutes and finishes on
the podium earns well over half their cash from races (`luau tools/race_share.luau`).
Prices are generated by `tools/calibrate.luau` (anchor milestones → per-item prices, rounded to
friendly numbers) and written back with `luau tools/calibrate.luau | python3 tools/apply_prices.py`.
Land prices are hand-tuned, so check the diff after `apply_prices.py` (its pattern matches land
items too). Bikes earn x1.25 (Rusty) and x1.6 (Carbon Sprint) lap cash. The Dirt Track oval is
300 studs (`lapBase` 62, which keeps `tools/sim.luau`'s season milestones within about 15 s of
the 583-stud layout's); per second the Rusty earns $8.2 and the Carbon $11.0, against $5.2 for a
Carbon Spikes sprint on the centreline (the line the economy pays), and the Rusty still earns
38% more than a Turbo Shoes sprint on the quickest clean line (`tools/check_tracks.luau` checks
both bikes against every sprint). The Rental Kart earns $27.2 a second there. Laps are half as
long as before, so the clean-lap streak and the lap-count trophies come about twice as fast in
time at tier 0.
Always re-run `luau tools/sim.luau` after touching Tracks, Vehicles, Catalog, Economy or Races.

### Real players (tools/sim_players.luau, 2026-12-02)

`luau tools/sim_players.luau [-a SEEDS [COHORT_SEEDS]]` plays the live rules second by second for
four archetypes (casual kid, regular, grinder, AFK idler; parameters and sources at the top of the
file) over 200 seeds each: real sessions and days, laps slower than ideal, time off the laps,
walking to the buy pads, races joined or not on the 15-minute clock and paid when they finish,
trophies, the group bonus, daily rewards, per-session playtime gifts and boosts, AI pay online and
offline (25%, 8 h cap), idle kicks, and New Seasons up to Season 10 (`Purchases.FINAL_REBIRTH`).
A second pass adds churn to show who ever gets there. Median active play / calendar day, with
the 2026-12-02 pacing prices (`-a 120 1000`; before them in brackets, from `docs/TIME_TO_MAX.md`):

| | Casual kid | Regular | Grinder | AFK idler |
|---|---|---|---|---|
| First vehicle | 0:03 / day 1 (0:04) | 0:03 / 1 | 0:03 / 1 | 0:03 / 1 |
| Kart Circuit | 0:20 / day 3 (0:26 / 3) | 0:17 / 1 | 0:14 / 1 | 0:15 / 1 |
| First AI driver | 0:26 / day 4 (0:45 / 7) | 0:19 / 1 | 0:15 / 1 | 0:17 / 1 |
| GP-1 | 0:57 / day 8 (1:16 / 12) | 0:55 / 2 | 0:49 / 1 | 0:51 / 2 |
| Season 1 complete | 1:04 / day 10 (1:24 / 13) | 1:07 / 3 | 0:59 / 1 | 0:59 / 2 |
| Season 4 complete (all content) | 3:25 / day 30 (4:09 / 37) | 3:23 / 9 (3:50 / 10) | 2:56 / 2 | 3:03 / 5 |
| Season 10 complete (final) | 7:02 / day 63 (8:09 / 74) | 6:51 / 20 (7:34 / 21) | 5:50 / 3 | 6:11 / 11 |

- The greedy sim smooths race prizes into a steady rate. Paid as lumps when each race ends (as
  the game does), the same greedy player takes 4.2 h to Season 4 complete and 7.4 h to Season 10,
  not 3.2 / 5.6 h: income compounds faster than one race every half hour can pay it back.
- Short sessions earn far more per minute played: offline pay (2 h of AI pay per day at the cap),
  daily rewards and the playtime gifts all come per session or per day. Offline pay is ~80% of a
  casual kid's cash, so they need fewer active hours than the greedy player but ten times the days.
- With churn, about 72% of casual kids ever buy a vehicle (half leave inside 5 minutes; 65%
  before the pacing pass), ~39% reach the Kart Circuit (25%), ~31% hire a driver (4.5%) and about
  1% finish Season 1. Regulars nearly all finish Season 1 (by day 3) and about half reach Season 4
  complete; grinders finish everything in 3-4 days. Of all new players (55% casual, 30% regular,
  10% grinder, 5% AFK) 85% get a vehicle, 62% a driver (45%), 29% Season 4 complete (25%) and 16%
  Season 10 (12.5%), a best case: the archetypes keep players far longer than the median game.
- Dead zones: the longest no-purchase stretch is ~9-12 active minutes in Season 1 (races
  included). Without race time the longest quiet stretch is ~5 min for a casual kid (7 before the
  pacing pass, 3 stretches over 3 minutes instead of 6), ~3 min for a regular, grinder and AFK
  idler, mostly before the Cigar Classic, Rental Kart and Shifter Kart.
- `luau tools/sim_players.luau -a sens [SEEDS]` moves one input at a time (figures below are from
  before the pacing pass). For everyone but the
  grinder, cash is not what holds them back: offline pay hands them more than they can spend, so
  the time to max is set by the days they play (the 8 h offline cap) and by walking to ~800 pads
  (314 to Season 4 complete). Doubling the time to notice and walk to a pad adds ~1 h of play to
  Season 4 complete for a casual kid (+2.3 h to Season 10); halving the days played doubles the
  calendar days; never racing is slightly quicker in play time (races take session time and the
  cash is not needed). Only the grinder depends on races: never racing adds ~30 min to Season 4.
- The pad guide's effect is an assumption until play-test data comes in: half the time to notice
  and walk to a pad (`GUIDE_FACTOR`). Since 2026-12-03 the guide only shows when FIND NEXT is
  pressed, so that factor is a ceiling (every pad found with the guide); the default run without
  it is the floor. The default run and the table above are without it (the
  ARCHES numbers were set before it); `luau tools/sim_players.luau -a 120 1000 guide` runs with it.
  With the pacing prices and the guide together: casual kid first driver 0:20 / day 3, Season 1
  complete 0:58 / day 9, Season 4 complete 2:58 / day 26, Season 10 5:56 / day 52; regular Season 4
  / Season 10 complete 3:06 / 6:02; grinder 2:42 / 5:19; AFK idler 2:46 / 5:24. Casual kids who ever
  get a vehicle / reach the Kart Circuit / hire a driver 76.2% / 44.6% / 34.4%; all new players
  86.9% vehicle, 63.9% driver, 29.5% Season 4 complete, 17.1% Season 10. These match
  `docs/TIME_TO_MAX.md`'s fix-6 prediction. The greedy sim does not change (it buys in 4 s).

## World
- The central complex (plots, circuit, hub, terrace and promenades) stands on its quays at Y = 0,
  inside |x| 1,040 and |z| 932, in **Paddock Bay** at the middle of **Emberfrost Island**, with
  water all round. The island is described under **Emberfrost Island** at the end.
- Two rows of three 640×500 plots face each other across the **Grand Prix circuit**. Each row's
  gates open onto a promenade (paving, lamps with team banners, a two-lane road down the middle
  that runs on over car bridges to the island; palms and food trucks on the quay strips).
- The circuit (~4,500–5,500 studs, 44 wide) has a long south main straight, a heavy braking zone
  into T1, fast sweepers, a chicane and a hairpin; a pit lane with 6 team garages; a 12-box grid;
  a start gantry with five light pairs; grandstands; tyre walls, armco and catch fences (cars
  stop at the barriers' colliders; an invisible FootBarrier wall from the ground to each fence's
  rail stops walkers: owner, play-test 2026-11-23, "the track fences are not solid"). It is
  dressed as a sponsored Grand Prix stadium (see **Grand Prix stadium** at the end).
- **No corner tighter than r 52** (owner, 2026-12-03: "the race course I feel like had too many
  super sharp turns ease up the turns slightly"). The sharp corners were opened about 30%, radii
  only (no vertex moved): T1 r 59 (was 45), the bus-stop chicane T6-T9 r 52 (was 40), the hairpin
  T11-T12 r 52 (was 40; its two arcs now meet) and the tight left at the top of the "V", T13, r 59
  (was 45); T2-T5, T10 and T14 (r 70-150) are unchanged. The lap is 4,869 studs (was 4,915). The
  GP-1 takes the eased corners 11-12 km/h faster (T1 and T13 86 km/h, the chicane and the hairpin
  80) and its ideal lap is 54.1 s (was 56.3). The straights, the overtaking spots (the T1 stop, the
  chicane, the hairpin) and every building are where they were; the lap-distance dressing (sponsor
  zones, camera towers, hoardings, marshal posts, the Turn One floodlight extras) moved with the
  track, and `Build/Circuit` still gives these corners inside masts and straight inside barriers.
  Not wider: the Grand Prix Motorbike gains on the Formula 2 in slow corners and must stay quicker
  than it here (0.06 s a lap now, 0.34 before). `tools/check_circuit.luau` fails any corner under
  r 52.
- The **south viewing terrace** (`World.Terrace`): a GRAND PRIX sign beam with a team-colour
  band over the opening in the south promenade wall, and a paved terrace with benches in the gap
  between the main grandstands, looking over the back of the grid. It was the race lobby and the
  spawn until 2026-12-03; now it is only a place to watch from. The opening is level with the
  road, so a free-roam car can drive onto the terrace; the guard puts it back on the road beside
  it ("That's the viewing terrace: cars stay on the road").
- The **infield plaza** is the **hub** (owner, 2026-12-03: "the race lobby should be the same spot
  where u spawn in which should eb the same spot as the main place with all the trophies and
  leaderboards"). It holds the trophy monument, the Robux showroom (Aero-Formula and Hypercar on
  turntables), the daily kiosk (a "Daily Reward / Open" prompt at its counter, E, 8 studs, on
  foot, opens the DAILY tab of the rewards panel), the three leaderboards and, between the
  monument's team flags and the boards, the RACE LOBBY pad (`Circuit.Hub`: centre (76, 0), 22
  across). The SpawnLocation is on the pad: every session starts there, and so does every respawn
  until a paddock is claimed (after that, respawns are at home). GO TO RACE, the chequered flag
  and QUIT RACE without a paddock all land on the pad too (`Lobby.spawnCFrame`: within 6 studs of
  its centre, facing TOP EARNERS with the other two boards either side and the monument behind),
  and anywhere on the plaza counts as already being there (`Lobby.contains`). Two footbridges
  link it to the promenades and the paddocks over the track (north bridge straight up the north
  path, south bridge from the plaza's east side).
- Each plot: a team fence round the land you own (9 studs to the rail; its parts are car
  barriers, and an invisible FootBarrier wall to the post tops stops walkers too, past any jump:
  owner, play-test 2026-11-23), wasteland beyond it, team HQ at the promenade
  edge, pit lane, track, trackside props. The HQ is walk-in at every stage: stage 0 is a camp
  (a site trailer with a sofa, shoe shelf, driver desk and the Team Office cabinet; a tarp
  gazebo with a folding table; the kart container and carports in the garage row), stage 1 a
  walk-in steel workshop over the middle four bays (a roller-door opening per bay, a back room
  with a workbench, a tyre store and a mezzanine office up a steel stair), stage 2+ a factory
  with all ten pit garages, a walk-in build hall (telemetry desk, parts racks, engine bench) and
  from stage 3 real upper floors: the Design Office, the Trophy Hall and the Esports Lounge, all
  reached by one stair core along the hall's promenade side (X 13.5..60.3, Z -219..-210) that
  climbs to a bulkhead on the roof (hospitality deck, helipad, sky lounge). Stairs (owner,
  2026-11-22: "too close", "too small"): every flight is at least 8 wide and at most 30 degrees
  (the hall's run 27, the others 23, the workshop's 25), with a level landing halfway; the
  character walks an invisible ramp under visual treads; everything under a flight stays within
  1.2 of its walking line, so the runs stack 12 apart with 10.8 clear over every tread, and each
  slab is cut away where the flight below comes within 10 of it. Rails only on open sides (a
  handrail on the solid wall, glass balustrades on the open ones); on each level the core's
  north side is a floor-to-ceiling glass wall, so no rail crosses the way and nobody walks in
  under a flight. Each flight's soffit (its opaque underside) collides, so the default camera
  following a climber pulls in under the flight above instead of passing into it and losing the
  character behind its treads. The pocket under the core's first landing (X 52..60, behind the
  hall run's top) is kept empty for Floor 2's buy pad, a dead end away from the stair's foot at
  the core's west end. Every other building pad stands on the top floor, directly under what it
  builds (`Land.buildingHome`; owner, play-test 2026-11-23: "pads on the ground floor sell
  third-floor items"): the Glass Facade's and the next storey's in the top storey's lobby at
  X 42, Z -190 (Floor 3's on floor 2, Floor 4's on floor 3, the Sky Lounge's on floor 4), the
  rooftop Hospitality Suite's and Helipad's beside it at X 53, Z -190. Every wall, floor, glass panel, rail and stair a player can touch collides; only
  decoration (treads over the ramp, lights, rugs, frames, signs on walls, leaves) is walk-through.
  The floors (owner: "very empty and dystopian"): carpet, a warm ceiling with warm panel lights,
  and wood partitions at X 10 and X -26 (8.5-high doorways) that break the 130-stud sight line;
  the east room of every floor is a lobby round the stair (reception desk, a lounge on a team rug,
  hot desks, a water cooler, a trophy cabinet, team photos, a whiteboard, plants), the middle and
  west rooms the floor's theme (desk pods, a glass meeting room and bookshelves; trophies on
  plinths and in cabinets; sim rigs, a bar and a sofa lounge). The white-out was the outdoor
  Atmosphere haze over long white rooms: each floor (and the hall and sky lounge) has an
  invisible IndoorVolume, and Controllers/IslandFX eases the haze to a fifth and the density to a
  quarter while the camera is inside one. The helipad (f_helipad): a deck 37 across on the roof's
  east end, its top 2.8 over the roof, overhanging the roof edge on girders, with a white edge
  line, edge lights, a yellow touchdown ring, the H and a glass rail, reached by steps on its
  west side from the open roof; the bulkhead door opens onto the roof, and the walk from it runs
  west between the bulkhead and the pad to the steps, the hospitality deck and the sky lounge; a
  circle 34 across is flat and clear; the invisible HelicopterSpot part (ClearRadius 17) marks
  where the Sky Shuttle parks (its rotor tips and tail stay inside that circle). `tools/test_facility`
  checks all of this offline. The hall has a white ceiling under the fascia; the LED ribbon
  round each storey is four thin non-collidable edge strips. The factory's toolbox and tyre stack stand east of the garage
  row (X 74, Z -166.5). The
  Second Garage Bay is the Formula 2's lean-to at stage 1 and a walk-in tyre store from the
  factory on; the simulator room and the museum are walk-in glass halls with doors.
- **The Dirt Track** (tier 0, id `DirtOval`, so best laps from the 583-stud motocross layout
  and the older oval don't carry over) is a worn dirt running-track oval in the middle of the
  240 × 240 Starter Yard (owner, 2026-11-20: you start out running and biking, so the first track
  is short and simple, and the tracks get funkier tier by tier). 300 studs at width 14: two
  56-stud straights and two r30 semicircles (`Config/Tracks`, four fillet vertices). r30 is the
  tightest bend every car allowed on tier 0 can take, the Hypercar and the Aero-Formula pass cars
  included (6-DOF, at full pace: the Hypercar runs 1.1 studs wide, the Aero-Formula 6). The start
  straight runs along z -125 past a plywood start gate; the spawn is at (-8, -141), beside the
  start line. The racing line is flat. The dirt meets the lawn on a 4-stud sloped verge (about
  8.5 degrees, trampled dirt then dead grass), not a step, so a bike riding back on is never
  launched; it runs at full width all the way round (the spawn mat stands 9 studs off the edge,
  clear of it). Dressing, all homemade with no brands:
  - **Chalk lane lines,** mostly rubbed out: the three lane boundaries (3.5 studs apart) in short
    broken, wobbly dashes (most of them gone), faded into the dirt and partly see-through,
    lying under the ruts and patches.
  - **Corner-cut blockers:** stacks of three old tyres along the inside of both bends, 1.9 studs
    past the dirt edge and at most 2.9 studs apart (alternate tops whitewashed), with the Cone
    Markers on top once bought. Characters hit the round tyres (FootBarrier); vehicles hit one
    smooth invisible strip per run of stacks (chord boxes from stack centre to stack centre, the
    face 0.15 behind the front of the rubber), so a car brushing them slides along a flat face.
    (Until 2026-11-20 each stack had its own square, world-aligned box whose corners stuck half a
    stud out past the tyres every 3 studs and spun slow cars round them.) On foot the lap rules
    back them up (`Track/FootPace`): more than 1 stud off the dirt and the lap is no longer
    clean; more than 0.8 stud past it on the inside of a bend, or 3.5 studs anywhere else, is off
    the track, but with a buffer (owner, 2026-11-24): the lap is void only once one step off lasts
    over 1 s or the steps off in a lap add up to over 3 s (`FootPace.buffer`), or at once past 3
    studs into a bend's infield or 8 studs anywhere (a real cut). The checks start once a runner
    has been on the dirt since the line (the spawn and pads sit off it), and "Lap not counted"
    shows only after 90% of a lap.
  - **Berms** (`TrackLayers`, still built on any tier-0 bend tighter than r17, so none on the
    oval): solid, rounded banks of loose dirt on the outside of a tight bend, with the hay
    standing out past them and the Builder's structure-spot bands reaching `HAIRPIN_HAY` further.
  - a solid **tabletop jump** (2.4 high) in the back lawn well off the racing line, a scaffold
    **announcer stand** with a hand-painted COMMENTARY panel, tin roof, horn and ladder behind
    the back straight, facing the oval, three **marshal posts** (crate, faded flag, sand bucket)
    outside the bends past the hay, sagging post-and-tape with knocked-over stakes along the
    straights, half-buried tyres, bricks and planks along the edges, tyre ruts, damp patches and
    clods on the dirt, a broken picket fence, a puddle in the infield, dead grass, ten junk piles
    until Clear the Junk, and a hand-painted PADDOCK / DIRT TRACK sign (LAPS = CASH) in the west
    bend's infield facing the spawn.

  Every prop has a fixed home (`Land.DirtProps`, `Land.DirtJunk`) that the dressing, the
  Builder's structure spots and the pads all keep clear of; `tools/test_progress.luau` checks
  every prop, junk pile, Yard Lights pole and pad home against the lap (footprint at least 14
  studs from the centreline, the lap poles 16). Its tier-0 upgrades (start line,
  cones, hay, chairs, sponsor board) are makeshift versions until the Kart Circuit. The oval's
  straights are too short for the usual 6-8 stud gap between the dirt and a structure spot, so on
  tier 0 the Folding Chairs and the sponsor board ask for 16 studs (`Builder` `TIER0_GAP`; they
  land beside the main straight's start line and outside the north-east bend).
- **Pads by the start line** (Kart and Club Circuits): the track upgrade's pad, like the bike
  pads, keeps its rim 2 studs short of the armco line (track edge - 5); Trackside's boards,
  banners and floodlights keep off it, the bike pads and the shoe pad (`Land.frontPads`). The Yard
  Lights pad stands back by the paddock's edge kerb, clear of the Folding Chairs' spot.
  `tools/test_trackside_pads.luau` checks every fixed pad home against the real structure spots
  and builds the track layers round every pad that can show.
- **Track edges** (owner, 2026-11-22: "The tracks should also be level with the grass cuz if I
  somehow drive off the track and try to get back on sometimes I can't or the car spazzes out").
  A wheel is a sphere cast that refuses ground facing less than 0.45 up, and the chassis box
  rides 0.5 above the ground on the F1 family, so the old square 0.6 edge of the asphalt tiers
  (kerbs 0.72, gravel 0.45) caught the wheel side-on and the body on the face. Now every plot
  track from the Kart Circuit up (`Build/TrackEdge`, shared by the builders and the check) has, out
  from the edge: the kerbs, run-off paint and gravel 0.05 proud of the track where bought, a
  grass shoulder level with the track elsewhere on that band (it narrows at 0.4 studs per stud
  past each band's end, so no band ends in a face), then a grass verge falling 0.64 over 4.5
  studs (7.6 degrees) to 0.04 under the lawn. The pit lane is built on the track's own chords
  (`Trackside` takes its quads from `TrackEdge`) and is part of that level band, with the verge
  widened beside its entry and exit tapers. Its shape (owner, play-test 2026-12-01: the way in and
  out was far too tight): full depth (13) and the pit wall over plot-local X -110..110
  (`TrackEdge.PIT_HALF`), then a 66-stud taper at each end (`PIT_TAPER`) to the track edge at X
  176 (`PIT_REACH`), its outer edge at 11.1 degrees to the lap (it was 18 studs, 35.8 degrees,
  past a wall to X 150). The pit wall ends in a 6-stud pointed nose in team colour at each end,
  with a slightly wider frictionless collider, so a car cutting in or rejoining glances off it. The
  lane's outer line follows each taper's edge, mitred onto the straight line at the lane's corner
  (no notch; the slanted piece is 0.01 higher where they overlap). A car leaving the fast lane at the nose tip turns
  about 8 degrees to reach the track at the tip, with 3 studs or more of asphalt outboard of it
  the whole way (it was about 25 degrees). One shape on both the National and the Championship
  Circuit, so the tips stay 8 studs short of the west end of the National Circuit's straight;
  `check_tracks` checks the tips against both straights, the edge angle and that line. The armco
  and corner barriers leave a gap over the whole lane and both tapers. The same 4.5-stud verge
  runs along the lane's outer edge onto the paddock, so a car out of the garages or back from the paddock gate drives straight
  up onto the lane; the pads on that strip (`Land` pitStripZ, and the chairs, lamp and podium
  homes beside them) stand back from its foot, midway between it and the bay openings, and on the
  Championship Circuit, where the strip is only 11 studs, their track side sits a little into the
  foot with the rim still 0.05 or more proud of the slope. Trackside's boards, banners and
  floodlights keep off it. On the inside of a tight bend each side's verge stops just past where it
  meets the other's, at the same height, so the inside closes into a cone. The spawn mat on the
  Kart and Club Circuits moved 3.2 studs further from the edge, clear of the verge (the spawn
  itself is unchanged). The Grand Prix circuit has the same treatment (`Build/CircuitEdge`): kerbs
  0.05 proud on the stations' chords, a 2.5-stud verge from the track (or kerb) edge to just
  under the turf (7.3 degrees), shoulders tapering past every kerb end along the kerb's own edge,
  gravel 0.05 proud of the turf, and a 2-stud verge on the pit lane's open edges. The limits:
  no step over 0.06 (under the smallest bump-stop start, the Rusty Roadster's 0.067) and no
  slope over 9.5 degrees (the 10.9-stud wheelbase then hangs 0.46 under a crest, clear of the
  lowest body). `tools/check_tracks.luau` and `tools/check_circuit.luau` sample every layout and
  every set of edge items a plot can own across and along the lap and fail on either;
  `check_tracks` also fails a pad with ground under it more than 0.35 up.
- The **owner door** (plot-local X -95, 28 wide) is the only way in. It is a purchase (2026-11-20,
  the owner): the catalog's **Owner Door** (Facility, $400, prestige 3). Until it is bought the gap
  holds a rusty farm gate swung open, with a plywood team board, and anyone may walk or drive in.
  The Owner Door brings the laser curtain in team colour, and a visitor who isn't allowed is put
  back on the promenade: on foot facing away from the plot (`Plots`, the message at most once
  every 3 s); in a car on the promenade road's right-hand lane facing along it, a low flyer at its
  height (VehicleService's guard, the Door rule under **Free roam**). Owner can set it
  Locked / Friends / Open (the Tablet's TEAM page; before the purchase it says the gate is open
  and SetDoor answers "Buy the Owner Door first"). Saves from before (data version 3) that own
  anything get the Owner Door free, so no one loses a lock. On Friends, a visitor is let in while the friend check is still
  running, and a failed check is retried after 10 s instead of being cached as "not a friend".
- Lighting: Future-style realistic lighting, Atmosphere, Bloom, ColorCorrection, SunRays, Clouds.
  The server's `DayNight` runs the 18-minute cycle and blends Lighting between a day, a warm dusk
  and a clear moonlit night look (Lighting replicates, so every client sees the same sky). Since
  2026-11-19 the night is darker (the owner's call, island P15): a dim blue-grey outdoor ambient
  (84, 92, 128), under the strict bound for noon-shade surfaces (about (104, 106, 115) at the night
  exposure), moonlight (`Lighting.Brightness`) 1.1, a darker sky-occluded ambient and atmosphere and
  a small colour-grade lift for near-black asphalt. The aim is about 20% of the daytime brightness
  unlit (it was 40%), so headlights (every car at night, `IslandFX`), floodlights and the Yard
  Lights carry the night. Exposure stays +0.25 (day -0.1), so every lamp is as bright as before.
  Not yet seen in Studio.
  Covered areas (garages, under the stands) are darker too. The dark blue sky
  with stars and a moon at the Roblox default size (`WorldHub` Sky), glowing lamps and neon still
  say night. Lights
  tagged `NightLight` and parts tagged `NightNeon` switch on with the workspace `Night` attribute.
- **Night lighting on the Grand Prix circuit** (`Circuit`): 75 lights in all, from floodlight
  masts round the lap (three of them placed by hand outside Turn One), lamp banks over the main
  straight and the pit lane, lights along the pit wall, the stands and the garages, and fill
  lights where the lap would otherwise have dark gaps. Every bank lights the full half-space in
  front of it (Angle 180). Shadows stay off so the cost stays flat. The breakdown is under
  **Grand Prix stadium**.
- **Yard Lights** (`t_yardlights`, $120, unlocked by Clear the Junk): tall wooden poles with
  two yellow work-light heads each, a string of bulbs across the paddock and a battered diesel
  generator on a pallet. They light the paddock and the track at night at every track tier and
  HQ stage (`Config/Land.yardLights` places them clear of the pads, spots, keep-outs, the spawn
  mat and the track; at most 16 lights per plot). Their output is kept low on purpose, since with
  shadows off the pools overlap across the yard: it is set so the ground under them should stay
  at or below about 80% of its noon brightness while still clearly above the unlit night. That is
  a target, pending the same Studio check as the night look.

- **Breakable props** (2026-11-20, the owner: "if you crash into something like a bench... you
  break the bench... if you lamp post hit it should fall, bushes should fall"). A car at 9 studs/s
  (14 km/h) or more breaks the street furniture it hits; slower, the prop is solid and the car
  bumps it. Config `Breakables`, builder helper `Build/Breakable`, server `Services/Breakables`,
  client `Controllers/Breakables`.

  | Kind | Where | What happens | Weight (kg) |
  |---|---|---|---|
  | Bench | promenades, viewing terrace, island lookouts and pads | splinters: seat and back split into planks, the iron legs fly | 9 |
  | Crate | empty Dirt Track crates | splinters | 5 |
  | Cafe | quay strip cafe sets | the table, stools and parasol tip over and scatter | 5 |
  | Chair | empty folding chairs, the cool box | scatter | 2 |
  | Cone | plot cones (the Dirt Track's on the tyre stacks) | scatter | 0.6 |
  | Junk | junk piles, marshal posts | scatter | 6 |
  | Lamp | promenade, plaza, gate plaza, pad, causeway and landmark lamps | snaps 0.9 over the ground: the stub (and a lamp's base block) stays, the rest falls away from the car pivoting over its foot; the light goes out | 29 |
  | YardPole | Yard Lights poles | as a lamp; its strings of bulbs fall with it (sandbags stay) | 22 |
  | Hedge | promenade hedges, built in 6-stud sections | knocked flat where it stood, leaves fly | 1.6 |
  | Bush | the island's wild shrubs | knocked flat, leaves fly | 1.2 |

  Solid as before: trees, palms, rocks, planters, guard rails, CarBarriers, bollards, tyre walls,
  the Dirt Track's tyre stacks and hay bales, the food trucks, a chair or crate with a fan on it,
  everything inside the buildings, and the Grand Prix circuit.
  - **Speed lost:** the car keeps `1 - m / (carKg + m)` of its velocity, m the prop's weight: the
    Rental Kart loses about 1 % on a bush, 5 % on a bench and 15 % on a lamp post; an 800 kg
    formula car about 0.2 %, 1 % and 3.5 %.
  - **Who decides:** the driver's client (it simulates the car) tests a box round the car's body,
    stretched two frames along its velocity, against the streamed-in props' hit boxes (their parts
    within 5 studs of the ground, so a lamp's arm never counts). It breaks the prop on its own
    screen before contact and reports `HitProp`. The server checks the reporter's own car is within
    the prop's reach + 14 + half a second of travel, the claimed speed is at least 0.9 x the
    minimum and no more than the car's speed-guard cap (top speed x 1.35 + 20, the flight speed
    while the Aero-Formula flies; the server's own view of the car lags the driver by a few tenths
    of a second, so it is not used), and at most 30 hits in 3 s; then it sets
    `BrokenAt` (server time) and `HitVel` on the prop. A hit not confirmed in 2.5 s stands again
    on the driver's screen.
  - **Everyone sees it:** each client hides the prop (seen-through, not solid, not queried, lights
    dark, signs off) and, within 320 studs of its camera, draws its own debris from `HitVel`. A
    prop that streams in already broken shows broken, without debris. No loose part replicates and
    the server's copy never changes.
  - **Debris** is client-local in the `Debris` collision group (the world and itself, never a car
    or a walker), fades after 30 s, and is capped at 160 parts (100 on a phone), oldest first.
    Stubs and flattened bushes stay until the prop comes back. A crushed bush is a thin, darker
    mat with a few clumps dragged the way the car went, leaf scraps around it.
  - **Respawn:** 180 s after the hit, once no walker or car is within its reach + 8 (checked every
    5 s), the server clears both attributes and the prop stands again everywhere.

## Systems
| System | Server | Client |
|---|---|---|
| Data | Session-locked DataStore (`SaveStore`), autosave 90 s, idempotent receipts, versioned migrations (a save written by a newer build is left untouched and the player is asked to rejoin, so an out-of-date server never drops items it does not know). Another server's fresh lock is waited on (up to 30 s) before it is taken; a rejoin waits for this server's own release; BindToClose waits for every release in flight. Every write carries its session and a rising sequence number, so an older write that lands late (a save still retrying) is skipped and never relocks a released save; while closing, the final write goes at once and requests stop retrying after 20 s. Every saved snapshot stamps lastOnline (once the offline driver pay has run, so a quick leave or a shutdown before it still pays the time away next join) and play time | `Sync`/`Patch` replicated state |
| Plots | Assignment, ownership, door rules, teleport home | Door effects |
| Builders | Builds track/facility/props and the world deterministically from owned items | Build-in animations |
| Island | `IslandBuild`: builds Emberfrost Island's roads, bridges and landmarks in 8 ms slices at start, generates the terrain only when the bake stamp differs, publishes the far view, sets `IslandReady` | region banner, far view, headlights, rotors, lighthouse beam |
| Laps | In-order progress along the track spline (10 Hz), anti-cut, minimum lap time; on the Dirt Track the foot cornering cap (the Humanoid's PaceCap attribute) and the foot lap limits | Lap panel, sector colours |
| Vehicles | Builds the chassis model, spawns on the plot grid or circuit, network owner = driver, 4 Hz bounds + speed guard, puts a driver who gets out on a clear spot beside the vehicle (not in flight, not in a race before the flag), parks every vacated vehicle with its Ride / Drive prompt | Physics sim, input, camera, audio, tyre/smoke FX, rider pose, tachometer |
| Races | Schedule, GO TO RACE entries with the picked car, grid, lights, standings (4 Hz), tyre wear and pit stops (with `PitService`: one crew and box per team, the jack), prizes | Race HUD, car picker, start lights, AI ghost cars, Pit HUD, pit crews |
| AI drivers | Lap timer per driver from a speed profile, pays each lap straight into cash | Ghost car along the track |
| Leaderboards | OrderedDataStores with budget checks, debounced writes, in-server fallback | World boards (SurfaceGuis) |
| Shop | ProcessReceipt, pass cache, boosts, Race Day | Live prices, shop UI |
| Retention | Trophies (laps, cars, tracks, seasons, races, podiums, wins), season trims (`SetTrim`), daily streak, playtime gifts; `ChallengeService`: daily challenges | Panels and toasts |
| Feedback | `Feedback`: the `SendFeedback` RemoteFunction validates (Util/FeedbackRules), rate-limits and saves player reports to `Feedback1` + `Feedback1Index`; `list` for the owner's REPORTS view (text filtered by TextService when sent) | `UI/Feedback`: the FEEDBACK button and panel |
| Island activities | `IslandActivities`: times the island time trials (10 Hz samples of each driver's Roam car, voids, `Activities.check`), checks `IslandCollect` pickups against recent positions, pays, saves `island` in PlayerData, keeps the global best per trial in OrderedDataStores | `UI/IslandMap` (MAP, the map, waypoint guide), `Controllers/IslandActivities` (local wrenches and gates, run clock) |
| Analytics | `Analytics`: AnalyticsService onboarding funnel, Cash sources and sinks, custom events (see "Analytics") | none |
| Admin | `AdminService`: the `Admin` RemoteFunction runs test commands (cash, unlocks, races, tyre wear (refused on a bicycle), passes, time of day, save reset) only for the user ids in `Config/Admins`, rate-limited, every call printed to the server output | `UI/AdminPanel`: an ADMIN button and panel plus chat commands, built only for an admin |

## Daily challenges and season trims
- **Daily challenges** (`Config/Challenges`, `Services/ChallengeService`, the DAILY tab of
  `UI/Rewards`). Three a UTC day per player, rolled when the saved day is not today (on join and
  checked every second, so they turn over at UTC midnight like the daily streak), from the ones the
  player can do now: drive 10 laps or 5 clean laps on the plot track and earn 15 minutes of income
  (at least $1,000, rounded to two figures) always; buy up to 3 upgrades while any can be bought;
  finish a Grand Prix once a vehicle is owned, and finish one in the top three once one has been
  finished; hire an AI driver when the next is buyable and costs no more than cash plus an hour of
  income. The draw is seeded by user id and day, shown in a fixed order. Progress is the server's:
  every PlayerData change to cash, stats, race, owned or derived re-reads plot laps, clean laps,
  lifetime cash, items owned, Grand Prix finishes, podiums and AI drivers and adds each rise since
  the last read (a counter that falls, as owned at a New Season or everything at an admin reset,
  just rebases; the challenge reward itself never counts as cash earned), capped at the goal,
  replicated at most once a second. Rewards are seconds of current income like the daily reward
  (laps and clean laps 120 s, earn 150 s, buy 120 s, finish 180 s, podium 240 s, hire 150 s, each
  with a floor of twice its seconds in dollars), claimed with CLAIM (`ClaimChallenge(index)`:
  validated, one call per 0.5 s, refused on a day that has turned). Unclaimed ones go with the day.
  Saved as `data.challenges = { day, list }` (no save VERSION bump: SaveStore fills the field for
  old saves, a damaged list is rolled again). On the DAILY tab they sit under the streak: a head
  with done / total and the time to the next ones, then a row each (what it asks, the reward, a
  progress bar with its count, CLAIM / IN PROGRESS / CLAIMED); a finished one lights the DAILY tab
  dot and the REWARDS badge count, and opening REWARDS lands on DAILY. The day tiles give up their
  extra height to make room, so the page may scroll.
- **Season trims** (`Config/Rewards.SeasonTrims`). Seasons 5 to 10 bring no new items, so each of
  those New Seasons unlocks a trim: Copper, Jade, Violet, Glacier, Platinum and Champion (gold). A
  trim replaces the team accent on every car (the Accent paint channel: wing endplates, fins,
  pinstripes, so the driver's helmet too) in `VehicleService.tint` (plot, Roam and race cars,
  repainted at once when the pick changes) and `Garage.livery` (the parked displays). Reaching the
  season writes its season trophy ("Copper Season", Silver; "Champion Season", Gold) and wears the
  new trim at once (`RewardService.check`); the season trophies are for show (`noBonus`, no +2%
  cash, so `tools/sim.luau` and `tools/sim_players.luau` are unchanged). The TROPHIES tab has a
  SEASON TRIMS card above the trophies: TEAM plus one swatch a season (grey "SEASON 7" until
  reached), a yellow ring round the one worn; a tap calls `SetTrim(season)` (0 = team colours;
  only reached seasons, rate-limited). Saved as `data.seasonTrim`. The Team Office's season card
  ("New in season 5") and the New Season confirmation ("You gain: ... the Copper trim for your cars
  and the Copper Season trophy") say what the next season brings, and the Season band's subtitle
  names the trim.

## Feedback
Owner, 2026-12-05: "a tab somewhere to report bugs or suggestions" before the game goes public.
- **Panel** (`UI/Feedback`): a small free side-menu button, FEEDBACK (speech bubble, after FIND
  NEXT, never a Robux look). BUG or SUGGESTION (toggles), a multi-line box (cut at 500 characters,
  live "N / 500" counter), SEND, and the note "Thanks! The developer reads every report." where the
  server's answer shows. Touch, gamepad (BUG selected on open, D-pad between toggles, box and SEND;
  B closes) and keyboard. One panel at a time (`OpenPanel` = "Feedback"); closes on the X, B, the
  Roblox menu, another panel, and a race screen (the side menu is hidden for the race anyway).
- **Rules** (`Util/FeedbackRules`, pure, `tools/test_feedback.luau`): kind Bug or Suggestion; text a
  valid UTF-8 string (at most 4,000 bytes read), tabs to spaces, other control characters and
  invisible ones (C1, zero-width, bidirectional overrides, byte order mark) removed, at most one
  empty line in a row, trimmed, then 10 to 500 characters; platform hint Touch, Gamepad or
  Keyboard (anything else is stored as Keyboard). One report a minute and ten a UTC day per user
  id, in the server's memory (a different server starts its own count); one request in flight per
  player. A refused or failed report does not use up the minute.
- **Storage** (`Services/Feedback`): DataStore `Feedback1`, key `r_<os.time()>_<userId>`, value
  `{ kind, text, filtered, userId, name, displayName, time, placeVersion, jobId, platform, team,
  plot, cash, season }` (team and plot when claimed, cash and season when the save is loaded), written with the
  author's user id attached for erasure requests; OrderedDataStore `Feedback1Index`, same key to
  `time`, so the newest can be listed. Every call in pcall with 3 tries; when they fail the player
  is told to try again in a minute, or in Studio that Studio Access to API Services is off.
- **Reading** (ADMIN panel, owner only): READ REPORTS lists the newest 30 (kind, player, age,
  device, season, text), OLDER the next 30, NEWEST starts again. The text is filtered when it is
  sent, while its author is still in the server (`TextService:FilterStringAsync(text, author)`,
  then `GetNonChatStringForBroadcastAsync()`), and stored as `filtered` beside the raw text; a
  filter failure leaves `filtered` out and the report is saved all the same. The list shows the
  stored filtered text. A report without one (saved before 2026-12-18, or its send-time filter
  failed) is filtered for the owner when listed (`GetNonChatStringForUserAsync(owner)`), which can
  fail once the author has left the server: "(could not filter)". The raw text is read in Creator
  Hub's Data Stores Manager.

## Analytics
Roblox AnalyticsService, server only, behind `Services/Analytics` (2026-12-18). Every call in pcall;
in Studio nothing is sent unless the workspace attribute `AnalyticsDebug` is true (then each event is
also printed; Roblox records events only from published games). Saves marked `adminTested` are never
logged, and the admin tools add cash without a sku, so admin cash never is. The services do not
require the module: `PlayerData.addCash(player, amount, sku)` / `spend(player, amount, sku)` /
`reportCash` / `logEvent` forward to the hooks it sets (`PlayerData.setAnalytics`). Offline test:
`tools/services/analytics.luau`.
- **Onboarding funnel** (`LogOnboardingFunnelStepEvent`, once per player ever): 1 Joined (a fresh
  save: nothing earned, owned or played), 2 Claimed Team, 3 First Lap Finished (`stats.laps`),
  4 First Vehicle Bought (owns a vehicle item, or a later season), 5 First Grand Prix Finished
  (`race.finishes`), 6 First Team Driver Hired (owns a driver item, or a later season). The save's
  `onboarding` bit mask (default 0, no VERSION change) records each step logged. A save from before
  the funnel gets joined, the claim and every step it already shows marked unlogged as it loads, so
  only new progress is logged; an admin reset keeps the mask.
- **Economy** (`LogEconomyEvent`, currency `Cash`, the balance after each change): sources Lap,
  AIDrivers (both summed per player and sent once a minute and as the player leaves, to stay well
  inside the 120 + 20 x players a minute limit), AIDriversOffline, GrandPrix, DailyReward and
  PlaytimeGift (TimedReward), and Robux products as `Robux<product key>` (IAP); sinks: each pad
  purchase under its item id (Shop), SeasonFee, and SeasonReset (the cash a New Season clears).
  Summed cash still pending is sent before any other change, at the balance before it. Roblox
  groups SKUs past 100 as Other: the 84 catalog items plus 13 named SKUs is 97, so a large catalog
  growth should switch pads to one SKU per branch.
- **Custom events** (`LogCustomEvent`, CustomField01): NewSeason (value the new season number;
  Cash or Prepaid) and GrandPrixFinish (value the finishing place; the event key), for a car that
  took the flag.

## Robux shop
- Passes: Aero-Formula 999, 2x Cash 299, VIP 399, Apex Hypercar 499,
  Pit Wall 149 (+50% Grand Prix cash), Gold Livery 149, Neon Trails 99, Turbo Shoes 49.
- Products: income packs (10 min 29, 1 h 149, 6 h 599), 2x boosts (15 min 49, 1 h 129),
  Race Day Bonus 99 (triple one race's prize), Season Fee 299 (banked as a credit for the next
  New Season; once the credits held cover every season left the card shows ALL PAID, and a fee
  that still arrives pays 2 hours of income instead), Streak Save 49, Starter Pack 99
  (once per session while its offer runs). A Streak Save
  bought ahead of time lasts until a missed day uses it; the shop shows STREAK SAVED while one
  is held. Shop and Rewards scroll on short phone screens instead of refusing to open, and
  gamepad B closes them before it can start the hold-to-exit.
- Robux vehicles earn like the owner's best earned car, never more per lap nor per second: fun,
  not pay-to-win (`Progress.lapMult`: a Robux car that laps quicker, the Apex Hypercar, has its
  lap pay scaled down by the lap-time ratio on that track). AI rivals drive one only when drawn
  round an entrant in that car (`Races.aiVehicle`).
- **Pushing Robux.** Four Robux-green pads stand together in the Robux corner by the
  Aero-Formula's plinth (X 113, Z -241 to -208, `Land.ROBUX_CORNER`), with the Apex Hypercar's
  locked showcase west of the plinth, out of the walk in front of the garages (2X CASH, VIP,
  FLYING CAR, 2X BOOST; owned passes are swapped for other offers):
  no sparkles or lights, their cards bob only gently. Walking on one opens the purchase
  prompt. A one-time **Starter Pack** (R$ 99: 30 minutes of income, at
  least $2,500, plus 30 minutes of 2x cash) pops up about 90 s after a paddock is claimed with a
  real 15-minute countdown, and keeps a STARTER button in the side menu while it runs. When a
  buy fails for cash, a "NEED $X MORE?" card offers the smallest instant-cash pack that covers
  it (at most every 3 minutes). The shop, the HQ garage (Robux cars, the header "+") and Team
  Office (2x Cash then VIP on TEAM), rewards and race screens carry Robux
  shortcuts with BEST VALUE / POPULAR / LIMITED ribbons; those placements are guesses until
  there is sales data.
- Prices are read live with `GetProductInfoAsync`; the config price is only a fallback label.
  Ids in `Config/Shop.luau` stay 0 until the place is published; a 0 id is never sent to
  MarketplaceService. In Studio, set the workspace attribute `DevAllPasses` to own every pass.
- Pass ownership is checked on join (two tries per pass). A pass whose check fails both times
  stays unknown, not "not owned": it is checked again 10 s later, then every 20, 40 and 60 s
  until MarketplaceService answers, and only then does the offline driver pay stop waiting for
  it. An income pack (and the Starter Pack, Season Fee cash) replayed on join waits up to 30 s
  for the check so 2x Cash and VIP count. A bought pass, and every product with a thank-you,
  plays the Purchase celebration (PASS UNLOCKED / PURCHASE COMPLETE) as well as the toast.

## Social bonuses
Friends, Premium and the group each add +10% cash (owner list items 14, 15 and 18, 2026-12-18). Each
is one more factor in `Economy.globalMult` (`FRIEND_MULT`, `PREMIUM_MULT`, `GROUP_MULT`, all 1.1),
multiplied with the Seasons, 2x Cash, VIP and a timed boost, so it reaches every payment that reads
the global multiplier or the income rate: plot laps, AI driver pay (online and offline), race
prizes, daily and playtime gifts and income products, exactly like VIP. They never touch
`Progress.lapMult`, so a Robux car still earns like the owner's best earned car, never more. None of
them is saved (the save format and `PlayerData.VERSION` are unchanged): they are session flags
(`Session.group / friend / premium`) mirrored on the player as the `GroupBonus`, `FriendBonus` and
`PremiumBonus` attributes, and each change re-sends the income figures (`incomeRate` patch).
- **Friend bonus** (`Services/Social`): on while at least one of your Roblox friends is in the
  same server. Each pair is looked up once with `Player:IsFriendsWith` (pcall'd), cached by user
  ids and forgotten when either leaves; a web error is not "not friends": it is asked again after
  15 s, three tries in all (`Config/Social`). Everyone's bonus is worked out again when a lookup
  answers, a save finishes loading and a player leaves. (Plots keeps its own per-plot friend cache
  for the Owner Door: that one is per plot owner and visitor, gives the benefit of the doubt while
  pending, which a cash bonus must not.)
- **Premium perk** (`Services/Social`): `Player.MembershipType == Premium`, read when the save loads
  and again on `Players.PlayerMembershipChanged`. No Premium card in the shop yet.
- **Group bonus** (`PlayerData`, on join): the group is `Config/Social.groupId`: the owning group
  when `game.CreatorType` is Group (then `game.CreatorId` is the group's id), else
  `Config/Social.GROUP_ID` when it is set (nil by default), else none. One `IsInGroup` check per
  join, pcall'd (a failure counts as not a member for that session).
- **HUD** (`UI/TopBar`): a small green chip right of the 2X BOOST pill, FRIEND BONUS +10%, PREMIUM
  BONUS +10%, or FRIEND AND PREMIUM BONUS +21% (multiplied as they stack). No motion; it folds away
  with the 2X pill on a race screen and slides out with the column for a racer. The group bonus
  has no chip.
- **INVITE** (`UI/Invite`): a free side-menu button (purple, two figures, order 5 after FEEDBACK)
  that calls `SocialService:PromptGameInvite` (pcall'd). It is only added when
  `SocialService:CanSendGameInviteAsync` answers true (a failed check is asked again twice, 20 s
  apart; a "no" means the button never shows, as in Studio).

## Seasonal: Christmas
- **When:** automatic by date, from 1 December to 6 January inclusive (UTC).
  `src/shared/Config/Season.luau` decides `Season.Christmas` once, when the module is first
  required; everything below reads it at server and client start. A server keeps what it started
  with until it restarts: one started on 6 January keeps the snow and decorations until then, and
  one started on 30 November stays green. The server writes its answer to the workspace attribute
  `Christmas`, and clients take that (so a client joining that server on 7 January still gets the
  snowfall, and a client's own clock never matters); by date only if the attribute is missing.
  `Season.OVERRIDE` (true / false; nil, the committed value, = by date) forces it for testing.
  `tools/test_season.luau` checks the dates (UTC, both ends, every day of a year) and the override.
- **What it changes:**
  - Terrain colours: Grass, LeafyGrass and Ground in `Config/Island.MaterialColors` become blue-whites
    (`Season.TerrainColors`), and so does the far view's hub stand-in (`FarView.hubColor`). Sand, rock,
    slate, basalt, lava and the sea keep theirs. Colours are not in the terrain checksum: no re-bake.
  - `Terrain.Decoration` is set false (no grass blades through the snow). If the engine refuses the
    write, the server warns and the flag is unticked by hand in Studio.
  - Every part built with Grass or LeafyGrass through `Util/Geometry` (lawns, turf, verges, plot slabs,
    weeds, later plot builds) becomes Snow, keeping the grass grip and drag as `Grip` / `Drag`
    attributes so lap times and the AI never change; hedges, palms and leaves only frost.
  - Falling snow (`Controllers/Snowfall`): one particle box riding over the camera, 80 flakes a second
    (30 on phones and low graphics), paused under roofs and bridges. Cars kick up snow, not grass.
  - A colder, crisper day (`Season.Lighting`, written in `WorldHub.lighting` before DayNight snapshots
    its day look, so dusk and night still blend from it).
  - Decorations (`Build/Festive`, positions in `Util/FestivePlan`) under `workspace.Festive`: a giant
    tree with a star, Neon baubles and presents on the infield plaza by the hub; a tree with presents
    (and a snowman where there is room) beside each paddock gate on the fence-side sidewalk; candy
    canes either side of every gate's apron; string lights between the promenade lamps (linked to the
    lamps, so a toppled lamp takes its strings); snowmen on the plaza, infield, quay lawns and the
    seven island pads; wreaths on the pit building; a garland and wreath on the start gantry.
- **Rules:** every decoration is CanCollide, CanQuery and CanTouch false (except the giant tree's
  trunk), small bits cast no shadow, each cluster is an Atomic model for streaming. 11 PointLights
  in all (tagged NightLight, on at night only), the rest is Neon. About 2,800 parts.
  `tools/test_festive.luau` keeps every footprint off the roads, the circuit, the pit lane, the gates
  and the plaza props.
- **Turning it off:** nothing to do: from 7 January each newly started server builds the normal
  colours, materials and light, no snow falls and no `workspace.Festive` is built (an old one is
  removed); servers still running from before keep the snow until they restart (shut them down from
  Creator Hub to switch everyone at once). To force it either way set `Season.OVERRIDE`. The place
  file has `Terrain.Decoration` unticked by hand (since 2026-12-05) and the server never turns it
  back on: tick it again in Studio and publish after the season if the grass blades should return.

## Art direction
- Clean, bright, readable; every team colour shows up on the HQ, kerbs, barriers and cars.
- **UI looks like a normal Roblox simulator**, not a broadcast graphic (`UI/Kit`): FredokaOne for
  titles, numbers and buttons, BuilderSans for copy; solid fills with a 3 px dark outline and a
  3D lip; no semi-transparent strokes. Text is at least 14 px at whole sizes (no TextScaled;
  the world pad labels are the exception, TextScaled between 14 and 16-21 px with a 13 px floor
  on the Robux pads' subtitle; the client's big-screen broadcast and showroom plaques use Kit
  `Scaled` labels, which take the largest whole size from 14 px up to their box or cap, measured
  with TextService and refitted when the text changes: `Kit.fitText`),
  light text of 18 px and up gets a solid dark outline, text on light fills is dark, and panels
  sit on whole pixels (even sizes under centre anchors, `Kit.crisp`, `Kit.safeScale`). Robux
  prices always show the U+E002 glyph on green. Attention effects (bounce, wiggle, shine, pulse)
  only ever rest on whole pixels.
- **Racing trim** (2026-12-02, the owner: "more of a racing vibe ... still the same roblox vibe
  but more F1 tech"): bright toy-like accents on that look, not a broadcast graphic. Every
  `Kit.window` has the pit header (accent plate raked off at 20 degrees, a yellow and a white
  speed slash, a Carbon and twill end-cap with a chequered flag and the red X) and a red and white
  kerb under it, so the body starts at 72 px under a 56 px header (`Kit.windowBodyTop`). Kit also
  has kerbs, chequers, raked plates, team livery slashes, chevrons, gold/silver/bronze position
  plates and toy-bulb start lamps. Carbon is only an end-cap or a small well; purple means race
  best, green faster, yellow slower; no tyre-compound colours. No racing trim and no idle motion
  on Robux surfaces.
- Vehicles are procedural (`BodyKit`); everything else procedural from `Util/Geometry`.
- **Drivers** (2026-12-03, the owner: "the way I sat in the car was awful like off center. Also
  slap a helmet on me"). The player's own avatar sits in every car on its centreline: a template's
  Seat attachment is on x = 0, unrotated, and Roblox's SeatWeld only lifts the avatar straight up
  from it (`tools/test_seat_fit.luau`; the Apex Hypercar is a centre-seat car between twin headrest
  fairings). While seated in anything but a bicycle or the Sky Shuttle the player wears a racing
  helmet (`Shared/Vehicle/Helmet`, built by VehicleService on the server so everyone sees it): a
  shell in the car's Primary paint, a Secondary crown stripe and a dark visor band, sized from the
  head (R15, R6, scaled), hats, hair and glasses hidden under it and put back when it comes off
  (out of the seat, a death, a respawn, the car removed).
- **Every model and build is screenshot-reviewed from all angles** (front, rear, both sides,
  top, low three-quarters, underside where visible) for z-fighting, gaps, floating parts and
  texture stretching before it ships. `tools/dev/zscan2.luau` finds coplanar faces that differ in
  look (exact for blocks, wedges and cylinder caps) and drops faces buried inside other blocks.
  The shipped vehicles, the world (hub, promenades, circuit) and a plot at every track stage up
  to a maxed Season 4 plot have no visible pairs beyond sub-0.01 stud² slivers at strip joints.

## Grand Prix stadium
The shared circuit is dressed as a sponsored Grand Prix venue, all in parts and SurfaceGuis built
in code (no meshes, no image assets). `Build/Decor.luau` holds the brands, the painters and the
venue props, `Build/Circuit.luau` places them, and `Config/Circuit.luau` holds the zones and
sites. The art spec, its as-built changes and the budget are in `docs/specs/venue.md`. The racing
surface, barrier lines, colliders and pit lane line are unchanged by the dressing; the kerbs,
gravel and verges were reworked on 2026-11-22 so a car can drive back on (see **Track edges**
under World).

- **Sponsors.** Twelve invented brands in `Decor.BRANDS`, each with field, wordmark and accent
  colours, a Roblox font and a logo mark built from Frames. None copies a real sponsor's name,
  colour pairing or typography.

  | Brand | Role | Field / wordmark / accent | Font | Mark |
  |---|---|---|---|---|
  | SOLVANTA | Title sponsor | indigo / white / orange | Roboto Heavy Italic | rising sun |
  | HALCYRA TYRES | Tyre partner | graphite / white / cyan | Roboto Condensed Bold Italic | tyre |
  | FIZZLO | Refreshment partner (soda) | green / white / pink | Luckiest Guy | bubbles |
  | NOVAFUEL | Fuel partner | royal blue / white / amber | Michroma | eight-point star |
  | KORVEX LOGISTICS | Logistics partner | signal red / white / charcoal | Oswald Bold | stepped parcels |
  | VOLTRIX | Energy drink partner | lime / deep purple / purple | Bangers | lightning bolt |
  | STRATOVA | Official timekeeper | burgundy / white / silver | Jura Bold | clock |
  | TORQUA OIL | Lubricants partner | slate / white / mint | Sarpanch Heavy | oil drop |
  | PIXELWAVE | Gaming and streaming partner | magenta / white / cyan | Fredoka One | pixels |
  | LUMENTA | Lighting and broadcast partner | sunflower / navy / white | Nunito ExtraBold | halo |
  | BRAKEWELL | Brakes partner | safety orange / black / white | Roboto Condensed Bold | brake disc |
  | ZEPHYRA AIR | Airline partner | petrol / white / coral | Josefin Sans Bold | tail fin |

- **Event.** The race is billed as the SOLVANTA PADDOCK GRAND PRIX (`Decor.EVENT`): a chequer
  block, the sun mark, SOLVANTA in orange and PADDOCK GRAND PRIX in white `Decor.FONT` on
  Solvanta indigo. The race UI still names the circuit Paddock Grand Prix (`Circuit.Track.name`).
- **Sponsor zones.** The lap is cut into 11 zones (`Circuit.BrandZones`, by lap distance from the
  start line). Every wall, hoarding and screen in a zone carries its brand, and neighbouring zones
  always differ in hue. In lap order: NOVAFUEL (Turn 14 and the run onto the main straight),
  SOLVANTA (the start line, the grid and the spawn view), ZEPHYRA (the south footbridge), VOLTRIX
  (the braking zone, Turns 1 and 2), TORQUA (the esses), KORVEX (the east half of the back
  straight), LUMENTA (its west half and the north footbridge), FIZZLO (the chicane), PIXELWAVE
  (Turn 10), BRAKEWELL (the west straight and the hairpin), STRATOVA (Turn 13 and the run to the
  last corner).
- **What each structure carries.**
  - Barrier walls: one tiled wrap per wall piece (pieces up to 64 studs, 10 pixels per stud) in
    the zone's brand, with the accent stripe along the top; the stripe and the lockups stay level
    across the joints. Where the run passes from one barrier to the next (the wall face steps, as
    on the Chicane wall), every lockup that would cross the joint shifts to whichever side is
    nearer, 0.3 studs clear of it (`WrapRun.joints`), so no end cap shows through the letters.
    As built this goes wrong round a curve, where the joints come every 7.8 studs: the Chicane
    wall's 13 lockups collapse onto 5 spots and both curved stretches go bare (`docs/STATUS.md`).
    Pieces under 12 studs take the brand colour only; in front of a grandstand
    they also get the plain field and stripe (no lone mark), so the brand runs on unbroken round a
    curve.
  - Tyre walls: every belt is white with the HALCYRA logo (the brand inverted).
  - Pit wall: the event title on the track face, SOLVANTA on the lane face.
  - Pit building: the event title on the front roof fascia, PADDOCK CLUB in SOLVANTA on the back,
    team bands on the garage headers, panels and paddock signs.
  - Start gantry: STRATOVA on both glowing beam faces, and a header box above the track with the
    event title toward the oncoming cars and STRATOVA on the other side.
  - Grandstands (naming rights): MainWest NOVAFUEL and MainEast SOLVANTA, both MAIN GRANDSTAND;
    TurnOne VOLTRIX, TURN ONE GRANDSTAND; Chicane FIZZLO, CHICANE GRANDSTAND. Seats are vertical
    team-colour blocks (Silver seats a shade darker, with every third row in the team's accent,
    so they do not read as bare concrete). The back wall is in the brand colour, and the back
    bands (one per column bay) alternate the stand-name banner and the brand wrap. The roof fascia
    is cut into pieces of at most 40 studs (`FASCIA_PIECE`), each with the brand-and-name banner,
    so the lockups repeat at one cadence. The end walls are dark concrete with the banner on the
    outer face only. A `RoofBrand` panel lies on the roof ribs (0.1 into them, so no rib crosses
    it) and reads upright from the side that faces the nearest promenade: from the back for
    MainWest, MainEast and TurnOne, from the track for the Chicane stand.
  - Footbridges: NorthBridge LUMENTA, SouthBridge ZEPHYRA, on glowing girder wraps.
  - Camera tower plates: LUMENTA. Motorhomes, garages and flags: team colours.
- **Text sizing.** Painters lay out in canvas pixels and give every label an explicit
  whole-pixel TextSize; nothing on a pixel canvas uses TextScaled. A one-line label gets the size
  whose capitals are 0.607 of its nominal box height, smaller if the string would be wider than
  the box, at most 100, in a box exactly one line tall placed so the capitals stay centred.
  Wrapped text gets the largest size whose lines fit within 94% of the width. A row that must
  match (the screens' team chips) takes the smallest fit for all. Widths come from per-font
  tables measured from the font files (`FONT_W` for `Decor.FONT`, each brand's `aspect` and
  `TAG_W`) times a per-font `scale` in `METRICS`; where the game server can measure text
  (TextService), the measured widths replace them. Only `Decor.logo` (laid out in lockup heights),
  fonts with no metrics, `Decor.label` and the record board still use TextScaled, always with
  TextWrapped set first: Roblox clears TextScaled when TextWrapped is set false after it, which
  had left nearly every wordmark at the default 8 px. On the circuit there are 960 TextLabels:
  892 at an explicit size, 68 scaled, none at 8 px, the smallest drawn at 14 px.
- **SurfaceGui lighting** (constants at `canvas` and `shade` in Decor):
  - Brand canvases by day: LightInfluence 0.1 and Brightness 0.95 (`LIGHT_INFLUENCE`,
    `LIGHT_BRIGHTNESS`), so walls, fascias and back bands stay within about 15% of the brand
    colour however much sun they catch. Top faces (the roof panels) take LightInfluence 0.
  - Glowing canvases (the screens and their headers, the gantry, the pit roof fascias, the
    footbridge girders): LightInfluence 0 and Brightness 1 (`GLOW_BRIGHTNESS`). Their parts are
    tagged `LEDBoard`, and the client DayNight raises them by 45% at night, so they are the only
    surfaces that glow.
  - Night: every other canvas is tagged `BrandCanvas` and follows the workspace `Daylight`
    attribute in 30 steps (`DAYLIGHT_STEPS`) down to LightInfluence 0.05 and Brightness 0.3
    (`NIGHT_INFLUENCE`, `NIGHT_BRIGHTNESS`), so the floodlights shape the walls instead of the
    walls looking self-lit. `Decor.label` canvases (grid numbers, brake, sector and pit boards,
    the podium numbers, the LAP RECORD frame) also carry `BrandLabel` and keep Brightness 0.45 at
    night on side faces (`LABEL_NIGHT_BRIGHTNESS`).
- **Night lighting, 75 lights** (up from 63; the budget comment is in `Circuit.luau`): 47 lap
  masts (including the three `Circuit.FloodlightExtras` at lap distance 815, 862 and 930 on the
  outside of Turn One), 2 pit lane masts, 4 pit wall banks, 7 grandstand roof banks (the TurnOne
  roof's split into four, `STAND_BANKS`), 4 seat strips, 2 pit roof banks, 1 garage ceiling fill,
  6 garage bay lights and 2 footbridge lamps. Every bank uses Angle 180 (`BANK_ANGLE`): a
  SurfaceLight narrower than 180 is cast from a point behind its face, which left most of a long
  bank's length unlit (the Turn One braking zone came out nearly black). The grandstand roof
  banks run at 4 (`STAND_FLOOD_GLOW`, cut from 6 when the night shots showed the grid asphalt at
  twice its noon value); the four TurnOne banks share 1.5 times one bank's light (3.5 each) and
  the Chicane bank runs at 3, so the white and Silver seats and the Chicane wall's FIZZLO green do
  not wash out. The garages: the ceiling fill under the first-floor slab is faint (Range 18,
  Brightness 0.35; at 1.4 it flooded every bay to near white), each bay's ceiling lamp carries its
  own PointLight (Range 13, Brightness 0.55), and the bay dividers and back wall are a darker grey
  (150, 154, 162) over a darker floor (112, 114, 118), so the bays keep their depth at night. All are tagged `NightLight`, with Range 60 at most and Shadows off. The pit
  wall's lamp bank stops short of the podium.
- **Hoardings** (`Circuit.Hoardings`): outside the esses (lap distance 1000 to 1440) and at Turn
  13 (3980 to 4060 and 4120 to 4260), 3 studs behind the double armco. Each 2.8-tall branded
  board is lifted 2.5 studs (`lift`) clear of the armco rails (tops at 2.58) and stands on a grey
  concrete plinth (`HoardingBase`) from the turf. Square posts 0.8 wide (`HoardingPost`) cover the
  joints between chords, and the back carries the same wrap at 8 pixels per stud
  (`HOARDING_BACK_PPS`).
- **Podium** (`Circuit.Podium`): a balcony on the pit building's first-floor terrace over the pit
  lane at x 31, centred on the fourth bay so the gantry's pit-side leg (x 0) is not in front of it
  from the start line or the middle of the main grandstand. A 1.2-thick deck, 24 by 8 and 0.6 into
  the slab, with its underside clear of the garage header behind it and a PODIUM banner on its
  front edge. Steps 3.6, 2.8 and 2.2 tall (first in the middle, second on +X, the crowd's left),
  with the numbers in the upper half of each face; a low 0.6 clear kick pane in front and 1.5-tall
  side panes. Behind it, a step-and-repeat backdrop of SOLVANTA, STRATOVA, ZEPHYRA, NOVAFUEL,
  HALCYRA and VOLTRIX whose tiles start above the glass line; a tile that contrasts less than
  2.2 to 1 with white (VOLTRIX lime) gets a thin outline in the brand's darkest colour.
- **Motorhomes** (`Circuit.Motorhomes`): one per team on the paddock apron behind its garage, 34
  by 10. A team-colour body with the team band along its lower 3.6 studs and tinted window bands
  above on both long sides, split into six panes by mullions in the team's second colour; a glass
  upper deck; roof and awning in the second colour; a glass door over two steps on the end toward
  the plaza footpath. At night a warm strip under the awning's lip and team-colour strips under
  the roof edges glow (`NightNeon`).
- **Screens** (`Circuit.Screens`, `Decor.screen`): TurnOneScreen (48 by 27, VOLTRIX) in the Turn
  One infield, level with the infield masts so no mast crosses it from the stand or the braking
  zone, and ChicaneScreen (30 by 16, FIZZLO) behind the chicane's catch fence, both facing their
  grandstand. The page shows the event title bar with a red LIVE pill (top 20%), the brand panel
  with its full lockup (58%) and six team chips (22%), every chip name at one size. The frame's
  back carries the brand, and the header above the frame is a glowing lightbox.
- **Camera towers** (`Circuit.CameraTowers`, `Decor.cameraTower`): six 10-stud truss towers with a
  camera and an operator, 10 studs behind the barrier at lap distance 760 (the infield before Turn
  One), 1200, 2000, 2780, 3280 and 3860. A site that is not clear of the masts, stands, screens and
  hoardings is skipped. The 5 by 1.2 plate under the deck shows the full LUMENTA lockup.
- **Flags**: six team flags on each of the MainWest, MainEast and TurnOne roofs, over the back
  column line, all flying the same way. `Decor.flag` is a 7 by 4.5 SmoothPlastic flag (so the
  colour stays true) on a 0.4 pole, and its `height` is the clear height under the flag (8 on the
  roofs). Each flag carries a band of the team's second colour (Silver alone read as a blank
  sign). The flags fly in the bare stretches between the roof panel's lockups, with at least 20
  studs of bare panel either side of a group (`FLAG_CLEAR`); a roof lays out one lockup fewer
  where they would not fit (TurnOne shows two VOLTRIX lockups).
- **Plot podium** (Trackside): text too light to read on the white wall (lime, sunflower,
  silver) draws in the brand's wordmark colour or the team's second colour, edged in the light
  colour.
- **Budget** (circuit, offline count): 9,242 parts, 520 SurfaceGuis, 5,929 GUI instances under
  them, 8.82 million pixels of canvas (largest canvas side 966 pixels) and 75 lights (69 at the
  rework, plus the 6 garage bay lights of the final pass). Before the
  rework: 8,060 parts, 264 SurfaceGuis, 4.14 million pixels and 63 lights.

## Emberfrost Island
The open world round the central complex: free roam up mountains, over a volcano and across two
big suspension bridges, with sea all round. The build spec with every number is
`docs/specs/island.md`; the research and the map previews are in `docs/research/island/`
(`previews/map.png` shows the whole island as the first build had it, with the switchback stacks).
Versions 4 and 5 were baked into the place and checked in Studio by numbers and by one screenshot
review; the fixes from that review are not yet seen in Studio. VERSION 6 (the winding mountain
roads below) is checked offline only: it has not been baked, seen or driven in Studio, and no one
has driven the island by keyboard (`docs/STATUS.md`).

**Hard rule: the centre does not change.** The plots, circuit, hub, terrace and promenades stay on
their quays at Y = 0. No terrain is ever written inside |x| < 1,040 and |z| < 932. The harbour bed
is exactly -14 at every quay face, so the hub walls and the plot harbour quays sink 1 into sand
and the yachts still float.

### Layout and regions
- One C-shaped island wraps **Paddock Bay**, with the hub in the middle and water all round it.
  The main island spans x -5,800 to 5,750 and z -6,100 to 5,100: 80.3 million square studs of
  land, plus six islets. Sea fills everything out to ±8,192 (surface -3, bed down to -46).
- North, the bay opens through the **Windward Strait** under the Windward Bridge. South, it
  narrows to the **Emberline Narrows** under the Emberline Bridge, with **Mount Emberhold** (the
  volcano) behind. West rise the **Frostcrown Highlands** (986 at the top). East is **The Anvil**,
  a sandstone mesa (top 400, cliffs 130), under **Stormhorn Ridge** (728).
- 22 named regions (`IslandShape.regionAt`), among them Harebell Vale, Harebell Pass, Driftwood
  Cove, Sentinel Coast, Cinder Lands, Lava Coast, Kestrel Downs, Brightwater Flats, Glasswater
  Lagoon and Beacon Point. Driving into a new one slides a NOW ENTERING banner down at the top
  centre (`Controllers/IslandFX`). Every name is invented.
- Seven level **pads** where roads meet: the four bridge-end plazas, Driftwood Cove, and two
  lookouts at the top of the climbs, **Frostcrown Summit** (826) and **Anvil Brink** (398). Every
  pad is a reset point.
- **Points of interest:** the Frostcrown Lookout tower on the summit, the Anvil Brink lookout,
  Driftwood Pier with moored boats, the Beacon Lighthouse (its lamp turns), a wind farm of 8
  turbines on the mesa (rotors turn), the Gull Rock islet, and place boards at Harebell Pass and
  Brightwater Straight. About 2,100 trees and scattered rocks (9,000 parts) stand off the roads,
  clear of every viaduct and arch end, each sunk 0.5 into the ground.

### Roads
- **Roads are parts on the terrain, never voxel terrain.** Voxel ground ripples by 0.14 to 0.27,
  which threw bikes and karts into the air in the driving audit. Each road is an Asphalt slab 3
  thick, with concrete kerbs 0.02 under the asphalt (flush to the eye; truly flush tops overlapped
  in slivers that flickered), a sloping skirt outside each kerb and a 6-stud verge; the
  terrain is carved to sit 1.5 under the road top. Viaduct parapets reach 0.05 under the deck slab,
  crib wall copings sit on the block's own frame, and the footbridge glass rails stand 0.03 in from
  the deck edge, for the same reason. The one terrain road is the **Lava Track**, a
  slow 1,771-stud trail.
- 16 roads, 101 km of paved road (101,047 studs). There are no dead ends: every road ends on a pad
  or joins another road, and the only ends are the two lookouts.
- **Classes** (`Island.RoadClasses`), with 12-stud lanes:

  | Class | Roads | Surface | Max grade | Crest / sag radius |
  |---|---|---|---|---|
  | ring | Bayshore Road West and East | 36 | 7 % | 1,600 / 700 |
  | express | Brightwater Road | 32 | 4 % | 4,000 / 1,800 |
  | coast | Sentinel Coast Road, Coast Road | 32 | 8 % | 1,600 / 600 |
  | basin | Ember Basin Road, Sunrise Road | 32 | 7 % | 800 / 400 |
  | mountain | Frostcrown Road, Harebell Pass Road, Windward Ladder, Anvil Road, Anvil Climb, Crater Road | 28, 36 in hairpins | 11 % (the long legs hold 7.5 to 10.9 %), 4.5 % in hairpin cores (they hold 4.6 to 4.7) | 450 / 240 |
  | trail | Lava Track (terrain) | 20 | 12 % | 250 / 150 |
  | bridge | Windward Bridge, Emberline Bridge | 63 (4 lanes) | 3 % | 50,000 / 1,600 |

- **Vertical curves** come from the driving model: a crest radius of at least 2v²/21.9 and a sag
  of at least v²/21.9 at the class design speed. A crest with a straight run-up of over 400 studs
  gets a radius of at least 1,100 (54 of them), so an F1 or F2 car at full speed keeps its wheels
  down. Next to a hairpin such a crest stays out of the hairpin (845 and 850 there, both on the
  Frostcrown Road), where a car is braking far below lift-off speed.
- **Joints.** Road parts meet in butt joints. Inside a vertical curve a joint comes every fold·R
  (at least 4 studs), so the vertical fold at a joint is the class fold: 0.015 rad (ring, coast,
  express, bridge) or 0.025 (the rest). On a plan curve R is the one the inner kerb edge sees,
  ((r - half) / r)² of the centreline's (0.55 at radius 60), and across a tee warp a joint also
  comes every fold / twist per stud, so the twisted strips there fold by the class fold at most. Each asphalt strip is two exact triangles; where they would
  fold by more than the class fold (the helical twist of a graded curve, a tee warp) the strip is
  split across the road into up to 6 strips (`Island.RoadBuild`).
- **Merged runs.** Where consecutive strips of the asphalt, a kerb or a skirt each came out as one
  box Part, end to end in one plane and one line (a straight on one grade, or a curve so gentle
  every corner stays within 0.002), the run is one Part up to 256 long (the streaming minimum
  radius), so the look is the same with fewer joints: 1,912 fewer road parts (kerbs 816, skirts
  633, asphalt 463; the kerbs and skirts went from 25,138 parts to 23,689). Hairpin kerbs (white
  and grey) never merge.
  The documented hope of 10,000 to 15,000 does not hold: on straights the strips are already up to
  64 long, and nearly all the kerb and skirt parts are on curves (trapezoids with end wedges, and
  triangles), where no two strips share a plane.
- **Folds as built.** `tools/measure_island.luau` measures the fold across every edge between
  asphalt faces in the built parts, and fails where a road folds by more than twice its class fold
  (0.03 on the ring, coast and express roads, 0.05 on the rest). The largest per road: 0.015 on
  the ring and coast roads, 0.022 to 0.024 on the basin roads, 0.017 on Brightwater Road (its tee
  on the Coast Road at -7.9 %; before the split strips the worst anywhere was 0.061), 0.029
  on the Anvil Climb, 0.036 to 0.039 on the Crater Road, Harebell Pass Road, the Anvil Road and the
  Windward Ladder, and 0.047 on the Frostcrown Road by hairpin 2. Those edges sit at the tangent
  points of graded tight curves and hairpins (there are no transition spirals, so the grade leaves
  a kink of grade·q / (r - q) at lateral offset q), where a vertical curve starts beside a plan
  curve, and at the ends of tee warps on steep through roads. 941 of the 32,207 edges are over
  their class fold.
- **Hairpin rule.** Every hairpin has a centreline radius of at least 41.5 (the eight are 41.5 to
  47.7). The road widens to 36 through it, with 24-stud tapers, so at radius 41.5 the inside kerb
  edge is 22.0 from the centre of the bend; a GP-1 at full lock (25 degrees) runs its inner rear
  tyre on radius 20.5, so it can follow the inside kerb at about 23.6 degrees of lock. Hairpin cores
  are graded 4.5 % (they hold 4.6 to 4.7; the check allows 5). Kerbs alternate white and grey, and a
  chevron board and a guard rail stand on the outside. No junction sits on a hairpin. Every other
  mountain curve is radius 60 or more (the tightest are the bends at the road ends and Harebell's
  pass bend), and on the mountain roads the plan heading never jumps between elements
  (`check_island` fails a jump over 0.002 rad; the one left on the other roads is Bayshore Road
  East's 0.02 at s 40, from the version 5 fit, and is reported).
- **Winding mountain roads.** The six mountain roads are hand-designed alignments
  (`RoadDesign.alignment`) that wind round the mountains on long curved traverses, with 8 hairpins
  in all:
  - **Frostcrown Road**, one through road from the West Gate to Frostcrown Summit (11.4 km): two
    long legs up the ridge flank with one hairpin, north onto the straight over the saddle (level
    at 316, where Harebell Pass Road leaves), up the south arete, two curved traverses across the
    east face (the second on the 1,472-stud Frostcrown East Face Viaduct into its hairpin), the
    summit traverse (over the 424-stud Frostcrown Summit Viaduct), then the last two legs and the top
    hairpin on a graded terrace
    (`Island.Faces`, FrostcrownTop) into the summit pad. The traverse below the summit passes 113
    to 131 from the pad's edge, so the pad's slopes meet its verge as graded ground, not a cliff.
  - **Harebell Pass Road**, west off the Frostcrown Road at s 5,106 on the saddle straight, level
    round the radius-60 pass bend, then down in one 3.3 km sweep round the ridge toe to the Coast Road at
    s 1,900 (3.8 km, no hairpins). Driftwood Cove is 1,900 up the Coast Road from its end.
  - **Windward Ladder**, Frostcrown Summit down the north face in six curved traverses (0.7 to 2.0
    km) and five hairpins to the Sentinel Coast Road at s 6,800.
  - **Anvil Road**, Bayshore Road East over the north-east col (level at 184) and down the east
    flank to the Coast Road at s 17,580, no hairpins; the **Anvil Climb** leaves it at the col and
    sweeps round the east flank and across the mesa top to Anvil Brink, no hairpins.
  - **Crater Road**, a double spiral with no hairpins: the north thread climbs clockwise one full
    turn to the north notch, crosses the lava lake on the causeway at 470, and the south thread
    descends anticlockwise about 390 degrees to the south breach and the Coast Road. The threads
    stay 230 or more apart.

  The long legs hold 7.5 to 10.9 %, and no pitch is steeper than the class 11 %. Two different
  roads within 10 of each other in height never pass with their verges under 40 apart (the
  closest are the second hairpins of the Frostcrown Road and the Windward Ladder, 48.4 apart).
- **Junctions.** A branch ends on the through road's kerb edge at its surface height, at a right
  angle. Every mountain road end is level and straight for at least 40 studs from a through road's
  kerb and 30 from a pad edge (`Island.RoadEnds`). The roads fitted from control points keep the
  version 5 fit, baked and checked in Studio: the pad or kerb height held to a PVI 30 out (the next
  vertical curve may reach into it) and the stub fillet starting at least 8 from the end, so 14 ends
  are level or straight for less than the rule (`check_island` reports them), and the Lava
  Track keeps 8 straight. A branch's last 80 studs twist
  from level to the through road's grade, and the through road's vertical curve over a mouth has a
  radius of at least 1,600 (`Island.TeeCurve`). Each mouth corner gets a
  radius-20 kerb-return flare (26 corners). Every tee sits on a straight or on a through curve of
  radius 250 or more, so no mouth needs an edge fan along a curved kerb. Round each flare the
  terrain verge widens by up to 6 (in full within 12 of the flare's middle, fading out by 30), so
  the ground never comes up through a flare or buries its skirt. At a flared tee the branch's end
  edge and the mouth's corners take their heights from the through road's surface (the branch's
  own crossfall there is not the through road's: they met in 0.08 to 0.11 lips at the mouth's
  corners), and every strip's points lie on the straight joint edges between the exact corners, so
  asphalt and kerb meet the next piece flush (`measure_island` walks every joint line and every
  flared tee mouth: no step over 0.05, or 0.065 where asphalt meets kerb). A trail's mouth (the Lava Track's two) keeps the through
  road's kerb, and a basalt apron in the trail's own material (`TrailApron`) runs from under the
  kerb's outer edge 6 out, sinking to 0.15 under the trail's ground there, so the terrain (4-stud
  voxels cannot step at the kerb line) no longer sags into a dip and meets the kerb in a 0.5 to 1.3
  lip; `measure_island` checks the line from the kerb's top out across both mouths.
- **Guard rails.** A steel rail with an invisible CarBarrier collider behind it (characters walk
  through) stands wherever the ground 6 or 10 studs out drops more than 4, or further out falls
  steeply (more than 25 at 40 out) or a long way (more than 80 at 100 out) (`RoadBuild.railFalls`:
  a fill cone hides such a drop near the road), on every hairpin outside, and on the outside of
  every curve too tight for the design speed, with chevron boards every 24. 26,359 studs in all
  (6,275 of them on tight-curve and hairpin outsides). A rail stops 26 short of a tee or trail
  mouth (the flare radius + 6). Both sides of both ends of every viaduct and of the Kestrel Gorge
  Arch carry a rail turned in to the deck (all 32 end-sides; `Roads` RAIL_TURN): a rail that stops
  short of the deck (by 64 or less, with no mouth, pad or road end between) runs on to the abutment
  line, turning in over its last 16 (a straight turn, about 20 degrees) until its CarBarrier's
  inner face lies on the deck's own inner face (on a viaduct the parapet's, the approach's kerb
  squeezed out; on the arch the kerb edge, the pylons' face), the beam 0.02 behind it out of sight
  in the parapet or pylon, and runs 4 along the parapet, its posts stopping at the abutment line.
  An end-side with no rail to run on (the Paddock Bay, Sentinel Coast, Frostcrown Highlands and
  Frostcrown Summit viaducts among them) gets a short rail of its own, 8 straight then the 16 turn.
  Only where a trail's mouth comes close is it shorter (no less than 7, about 40 degrees): the
  Cinder Lands Viaduct's end beside the Lava Track's mouth on Ember Basin Road gets a 7.25 rail
  that turns over its whole length, the one rail allowed nearer a trail's mouth than 26, its far
  end held 16.25 from the trail's centre line (the trail's half 10 + verge 4 + 2.25), so a kart
  cutting in early or running the trail's edge never meets a rail's end or back. A car running the
  kerb or the verge into a deck end meets a glancing face, never a square end (2026-12-02: the
  old 12-stud turn ended outside the parapet's outer face, its end square to the kerb lane, and
  several end-sides had no rail). `measure_island` checks every deck end for a face steeper than 45
  degrees to the kerb lane or the verge, and that no CarBarrier stands within a trail's half +
  verge + 2 of its centre line over the trail's first 40 from a mouth. A pad edge the
  ground falls away from by the same rule gets the same rail round its outside corners, except
  across a mouth or where a landmarks rectangle holds the edge: the Frostcrown Summit's south and
  east edges (with the corners into its west and north edges, 261 studs) and Anvil Brink's south
  west corner beside the lookout platform (22). `measure_island` checks every fall beside a road
  or pad edge against the CarBarriers as built.
- **Crib walls.** Where one road's cut undercuts another road's verge, a Slate crib wall holds the
  step (1,544 studs). Outside them (its own and the other roads'), ground that roads and pads made
  never rises steeper than 70 degrees within 40 of a verge, and neither does a step from made
  ground onto natural ground (the steepest are 58 and 54, both beside the Windward Ladder);
  `check_island` fails anything steeper and reports the natural cliffs (up to 64). It also reports
  made ground that falls away steeper than 70 degrees within 40 of a verge: four stretches, all on
  the Frostcrown Road. The tallest is on the left of its top hairpin (s 10,844, side +1, near
  (-3,735, 2,881)): the road's cut bank rises about 28 to a ridge 30 out from the verge, and past
  it the Windward Ladder's cut cone, near its reach, falls about 52 at 70 to 75 degrees (and 34
  more at 59 to 68) toward that road's third hairpin, 243 below. The others are 5 to 28 high (in
  the Frostcrown Road's second hairpin, and beside the summit pad). They are on the Studio look
  list; the ground is not softened yet.
- **Signs.** Direction signs at the tees (2 on the through road and 1 on the branch), place signs
  on the pads and gates, region signs, and name plaques at both ends of every viaduct, causeway,
  bridge and the arch. FredokaOne, white on dark green or brown, every name in full. Direction and
  region signs stand on the right of travel (the road's lateral +1, (-tz, tx), is heading x Up: a
  driver's right going +s) and their turn arrows point the way the road goes; where the right has
  no clear spot a direction sign stands on the left (4 of 41: the Crater Road turnoff on Ember Basin
  Road from the east, the Windward Ladder turnoff on the Sentinel Coast Road from the east and the
  Harebell turnoff on the Frostcrown Road going up, each on the side the branch leaves on, and the
  Anvil Road's own sign at Bayshore Road East) and a region sign is left out (47 stand). Where
  neither side has a spot 70 to 270 before a tee, the sign takes the first clear spot nearer it, up
  to the mouth: Ember Basin Road eastbound at the Lava Track turnoff stands 18 before the tee, just
  off the Cinder Lands Viaduct, and the Anvil Road toward Bayshore Road East at the Anvil Climb
  turnoff 28 before it. Four of the 45 direction signs, all on branches, have no clear spot and are
  not built (spec 3.8). Each suspension bridge is named on a brown sign on both its pads, on the
  right of the traffic heading onto it, 2 beside the deck's edge (besides the bridges builder's
  plaques on the anchorages).
  `measure_island` checks every arrow and side from the boards as built. The Crater Road's
  turnoffs read Mount Emberhold and the Anvil Road's read Anvil Brink; Harebell Pass Road's read Harebell Pass at its Coast Road
  end and Driftwood Cove at its Frostcrown Road end (`Island.SignDestinations`, a name per end).
- **Loops.** The outer ring (Sentinel Coast Road, the Windward Bridge and the Coast Road) is
  37,779 studs: about 5 minutes in a GP-1 and 20 on the Rusty Roadster. The bay ring (both
  Bayshore roads and both bridges) is 19,130.

### Bridges and other crossings
- Two **suspension bridges** in the Golden Gate style, both original designs in red-orange
  paint: stepped art-deco towers with portal struts, two main cables, suspenders every 40, a
  stiffening truss, 4 lanes between concrete barriers, a walkway each side that bends round the
  tower legs, deck lamps and a red beacon on each tower top. The deck's long runs (barriers,
  strip, truss chords, walkways, rails, edge lines) are cut into chords up to 100 long that sag at
  most 0.025 under the vertical curve, and each main cable segment spans two suspender intervals
  where its chord passes within 0.4 of the skipped node (inside the cable band there), broken at
  the tower saddles. That took the bridges from 6,338 parts to 5,600.

  | | Windward Bridge | Emberline Bridge |
  |---|---|---|
  | Crosses | Windward Strait (z 3,500) | Emberline Narrows (z -2,350) |
  | Road | 3,400 | 2,400 |
  | Main span | 2,000 | 1,400 |
  | Tower top | 346 | 264 |
  | Deck | 90 at the ends, 103.3 at midspan | 79 at the ends, 87.3 at midspan |
  | Truss over the water at midspan | 94.3 | 78.3 |

- **Kestrel Gorge Arch:** a concrete arch that carries the Coast Road 224 studs over a sheer
  gorge.
- **Viaducts** wherever a road crosses water, or its fill would be over 40 for 40 studs or more.
  On the roads fitted from control points (their version 5 fit) fill is measured at the
  centreline over the island with no roads on it (the faces, pads and plazas count as
  ground): Paddock Bay (1,096), Stormhorn Ridge (672), Cinder Lands (968), Sentinel Coast (952)
  and Frostcrown Highlands (904). On the mountain roads it is measured over the designed ground
  (the natural ground with the faces graded in; pads, plazas and the roads' own cones are made
  ground and do not count), at the centreline and at both kerb edges, so a sidehill road's
  downhill embankment counts: the Frostcrown Road's Frostcrown East Face (1,472) and Frostcrown
  Summit (424) viaducts. `check_island` fails any such fill left on the ground; the deepest left
  is 38.2 at the centre of Ember Basin Road and 32.0 at a kerb of the Frostcrown Road (the
  stricter measure would find one 80-stud run over 40 at a Bayshore Road West kerb, s 348..428,
  reported). Box-girder decks, piers every 64, parapets and CarBarriers.
  Where an abutment's wing walls stand on sloping ground, each wall's top follows the ground behind
  it, 0.3 over it and capped under the deck (a block up to the lower end with a wedge on it);
  they were flat-topped 8-stud steps, a staircase standing up to 12 over the ground in front. A
  wing wall stops where its footprint would reach within 1 of another road's verge: that road's
  own ground and kerb hold there (2026-12-02: the Paddock Bay Viaduct's far wing stood 0.5 proud in
  Ember Basin Road's run-off). `measure_island` fails any abutment part standing 0.4 to 5 over the
  ground within 8 past another road's kerb edge.
- **Glasswater Causeway:** the Coast Road crosses the lagoon at y 6 on an embankment with rock
  armour (1,264).
- **Footbridges:** four bridges for walkers only, 286 long, from the hub quays (between the
  existing bollards) to the gate plazas. Bollards and CarBarriers at both ends keep vehicles
  off (the hub end too: the quay strip beside the outer paddocks is open lawn a car can reach).

### Mount Emberhold
- The volcano stands at (-400, -4,650): base radius 1,450, rim 560 at radius 340, 13 gullies, a
  crater floor at 462 and a CrackedLava lake at 458 filling the inner 221 (`lakeFrac` 0.65; the
  lava is flat to about 187 and shelves up to the floor over the last 34).
- The Crater Road spirals up the north flank (one full clockwise turn), crosses the crater on a
  basalt causeway level at 470 (rails both sides and 8 lamps) from 210 before the centre to 210
  past it, and spirals down the south flank (about 390 degrees anticlockwise) to the Coast Road,
  with no hairpins.
- Ten glowing pools sit in the lake, each a faint wide Neon rim (Transparency 0.45) sunk into the
  crust with a smaller hot core (0.15) just over it, so they read as soft glows, not hard discs.
- A smoke plume from a vent beside the causeway rises to about 1,150. It is Persistent and uses
  the built-in Smoke and a ParticleEmitter with the built-in soft smoke texture
  (`rbxasset://textures/particles/smoke_main.dds`, no uploaded asset; the default particle is a
  hard sparkle star). The heat haze over the lava uses the same texture. Six orange lights glow
  at the lake and flicker on the client.
- A free-roam car that touches the lava (the lava surface, about radius 195, under 464) goes back
  to the causeway at once, and so does anyone on foot whose feet are in it (the walker guard, every
  player, 4 times a second; `check_island` checks that every lava surface column resets a walker
  and no basalt shelf column does).

### Free roam
- **Roam mode.** `VehicleService` has a third vehicle mode, Roam, beside Plot (your own track)
  and Race (the Grand Prix). Roam earns no lap or race cash; plot income and playtime rewards keep
  running. The one, deliberately modest, exception: the island activities (time trials and Golden
  Wrenches, below).
- **One world, no button** (2026-11-20, the owner: "it shouldn't be a button for free roam the map
  should just connect"). Get in your car in the paddock and drive out of your gate: the car turns
  into a Roam car by itself the moment it leaves your plot box (4 studs past the fence), keeping
  its speed, its driver and its network owner, with the toast "Free roam! Drive anywhere on the
  island. Laps pay on your own track" (at most once every 20 s per car). Drive back onto your plot
  and it is a plot car again. There is no ROAM button and no spawn picker.
- **The way out.** Each paddock's gate (plot-local X -95, 28 wide) opens onto the **promenade
  road**: a two-lane asphalt road down the middle of each promenade (|z| 393 to 421, centre line
  407, lanes 12, `World.PaddockRoad`), flush with the paving, with edge lines, a dashed centre line
  and zebra crossings at the footbridge stairs and the viewing terrace. Sidewalks stay either side: the
  circuit side (|z| 380 to 393, benches) and the fence side (|z| 421 to 430, lamps, hedges, door
  aprons). At each end the road runs on over a **car bridge** (`Island.CarBridges`, 4 in all, 34
  wide with a 28 road, glass rails, three girders and five pile bents) across the channel, rising
  from 0.3 at the hub quay (|x| 1,040) to 5.0 at the gate plaza's quay face (|x| 1,328), then
  across the plaza (lane paint to the Bayshore) onto the island roads. The plaza rail is open
  across each car bridge mouth (no bollards); the footbridges keep theirs. The palms and food
  trucks moved off the promenade onto the quay strips beside the plots (|x| 1,012 to 1,030), and
  the lobby spawn pad moved onto the viewing terrace (z -365; on 2026-12-03 it moved again, to the
  hub on the infield plaza).
- **Inside the yard** a paddock road (`Land.driveway`, dirt at the Starter Yard, asphalt after,
  0.16 thick so its top is 0.08 over the ground) runs from the gate north to the garage apron:
  between the old vault spot (empty, kept clear so no pad moves) and the garage row at the camp and the workshop (x -96 to -71), or west of
  that spot once the West Lot is owned (`Land.gateDriveway`). The tyre store closes the first
  route at the factory stage, so the factory needs the West Lot. From there the garage lane
  (`Land.garageLane`, Z -170 to -162.5) runs along every bay's mouth to X 71, and the track link
  (`Land.trackLink`, X -26 to -15, west of the spawn) branches off it to the track, joining the
  main straight 15 to 26 studs before the start/finish line, heading the race's way, so the
  first crossing starts a lap (owner, play-test 2026-11-23: it used to join just past the line,
  wasting the first lap); the bike rack stands west of it (X -46 to -31). Onto the Dirt Track's verge, up a
  ramp (1 in 10 or gentler) through a gap in the armco onto the main straight from the Kart
  Circuit on, and onto the pit lane's surface once the pit lane is built. Buy pads, light poles,
  structure spots, trackside dressing and the Dirt Track's props keep out of it, and out of the
  front rects (`Land.frontRects`: the link, the bike rack, the shoe cart). The pit crews stand on
  the pit lane at the two east boxes (X 17 and 51), stepped out toward each box's outer end, off
  the link's end and the spawn (`Land.PIT_CREW`). A car in its garage bay drives out onto the lane,
  every other vehicle in the throat behind the gate (the garage's DRIVE OUTSIDE, above).
  **The gate sill**: over the throat's last 8 studs (X -113 to -77) the driveway rises on a sill
  from its own 0.08 to the promenade paving's 0.3 at the fence line (1.6 degrees), where the paving
  starts, so a car crosses the fence line with no step either way; the gate's posts, leaf and laser
  stand on it. Each side of the sill has a wing 4 wide over the yard ground, sloping from the
  sill's edge to just under the ground (at most 4.6 degrees), so a car running along the fence or
  cutting in diagonally from the yard meets no step at the sill's sides either; the wings' edge
  toward the yard is the driveway's own 0.08 side at most. The paler door apron outside every gate
  on the fence-side sidewalk is laid on like road paint (0.04, no collision, no queries). Before
  2026-12-02 the driveway stopped 1 short of the fence in a square 0.22 step under the paving, the
  apron stood 0.1 proud of the paving, and bikes and karts leaving at speed were launched or
  flipped. `tools/test_gate_threshold.luau` walks lines out through every gate and across the
  throat along the fence at every tier, HQ stage and land level, rusty gate and Owner Door: no
  step over 0.06, no slope over 9.5 degrees, nothing to drive into in the opening.
- **Calling a car away from home** (the Tablet's garage, anywhere off your plot): a ground car is
  built on the nearest road within 200 (the promenade and paddock roads included, on the
  right-hand lane), else "Walk to a road to call your car". The flying car takes off where you
  stand. Never on the Grand Prix circuit ("The Grand Prix circuit is only open for races").
- **When it is shut.** While the island is still forming ("The island is still forming: 64 %"),
  after a failed build ("Free roam is closed on this server: the island could not be built.",
  both in `Island.RoamText`), or while you are entered in or driving a Grand Prix, a ground car
  that leaves its plot is put back on its track with that reason, and calls off the plot are
  refused with it. The flying car then keeps the old world box and the 420 ceiling over the
  paddocks.
- **Other teams' paddocks.** A Roam car may drive into another paddock only as its owner door
  allows (see the owner door under **World**): before the Owner Door is bought the rusty gate is
  open to everyone; after, visitors' cars follow its Locked / Friends / Open setting, like walkers.
- **On foot** you can walk from the hub over the footbridges to the plazas and anywhere on the
  island. Characters are never bounded.
- **Leaving.** Getting out parks the car with a Drive prompt (E) and stands you on a clear spot
  beside it (the exit spot under **Server guard** above, terrain included). It is removed when you spawn
  anything else, go home, leave, or stay more than 60 studs from it for 120 s. **PADDOCK** takes
  you home from anywhere on the island and ends free roam (`Lobby` calls `endRoam`). GO TO RACE
  works as usual. A new season removes Roam cars like plot cars.
- **Resets** (R, D-pad down, RESET, flip recovery) put the car on the nearest road within 600, on
  its surface, on your side of the centre line, facing whichever way is closer to your heading.
  In the hub (|x| < 1,328, |z| < 1,300) that is the nearest paddock road, on its right-hand lane.
  With no road that near: the nearest pad within 3,000, 3 over its top; failing that, a gate bay.
  An Aero-Formula over land far from any road is just set upright. A reset that moves the car
  more than 512 streams the target in first.
- **Server guard** (4 Hz) for Roam cars:

  | Rule | Trigger | What happens |
  |---|---|---|
  | Home | back on its owner's plot (4 inside the fence) | a plot car again, not moved |
  | Circuit | a ground car inside the promenade walls (\|x\| ≤ 960, \|z\| < 378) | the promenade road: "The Grand Prix circuit is closed during the race" while a race is on it (`RaceState` Grid, Lights, Racing or Finishing), else "The Grand Prix circuit is closed between races" (the results and the wait for the next race count as between) |
  | Terrace | the same, on the south viewing terrace (`World.Terrace`: x -168 to -112, z -378 to -344, 4 studs wider): a car driven in off the south promenade road through the opening in its wall, which is level with the road | the south promenade road beside it, its right-hand lane: "That's the viewing terrace: cars stay on the road" (`Roam.onTerrace`) |
  | Water | a ground car's chassis under +1 (4 over the surface: a car afloat rides about 2 over it) over water, off the paddock roads, for 1 s (backup: under -7 anywhere) | the nearest road (in the hub: the paddock road): "Splash! Back on the road" |
  | Lava | in the lake and under 463 | the causeway at once: "Lava! Back on the causeway" |
  | Map edge | \|x\| or \|z\| over 7,400, or under -60 | the nearest road, else the nearest pad: "Back on the road!" |
  | Door | in another team's paddock whose owner door does not let the driver in, on its wheels or flying no more than 120 (`Plots.FLYOVER_HEIGHT`) over the plot's ground; checked after the rules above | the promenade road outside that fence, its right-hand lane, facing along the road (`paddockEject`, `Roam.hubTarget`); a flyer is kept at the height it was flying and stays in flight. Moved by the same reset as every rule (frozen and server-owned while it moves, `ResetAt` for the driver's client, the speed sample at the new spot), told once: "That's the (team) team's paddock. Owners only!". Over 120 it is flying over and left alone. The same applies to a flying car off its plot while free roam is shut (a Plot car). `Plots` itself only sends out walkers, told at most once every 3 s |
  | Speed | over 1.35 × top speed + 20, with strikes | measured on horizontal speed only, so long falls never strike: "Speed limit exceeded" |

  A guard reset that moves the car more than 512 (`Island.Streaming.farReset`) stops the car dead
  and shows the reason at once (a car frozen with no word reads as a bug), streams the target in
  for at most 3 s (`ROAM_RESET_STREAM_WAIT`, under the 6 s `Island.Streaming.requestTimeout` a
  spawn and the driver's own far reset wait), then moves it without a second message. If the
  ground has not loaded by then, PauseOutsideLoadedArea holds the driver. The server's reset log
  line gives the speed the car had before the freeze.

- **Flight.** One ceiling everywhere: 1,200 (absolute), over the island and over your own plot
  alike, while free roam is open to you; the highest ground is 986. A Roam Aero-Formula or Sky
  Shuttle flies inside |x|, |z| ≤ 7,000 (`Island.FLIGHT_HALF`), at least 10 over the ground or
  the sea. The sides are a soft wall (2026-12-02): the client (`DriveController` flightEdge sets
  `VehiclePhysics` `edge`) eases a flyer to a stop 20 studs inside a side; from 260 studs out its
  outward speed is held under 0.6 studs/s per stud of room left, pulled down at up to 4 g when it
  is faster, and its own outward push fades over the last 40 studs. Inward and along the side it
  flies as ever, so it can fly along the edge. The client's flight floor stops a descent 10 over
  the open sea, the same easing as over the circuit. The server's guard is only the backstop:
  past 7,050 on a side (`FLIGHT_HALF` + 50, `ROAM_FLIGHT_EDGE_SLACK`) or over the ceiling + 20 it
  moves the flyer 10 inside the box, facing straight back in across the side it crossed (both at
  a corner), and says "That's the edge of the flying zone". It can fly over any paddock but cannot
  land in a closed one (the door rule: a flyer more than 120 over the plot's ground, above every
  roof, is flying over it; lower than that the guard sends it out over the promenade road at the
  height it was flying, the Door rule above). Landing, rotors off and
  getting out over a paddock whose door keeps you out are refused at any height ("You can't land
  in that paddock"), so the door never drops a flyer from high up onto the promenade.
  **The Grand Prix circuit is flown over, never landed or driven on** (owner, 2026-11-24), for the
  Aero-Formula and the Sky Shuttle alike: no server keep-out while flying (the old lift to 60
  studs over the surface was a snap), a flight floor 12 studs over the circuit surface wherever
  the circuit zone (6 studs wider) is underneath (`DriveController` flightFloor sets
  `VehiclePhysics` `floor`; the descent eases to a stop on it, as on the ceiling, and a vehicle
  under it climbs back, a helicopter off its skids too), and landing, rotors off or getting out
  over it are refused ("You can't land on the Grand Prix circuit", client and server). A flyer
  that is on its wheels or skids there anyway gets its flight switched on in place (no teleport;
  in free roam only over that same zone, so a landing on the infield or a grandstand roof stands)
  and the floor lifts it; without the pass it is lifted clear as before. The circuit's car
  colliders are 5 studs high and the paddock fences 9, under the floor. Leaving and coming home work as for ground cars
  (the plot box, at any height). The client reads the ceiling at 10 Hz: 1,200 once the island is
  ready and you are not in a Grand Prix, else 420. In flight its wheels are ducted-fan rotors
  (**Aero-Formula transform** under Driving physics).
- **Safety net** (`DriveController`, Roam, 10 Hz). A car whose wheel casts all miss while its
  chassis is under the island ground (a streaming hole) is lifted to the ground or the nearest
  road, whichever is higher. Hill-hold is under **Driving physics**.

### Terrain and generation
- `Island/IslandShape` gives the height, zone and material anywhere: the natural land (coast,
  beaches, lowland, peaks and ridges, erosion, the volcano, the mesa, headlands, the gorge, the
  lagoon and the islets), then the hub seam, the gate plazas, the planar terrace under the
  Frostcrown Road's top hairpin, the pads, and the roads with their cut and fill slopes and retaining bands. It is
  deterministic (seed 7341), so the offline tools see the same ground as the server.
- **Continuous ground.** The mountains, the volcano and the mesa join the land through a smooth
  maximum whose blend width (40) fades in as each field rises from 0 to 8, and erosion starts as
  soon as a mountain field is above 0. Before VERSION 5 each joined in only where its field passed
  1, which left 293 scarps of 2 to 30 studs along the field edges; a scan of the natural ground
  at 4 studs now finds one jump over the limit, the designed headland cliff at (2,204, 3,584).
  The volcano's gully noise is blended across its bearing seam (west), the lava delta and
  the islet rings run out under the sea in smooth ramps, and the lagoon bed shelves over 36
  studs at its edge instead of stepping. Saltback carries a ridged wobble (`rough` 0.22 at scale
  300) that cuts spurs and gullies into its smooth dome, and the mesa top has a rough noise.
- `Island/Terrain` writes it as voxels. Solid terrain renders 2 over a full voxel's fill, so a column
  of height h fills to h - 2; water renders at its fill (measured in Studio), so the sea, the
  harbours, the gate channels, the lagoon and the gorge fill to `WATER_Y` (-3) itself, 3 under the
  hub's quay caps and the waterline of the moored yachts and boats.
- Materials follow the zone, height and slope: grass and leafy grass on the lowland, rock on steep
  faces, snow above about 720, slate above 540, sand on the beaches and in the shallows, dark Mud
  on the sea and harbour bed deeper than -14 (`mudBelow`), basalt and ground on the volcano,
  sandstone on the mesa, asphalt hidden under the roads. The colours are `Island.MaterialColors`,
  applied by `WorldHub.lighting` and saved by the bake.
- **Region character** (`Island.Materials.regions`, natural ground only):
  - Mount Emberhold: no grass anywhere within its base radius. Its flanks are Basalt where steep
    (over 25 degrees), high (over 250) or near the shore, and a noise mix of Basalt and Ground
    elsewhere; the crater floor is CrackedLava crust in patches where a noise is over 0.05 and
    Basalt round them.
  - The Anvil: its top is Sandstone and Ground, never grass.
  - Cinder Lands (round (-3,700, -3,000), radius 1,000, and its two old cones): basalt and ash
    ground patches through the grass.
  - Harebell Vale (round (-2,700, 200), radius 900): rock outcrops on knolls steeper than 14
    degrees, and long LeafyGrass meadows.
  - Farm fields on Brightwater Flats and Ember Basin: 150 by 110 and 140 by 100 fields, turned 12
    and -8 degrees, of grass, leafy grass, ground or sand, with LeafyGrass hedges, on ground
    flatter than 8 degrees and under 140. As built only Brightwater gets fields: the Ember Basin
    circle (radius 700 round (0, -3,000)) is all beach, volcano or outside the natural-land zone,
    so no column there reaches the field rule.
  - The dressing follows the materials: rocks on Rock, Slate and Basalt, trees on Grass and
    LeafyGrass, groves only where the forest noise is above its level (meadows and fields get lone
    trees).
- **Bake in Edit.** The terrain is meant to ship baked into the place. `tools/dev/bake_island.luau`
  (steps in README) clears the terrain, writes every chunk, sets the streaming properties and the
  terrain colours, and stamps `workspace.Terrain` with `IslandVersion`, `IslandRoadsVersion` and
  `IslandChecksum` (64 ground heights beside the roads). It takes about 4 to 5 minutes, because
  Edit has no native code. Then save the place.
- `Terrain.isBaked()` is true only when all three match. **Bump `Island.VERSION` after any change
  that moves the ground or the roads**: the checksum does not sample everywhere (not beside the tee
  flares, for one). `IslandRoads.VERSION` follows it through `tools/island_fit.luau`. Both are 6 (4: the sea filled to
  `WATER_Y`; 5: the continuous ground and the region materials; 6: the winding mountain roads).
- **Runtime fallback.** When the stamp differs, the server lays a flat sea at once (so the hub
  never stands dry), then writes the terrain in 8 ms slices, the ±2,048 square round the hub
  first, with `IslandProgress` going from 0 to 1. That is about 3 to 8 minutes of server time (298
  s at 60 Hz in the offline mock), and free roam stays closed until it is done. The server warns that it
  is generating and says to bake. Only the bake stamps.
- **Parts are built at every server start** (`Island/IslandBuild`, one task right after
  `WorldHub.sea`). Each builder module is required on a frame of its own (they compile native
  code: Roads about 75 ms on a server, measured in Studio). Roads, Bridges and Landmarks run side by side in 8 ms
  slices (shares 0.55, 0.07 and 0.38, so they finish together), nearest the hub first, each
  yielding inside its loops.
  Then the far view is computed and `IslandReady` is set. On a baked place the island is
  ready about 12 s after the build starts (offline). A Roads failure keeps free roam closed
  (`IslandError` says why); a Bridges or Landmarks failure only warns (`IslandReady` is set first,
  then `IslandError` names it). The hub runs whatever happens.
- As with `workspace.World`, delete `workspace.Island` in Edit before Play or saving.
- **Lighting.** The Atmosphere is thinner and lifted so mountains 5 km away still read (density
  0.3 to 0.26, offset 0.2 to 0.25, haze 1.4 to 1.1), and DayNight's dusk and night atmosphere
  scale by the same ratios (dusk density 0.31 and haze 1.7, night 0.22 and 0.63). Round 4's night
  balance (outdoor ambient, ambient, exposure +0.25, the grade lift) is kept as it is: it left the
  atmosphere fields alone, so the night look is round 4's light with the island's thinner night
  atmosphere.
- **High air** (`Island.HighAir`, client only). From a summit or a flight the ground-level haze
  washed the whole view out, so `IslandFX` thins the Atmosphere locally with the camera's
  height: from Y 150 to Y 700 Density falls to 0.62 and Haze to 0.36 of the ground values, eased,
  ten times a second. The ground values travel as the Atmosphere's `BaseDensity` and `BaseHaze`
  attributes, set by `WorldHub.lighting` and kept in step by DayNight's looks, so dusk and night
  thin the same way. DayNight still writes Density and Haze themselves (about 5 times a second
  through dusk and dawn); IslandFX puts its local values back in the same frame each one
  replicates, so the haze never flashes to the ground value high up or inside the HQ.
- **Water.** WaterTransparency is 0.3 (was 0.45), so the deep straits read dark over the Mud bed
  instead of milky.

### Streaming and far view
- Workspace streaming (in `default.project.json`, and set by the bake): StreamingEnabled,
  StreamingMinRadius 256, StreamingTargetRadius 1,024, StreamOutBehavior Opportunistic,
  StreamingIntegrityMode PauseOutsideLoadedArea (it was MinimumRadiusPause, which froze a fast
  car at the edge of the loaded area: the owner's "rubber banding"; VehicleService also asks to
  stream the world ahead of any car over 60 studs/s, `streamAhead`, at most every 0.75 s: the
  server sees a car its driver's client owns about 0.3 s plus the driver's ping behind where it
  really is, so the lead is 2.5 s + 0.3 s + the ping (counted up to 0.5 s) of travel from the
  server's view, at most 1,000 studs (the target radius is 1,024): the GP-1 Champion at 184
  studs/s asks about 515 ahead; measured 2026-11-20 with the old 2.5 s lead: no pauses at 160
  studs/s, see **Hitch-safe suspension**). The server's request is the backstop: the driver's own
  client asks too (2026-12-02, `DriveController` streamAhead): in free roam over 60 studs/s
  across the ground, from where the car really is, `RequestStreamAroundAsync` at the point the
  car reaches in (StreamingMinRadius / speed + 0.5) s, 1.5 to 3 s ahead, one request at a time,
  at most every 0.3 s. While Roblox still pauses the player's physics for the world to load
  (`GameplayPaused`), the client writes no force and does not step the sim (no wheel spin, gear
  or traction control built up against a car that is not moving), and on resume it resyncs the
  sim to the car's real velocity (**Resync**). Road pieces (64 studs each), bridge deck sections,
  towers, landmarks and dressing cells stream as Atomic models; the player's own car stays
  PersistentPerPlayer.
- **Silhouettes:** 857 Persistent low-part shapes (the four massifs, the bridge towers, cables
  and decks, the plume vent) never stream out. The mountain ones lie under the real ground. The
  client hides them inside the radius it has streamed in. A bridge silhouette carries a
  `ShowBeyond` attribute (450): a client at Automatic graphics quality culls the real bridge's
  small parts from about 540, well inside the streamed radius, so the bridge silhouette shows
  from 450 of the camera on (or from the streamed radius, when a low-memory client holds less
  than that, so no gap opens between the two), and its deck carries the stiffening truss as two
  solid girders, so from afar the deck reads its full depth instead of a thin plate.
- **Far view.** The server computes a coarse 256-stud mesh of the island once (`Island/FarView`:
  2,405 triangles, about 0.8 s) and publishes it as `ReplicatedStorage.IslandFar`, a
  27,617-character StringValue. The client (`Controllers/IslandFar`) builds it locally as wedges in
  the terrain colours, with far sea tiles 5 under the water and a stand-in slab for the hub, and
  shows each cell only where its own terrain has streamed out (it probes with
  `Terrain:ReadVoxels` every 0.5 s). The mesh lies under the real ground and sea
  everywhere, so it never z-fights. That is about 5,000 local parts with no collision or shadows.
  The probe (2026-12-02, outdoor audit PERF-3: the old pass read up to eight voxels at about 400
  points out to 3,000, 120 a frame, and stuttered slower devices twice a second): each mesh vertex
  within `FarView.probeRange` capped at the streaming target radius plus two cells (1,536; the
  place streams out Opportunistic, so terrain past that is gone) is read as the one 4-stud voxel
  column at the vertex, from 9 under it to 1 over (`PROBE_DEPTH`: deep enough that a hillside
  falling away across the column still reads as loaded, so the far sea and the silhouettes never
  pull in over loaded ground), about 110 reads a pass, 40 a frame, with no closure or table per
  read. The hide radius therefore tops out at about 1,400. The server's stream-ahead reaches at
  most 1,000 + the 256 minimum radius ahead of a car, inside the probe range.
  Each far triangle takes the colour of its band: Snow where it stands over 660 (60 under the snow
  line), and where it is steeper than 34 degrees Rock (Basalt on Basalt and Ground), so the far
  peaks keep their snow caps and cliffs; sand, lava and water keep their own colours.
- **Hub from afar.** The hub stand-in slab is the plots' grass colour (96, 128, 74), its top at
  -2 inside WorldHub's base slab. Over it, still inside the base slab (so the real slab hides
  them whenever the hub is loaded), the circuit is a dark strip of chords within 3 of the lap and
  the promenades and infield plaza are pale ones. Each grandstand is a block, a wedge under its
  seat line, its back wall's core and its roof's core, all inside the real stand and tagged
  `IslandSilhouette`, so the client hides them inside the streamed radius. From the mountains
  the hub reads as a stadium, not a placeholder slab.

### Night
- The island has 110 lights, none casting shadows: the gate plazas, pads, bridge decks and
  beacons, the lava causeway, the lava glow, the lighthouse, the lookouts and the pier.
- Between them, the road centre-line dashes (4,236) and chevron bars (614) are tagged
  `NightNeon`, so they glow at night and mark the road.
- **Headlights** (`IslandFX`, local only): at night your own car and the nearest other cars, up to
  4 within 350 studs, get a SpotLight (range 60) and a small glow on the nose, with no shadows.

### Island map
- **MAP** (`UI/IslandMap`): a free side-menu button after FEEDBACK (green, a folded map icon),
  hidden in races with the rest of the menu. It opens a full-screen window, ISLAND MAP, pushed to
  the screen edges (8 px), drawn at the HUD's whole-number scale.
- **The map** is Emberfrost Island as seen from above, east to the right: in Roblox's right-handed
  axes that is -z at the top, so the island spec's "z north" is at the bottom (drawing +z up would
  mirror the island and turn the heading arrow the wrong way). It is drawn once, the first time the
  map opens, from the island data (`Island/MapData`) with plain Frames: the land as 120 horizontal
  strips of the smoothed outline (179 frames), the lagoon and the gorge over it, the six islets as
  circles, every road as rotated thin frames simplified to within 30 studs (230 segments; the
  bridges wider and pale, the Lava Track brown), and the paddocks and both gate plazas as grey
  blocks. Markers (30 px touch targets): the paddocks (orange), the gate plazas and road plazas
  (blue), every point of interest in `Island.POIs` (white), each time trial's start (a yellow
  diamond); the Golden Wrenches you have found as small gold dots; you as a white arrow turned to
  your heading, kept up to date while the map is open. Hovering or selecting a marker names it.
- **The side panel** (right of the map; under it on a tall screen): Golden Wrenches found, n of
  20; the five time trials with your best and the island record (a row sets a waypoint to its
  start); the waypoint with its distance and CLEAR WAYPOINT.
- **Waypoint.** Tap or click a marker (gamepad: stick or D-pad, A) to set it, again to clear it.
  While one is set, map open or not, a plate at the top centre under the region banner shows an
  arrow turned toward it from where the camera looks, its name and its distance in words ("850
  metres", "2.4 kilometres"; a stud is shown at the speedometer's scale, 0.444 metres), and a tall
  glowing yellow pillar (one local part) stands on the spot. Within 60 studs it clears with a
  toast. Both hide on a racer's screen.
- Closes on the X, gamepad B, the Roblox menu, another panel opening and a race screen.

### Island activities
Free roam earns no lap or race cash; these are its only rewards, kept modest on purpose. The rules
are pure (`Config/IslandPlay`, `Island/Activities`), the server is `Services/IslandActivities`, the
client `Controllers/IslandActivities`. No server parts: every gate and wrench is built on the
client, so the island part budget is unchanged.
- **Time trials** (`Config/IslandPlay.Trials`): Brightwater Sprint (Brightwater Road, 3.6 km, 8
  gates), Frostcrown Hill Climb (the Frostcrown Road from the West Gate to the summit, 11.3 km,
  21), Anvil Climb (3.1 km, 8), Emberhold Crater Run (the Crater Road's double spiral, 10.6 km, 20)
  and Glasswater Dash (the Coast Road over the Glasswater Causeway, 3.0 km, 7). Gates stand about
  every 450 to 560 studs along the road (never in a hairpin), square to it, reaching 10 past the
  kerb and 30 over or under the road.
- **A run.** In a ground vehicle in free roam (not the flying car or the helicopter, never in
  flight), drive through a start gate heading along the road: the clock starts. Then every
  checkpoint in order, then the finish. The server samples each driver's car every 0.1 s and
  interpolates each crossing inside the sample. A run ends void when you get out, the car stops
  being a Roam car, or it moves further between two samples than 1.35 times its top speed plus 40
  studs a second allows (a reset, a teleport), and after 120 s plus its length at 15 % of top
  speed. Driving through the same start again restarts it. A finished run counts only if every gate
  was passed, the time is at least the gate-to-gate chords over 1.3 times the car's top speed, and
  no split beats its chord at the jump speed.
- **Pay** (income seconds, `PlayerData.incomeSeconds`, times the trial's weight: its length over
  4 km, 0.75 to 2.5): a finish pays 8 s (at least $40 times the weight), once per trial every 2
  minutes; a new personal best, the first finish included, adds 30 s (at least $150 times the
  weight) and always pays. Personal bests are saved to the millisecond.
- **Island record**: the global best per trial in an OrderedDataStore (`LB_Trial_<id>_v1`, key
  user id, value whole milliseconds), following `Leaderboards`: every call in pcall and
  budget-checked, writes with UpdateAsync that keep a better stored time (7 s per key), one trial
  read every 30 s in turn, stored times under the fastest ground car's floor ignored, Studio test
  players never written, pending writes flushed on close. The record shows on the map with the
  holder's name and the finish toast says so.
- **On screen**: a start gate shows within 700 studs (two glowing yellow posts, a banner and TIME
  TRIAL with the trial's name); during a run the next checkpoint glows green and the finish white;
  a plate at the top centre (under the waypoint guide when there is one) shows the trial, the clock
  and CHECKPOINT n OF m; the finish time (purple for an island record, green for a personal best)
  or why the run ended stays 5 s, with a toast for the time and the cash.
- **Golden Wrenches** (`Config/IslandPlay.Wrenches`): 20, hidden at the plazas and lookouts, on
  both suspension bridges, the causeway, the gorge arch, the viaducts, Harebell Pass, a Windward
  Ladder bend, the lava causeway, the Lava Track, the Anvil Road, the pier's end, the wind farm and
  Beacon Point beach. Each is found once per player, ever: a small spinning gold wrench (3 local
  parts, built within 450 studs). Within 12 studs your client asks the server, which accepts it when
  one of your positions over the last 3 s was within 30 studs across and 30 in height. Each pays 45
  s of income (at least $200), the twentieth 300 s more (at least $1,500). The count is on the map.
- **Save**: PlayerData `island = { trials = { [id] = seconds }, wrenches = { [id] = true } }`,
  replicated as `island`. Older saves get it from SaveStore.reconcile; the migration drops anything
  that is not a positive time or `true`. PlayerData.VERSION is unchanged (6).
- Checked offline by `tools/test_island_play.luau` (gates, a drive along each trial, refusals,
  rewards, wrench spots, the map geometry) and `tools/services/island_play.luau` (the real
  service: runs, voids, pay, cooldown, pickups, the record store).

### Budgets
Measured offline with the real builders (`tools/measure_island.luau`). `tools/check_island.luau`
holds a part model calibrated to the same counts (`tools/lib/island_cal.luau`).

| Budget | Cap | Measured |
|---|---|---|
| Island parts | 75,000 | 63,590: Roads 47,358, Bridges 5,600, Landmarks 9,747 (9,000 of them dressing), Silhouettes 885 |
| Island parts in any 1,024-stud circle | 14,000 | 11,174: 10,289 at the Windward Ladder's windings under the summit (-3,584, 3,328), plus the 885 Persistent |
| Gate circles, hub parts and Persistent included | 14,000 | West Gate 9,345, East Gate 7,781 |
| Persistent parts | 900 | 885 |
| Lights | 170, 40 per circle | 110, 26 |
| SurfaceGuis | 140, 30 per circle | 133, 14 |
| Dressing | 9,000, 1,500 per circle | 9,000, 1,048 (the offline scatter) |
| Height function | 10 µs per column with native code | 3.8 µs island average, 4.8 on land chunks (check_island on a quiet machine; it is load-sensitive, and master measured 8.9 at load 6) |

The hub and circuit add 11,580 parts. The terrain is about 311 million solid voxels. The part
total has 9,516 to spare: the winding roads need 8,593 fewer road parts than master's switchback
stacks (57,845), with the split strips, the shorter joints in vertical curves and across tee
warps, the rails over steep falls and on the falling pad edges, and the rails turned in at the
viaduct and arch ends.

### Code
| Where | What |
|---|---|
| `src/shared/Config/Island.luau` | Authored data: outline, peaks, pads, road control points, bridges, regions, points of interest, streaming, budgets, `RoamText`, `SignDestinations` |
| `src/shared/Config/IslandRoads.luau` | The fitted roads, generated by `tools/island_fit.luau`; never edited by hand |
| `src/shared/Island/` | `IslandShape` (height, zones, materials), `RoadPath` (centrelines, surfaces, nearest road), `FarView` (the far mesh) |
| `src/server/Island/` | `IslandBuild` (the boot task), `Terrain`, `Roads`, `Bridges`, `Landmarks` |
| `src/shared/Config/IslandPlay.luau`, `src/shared/Island/Activities.luau`, `MapData.luau` | Island activities and map: trials, wrench spots, rewards, the gate and run rules, the map geometry |
| `src/server/Services/IslandActivities.luau`, `src/client/Controllers/IslandActivities.luau`, `src/client/UI/IslandMap.luau` | Time trials and Golden Wrenches (server, client); the MAP panel and waypoint guide |
| `src/client/Controllers/IslandFX.luau`, `IslandFar.luau` | Region banner, rotors, lighthouse beam, lava flicker, silhouettes, headlights; the far view |
| `VehicleService`, `DriveController`, `Lobby` | Roam mode, guard and the Plot / Roam handover at the plot box; Roam and hub resets, the 1,200 flight ceiling, safety net, hill-hold; PADDOCK ends free roam |
