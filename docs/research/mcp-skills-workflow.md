# Roblox Studio MCP: research report for building Paddock Tycoon (Claude Code + Rojo)

Everything I did was read-only. I read all 13 built-in skills, the docs pages `studio/mcp.md`, `studio/mcp-open-cloud.md`, `ai/coding-harness.md`, `assistant/skills.md`, `assistant/mcp.md`, `scripting/sync.md` (Script Sync), `projects/file-based-workflows.md`, `projects/rojo/partially-managed.md` and `projects/teleport.md`, plus the API pages for StudioTestService, InstanceFileSyncService, VirtualInput, UserInputService and Lighting. I also checked rojo.space.

I ran capability probes with `execute_luau` in Edit. They only read state, or created throwaway instances that stayed parented to nil and were destroyed. Nothing in Place1 was changed, and I made no generate, insert, multi_edit, save, play or open_cloud calls.

**Environment as found:**
- Studio "Place1" is unsaved and unpublished: PlaceId, GameId and CreatorId are all 0.
- Workspace already holds a generated model named "modern open-wheel formula one race car…".
- There are no scripts in the place.
- Lighting is currently LightingStyle=Soft, PrioritizeLightingQuality=true, Brightness=3.
- Rojo 7.7.1 and selene 0.32.0 are installed. luau-lsp, stylua, lune and rokit are not.
- The Rojo plugin file `~/Documents/Roblox/Plugins/RojoManagedPlugin.rbxm` was written at 13:31, but Studio was launched at 13:27. Studio probably needs a restart to load it.
- `rojo serve` is not running.
- The `paddock-tycoon` git repo has no commits yet.

---

## 1. Skill summaries (what each one teaches)

