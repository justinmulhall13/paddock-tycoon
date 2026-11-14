# Research report: making a procedurally built Roblox F1 tycoon look great, plus the platform tech (as of 2026-11-14)

Notes on confidence: **[doc]** means the official Roblox docs or a staff announcement. **[forum]** means a community DevForum post. **[mine]** means my own recommendation or my memory of Studio defaults; test these in Studio before relying on them.

---

## 1. Lighting

### 1.1 `Lighting.Technology` is gone. Unified Lighting replaced it
- Fully live since **2025-07-23**. `Technology` is deprecated and can no longer be scripted. Two properties replace it **[doc]**:
  - `LightingStyle`: `Realistic` (0) or `Soft` (1).
  - `PrioritizeLightingQuality`: bool.
- Old values map like this: Future = `Realistic` + `PrioritizeLightingQuality=true`; ShadowMap = `Soft` + true; Voxel = `Soft` + false.
- Like `Technology`, **neither property can be set from scripts** (the announcement says so). Set them in the place file, which for us means Rojo `$properties` (see §6.5).
- `Realistic` + `PrioritizeLightingQuality=false` still uses Future, but with a shorter shading distance. That is a good mobile compromise if lighting is not central to the game.
- `ShadowSoftness` (range 0 to 1, default 0.2) only works with `Realistic`.

### 1.2 Defaults and ranges
- **[doc]** `EnvironmentDiffuseScale` and `EnvironmentSpecularScale` default to **0**. Roblox's own tutorials set both to **1** so PBR metal reflects properly. This matters most for car bodywork and trophies.
- **[doc]** `ExposureCompensation` defaults to 0 (range −5 to 5). `Ambient` defaults to (0,0,0). `OutdoorAmbient` defaults to (127,127,127). `GlobalShadows` defaults to true.
- **[doc]** Roblox's "Future lighting outdoor" tutorial uses: `LightingStyle=Realistic`, both Env scales at 1, `ClockTime=17`, `Ambient` and `OutdoorAmbient` at (156,136,176), Atmosphere `Density=0.272`, `Haze=1`, `Color=(85,78,54)`, and a campfire PointLight with Range 48, Brightness 2, Shadows on. It also warns to enable light shadows only where they add a lot.
- **[mine]** Studio defaults, from memory:
  - Bloom: Intensity 1, Size 24, Threshold 2
  - SunRays: Intensity 0.25, Spread 1
  - DepthOfField: Far 0.75, FocusDistance 0.05, InFocusRadius 10, Near 0.75
  - Atmosphere: Density 0.395, Offset 0, Color (199,199,199), Decay (106,112,125), Glare 0, Haze 0
  - Clouds: Cover 0.5, Density 0.7

### 1.3 Post-processing
- **[doc]** Effects: `BloomEffect`, `BlurEffect`, `ColorCorrectionEffect` (Brightness, Contrast, Saturation, TintColor), `DepthOfFieldEffect`, `SunRaysEffect`.
- **[doc]** There is also a newer **`ColorGradingEffect`** with `TonemapperPreset` = `Default` (vivid, high contrast) or `Retro` (the pre-2019 look).
- **[doc]** Bloom `Threshold`: 0 makes everything bloom, 1 makes only pure white bloom. Keep it **above 1** so only Neon and lights glow.
- **[doc]** SunRays `Spread` is only defined between 0 and 1.
- **[doc]** DepthOfField works when parented to Lighting or `Workspace.CurrentCamera`, and degrades on low-end devices.

### 1.4 Atmosphere, Sky, Clouds
- **[doc]** Atmosphere:
  - `Glare` needs `Haze` > 0.
  - `Decay` needs both Haze and Glare > 0.
  - A higher `Offset` gives a horizon silhouette.
  - Balance Density against Offset, or the skybox shows through distant geometry.
- **[doc]** Clouds:
  - Clouds **only render when parented to `Workspace.Terrain`**.
  - Example values in the docs: Cover 0.65 to 0.8, Density 0.1 to 0.3.
  - `Workspace.GlobalWind` moves them.
  - Create them in a script with `Instance.new("Clouds", workspace.Terrain)`. Every Clouds property can be scripted.
- **[doc]** Sky: `SunAngularSize`, `MoonAngularSize`, `StarCount`, `CelestialBodiesShown`, `SkyboxOrientation`. A custom skybox needs uploaded images, so **keep the default Sky and let Atmosphere and Clouds carry the look**.

### 1.5 Suggested preset (sunny race day) [mine]
| Instance | Values |
|---|---|
| Lighting | LightingStyle Realistic, PrioritizeLightingQuality true, Brightness 2.5, ExposureCompensation 0.1, EnvDiffuse 1, EnvSpecular 1, ShadowSoftness 0.25, ClockTime 14.5, GeographicLatitude 35, Ambient (70,70,80), OutdoorAmbient (128,128,140), ColorShift_Top (255,245,230) |
| Atmosphere | Density 0.30, Offset 0.25, Color (199,214,242), Decay (106,112,125), Glare 0.25, Haze 1.2 |
| BloomEffect | Intensity 0.8, Size 28, Threshold 1.4 |
| ColorCorrectionEffect | Brightness 0.02, Contrast 0.12, Saturation 0.12, TintColor (255,252,247) |
| SunRaysEffect | Intensity 0.08, Spread 0.6 |
| DepthOfField | Disabled during play. Enable it only for the shop or garage "showroom" camera: Far 0.35, FocusDistance 18, InFocusRadius 12, Near 0 |
| Clouds (Terrain) | Cover 0.55, Density 0.4. GlobalWind (6,0,3) |

