# Development status

Updated 2026-11-16 (evening). Newest first. A new chat should read this, then `CLAUDE.md`.

## Committed
- `f67e3a1` admin chat commands also work on the legacy chat (server reads `Player.Chatted`).
- `62276e5` docs for round 4. `2b85db0` round 4: leftover fixes (full-width verge by the spawn, rounded
  berms, YOUR BAY board fade, camera-facing bay arrow, on-foot entrants sent home at race end, no re-entry
  hop, bikes never pit, garage rack prompt, showcase loft caps), moonlit brighter nights, 63 Grand Prix
  floodlights, Yard Lights ($120), free-look drive camera (karts 7.8 studs up), owner-only admin tools,
  TextChatService chat on the right.
- Round 4 has NOT been checked in Studio yet (a Studio check agent was re-running when this was written).

## In progress (uncommitted in the working tree): Grand Prix stadium rework
The owner said the stadium's sponsors "look like ass" (the track itself is fine). Spec: `docs/specs/venue.md`.
- Built: 12 invented sponsors (Decor.BRANDS: solvanta, halcyra, fizzlo, novafuel, korvex, voltrix, stratova,
  torqua, pixelwave, lumenta, brakewell, zephyra) with logo marks and fonts; the event is the
  "SOLVANTA PADDOCK GRAND PRIX". The 102 floating sponsor boards are gone: 11 sponsor zones
  (Config/Circuit.BrandZones) wrap every wall and hoarding in one brand; tyre walls carry Halcyra; branded pit
  wall, pit roof, gantry (timekeeper Stratova), grandstand naming rights, footbridges; new podium balcony,
  six team motorhomes, two giant screens, six TV camera towers, roof flags and roof panels, hoardings.
  Files: `src/server/Build/Decor.luau`, `Circuit.luau`, `Trackside.luau`, `src/shared/Config/Circuit.luau`.
  Circuit: about 8,972 parts (+11%), 472 SurfaceGuis, 8.4 Mpx of GUI canvas, lights unchanged.
- A Studio preview (screenshots in the old session's scratch folder) found: 945 of 1,021 TextLabels drew at a
  fixed 8 px (TextScaled cleared by TextWrapped=false in `Decor.text()`); hoardings hidden behind the double
  armco; roof ribs crossing the roof logos; tiny brown flags (Fabric); brand colours drifting on lit
  fascias; podium steps hidden behind glass and a gantry leg; container-like motorhomes; Turn One screen
  blocked; blank short wall pieces at the chicane stand; irregular fascia lockups; camera-tower plates show
  only a mark; Turn One braking zone nearly black at night.
- Fix pass: the Decor-side fixes are done (explicit TextSize, colours, flags, camera plates, contrast);
  the Circuit-side fixes and an offline check were running. Next: confirm the fix pass, sync the working
  tree to Studio, screenshot-review day and night, fix, update DESIGN.md (venue section), commit.

## In progress: island map (nothing in `src/` yet except possibly `src/shared/Config/Island.luau`)
Owner's ask: finalize the map as a massive mountainous island, Jailbreak-like open driving for ever up
mountains, over volcanoes, over huge Golden-Gate-style suspension bridges across large water, sea all
round, the main stuff (plots, circuit, hub) unchanged in the centre.
- Done, in `docs/research/island/`: world-coupling audit (everything that assumes the small flat island),
  driving-on-terrain audit, Roblox terrain tech research (with a Studio benchmark), bridge proportions and
  open-world map research, and two complete island designs with map previews (driver-first and
  landmark-first).
- Key driving rules from the audit: roads must be PARTS on the terrain, not voxel terrain; sustained grade
  10-12% (short pitches 15-18%); crest radius >= 2v^2/21.9, sag >= v^2/21.9; road-part folds <= 0.025 rad;
  hairpins >= 30 studs radius; 12-stud lanes; cars float in water with no reset (add a water reset to the
  nearest road point); FLIGHT_CEILING 420 is too low; no hill-hold; R reset goes to the plot path.
- Running when this was written: an architect merging the two designs into one exact spec plus the data
  module `src/shared/Config/Island.luau`, then a critic and revision, six parallel builders (terrain,
  roads, bridges, landmarks, gameplay-server for free roam/bounds/resets, gameplay-client), integration with
  offline checks and map previews, a completeness critic and a fix pass. Then: generate the terrain in
  Studio, screenshot-review every region, bridge and the seam with the centre, drive-test, docs, commit.
- Constraints: the central complex at Y = 0 (|x| <= 1040, |z| <= 932 quays) must not change; no terrain
  inside it; Circuit.luau / Decor.luau / Config/Circuit.luau belong to the stadium work.

## Known open items
- Touch screens have no drag-look for the drive camera; the touch GET OFF button is untested.
- Garage container slot maxWidth 6 is smaller than the RentalKart (6.097).
- Yard Lights: TrackLayers dressing reshuffled without a signature bump; price hand-set.