| Skill | What it teaches: APIs, snippets, rules |
|---|---|
| **rbx-configs-experimentation** | **API (server only; it errors on the client):**<br>• `ConfigService:GetConfigAsync()` gives a global snapshot.<br>• `GetConfigForPlayerAsync(player)` is required for A/B tests.<br>• `snapshot:GetValue(key)` returns nil if the key is missing. The first call on a player snapshot enrols that player, and enrolment is sticky.<br>• Also: `snapshot:Refresh()`, `snapshot.UpdateAvailable`, `snapshot:GetValueChangedSignal(key)`.<br>• `ConfigService:SetTestingValue(k,v)` / `ClearTestingValue` override values locally. In Studio they last for the play session.<br>**Rules:** wrap the first load in `pcall` and always keep a fallback default.<br>**Limits:** 1,000 configs; strings/JSON up to 100k characters; up to 5 minutes to propagate (15-minute option); experiments run 14–60 days with 2 variants plus control.<br>**Fit for the tycoon:** a good home for tunables such as dropper income, upgrade prices and event multipliers. It needs a published experience. |
| **rbx-debug** | **API:** `ScriptDebuggerService` (Plugin security):<br>• Breakpoints: `ClearBreakpoints()`, `AddBreakpoint(script, {Line, Condition, LogMessage, ContinueExecution})`, `RemoveBreakpoint`, `SetExceptionBreakMode(Enum.DebugBreakModeType.Unhandled)`, `Pause()`.<br>• Inspection: `GetThreads`, `GetStackTrace(threadId)`, `GetRootVariables(frameId)`, `GetVariables(ref)`, `Evaluate(expr, frameId)`.<br>• `OnStopped = function(info) … return Enum.DebuggerResumeType.Resume end`, plus the `Resumed` event.<br>**Workflow:** set breakpoints in the Edit DM (they carry into the play DMs when play starts), start play, then install `OnStopped` separately in the Client and Server DMs. It does not carry over from Edit.<br>**Late-set behaviour:** if a DM is already stopped and `OnStopped` was nil, setting it fires the callback immediately.<br>**Logpoints** (`LogMessage` plus `ContinueExecution=true`) print to Output without pausing, so `get_console_output` can read them. This is the cheapest way to get runtime state without editing code.<br>**Inside the callback:** don't modify the DataModel, yield, or throw. A missing return or an error means Resume. Behaviour with parallel Luau is undefined. |
| **rbx-device-simulator-lua** | **API:** `StudioDeviceSimulatorService` (Plugin security, every method yields):<br>• `GetDeviceListAsync()` returns internal IDs. Match on `GetDeviceInfoAsync(id).Name` (fields: Width, Height, PixelDensity, DeviceForm, keyboard heights).<br>• Setters: `SetDeviceAsync(id)` (also clears resolution/DPI overrides), `SetOrientationAsync(Enum.ScreenOrientation.Portrait)`, `SetResolutionAsync(w,h)`, `SetScalingModeAsync` (persists forever).<br>• Others: `CreateDeviceAsync{Name,Width,Height,PixelDensity,DeviceForm}`, `StopSimulationAsync()`, `GetDeviceAsync()` (returns "default" when off).<br>**Rules:**<br>• Always `pcall`, and `task.wait(0.2)` after every setter.<br>• Setters error in the PlayServer context, so set the device in Edit before Play.<br>• Revert with `StopSimulationAsync()` afterwards.<br>**Steps:** read the StarterGui settings (ScreenOrientation, IgnoreGuiInset, ScreenInsets, ClipToDeviceSafeArea), crawl Scale-vs-Offset sizes, `screen_capture` each device, then check the console.<br>**Optional verifier:** a pre-placed LocalScript prints `[VERIFY]` lines for off-screen elements, `TextFits==false` and touch targets under 44px. Read them with `get_console_output`.<br>**Archetypes to compare:** latest phone, latest tablet, console (overscan), Quest, and the lowest resolution available (Galaxy A06 is 800x360). |
| **rbx-docs-search** | `http_get` accepts only `.md` or `llms.txt` URLs.<br>**URL patterns:**<br>• Engine API: `…/reference/engine/{classes,datatypes,enums,globals,libraries}/<Name>.md`<br>• Indexes: `…/reference/engine/llms.txt` and `…/docs/llms.txt`<br>• Deprecated APIs: `…/deprecated.md`<br>**Tip:** pass `query` to get only the matching sections (a miss costs almost nothing). `context_lines` widens the excerpt and `return_full` returns the whole page. |
| **rbx-import-asset** | **Flow:** export, upload through Open Cloud, `insert_asset`, then verify and repair.<br>**Upload:** `POST /assets/v1/assets` with multipart `fileContent`. Accepted formats: glb, gltf, fbx, rbxm, rbxmx; up to 5 files of 20 MB.<br>**Poll:** `GET /assets/v1/operations/<id>`, then read `moderationState`. Never re-upload to get around a pending state.<br>**Permanent assets:** uploads can't be deleted through Open Cloud.<br>**Repairs:**<br>• Scale: GLB arrives about 3.57x too small, FBX about 28x too big. Measure world-space height and call `model:ScaleTo`.<br>• Anchor every part.<br>• Fix yaw and mirroring using an asymmetric feature.<br>• Colours: convert linear to sRGB, and repair default grey (0.64).<br>• Textures: check `SurfaceAppearance.ColorMap` and `TextureID`.<br>**Placement:** raycast for the ground, place a probe part and call `GetPartsInPart`, keep clear of the SpawnLocation, and finish with `ChangeHistoryService:SetWaypoint`.<br>**Permissions needed:** `asset:read`, `asset:write` and an approved upload folder. |
| **rbx-instrument-analytics** | **API (server only, published only; Studio and LocalScript calls are no-ops):**<br>• `LogEconomyEvent(player, Source/Sink, currency, amount>0, endingBalanceAfter, transactionType, itemSku?, fields?)`<br>• `LogOnboardingFunnelStepEvent(player, step, name)` (one-time)<br>• `LogFunnelStepEvent(player, funnelName, sessionId, step, name)`<br>• `LogCustomEvent(player, name, value?, fields?)`<br>• Custom field keys: `Enum.AnalyticsCustomFieldKeys.CustomField01..03.Name`<br>**Limits:** 10 currencies, 10 funnels, 100 custom event names, 3 fields, 8k field combinations, rate of 120+20×CCU per minute (excess is silently dropped).<br>**Scaffold:** `ServerScriptService.Analytics.{Currency,Onboarding,Funnels,Custom}`, including batched `Custom.bump` that flushes every 30s.<br>**Rules:** log on success, not on intent; compute `endingBalance` after the write; don't duplicate built-in dashboards (DAU, retention, revenue, dev-product sales).<br>**Modes:** audit (read-only) and instrument. The skill says to create scripts with `multi_edit`, never with `execute_luau`. |
| **rbx-network-simulator** | **Knobs:** six properties on `settings().Network` (Plugin security, readable and writable from `execute_luau`):<br>• `Inbound/OutboundNetworkMinDelayMs`, `Inbound/OutboundNetworkJitterMs`, `Inbound/OutboundNetworkLossPercent`<br>• **Loss 0.5 means 0.5%**, which is also the maximum.<br>• The delay/jitter cap is 500 or 1000 ms depending on FFlags. Writes outside the range clamp silently.<br>• There is no bandwidth knob.<br>**Persistence:** the knobs persist across Studio restarts and across places, so always read them first and offer to restore them afterwards.<br>**Presets (in/out ms, jitter, loss):**<br>• Ideal Fiber: 8/8<br>• Wired: 25/25, jitter 3<br>• Wi-Fi: 30/30, jitter 12/15, loss 0.2/0.3<br>• 4G: 45/55, jitter 20/30, loss 0.4/0.5<br>• 3G: 150/180, jitter 70/90, loss 0.5<br>**Measurements (Client DM):**<br>• `Stats.PerformanceStats.Ping:GetValue()` (Plugin security; a LocalScript reads −1).<br>• An `__NetProbe` RemoteEvent and Script installed in Edit before play, used for action-to-result round trips.<br>• Movement probe using `UserInputService:CreateVirtualInput()` and `vi:SendKey(true, Enum.KeyCode.W)`, compared against a server trace using `workspace:GetServerTimeNow()`.<br>• Join probe in ReplicatedFirst that times connected → GameLoaded → CharacterSpawned.<br>**Cleanup:** probes are marked with the `__NetSimProbe` attribute. Remove them after testing and don't save while they are in the place. |
| **rbx-open-cloud-usage** | **Tool:** `open_cloud_invoke(method, endpoint under apis.roblox.com, body JSON, scopes[], files[])`. It authenticates automatically with a short-lived token limited to the granted scopes; never pass API keys.<br>**Finding endpoints:** `http_get https://create.roblox.com/docs/cloud/llms.txt`; each endpoint lists its scopes on a `**Scopes:**` line.<br>**Errors:**<br>• "Scope not granted": ask the user for that toggle.<br>• 403 with the scope granted: the endpoint rejects the MCP token; use the Dashboard instead.<br>• 401: retry once.<br>**Data stores and memory stores:** use Luau through `execute_luau`, not Open Cloud. |
| **rbx-perf-profiling** | **Library:** `local LibMP = require("@rbx/LibMP")` works only from MCP or the command bar. In game code, add the module to the place.<br>**Rule:** don't use `OpenFromLiveData` in `execute_luau`. Snapshot instead:<br>`LibMP.Control:SetFrameLimit(256)` (this clears counter history) → `EnableProfiler(true)` → `EnableCapture(true)` → wait → `local buf = LibMP.Control:CaptureToBufferSync(); local s = LibMP.Session.OpenFromBuffer(buf)`<br>**Frame time:** `(fd:TickEndCpu()-fd:TickStartCpu())*s:FetchGlobalDesc().TickToMsCpu` over `GetFrameIdMin..Max`.<br>**Other calls:** `FindTimerIds("*physics*|*script*")`, `FindCounterId("**/Luau/heap")`, `CreateLogIterator():Configure{TimerIds,ThreadIds,EmitThreadFrameEnd=true}`, `RewindTo`, `Step`, `GetState`, `FetchLastCounterSample`.<br>**Rules:**<br>• `Get*` views are invalidated by the next call; prefer `Fetch*`.<br>• `Dispose()` every session, iterator and array.<br>• Script scopes show as `$Script` unless you label them with `debug.profilebegin/end`.<br>• Analyse spikes separately from steady state.<br>• For GPU-bound claims, check GPU-thread scopes.<br>• Report both the frame ID and the absolute ID. |
| **rbx-permissions** | **Approach:** work out what the task needs, probe what is granted, then ask for exactly what is missing.<br>**Probe:** `open_cloud_invoke GET /cloud/v2/universes/<GameId> scopes:[…]`. It fails before sending anything if a scope is off, so it is safe even for write scopes.<br>**Can't be probed:** upload folders, the HTTP allowlist, and Studio API access.<br>**Sensitive toggles (need an explicit yes):** `developer-product:write`, `game-pass:write`, `ad.campaign:write`, `universe.user-restriction:write`, `universe.secret:write`, `universe.place.luau-execution-session:write`, `universe:write` (publishing and server restarts), `universe-places:write`, `asset-permissions:write`, `creator-store-product:write`.<br>**Can't be granted over MCP:** badges, `universe-datastores.control:*`, `objects:create`, and anything legacy.<br>**Rule:** never start a playtest or switch API to get around a block. |
| **rbx-scene-analysis** | **API:** `SceneAnalysisService`, play mode only:<br>• `GetInstanceCompositionAsync`<br>• `GetTriangleCompositionAsync` (depends on view; exclude Shadows)<br>• `GetScriptMemoryAsync`<br>• `GetUnparentedInstancesAsync` (finds leaks and traces them to the host script)<br>• `GetAnimationMemoryAsync`, `GetAudioMemoryAsync`<br>**Usage:** return the results with `HttpService:JSONEncode`. Before moving the camera, set `camera.CameraType = Enum.CameraType.Scriptable`.<br>**Rendering reference:** about 800k triangles and 600 draw calls holds 60fps on most devices. Internally, one draw call costs about the same as 20k triangles.<br>**Server-only run:** `task.spawn(function() game:GetService("StudioTestService"):ExecuteRunModeAsync("Server") end)` starts a session with no client.<br>**Commands:** `/scene-health`, `/optimize-rendering` (hotspot sweep in 4 directions at 5.5-stud eye height), `/optimize-memory`, `/fix-leaks`. |
| **rbx-unit-test** | **Testable code:** only ModuleScripts. Tests run in the Server DM during Play.<br>**Framework:** use Jest-Lua or TestEZ if the project has one, otherwise the built-in harness:<br>• `ServerStorage.UnitTest.RunUnitTest` (runner)<br>• `Cases/<Module>_Test` (each returns `function(t) t.test(name, fn) … end`)<br>• Matchers: `t.expect.equal/deepEqual/near/throws/truthy/falsy`<br>• Disabled `ServerScriptService.UnitTestRunner`<br>**Run:** `execute_luau(Server): return require(game.ServerStorage.UnitTest.RunUnitTest)(filter, 5)`. It prints `[PASS]`/`[FAIL]`/`[TIMEOUT]`/`[SUMMARY]` and returns the totals.<br>**Rules:**<br>• Test the contract, not the implementation; a failing test is a reported bug.<br>• Use stubs (fake DataStore table) and dependency injection; no wall-clock time or randomness.<br>• `require` caches per session, so use constructors or restart Play. |
| **rbx-create-skill** | `create_skill{skill_name, skill_description, skill_body}` and `edit_skill`. Names are lowercase, can't start with `rbx-`, max 64 characters; descriptions are a single line in the third person. Skills are stored per Roblox account (Skills tab → Personal). We could store a project skill such as `paddock-playtest` containing our test recipes. |