### 1.6 Day/night cycle [mine]
- Drive it on the **client** from `workspace:GetServerTimeNow()` so every player sees the same time without replication traffic.
- Update `ClockTime` about 4 times a second, not every frame. Moving the sun re-renders shadows and makes them shimmer.
- Suggested 16-minute cycle: about 11 minutes day, 1.5 dusk, 2.5 night, 1 dawn.
- At night, tween `OutdoorAmbient` up to about (90,95,120) so the game stays playable. Night is where the facility and track **lighting upgrades pay off**.
- At sunset, tween Atmosphere Color/Decay to warm values, roughly Decay (255,140,80).
- Add a Settings toggle for "always day".

```lua
-- client
local LEN, L = 16*60, game:GetService("Lighting")
task.spawn(function()
  while true do
    local t = (workspace:GetServerTimeNow() % LEN) / LEN
    L.ClockTime = (6 + t*24) % 24 -- remap with an easing curve so day lasts longer
    task.wait(0.25)
  end
end)
```

### 1.7 Lights and cost
- **[forum]** With Future/Realistic, shadow-casting lights cost the most. Roblox staff say Future scales itself under Automatic graphics quality and falls back on devices that don't support it.
- **[mine]** Keep about 12 to 20 shadowed local lights or fewer on screen. Everything else gets `Shadows=false`.
- **[mine]** Floodlights: a `SurfaceLight` (Face Bottom, Angle 70, Range 60, Brightness 4, Shadows false), a Neon lamp face, and an optional Beam "light cone".

---

## 2. Materials, VFX and liveries without uploaded images

### 2.1 Built-in materials [doc]
- Part materials include Asphalt, Pavement, Concrete, Metal, DiamondPlate, Foil, CorrodedMetal, Glass, Neon, SmoothPlastic, Plastic, Rubber, Leather, Plaster, Carpet, CeramicTiles, Fabric, Marble, WoodPlanks, Grass, Ground, Sand and more.
- Glass refraction is **not supported on mobile**.
- Use transparency values of 0 or 1 wherever possible. Transparent parts can't be batched.

How I'd use them [mine]:
| Element | Material and settings |
|---|---|
| Track | Asphalt in dark grey (45,45,50). Starter track: Ground or Sand |
| Kerbs | SmoothPlastic, alternating red and white |
| Pit lane | Pavement or Concrete |
| Garage floor | CeramicTiles or polished Concrete |
| Walls | Plaster |
| Tyres | Rubber |
| Cockpit | Leather |
| Car bodywork | SmoothPlastic, plus Metal for metallic paint once EnvSpecular is 1 |
| Trophies | Metal or Foil in gold (255,200,70) |
| Façade | Glass at Transparency 0.4, as a few large panes |
| Neon | Accents only: start lights, pit-lane strips, sign trims, under-roof strips. Neon emits no light, so pair it with a light, and keep Bloom Threshold above 1 |

### 2.2 MaterialVariant and MaterialService [doc]
- A variant **must be a descendant of MaterialService**.
- `BaseMaterial` and all texture maps (ColorMap, NormalMap, RoughnessMap, MetalnessMap and their `*Content` forms) are **PluginSecurity**. Game scripts **cannot** author them at runtime.
- `StudsPerTile`, `MaterialPattern` (Regular/Organic), `CustomPhysicalProperties` and `EmissiveStrength`/`EmissiveTint` can be written by scripts.
- **Workaround, no uploads needed:** the materials doc publishes the built-in texture asset IDs, and says you can build variants from them. Author the variants as Rojo `.model.json` files under MaterialService, so they are written into the place file at build time. Useful IDs:
  - Asphalt: Color 9930003046, Normal 9429449876, Rough 9429450346
  - Concrete: 9920484153 / 9466554006 / 9466554186
  - DiamondPlate: 10237720195 / 9438583222 / Metal 9438583347 / Rough 9438583558
  - Fabric: 9920517696 / 9873280412 / Rough 9873282563
  - Rubber: 14108673018 / 14108674698 / 14108674894 / 14108675142
- Uses [mine]:
  - A "TrackAsphalt" variant with StudsPerTile 24 to hide tiling.
  - A "Carbon" idea: Fabric maps at StudsPerTile 0.5, coloured (28,28,32). This is speculative and needs a test.
- Plastic and SmoothPlastic textures ship with Studio, so they have no IDs.
- Caveat: confirm that Rojo serializes `ColorMap` or `ColorMapContent` for MaterialVariant. If it doesn't, create the variant once in Studio and run `rojo syncback`.
- `SurfaceAppearance` is MeshPart-only, and its maps are read-only to scripts. It is not useful for part-built geometry.

