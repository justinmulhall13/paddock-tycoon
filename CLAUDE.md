# Paddock Tycoon: context for Claude

An original F1-style Roblox tycoon (Rojo project, strict Luau, selene). Read these before changing systems:
- `README.md`: what the game is, layout, build/run, tools, admin tools.
- `DESIGN.md`: the full design and every system's rules (the source of truth for behaviour).
- `docs/STATUS.md`: **where development stands right now**, work in flight, next steps. Read it first in a new chat.
  Older status sections (before 2026-12-03) are kept verbatim in `docs/history/`.
- `docs/specs/grand-prix.md` (race module contracts), `docs/specs/venue.md` (Grand Prix stadium art spec),
  `docs/research/` (research reports; `docs/research/island/` for the island map).

## Owner's standing rules
- Everything original: teams are named only by colour (Red, Orange, Silver, Blue, Green, Pink); sponsors,
  drivers, places are invented; no real brands or look-alikes. Open-world references (e.g. Jailbreak) are
  for feel only, never copied.
- UI: normal Roblox simulator look (`UI/Kit`: FredokaOne, chunky buttons, solid fills, dark outlines, crisp
  whole-pixel text, at least 14 px), pushed to the screen edges, Robux on offer but not in your face (2026-11-19: no pulsing or shine on the
  menu, small buttons). No abbreviations and no
  emoji in visible text.
- Tier-0 Starter Yard looks poor and janky; spawn right by the Dirt Track start line; the Dirt Track racing
  line stays flat (no jumps on it).
- Every model/build is screenshot-reviewed from all angles before shipping (no z-fighting, gaps, floating,
  clipping); delete review objects afterwards.
- While the owner is playing in Studio, never drive their character or run scripted drive tests: observe or
  log instead. When they say they're not playing, Studio is free to use.
- After a change: update README.md / DESIGN.md / docs, commit to a branch and push it to GitHub (the repo is
  on GitHub; work lands in master through branches), ending the message with
  `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.
- Usage: the owner is on a Pro plan; when asked, stop background agents at 90% of the 5-hour or weekly limit
  (`mcp__ccd_session_mgmt__get_usage`).

## Studio workflow
- Place file: `build/PaddockTycoon.rbxlx` (gitignored). `open -a RobloxStudio <file>` starts Studio but
  often does not load the place: use Studio's File > Open from File. The Studio id changes every launch
  (`list_roblox_studios`).
- Code sync (no Rojo plugin): serve the repo with
  `python3 -m http.server 34999 --bind 127.0.0.1 --directory ~/Documents/paddock-tycoon`, run
  `python3 tools/bundle.py` (writes `build/bundle.json` from the working tree; to sync only committed code,
  `git archive HEAD src tools/bundle.py` into a temp dir and bundle there), then in the Edit datamodel:
  `local H=game:GetService("HttpService"); H.HttpEnabled=true; loadstring(H:GetAsync("http://127.0.0.1:34999/tools/sync.luau"))(); return _G.sync()`.
  Delete `workspace.World` in Edit before Play (the server builds it). Save with the MCP `save_place`.
- The place needs `HttpService.HttpEnabled` and `Workspace.StreamingEnabled` true.
  `TextChatService.ChatVersion` must be set to TextChatService by hand in Properties (MCP lacks the
  capability); admin chat commands also work on the legacy chat.
- Screenshots in Play: `screen_capture` camera args are ignored; bind a RenderStep at
  `Enum.RenderPriority.Last.Value + 50` that sets a Scriptable camera, and set the time with the admin `time`
  command or `Lighting.ClockTime`. `user_mouse_input` with `instance_path` is only reliable for ScreenGuis
  with IgnoreGuiInset. `character_navigation` can leave the character wandering: navigate it to its own spot
  to stop it.
- Admin (owner only, `src/shared/Config/Admins.luau`, user id 11997307865): ADMIN side-menu panel and chat
  commands `/cash 5m`, `/setcash`, `/next`, `/grant`, `/race GrandPrix 0`, `/wear 40`, `/time night`,
  `/pass`, `/passes`, `/reset`, `/tutorial` (replays the how-to-play cards on your screen). `ServerStorage.DevHook` (Studio only) has grant/setcash/spawn/grid/state/race/wear.
  `tools/dev/preview_world.luau` and `preview_owned.luau` build the world or a plot in Edit mode;
  `tools/dev/zscan2.luau` finds z-fighting faces.

## Checks (plain `luau`, repo root)
`selene src` (0/0), `luau tools/test_physics.luau`, `tools/test_progress.luau`, `tools/check_tracks.luau`,
`tools/check_circuit.luau`, `tools/test_touch_look.luau`, `sh tools/check_compile.sh` (luau-compile on
every file: catches "Out of local registers", which only fails in Studio); economy `tools/sim.luau`. Lap-time tables are
generated (see README). `sh tools/run_all_checks.sh` runs every offline check (what GitHub Actions runs on each push and
pull request, `.github/workflows/checks.yml`); a test that takes whole sources goes through `tools/lib/argrun.py`
(Linux refuses a command-line argument over 128 KB).