**Docs extras:**
- **Studio MCP tool list:** the docs also list `generate_animation`, `generate_avatar` and `submit_feedback`. The `subagent` tool here exposes the types `explore`, `screen_capture` and `unit_test`, while the docs mention `explore` and `playtest`.
- **Playtests across teleports:** playtest automation works across `TeleportAsync` teleports in Test mode, without publishing.
- **Script Sync:** a built-in, two-way sync beta (`InstanceFileSyncService:GetStatus/GetAllInstances`). It syncs scripts and folders only, has the same file-suffix scheme as Rojo but different meanings (see gotchas), and supports up to 10k scripts per root.
- **StudioTestService:**
  - `ExecutePlayModeAsync(args)` and `ExecuteRunModeAsync(args)` (PluginSecurity) yield until the test ends and return the value the server passed to `EndTest(value)`.
  - `GetTestArgs()` reads the args.
  - `ExecuteMultiplayerTestAsync(numPlayers≤8, args)`.
  - `AddPlayers(n)` (from the server DM), `LeaveTest()` and `CanLeaveTest()` (from a client).

## 2. Capability and permission findings (measured with probes)

**What security level `execute_luau` runs at:**
- `printidentity` reports **identity 10**. The chunk name is `AssistantCommand`, and `script` and `plugin` are both **nil**.
- `loadstring` works and `getfenv` exists.
- `RunService:IsStudio()` and `IsEdit()` are true; `IsServer()` and `IsClient()` both report true in Edit.