### 2.3 Particles, Beams, Trails
- **[doc]** ParticleEmitter: `Brightness` only applies when `LightInfluence = 0`. The official sparkle example: Size 0.3, LightEmission 1, Transparency 0.5, Drag 1.5, Rate 7, Speed 2 to 3.
- **[forum]** Built-in textures that need no upload: `rbxasset://textures/particles/sparkles_main.dds` (the default), `smoke_main.dds`, `fire_main.dds`.
- **[mine]** Beams and Trails with no texture render as solid colour or transparency gradients, which works well:
  - Drop "light pillar": Beam between two attachments 40 studs apart, Width 2, FaceCamera, LightEmission 1, Transparency 0.3→1.
  - F1 wing-tip vortex: Trail with Lifetime 0.25, WidthScale 1→0, Transparency 0.4→1, LightEmission 1.
  - Tyre smoke: `smoke_main` at Rate 0 and `:Emit(n)` on drift.
  - Each emitter is roughly one draw call **[forum]**, so pool and reuse them.
- **[doc]** Highlights: the limit was **raised from 31 to 255 on 2025-11-10**. Each highlighted object adds a draw call, and any visible highlight adds a post-process pass. Highlight drops only when they are near the player.

### 2.4 Liveries and sponsor boards with text and shapes only
- **[doc]** `SurfaceGui` defaults: SizingMode PixelsPerStud, MaxDistance 1000, Brightness 1 (range 0 to 1000, only applies when LightInfluence = 0), ClipsDescendants true.
  - Its contents are cached and only redrawn when something changes, so static boards are cheap.
  - A high PixelsPerStud on a large face costs performance.
- **[mine]** LED-style sponsor boards: SurfaceGui with LightInfluence 0, Brightness 1.5 to 3, a UIGradient background and a TextLabel using a bold font, MaxDistance about 400.
- **[mine]** Car liveries: coloured part panels and thin stripe parts sitting 0.02 studs proud of the body, plus a SurfaceGui for the number and team name on the nose, sidepods and rear wing. Every sponsor name must be **fictional**.
- **[mine]** Crowd trick: one SurfaceGui on the grandstand with a UIGridLayout of a few hundred randomly coloured small Frames. It reads as a crowd for one surface instead of hundreds of parts.
- `Decal` needs an image asset, so skip it.

---

## 3. Building attractive geometry from code

### 3.1 Curved tracks with no gaps
**Option A: tangent-polygon segments [mine]** (1 part per segment, flat tracks)
- For a corner of centreline radius R and half-width h split into steps of angle dθ, each segment is a Part of length `L = 2(R+h)·tan(dθ/2)`, centred at radius R.
- The outer corners of neighbouring segments then meet exactly. The inner edges overlap.
- Raise every other segment by 0.01 stud so overlapping textured tops don't z-fight.

```lua
local function arc(c: Vector3, R, h, a0, a1, n, y, tmpl: BasePart, parent)
  local d = (a1 - a0) / n
  local L = 2 * (R + h) * math.tan(math.abs(d) / 2)
  for i = 0, n - 1 do
    local th = a0 + d * (i + 0.5)
    local radial = Vector3.new(math.cos(th), 0, math.sin(th))
    local tangent = Vector3.new(-math.sin(th), 0, math.cos(th))
    local p = tmpl:Clone()
    p.Size = Vector3.new(2 * h, 1, L) -- X spans the width (radial), Z runs along the track
    p.CFrame = CFrame.lookAlong(c + radial * R + Vector3.yAxis * (y + (i % 2) * 0.01), tangent)
    p.Parent = parent
  end
end
```

