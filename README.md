# Paddock Tycoon

An original F1-style tycoon for Roblox. Run laps of your own team's track, buy faster vehicles and
bigger circuits, hire AI drivers, and race everyone on the server in a Grand Prix every 15 minutes
on the shared central circuit. Driving is physics-based (spherecast suspension, slip-based tyres,
engine, gearbox, aero), with a tachometer HUD and global leaderboards. All teams, drivers and
sponsors are fictional.

Design: [`DESIGN.md`](DESIGN.md). Module contracts for the Grand Prix update:
[`docs/specs/grand-prix.md`](docs/specs/grand-prix.md).

## Layout (Rojo)

| Path | Becomes | Contents |
|---|---|---|
| `src/shared` | `ReplicatedStorage.Shared` | Config (pure data), Net remotes, track paths, vehicle physics, utils |
| `src/server` | `ServerScriptService.Server` | `Main.server.luau` (boot order), Services, Build (procedural world) |
| `src/client` | `StarterPlayer.StarterPlayerScripts.Client` | State mirror, drive controller, HUD and UI |

`*.server.luau` is a Script, `*.client.luau` a LocalScript, anything else a ModuleScript.

## Build and run

```bash
rojo build -o paddock-tycoon.rbxlx   # build the place from scratch
rojo serve                            # live-sync into Studio with the Rojo plugin
```

In Studio:
- Saves and global leaderboards need a published place with API access; without it the game runs
  without saving and the boards show in-server data.
- Set the workspace attribute `DevAllPasses = true` to own every game pass while testing.
  Pass and product ids in `src/shared/Config/Shop.luau` are 0 until they are created.
- Set the workspace attribute `DevFirstRace` (seconds, over 92) to bring the first Grand Prix
  forward.
- `ServerStorage.DevHook` (Studio only) runs test commands from the command bar or the Studio
  MCP: `grant`, `pass`, `cash`, `spawn`, `grid <vehicle> <slot | "pit">`, `state`.

Vehicles are built in code by `src/shared/Vehicle/BodyKit.luau` and published to
`ReplicatedStorage.Assets.Vehicles` when the server starts; there are no mesh assets to import.

## Tools (plain `luau`, from the repo root)

```bash
luau tools/sim.luau              # economy pacing: milestone times for a typical player
luau tools/calibrate.luau | python3 tools/apply_prices.py   # regenerate catalog prices
luau tools/test_physics.luau     # vehicle physics checks (top speed, braking, grip, stability)
selene src                       # lint (selene.toml, roblox std)
```

In Studio, `tools/dev/zscan2.luau` scans a model (`_G.zsRoot`) for z-fighting faces.

Re-run the sim after changing Tracks, Vehicles, Catalog, Economy or Races.