**Plugin-security APIs that work:** StudioService:GetUserId, Selection:Get, CoreGui children (51 found), `settings().Network`, ScriptEditorService, StudioDeviceSimulatorService, ScriptDebuggerService, SceneAnalysisService, StudioTestService, InstanceFileSyncService (0 synced instances), LogService:GetLogHistory, and `require("@rbx/LibMP")` (backendReady=true).

**What the RobloxScript level blocks:** `Lighting.Technology` cannot be read or written ("lacking capability RobloxScript"). The property is deprecated; use `Lighting.LightingStyle` (Soft/Realistic) and `PrioritizeLightingQuality`, which have security None.

**Can Lighting properties such as Brightness be set?** Yes. Brightness reads fine (3), and Brightness, ClockTime, Ambient, Atmosphere and the rest have no security tag. Writes are expected to work; I didn't write to the live Lighting service, per the rules. Throwaway Atmosphere.Density and Sky.Skybox* writes worked.

**Script source:**
- On nil-parented instances, these all work: `Instance.new("ModuleScript"/"Script"/"LocalScript")`, writing `.Source`, `require` of a nil-parented ModuleScript (returned 42), `ScriptEditorService:GetEditorSource` and `UpdateSourceAsync`, Script.Enabled, attributes and tags.
- So `execute_luau` **can create and write scripts**. The analytics skill still says to use `multi_edit` instead (undo history and Team Create drafts).