**Option B: spline ribbon of wedge triangles** (exact, handles banking and varying width)
- Sample a closed centripetal Catmull-Rom spline, resampled by arc length every 6 to 10 studs.
- At each sample, take tangent T, normal N = (Y × T).Unit, and rotate N around T by the bank angle. The edges are P ± N·h.
- Fill each quad with 2 triangles. Each triangle is 2 WedgeParts (EgoMoose's method), so 4 parts per segment. Neighbouring quads share vertices, so there are no gaps.

```lua
local function tri(a, b, c, t, base: WedgePart, parent)
  local ab, ac, bc = b - a, c - a, c - b
  local abd, acd, bcd = ab:Dot(ab), ac:Dot(ac), bc:Dot(bc)
  if abd > acd and abd > bcd then c, a = a, c elseif acd > bcd and acd > abd then a, b = b, a end
  ab, ac, bc = b - a, c - a, c - b
  local right = ac:Cross(ab).Unit; local up = bc:Cross(right).Unit; local back = bc.Unit
  local n = right.Y >= 0 and right or -right -- push thickness downward
  local hgt = math.abs(ab:Dot(up))
  local w1 = base:Clone(); w1.Size = Vector3.new(t, hgt, math.abs(ab:Dot(back)))
  w1.CFrame = CFrame.fromMatrix((a + b) / 2 - n * t / 2, right, up, back); w1.Parent = parent
  local w2 = base:Clone(); w2.Size = Vector3.new(t, hgt, math.abs(ac:Dot(back)))
  w2.CFrame = CFrame.fromMatrix((a + c) / 2 - n * t / 2, -right, up, -back); w2.Parent = parent
end
```

- **[forum]** Known problems: Bezier tracks misbehave past 180°, plugin gap-fill produces bumpy surfaces, and one track needed more than 2,000 wedges per segment, which lagged.
- **[mine]** Keep the drivable surface flat, with elevation only on gentle straight ramps. Seams on banked or sloped wedges can bump cars.
- **[mine]** Kerbs: the same maths at radius R+h+kerbWidth/2, sitting 0.05 stud proud.

### 3.2 EditableMesh and baked mesh content (big 2026 change)
- **[doc]** `AssetService:CreateEditableMesh()` limits: 60k vertices and 20k triangles per mesh. Clients have strict memory budgets; the server and Studio do not.
- **[doc]** Calls **fail in published games unless the owner (13+, ID-verified) turns on "Allow Mesh / Image APIs"** in Experience Settings → Security.
- **[doc]** New: **`AssetService:CreateDataModelContentAsync()`**, Studio beta on 2026-03-27 and **live in published experiences since 2026-05-18**.
  - It bakes an EditableMesh or EditableImage into static Content.
  - **Content created on the server replicates to clients**, and MeshParts using it replicate normally.
  - Server cap is 200 MB, and the content is not counted against Editable* memory budgets.
  - Whether ID verification is still required for this path is "being worked on".

```lua
local AS = game:GetService("AssetService")
local em = AS:CreateEditableMesh()   -- AddVertex / AddTriangle the track ribbon here
local res, content = AS:CreateDataModelContentAsync(Content.fromObject(em))
if res == Enum.CreateContentResult.Success then
  local mp = AS:CreateMeshPartAsync(content, { CollisionFidelity = Enum.CollisionFidelity.PreciseConvexDecomposition })
  mp.Parent = plot; em:Destroy()
end
```

- Without baking, an EditableMesh made on the server does **not** replicate **[forum]**.
- Good uses: a smooth banked track ribbon, curved barriers, sculpted F1 bodywork.
- Keep wedges as the fallback, because this path depends on the owner's ID verification.

### 3.3 CSG at runtime [doc]
- `GeometryService:UnionAsync/SubtractAsync/IntersectAsync` reached **full release on 2025-11-12**. It runs on the server during gameplay, inputs don't need to be parented, and it returns an array of parts.
- Calls are asynchronous and slow. Don't chain many in a row.
- Staff say collision fidelity `Default` is much faster than Precise.
- **[mine]** Build each template (trophy cup, wheel rim, nose cone) **once at server start**, keep it in ServerStorage, and clone it. Never run CSG per purchase or per frame.

### 3.4 Streaming [doc]
- StreamingEnabled is on by default and can't be set from scripts.
- Defaults: MinRadius 64, TargetRadius 1024.
- Recommended settings: `StreamOutBehavior = Opportunistic`, `ModelStreamingBehavior = Improved`, `StreamingIntegrityMode = PauseOutsideLoadedArea`.
- `ModelStreamingMode` values:
  - Atomic: the whole model streams together. Use it for cars, then `WaitForChild` the model itself.
  - Persistent: never streams out.
  - **PersistentPerPlayer** with `Model:AddPersistentPlayer(owner)`: persistent for the owner only.
- **[mine]** Put each plot's core (track, door, buttons) in a PersistentPerPlayer model for its owner. Decorations stay non-atomic. Use TargetRadius around 768.

### 3.5 Performance budgets
- **[doc]** Example baseline device target: **under 1,000 draw calls and 1M triangles** in a busy view.
- **[doc]** Keep each frame of work around 5 ms, spreading heavy work across frames. Mobile runs out of memory easily, and Studio's emulator is not accurate for memory.
- **[doc]** SLIM (announced 2025-12-05) auto-generates lightweight versions of static models that creators designate. It does not yet handle models that change.

My budget suggestions [mine]:
- About **1,200 to 1,800 BaseParts per fully upgraded plot**, about 15k for the whole server.
- Prefer box parts at 12 triangles each.
- Use about 16 shared colours and a few materials so parts batch.
- Decoration parts: `Anchored`, with CanCollide, CanTouch, CanQuery and **CastShadow all false**.
- Build the track and facility in tiers, and Destroy the old tier when it is upgraded.
- Optionally, the server builds only the parts gameplay needs, and each client builds the pure decoration (crowd, lamp details) from replicated plot-level attributes. Client-built parts don't stream, so they need their own distance culling.

---

## 4. Modern UI

### 4.1 Building blocks
- **UIStroke** got new features, fully released 2025-12-04 **[doc]**:
  - `StrokeSizingMode` (FixedSize or ScaledSize)
  - `BorderStrokePosition` (Outer, Center or Inner)
  - `BorderOffset` (a UDim)
  - Multiple border strokes on one object
  - Advice: under 300 UIStrokes on screen for low-end devices
  - A known issue: UICorner forces the Round line join
- **UIGradient** **[doc]**: set Color and Transparency once, then animate **Offset or Rotation** for shine effects. Use at most about 6 colour stops. It only affects its parent, and doesn't work on ScrollingFrame or TextBox. Newer properties: Scale, TileMode, Type.
- **UI Styling** (StyleSheet, StyleRule, StyleDerive) is fully released, with StyleQuery input queries added on 2026-05-11 **[doc/forum]**. It's optional; a Luau theme-token module is simpler for UI built entirely in code.
- **ScreenGui** **[doc]**: keep `ScreenInsets = CoreUISafeInsets` (the default) for anything interactive, and use `None` only for backgrounds. `ClipToDeviceSafeArea` defaults to true.
- **Fonts** **[doc]**:
  - **Gotham was removed** on 2024-05-28 and now maps to Montserrat, so don't use GothamBold. Arial maps to Arimo.
  - Use the `Font` datatype: `Font.new("rbxasset://fonts/families/BuilderSans.json", Enum.FontWeight.ExtraBold)`.
  - The enum also offers **TitilliumWeb** (which reads as F1), Michroma, Sarpanch, Oswald, RobotoCondensed, RobotoMono, LuckiestGuy and FredokaOne.
  - **[mine]** Headings and numbers: TitilliumWeb Bold. Body text: BuilderSans. Lap timers: **RobotoMono**, whose fixed-width digits stop the timer from jittering.

### 4.2 What a "polished simulator" UI looks like [mine and forum]
- Chunky rounded panels (UICorner 12 to 16 px).
- An inner or outer stroke 2 to 4 px in a darker tint of the fill.
- A vertical white→grey UIGradient over the fill for a bevel.
- A drop shadow: a dark Frame offset 4 px behind the panel at Transparency 0.6.
- Hover and press animate a **UIScale**, not Size: about 0.15 s Back-Out to 1.06, about 0.08 s down to 0.94. Make sure the AnchorPoint is (0.5, 0.5) first.
- Panels pop in with UIScale 0→1 Back-Out over 0.3 s.
- The cash counter tweens a NumberValue. "+$" popups float up and fade.
- Use Scale sizes, plus one global UIScale = clamp(min(vp.X/1920, vp.Y/1080), 0.6, 1.25), boosted about 1.2× on touch devices.
- Touch targets at least 48 px. `UIAspectRatioConstraint` on icon tiles. `UITextSizeConstraint` instead of bare TextScaled.

```lua
local TS = game:GetService("TweenService")
local function button(text, color: Color3)
  local b = Instance.new("TextButton"); b.AutoButtonColor = false; b.AnchorPoint = Vector2.new(.5,.5)
  b.BackgroundColor3 = color; b.Text = text; b.TextColor3 = Color3.new(1,1,1); b.TextSize = 28
  b.FontFace = Font.new("rbxasset://fonts/families/TitilliumWeb.json", Enum.FontWeight.Bold)
  Instance.new("UICorner", b).CornerRadius = UDim.new(0, 14)
  local s = Instance.new("UIStroke"); s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
  s.Thickness = 3; s.Color = color:Lerp(Color3.new(), .45); s.Parent = b
  local g = Instance.new("UIGradient"); g.Rotation = 90
  g.Color = ColorSequence.new(Color3.new(1,1,1), Color3.fromRGB(190,190,190)); g.Parent = b
  local sc = Instance.new("UIScale", b)
  local function to(v, t) TS:Create(sc, TweenInfo.new(t, Enum.EasingStyle.Back), {Scale = v}):Play() end
  b.MouseEnter:Connect(function() to(1.06, .15) end); b.MouseLeave:Connect(function() to(1, .15) end)
  b.MouseButton1Down:Connect(function() to(.94, .08) end); b.MouseButton1Up:Connect(function() to(1.06, .12) end)
  return b
end
```

---

## 5. Platform tech

### 5.1 Data: ProfileStore [doc and forum]
- ProfileStore (MadStudio, Apache-2.0) is a single `ProfileStore.luau` file with a `wally.toml`. It succeeds ProfileService and session-locks each profile to one server.
- Default autosave is **300 s** (ProfileService used 30 s).
- API:
  - `ProfileStore.New(name, template)`
  - `:StartSessionAsync(key, {Cancel = fn})`
  - `profile:Reconcile()`, `:AddUserId()`, `.OnSessionEnd`, `:EndSession()`, `:Save()`
  - `.LastSavedData`, `.OnAfterSave`
  - `ProfileStore.Mock` (an in-memory store) and `ProfileStore.DataStoreState`
- The official pattern: on PlayerAdded, start the session with `Cancel = function() return player.Parent ~= Players end`. If it fails, kick. On PlayerRemoving, EndSession.
- Raw DataStore limits **[doc]**:
  - Read and write budgets are **60 + 40×players per minute** each.
  - Keys are at most 50 characters. Values are at most 4 MB.
  - Per key: 4 MB/min of writes and 25 MB/min of reads.
  - Best practices: prefer `UpdateAsync`, retry with exponential backoff and jitter, save at checkpoints such as purchases, and keep autosave shorter than the lock expiry (the doc's sample uses 180 s).

### 5.2 Developer products: receipts (this changed recently)
- **[doc]** New API: `MarketplaceService:BindReceiptHandler(Enum.ReceiptType.DeveloperProduct, fn, {productIds})`. It returns a connection, and the handler returns `Enum.ReceiptDecision.Processed` or `NotProcessedYet`. Anything unmatched falls through to `ProcessReceipt`, of which there can be only one.
- **[forum, citing a 2026-09-22 announcement]** Products marked **Listed** can now be sold **outside the game**, on the game page, search and the post-Robux-purchase screen.
  - Those receipts arrive **when the player joins**, often before their data has loaded.
  - Roblox polls receipts about every 10 s. Wait **under about 8 s** for the profile, otherwise return NotProcessedYet.
  - Grant each purchase exactly once per `PurchaseId`.
  - A handler Roblox judges incorrect gets a "ProcessReceipt needs a fix" banner, and those products are hidden outside the game.
  - **Keep random or limited products Unlisted.**
- **[doc]** Never grant from `PromptProductPurchaseFinished`.

Pattern with ProfileStore. The session lock prevents two servers granting the same purchase.

```lua
MarketplaceService.ProcessReceipt = function(r)
  local plr = Players:GetPlayerByUserId(r.PlayerId)
  local profile = plr and Data.waitForProfile(plr, 8)            -- returns nil after 8 s
  local grant = Products[r.ProductId]
  if not (profile and profile:IsActive() and grant) then return Enum.ProductPurchaseDecision.NotProcessedYet end
  local ids = profile.Data.PurchaseIds
  if not table.find(ids, r.PurchaseId) then
    local ok, done = pcall(grant, plr, profile)
    if not (ok and done == true) then return Enum.ProductPurchaseDecision.NotProcessedYet end
    table.insert(ids, r.PurchaseId); while #ids > 100 do table.remove(ids, 1) end
  end
  profile:Save()   -- the official ProfileStore example also waits (OnAfterSave) until LastSavedData contains the id
  return Enum.ProductPurchaseDecision.PurchaseGranted
end
```

### 5.3 Game passes [doc]
- `UserOwnsGamePassAsync` results are cached. `PromptGamePassPurchaseFinished(player, gamePassId, wasPurchased)` updates that cache.
- Purchases made outside the game during a session can take minutes to show up.
- Listen for the event **on the server only**.
- **Cross-game pass sales stopped on 2026-05-30**, so create every pass in this experience.
- On join, check ownership inside a `pcall`, keep a per-session `owned[player][passId]` table, and set that flag immediately when the purchase-finished event fires with true.
- **[forum]** In Studio, test purchases are free and do not make `UserOwnsGamePassAsync` return true. Your session flag covers that, and you can add an `IsStudio()`-only debug grant.
- **[forum]** In Studio, `ProcessReceipt` fires in solo play but not in Team Test.
- To test products sold outside the game, use the external-purchase test mode in the Creator Dashboard.

### 5.4 Prices
- **[doc]** Managed pricing (price optimization plus regional pricing) is **on by default for new games and new items**. Regional prices range from 30% to 100% of the base price.
- **[doc]** Roblox flags hard-coded prices. **Always show prices from `GetProductInfoAsync(id, Enum.InfoType.GamePass / .Product)` on the client.**
- **[doc]** Dev products can be priced from 1 to 1 billion Robux. A promoted pass on sale must be priced between 50 and 800 Robux.
- **[forum]** Typical tycoon prices: 2x Cash 150 to 399, Auto-Collect 95 to 299.
- **[mine]** Price ladder: 49, 99, 149, 199, 299, 399, 499, 799, 999, 1,499.

### 5.5 Rojo [doc]
- Current version is about **7.7.0**. It added `rojo syncback` to turn a place into a project, `.jsonc` files, and websocket serve.
- `.luau` files are supported, and `rojo init` uses them since 7.4.
- `*.server.luau` becomes a Script, `*.client.luau` a LocalScript, and other `.luau` files ModuleScripts. `init.*` files turn their folder into that script type.
- `emitLegacyScripts` defaults to true.
- Implicit property values are validated against Rojo's API database. Explicit ones (`{"Enum": 0}`, `{"Bool": true}`) are not.
- Value formats: Color3 is written as floats from 0 to 1. Fonts use `{"family","weight","style"}`.

Example `default.project.json` (excerpt):

```json
{ "name": "F1Tycoon", "tree": { "$className": "DataModel",
  "ReplicatedStorage": { "Shared": { "$path": "src/shared" }, "Packages": { "$path": "Packages" } },
  "ServerScriptService": { "Server": { "$path": "src/server" } },
  "StarterPlayer": { "StarterPlayerScripts": { "Client": { "$path": "src/client" } } },
  "MaterialService": { "$path": "src/materials" },
  "Workspace": { "$properties": { "StreamingEnabled": true, "StreamingTargetRadius": 768,
      "StreamOutBehavior": "Opportunistic", "ModelStreamingBehavior": "Improved" } },
  "Lighting": { "$properties": { "LightingStyle": "Realistic", "PrioritizeLightingQuality": true,
      "Brightness": 2.5, "EnvironmentDiffuseScale": 1, "EnvironmentSpecularScale": 1, "ShadowSoftness": 0.25,
      "ClockTime": 14.5, "Ambient": [0.27,0.27,0.31], "OutdoorAmbient": [0.5,0.5,0.55] },
    "Atmosphere": { "$className": "Atmosphere", "$properties": { "Density": 0.3, "Offset": 0.25, "Glare": 0.25, "Haze": 1.2 } },
    "Bloom": { "$className": "BloomEffect", "$properties": { "Intensity": 0.8, "Size": 28, "Threshold": 1.4 } },
    "Grade": { "$className": "ColorCorrectionEffect", "$properties": { "Contrast": 0.12, "Saturation": 0.12 } },
    "SunRays": { "$className": "SunRaysEffect", "$properties": { "Intensity": 0.08, "Spread": 0.6 } } } } }
```

- If Rojo rejects `LightingStyle` as an unknown property, use the explicit form `{"Enum": 0}`; Realistic is 0.
- Build with `rojo build default.project.json -o build/F1Tycoon.rbxlx`. Develop live with `rojo serve` plus the Studio plugin.
- `rojo sourcemap -o sourcemap.json` gives luau-lsp its type information.
- Toolchain: Rokit or Aftman for rojo, wally, stylua and selene.

### 5.6 Studio's built-in MCP server [doc]
- Turn it on in Assistant → … → Manage MCP Servers → "Enable Studio as MCP server". It runs over stdio.
- Claude Code on macOS: `claude mcp add roblox-studio -- /Applications/RobloxStudio.app/Contents/MacOS/StudioMCP`. "Quick connect" in Studio also supports Claude Code.
- Every call takes a `studio_id`; get it from `list_roblox_studios`.
- Tools:
  - Code: `execute_luau`, `script_read`, `multi_edit`, `script_search`, `script_grep`
  - Data model: `search_game_tree`, `inspect_instance`
  - Playtesting: **`start_stop_play`, `get_studio_state`, `get_console_output`, `screen_capture`** (accepts camera settings)
  - Simulated input: `character_navigation`, `user_keyboard_input`, `user_mouse_input`
  - Helpers: `subagent` (explore or playtest), `save_place`
  - Generation: `generate_procedural_model`, `generate_material`, `generate_mesh`
  - Assets: `search_asset`, `insert_asset`, `upload_image`
  - Docs: `http_get`, `skill`
- This environment's server instructions list a "Roblox_Studio" (Studio MCP Proxy) server, but this subagent was given none of its tools. The main session should check whether it can call them.

---

## Sources
- Lighting: https://create.roblox.com/docs/environment/lighting · https://create.roblox.com/docs/reference/engine/classes/Lighting.md · https://devforum.roblox.com/t/let-there-be-unified-light-unified-lighting-is-fully-live/3401512 · https://create.roblox.com/docs/reference/engine/enums/LightingStyle.md · https://create.roblox.com/docs/tutorials/3D-art/enhancing-outdoor-environments-with-future-lighting
- Atmosphere, effects, sky, clouds: https://create.roblox.com/docs/environment/atmosphere · https://create.roblox.com/docs/environment/post-processing-effects · https://create.roblox.com/docs/environment/skybox · https://create.roblox.com/docs/environment/clouds
- Future lighting cost: https://devforum.roblox.com/t/very-poor-performance-with-future-lighting-technology/1439704
- Materials: https://create.roblox.com/docs/parts/materials.md · https://create.roblox.com/docs/reference/engine/classes/MaterialVariant.md · https://create.roblox.com/docs/reference/engine/classes/SurfaceAppearance.md · https://devforum.roblox.com/t/change-materialvariants-textures/2632000
- Particles, highlights, SurfaceGui: https://create.roblox.com/docs/effects/particle-emitters · https://devforum.roblox.com/t/recreating-the-classic-fire-object-in-a-particle-emitter/2885322 · https://devforum.roblox.com/t/lights-camera-more-highlights/4061534 · https://create.roblox.com/docs/reference/engine/classes/SurfaceGui.md
- Meshes and CSG: https://create.roblox.com/docs/reference/engine/classes/EditableMesh.md · https://devforum.roblox.com/t/studio-beta-introducing-createdatamodelcontent-convert-editable-mesh-and-image-data-into-static-content/4541898 · https://devforum.roblox.com/t/why-is-editable-mesh-only-visible-on-server-and-not-client/3685787 · https://devforum.roblox.com/t/full-release-improved-constructive-solid-geometry-csg-apis/4065505 · https://create.roblox.com/docs/parts/solid-modeling
- Tracks and triangles: https://devforum.roblox.com/t/how-would-i-go-about-building-perfect-turns-on-a-racetrack/2563965 · https://devforum.roblox.com/t/curving-race-tracks/3088283 · https://devforum.roblox.com/t/3d-triangle-from-3-points-tutorial/1251867
- Performance and streaming: https://create.roblox.com/docs/performance-optimization/design · https://create.roblox.com/docs/workspace/streaming · https://about.roblox.com/newsroom/2025/12/introducing-roblox-slim-scalable-lightweight-interactive-models · https://devforum.roblox.com/t/tutorial-roblox-optimization-guide-memory-draw-calls-and-network-tips/3881861
- UI: https://devforum.roblox.com/t/studio-beta-uistroke-improvements-scaling-offsets-and-more/3958036 · https://create.roblox.com/docs/reference/engine/classes/UIGradient.md · https://create.roblox.com/docs/reference/engine/classes/ScreenGui.md · https://create.roblox.com/docs/reference/engine/enums/Font.md · https://devforum.roblox.com/t/introducing-builder-font-deprecating-gotham-and-arial/2868222 · https://devforum.roblox.com/t/full-release-ui-styling-is-officially-released/4275082
- Monetization: https://create.roblox.com/docs/reference/engine/classes/MarketplaceService.md · https://create.roblox.com/docs/production/monetization/developer-products · https://create.roblox.com/docs/production/monetization/passes · https://create.roblox.com/docs/production/monetization/managed-pricing · https://devforum.roblox.com/t/fix-the-processreceipt-needs-a-fix-banner-and-sell-your-products-outside-your-game/4910527 · https://devforum.roblox.com/t/userownspassasync-doesnt-respect-test-purchases/262888 · https://devforum.roblox.com/t/introducing-regional-pricing-for-passes/3621382 · https://www.obby.fun/blog/roblox-game-pass-ideas
- Data: https://create.roblox.com/docs/cloud-services/data-stores/best-practices · https://create.roblox.com/docs/cloud-services/data-stores/error-codes-and-limits · https://madstudioroblox.github.io/ProfileStore/ · https://devforum.roblox.com/t/profilestore-save-your-player-data-easy-datastore-module/3190543 · https://github.com/MadStudioRoblox/ProfileStore
- Rojo: https://rojo.space/docs/v7/project-format/ · https://rojo.space/docs/v7/sync-details/ · https://rojo.space/docs/v7/properties/ · https://newreleases.io/project/github/rojo-rbx/rojo/release/v7.7.0
- Studio MCP: https://create.roblox.com/docs/studio/mcp

---

## Recommendations for our game
1. **Lighting:**
   - Use `Realistic` + `PrioritizeLightingQuality=true`, both Env scales at 1, and the §1.5 preset, all set in `default.project.json`. LightingStyle can't be scripted.
   - Run the day/night cycle on the client, about 16 minutes long, updated at 4 Hz, with a brighter-than-real night.
   - Night is when floodlight and facility-lighting upgrades show off. Add a five-red-light Neon start gantry as a signature F1 element.
2. **Two-tier art pipeline:**
   - Baseline is parts only, with no ID verification needed: tangent-polygon track segments (cheap) or a wedge-triangle spline ribbon (smooth). Keep the drivable surface flat.
   - Optional upgrade, if the owner is 13+ and ID-verified: bake the track ribbon and car bodies with `CreateDataModelContentAsync` on the server.
   - Run CSG only at server start to build templates, then clone them.
3. **Materials:**
   - Built-in materials with a small shared palette.
   - Make "TrackAsphalt" (StudsPerTile 24) and an experimental "Carbon" variant from Roblox's published built-in texture IDs, using `.model.json` files under MaterialService. No uploads needed.
   - Neon only for accents.
4. **Juice:**
   - Drops get a Neon orb, a PointLight (no shadows), a sparkle emitter using `sparkles_main.dds`, and a vertical Beam light pillar visible from far away.
   - Spin and bob them on the client. Collecting fires an `Emit` burst and a "+$" popup.
   - Cars get wing-tip Trails and tyre-smoke bursts.
   - Highlight drops only within about 60 studs, staying well under the 255 limit.
5. **Per-plot budget:**
   - About 1.5k parts when fully upgraded. Destroy old tiers on upgrade.
   - Decoration: CastShadow, CanCollide, CanQuery and CanTouch off.
   - At most about 15 shadow-casting lights visible.
   - Crowds and sponsor boards as SurfaceGuis with fictional brands.
   - Enable streaming (Opportunistic, Improved) and make each owner's plot core PersistentPerPlayer.
6. **UI:**
   - Theme-token module; TitilliumWeb Bold headings, BuilderSans body, RobotoMono lap timer. Never GothamBold.
   - UICorner, UIStroke (Inner position), a UIGradient bevel, and UIScale hover/press tweens.
   - One global UIScale, `CoreUISafeInsets`, touch targets of 48 px or more.
7. **Data:**
   - Vendor ProfileStore and use `.Mock` when testing in Studio.
   - Template fields: Cash, Rebirths, Plot tiers, Cars, Settings, PurchaseIds.
   - Call `profile:Save()` after every Robux grant.
8. **Monetization:**
   - Handle receipts per §5.2: wait about 8 s for data, grant once per PurchaseId, keep random items Unlisted.
   - Cache game-pass ownership per session, and set it on PromptGamePassPurchaseFinished.
   - **Fetch every displayed price from `GetProductInfoAsync`**, since managed pricing is on by default.
   - Passes: 2x Cash, Auto-Lap/AFK driver, VIP, **Flying F1 car** priced as the top item (about 799 to 1,499 Robux). The flying car flies only inside the owner's plot airspace.
   - Dev products: cash packs that scale with the player's current income, which are safe to sell outside the game.
9. **Keeping cars on the track:**
   - Server-side collision groups: TrackWall collides with Car but not Character.
   - A server check every 0.25 s raycasts down for the owner's `Track` tag and respawns the car at the last checkpoint after about 2 s off-track.
   - An owner door per plot, using one collision-group pair per plot. Collision groups are capped, so don't make one per player.
10. **Workflow:**
    - Rojo 7.7 project (`src/server`, `src/client`, `src/shared`, `src/materials`). Build with `rojo build -o build/F1Tycoon.rbxlx`.
    - Connect Studio's built-in MCP to automate checks: `start_stop_play`, then `execute_luau` to grant cash and jump to each tier, then `screen_capture` each tier, then `get_console_output`.
    - Publishing and the "Allow Mesh/Image APIs" toggle are things the user has to do themselves.