**Mesh parts:** `MeshPart.MeshId` write is **NotAccessible**. Get MeshParts from `insert_asset`, the generate tools, or `AssetService:CreateMeshPartAsync` (which exists). Rojo can't live-sync MeshId, Terrain or CSG either.

**Terrain:** `ReadVoxels` works. `FillBlock` is security None, so it will work, but it modifies the place, so I didn't run it. Build terrain in chunks with `task.wait()`.

**Other measured behaviour:**
- `_G` and `shared` **persist across `execute_luau` calls** in the same DM.
- `task.spawn` threads **keep running after the call returns** (verified with a 1s background job). This allows long background jobs and polling.
- Return values come back as JSON-ish text: tables become objects, arrays become `{"1":..}`, and Vector3 becomes the string `"1, 2, 3"`.
- `get_console_output` returns the whole Output log, unfiltered: old errors, asset warnings, and anything `execute_luau` printed or warned.
- `HttpService.HttpEnabled=false`, `Workspace.StreamingEnabled=true`.

**Permissions (Assistant → … → Settings → MCP Permissions, or the "MCP" button bottom-right):**
- **Not needed for the core loop.** Script tools, execute_luau, play, screenshots, input, the console, device and network simulation, profiling and the debugger all work on this unpublished place today.
- **Need a published game first.** Permissions are stored per game, so Place1 (GameId 0) can't use them yet. Recommend publishing as a separate **dev game**: data stores in Studio are the live ones.
- **When needed, grant:**
  - **Save & load data:** `universe-datastores.objects:read`, plus `objects:update` only if Claude should write test data. The game setting **Game Settings → Security → Enable Studio Access to API Services** is also required.
  - **Publish & manage assets:** `asset:read` and `asset:write`, plus an approved upload folder (for example `~/Documents/paddock-tycoon/assets-export`). Only needed for importing our own models, decals or logos; uploads are permanent.
  - **Look at your game:** `universe:read` (harmless, used by permission probes).
  - **Money & monetization:** `game-pass:write` / `developer-product:write`. Sensitive; only if we want Claude to create passes or products.
  - **Edit your game:** `universe:write` only for configs or experiments, publishing and restarts. Sensitive.
  - **Not needed:** Connect to the internet, Player consequences, Security & credentials.
- **Prerequisite (already done):** "Enable Studio as MCP server" under Assistant → … → Manage MCP Servers.

## 3. Recommended end-to-end workflow

**Decision: Rojo is the code channel; MCP is the eyes, hands and test runner.** Files on disk are the source of truth: git, selene, luau-lsp, Claude's own Edit tool, and sub-second pushes. Don't push code through MCP:
- `multi_edit` and `execute_luau` source writes into Rojo-managed paths get wiped or diverge from disk.
- Large sources in JSON tool arguments are costly.

Use `multi_edit` only for throwaway probe or debug scripts outside the Rojo paths (for example `ServerStorage.__Dev`), and delete them afterwards. Don't enable Script Sync on Rojo trees.

**One-time setup:**
1. **Save the place to disk (user).** File → Save to File → `~/Documents/paddock-tycoon/paddock-tycoon.rbxlx`. This keeps the generated F1 car, the file is already gitignored, and `save_place` can then write to it. Today `save_place` would return NeedsUserAction.
2. **Fix `default.project.json`:**
   - Remove `Lighting.Technology` (RobloxScriptSecurity and deprecated), `Outlines` and `Workspace.FilteringEnabled`. Use `LightingStyle` and `PrioritizeLightingQuality` instead.
   - Add `ServerStorage.UnitTest` mapped to `src/tests`, with `$ignoreUnknownInstances` where appropriate.
   - Add Rojo-ignored content folders, for example `Workspace.Content` and `ReplicatedStorage.Assets` with `$className: Folder, $ignoreUnknownInstances: true`, for generated or inserted meshes.
3. **Start Rojo in the background (Claude).** Run `rojo serve` (port 34872) and `rojo sourcemap --watch -o sourcemap.json` with Bash `run_in_background`. Optionally install luau-lsp and stylua (brew or rokit).
4. **Connect Rojo (user).** Restart Studio, because the plugin was installed after launch, then click Rojo → **Connect**. MCP can't click plugin UI. Afterwards call `list_roblox_studios` again, since the studio_id may change.
5. **Verify sync (Claude).** Run `execute_luau(Edit)` to compare a sentinel or `#Source` against disk, or `script_grep` for a new symbol.

**Inner loop for each feature:**
1. Edit `.luau` on disk, then run `selene src` and (optionally) `luau-lsp analyze --sourcemap sourcemap.json`. Rojo syncs.
2. Confirm with `script_grep` or `execute_luau`.
3. **Fast tests with no Play.** For pure logic in `src/shared` (Format, Geometry, Spline, economy math), run `execute_luau(Edit)`:
   - Clone the module tree to nil (`local f = game.ReplicatedStorage.Shared:Clone()`) to sidestep require caching.
   - Require the cases, run the harness, return the totals, then `f:Destroy()`.
4. **Server tests.** With `start_stop_play(true)`, run `execute_luau(Server)` with `require(ServerStorage.UnitTest.RunUnitTest)()` and read `[SUMMARY]` from `get_console_output`.
   - Alternative: run `task.spawn(function() _G.T = game:GetService("StudioTestService"):ExecuteRunModeAsync({suite="all"}) end)` from Edit. A dev-only server runner calls `EndTest(results)`; poll `_G.T` afterwards.
5. **Playtest:**
   1. `start_stop_play(true)`. `get_studio_state` should then show Client and Server; Edit is rejected while playing.
   2. Poll `execute_luau(Client)` until `LocalPlayer.Character` has a HumanoidRootPart.
   3. Drive the game:
      - `character_navigation(Client, instance_path="Workspace.Plots.Plot1.BuyPad_Dropper1", speed_multiplier 2–5)` to step on tycoon buy pads.
      - `user_keyboard_input` (`keyPress E` for ProximityPrompts).
      - `user_mouse_input` with `instance_path="LocalPlayer.PlayerGui.HUD.Shop.BuyButton"`. Prefer the path over pixels, and add a 100–200ms wait between moveTo and click.
      - For scripted or timed sequences, use `UserInputService:CreateVirtualInput()` inside `execute_luau(Client)`: `SendKey`, `SendMouseButton(pos, Enum.UserInputType.MouseButton1, down)`, `SendTextInput`.
   4. Assert: read authoritative state in `execute_luau(Server)` (attributes, leaderstats, a Studio-only `ServerStorage.__Debug` BindableFunction). Read UI text and AbsolutePosition in `execute_luau(Client)`.
   5. Screenshots: `screen_capture{capture_id:"ScreenCapture_<n>"}`. For framed shots in play, first set `workspace.CurrentCamera.CameraType=Scriptable` plus a CFrame in the Client DM, then restore Custom.
   6. Console: `get_console_output`. Prefix test prints with a run tag such as `[PT#42]`, or read `LogService:GetLogHistory()` filtered inside the DM.
   7. `start_stop_play(false)`. Changes made to the play DMs are discarded, which is handy for cheats like granting cash.
6. **Multiplayer (plots, claiming, leaving).** Use `StudioTestService:ExecuteMultiplayerTestAsync(3, args)`, `AddPlayers` and `LeaveTest`. It is unverified which client `datamodel_type="Client"` targets when there are several.
7. Commit to git at each green milestone.

**Content outside code:**
- Prefer **procedural layout built from shared config** at server start: track spline, paddock plots, garage slots. That keeps layout git-tracked and Rojo-friendly.
- Art from `generate_mesh`, `generate_procedural_model`, `search_asset`/`insert_asset` and `generate_material`/`generate_texture` lives in the place file under the Rojo-ignored folders. Save it with `save_place` after review.
- Make `execute_luau(Edit)` scene edits in chunks with `task.wait()` and end with `ChangeHistoryService:SetWaypoint`.

**Periodic QA passes:**
- **Mobile:** set the device in Edit (iPhone 17 Pro, iPad Pro, Galaxy A06, Xbox, portrait if `Sensor`), start Play, `screen_capture`, read the dev-only `[VERIFY]` LocalScript output, stop, then `StopSimulationAsync`.
- **Network:** run purchase and round-trip latency under 4G and 3G with the probe; read and restore the knobs afterwards.
- **Performance:** scene-health plus `GetUnparentedInstancesAsync` (droppers spawning parts is the classic tycoon leak). Run a LibMP snapshot with `debug.profilebegin("Tycoon.DropperTick")` labels.
- **Debugging:** use ScriptDebuggerService logpoints rather than adding prints.

## 4. Gotchas and limits

**Rojo and project setup:**
- **Rojo `$path` nodes delete unknown children by default** (`$ignoreUnknownInstances` defaults to false when `$path` is set). Anything MCP creates under `ReplicatedStorage.Shared`, `ServerScriptService.Server` or `StarterPlayerScripts.Client` gets wiped. Never `multi_edit` Rojo-managed scripts.
- **Rojo's plugin runs at plugin level,** so live sync fails on RobloxScriptSecurity or NotAccessible properties: Technology, MeshId, Terrain, CSG, HttpEnabled. Remove them from the project file or set them in the place.
- **The file suffixes look alike but mean different things.** Rojo (default `emitLegacyScripts=true`): `x.client.luau` = LocalScript, `x.server.luau` = Script. Script Sync: `x.client.luau` = Script with RunContext Client; `x.local.luau` = LocalScript. Don't mix the two tools on one tree.

**Published place, data and the placeholder services:**
- **Unpublished place:**
  - No MCP Permissions or Open Cloud.
  - DataStores fail; SaveStore already falls back with `usingFallback`.
  - AnalyticsService is a no-op; ConfigService needs publishing (use `SetTestingValue` in Studio).
  - MessagingService never works in Studio.
- **Studio uses live DataStores,** so use a separate dev game.
- **Imported or uploaded assets are permanent,** and moderation can leave them pending. Don't re-upload.

**Play mode and testing:**
- **Edit DM during play:** it is unavailable to `execute_luau`, `multi_edit` is Edit-only, and Rojo edits apply to the next playtest. Install probes or test hooks in Edit **before** Play: objects created from the play server may not replicate to the client (network skill).
- **Requiring live game modules from `execute_luau` (likely, unverified):** requiring a game module from `execute_luau(Server)` probably runs a **separate copy**, because identity 10 differs from game scripts. It would not see live state. Expose debug hooks through instances or BindableFunctions (Studio-only, guarded by `RunService:IsStudio()`) or attributes.
- **Device simulator skill is out of date on one point.** It says `execute_luau` can't reach PlayerGui in Play, but that predates `datamodel_type`. The network skill uses `LocalPlayer` in the Client DM. Verify on the first playtest.
- **No touch injection.** VirtualInput and `user_mouse_input` are mouse, keyboard and text only. Mobile gestures (thumbstick, jump) need a real-device test of the published game.

**`execute_luau` and other tool mechanics:**
- **`execute_luau` blocks Studio until it yields.**
  - Chunk heavy work with `task.wait()`. Parenting a large subtree is one unyielding operation.
  - The first call can time out; retry 2–3 times.
  - Long jobs: `task.spawn` and poll `_G`, then clean up `_G` keys.
- **Device simulator:** setters error in PlayServer; ScalingMode and custom devices persist; always `task.wait(0.2)`.
- **Network simulator:** settings persist globally across restarts. Check them before profiling, or a "clean" profile isn't clean.
- **`screen_capture`:**
  - It needs a `capture_id`.
  - `camera_position` temporarily moves the edit camera, and in play the PlayerModule may override it.
  - The device simulator skill says screenshots aren't saved to disk.
- **`get_console_output`** has no filter or clear and includes stale entries. Tag and grep.
- **Generation tools** (`generate_*`, `insert_asset`, `generate_scene` runs a script in the DataModel) all modify the place immediately and outside git. Use `async:true` with `wait_job_finished`.
- **Debugger:** breakpoints are line-based on script instances and shift when Rojo edits files. `ClearBreakpoints()` and set them again after each edit.
- **Re-list after restarts:** studio_ids change when Studio restarts or the place reopens, while the StudioMCP proxy (pid 56304) survives.

## Open design questions for the user (they don't block anything; defaults in brackets)

1. Can we publish Place1 as a private dev game so DataStores, ConfigService and analytics can be tested? [yes, private dev game]
2. Should Claude create game passes or dev products, such as 2x income or VIP garage, through Open Cloud? That needs the sensitive monetization scopes. [no for now]
3. Target devices, given that most tycoon players are on mobile: landscape only, or Sensor? [LandscapeSensor; phone-first UI]
4. How many plots per server, and should a plot stay reserved when the player leaves? [6 plots, released when the player leaves]

Key paths:
- Project: `/Users/jmulhall/Documents/paddock-tycoon`; project file: `/Users/jmulhall/Documents/paddock-tycoon/default.project.json`
- Rojo plugin: `/Users/jmulhall/Documents/Roblox/Plugins/RojoManagedPlugin.rbxm`
- Long skill texts I saved (analytics, network, perf, scene): `/private/tmp/claude-501/-Users-jmulhall--claude-spares-spare-vLq9Zl/3c941854-5ec0-49c0-8b7d-ae98caed6b02/scratchpad/` (`analytics.md`, `network.md`, `perf.md`, `scene.md`)