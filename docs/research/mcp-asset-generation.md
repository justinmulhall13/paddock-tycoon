# Research report: the Studio MCP's asset tools (generation and Creator Store) for Paddock Tycoon

Everything here was gathered read-only. I called `http_get`, `search_asset` and `skill` (none was needed), ran WebSearch and WebFetch, and read the public toolbox-service details endpoint to get audio durations. Nothing in the open place was modified. I did not call `generate_*`, `insert_asset`, `save_place` or any write. Labels: **[doc]** means create.roblox.com docs (last updated 2026-11-14), **[DF]** means a DevForum post, **[inferred]** means my own conclusion.

---

## 1. What each tool does (MCP schemas plus docs)

| Tool | Inputs (from the live schema) | Output | Notes |
|---|---|---|---|
| `generate_mesh` | `textPrompt`, `size{x,y,z}` (bounding box), `maxTriangles` 12–20000, `segmentation` auto/none/explicit, `partNames` (8 max), `async` | A textured **MeshPart**, or a Model of MeshParts when segmented, inserted into the place | Same backend as Assistant `/generate_mesh` [DF]. Assistant's triangle default is 10,000; for small or low-poly items use "100s to 1K" [DF]. Hint images are only supported in Assistant. |
| `generate_material` | `materialId` (name), `baseMaterial` (enum of 40), `materialPattern` Regular/Organic, `materialDescription` | Returns the **BaseMaterial and the MaterialVariant name** | A MaterialVariant in MaterialService. Apply it with `part.Material = Enum.Material.<Base>` and `part.MaterialVariant = "<Name>"`. **Both** must be set, because lookup matches on name + Material type [doc BasePart]. |
| `generate_texture` | `instance_path`, `textPrompt`, optional `hintImage`, `model` Fast/Quality | **Replaces the source in place** | Fast gives a 1K diffuse and sets **TextureID**. Quality gives a 4K PBR texture through a child **SurfaceAppearance**. Each MeshPart in a Model gets its own texture [doc]. Duplicate the mesh first if you want variants. |
| `generate_procedural_model` | `prompt`, `attachedImageUri` (from `store_image`), `segmentation`/`partNames` (8 max), `async` | A **ProceduralModel** built from primitive Parts, plus a Luau **generator ModuleScript** that exposes attributes | **50 per rolling 24 h** [doc Assistant]. Inserted into Workspace automatically. |
| `generate_scene` | `textPrompt` or `images`, bounding box position and size, `useMeshGen` (default true) | Generates models and parts **and runs a generated script in the DataModel** | Very invasive. `useMeshGen=false` gives a parts-only blockout and avoids spending mesh-gen quota. |
| `segment_mesh` | `instance_path`, up to **5** part names | A **new Model sibling** with the named sub-parts | Studio-only. Published mesh assets need edit permission. For more than 5 parts, run it again. The recommended names for "car" are body plus left/right front/rear wheel [doc]. |
| `search_asset` | `query`, `assetType`, `scope` auto/creator_store/user/group/universe, price filters, `audioMin/MaxDuration`, `verifiedCreatorsOnly`, `facets`, `tags` | Metadata only | Read-only. Context showed `userId 11997307865` and `isPublished:false`, with no creator yet. The user's MeshPart inventory is currently empty. |
| `insert_asset` | `assetId`, `assetType`, `parentPath` | Inserts into the place | You don't need it for audio or images. Reference `rbxassetid://` IDs from code instead. |
| `upload_image` | HTTP(S) URLs, localhost included | `{url → rbxassetid://…}` | Creates Image assets owned by the Studio user. Moderated. Useful for sponsor boards, emblems and UI icons. `store_image` instead turns a local png/jpg (≤5 MB) into an `IMAGEID_` URI for the generators. |

---

## 2. Persistence: do generated assets ship in a published game for all players?

**Studio-time generation (Assistant or MCP): yes.** These assets are uploaded and owned by the creator.
- [DF Cube beta]: "assets generated in Studio via Assistant are added to a creator's inventory and accessible via Studio's Toolbox". [DF Cube update]: Assistant assets are "saved to your inventory".
- [DF MCP/Assistant update, user report]: generation "creates a new model (in package format)" in inventory, and the "resources must still reach the mesh and image categories". In other words, it uploads a Mesh asset, Image assets and a Model package.
- So generated MeshParts point at real `rbxassetid://` Mesh and Image assets. They behave like any uploaded mesh and replicate and render for everyone in a published game.
- Ownership: the account running Studio (here a user account, since the place is unpublished).
- Meshes and Images are **Open Use by default** unless Asset Privacy is opted in [doc privacy]. Your own assets always work in your own games. If the game is later published under a **group** and Asset Privacy is on, the group's universe must be granted the user's Restricted meshes.
- Moderation: all inputs and outputs are moderated. Prompts also pass prohibited brand/IP filters [DF 4D]. Avoid "Ferrari", "Red Bull", real liveries and possibly "F1" itself. Use "open-wheel single-seater race car".
- **Verify on the first real generation [inferred]:** run `inspect_instance` on the result and check that `MeshId` or `MeshContent` is `rbxassetid://<n>` and that there is no EditableMesh-only content. Then check that it still renders after a save and reopen. The upload may complete at "Add to place" or at publish.

**Runtime `GenerationService`: no.** These are temporary.
- `GenerateMeshAsync` + `LoadGeneratedMeshAsync` return a MeshPart containing an **EditableMesh**. They are "not replicated" and can be loaded "only once per generationId" [doc].
- `GenerateModelAsync` (4D, Car5/Body1/custom `SchemaDefinition`) does replicate to the whole server. But "generations are tied to game servers… users lose objects between play sessions". Persistence APIs are only "planned" [DF 4D].
- Runtime generation also requires:
  - Experience setting **Allow Mesh / Image APIs**.
  - The `DynamicGeneration` capability.
  - A Content Ratings questionnaire disclosure.
- Rate limits:
  - Mesh API: about **30/min per experience**, soft, scaling with CCU [DF].
  - 4D: starts at **10 req/min per experience**, scaling with users [DF].
  - Studio Assistant has undisclosed **daily** limits that users complain about [DF].
- No cost today.

**Triangle budgets:**
- Any mesh is capped at **20,000 tris** [doc specs].
- EditableMesh is capped at 60k verts / 20k tris [doc].
- `generate_mesh` accepts 12–20000.

---

## 3. Quality expectations by asset type [DF opinions + inferred]

| Asset | Fit | Why / how |
|---|---|---|
| Open-wheel race car (drivable) | **Weak** | Cube outputs soft, blobby forms. Thin features (wings, endplates, halo, suspension arms) come out mushy, and textures have some baked lighting. Players call it good for "level prototyping". Keep the planned **procedural parts chassis** for driving. At most, use a generated **body shell** on top of primitive wheels and wings. |
| Showroom / shop hero cars | OK | Use explicit segmentation, for example `body, front wing, rear wing, halo, left front wheel, right front wheel, left rear wheel, right rear wheel` (8 max). Size the box to the car scale (roughly `{x≈7, y≈3.5, z≈20}` studs). Aim for 4–8k tris. |
| Trophies, cups, helmets, tyres, fuel rigs, toolboxes | **Good** | Single compact objects: use 500–2,000 tris and Box collision. |
| Grandstands, garages, buildings, barriers, kerbs | **Poor** | These are large, repetitive and need accurate collision and team tinting. Build them procedurally from parts, or via ProceduralModel. Skin them with `generate_material` (concrete, carbon, asphalt, painted steel, rubber). |
| Sponsor boards, team emblems | n/a | Parts + Decals/SurfaceGui using `upload_image` assets. |

---

## 4. Recolouring generated meshes per team

| Method | Runtime-writable? | Behaviour |
|---|---|---|
| `MeshPart.Color` | yes | **Hidden under an opaque TextureID.** It only shows through transparent texels, or through Overlay alpha on a SurfaceAppearance. Fine for untextured parts. |
| `MeshPart.TextureID` / `TextureContent` | **yes** ("MeshId cannot be changed during runtime but the texture can") [doc] | Swap between pre-generated livery textures that share the same UVs. Use `generate_texture` on duplicates, giving one texture asset per team archetype. |
| `SurfaceAppearance.Color` | **yes** | A **multiplier** on the ColorMap and costs no performance [doc]. The base texture must be **near-white/grayscale** for strong tints. `AlphaMode=TintMask` tints only where the alpha is opaque, but that needs an authored alpha, which generation won't produce. |
| `SurfaceAppearance.ColorMap*` | **no** (PluginSecurity write) | Scripts can't author maps at runtime. They **can** clone a pre-built SurfaceAppearance template and set its `Color` [inferred]. |
| MaterialVariant + `Part.Color` | yes (`MaterialVariant` is a string) | Tileable, not UV-specific. The Material Generator's tip is to use "grayscale" in the prompt so the material tints afterwards [doc]. |

**Recommended livery pipeline [inferred, matches DESIGN.md and f1.md's 60/30/10 split]:**
1. Generate the car in a white or carbon livery.
2. Use `segment_mesh` or explicit `partNames` to split it into primary panels (body, sidepods), secondary panels (wings) and carbon parts (floor, halo).
3. In Studio, make sure each tintable MeshPart has a SurfaceAppearance. Quality-mode `generate_texture` gives one. Alternatively, an edit-mode `execute_luau` (plugin security) can move TextureID into `SurfaceAppearance.ColorMapContent`.
4. At runtime, set `SurfaceAppearance.Color = team.primary` and `= team.secondary` per panel.

---

## 5. Collision

- `CollisionFidelity` options are Box < Hull < Default < PreciseConvexDecomposition, which is the most expensive [doc].
- It **"cannot be read or manipulated by scripts during runtime"** [doc TriangleMeshPart]. Set it in Studio on the template. Clones keep the computed geometry.
- Exception: `AssetService:CreateMeshPartAsync(Content.fromAssetId(meshId), {CollisionFidelity=…, RenderFidelity=…})` builds a MeshPart from an ID at runtime with a chosen fidelity [doc].
- Suggested settings:
  - **Decor and trophies:** Box, plus `CanCollide/CanQuery/CanTouch=false` where not needed.
  - **Showroom cars:** Hull, or Box + anchored.
  - **Driven cars:** the visual mesh at `CanCollide=false`, physics on primitive parts.
  - **Drops:** non-colliding mesh plus a simple primitive hitbox for `Touched`.
  - Avoid PreciseConvexDecomposition.

---

## 6. Runtime cloning and the Rojo workflow

- Templates in **ServerStorage** are server-only, cost no client memory, and get cloned into Workspace per plot.
- Templates in **ReplicatedStorage** are for anything clients clone locally, such as ViewportFrame car previews in the shop or UI.
- Assets referenced by ID stream to every player.
- **Rojo gotcha:** generated instances live in the *place*, not in `src/`. In `default.project.json`, `ReplicatedStorage`/`ServerStorage` have no `$path`, so unknown children are ignored and kept. Put assets in `ReplicatedStorage.Assets` or `ServerStorage.Assets`, **not inside `Shared`** (that has a `$path`, so Rojo would wipe them).
- **`rojo build` from scratch will lose generated assets.** Fix it with one of these:
  - **(a)** Save the place locally (`.rbxl`) and run `rojo syncback` (Rojo 7.7.1 is installed) into `assets/*.rbxm`, mapped in the project.
  - **(b)** Code-first: store mesh and texture IDs in `src/shared/Config/Assets.luau`, then build templates at server start with `CreateMeshPartAsync` + `TextureContent`. SurfaceAppearance and MaterialVariant still need Studio-authored instances, so those go through (a).
- MaterialVariants from `generate_material` live in **MaterialService**. They ship when the place is saved or published, and scripts can assign them by name at runtime.
- `docs/research/visuals.md` already flags that Rojo serialization of MaterialVariant `ColorMap` is unconfirmed. Plan on syncback.

---

## 7. ProceduralModel (`generate_procedural_model`)

- **What it is:** a `Model` subclass. Its `Generator` ModuleScript exports `Attributes` defaults and `OnGenerate(params{Attributes, Size, Pause}, targetContainer: GeneratedFolder)`.
  - Changing `Size`, any attribute, the generator source or the sandboxing marks it dirty and schedules regeneration later in the same frame.
  - `ScaleTo`/`PivotTo` don't regenerate.
  - It is static geometry when idle, so there is no runtime cost. Output goes into a `GeneratedFolder`.
  - Methods: `WaitForGenerationAsync()`, `ForceGeneration()` (now documented), and a `GenerationError` property.
- **Limitations:**
  - It can't be packaged.
  - It doesn't work inside Actors.
  - Manual edits to the Generated folder are lost on regeneration. Clearing `Generator` "bakes" the result.
  - Creator Store copies are sandboxed.
- **Runtime driving:** the guide says "Generate content both at edit time and at runtime". The beta FAQ says a server attribute change regenerates and replicates, and a client change generates locally. **However, the class summary still says "edit-time procedural generation"**, and the full-release date (2026-05-18) only comes from a third-party blog. **Verify with a playtest before relying on it.** It suits rare tier upgrades (for example a grandstand `Rows=2→6`), not per-frame use.
- **Best use for us [inferred]:** the output is **Luau code**. Generate, then `script_read` the generator, then adapt it into `src/shared/Build/*` for Rojo-native procedural builders. That's 50 per day.

---

## 8. Audio rules

- Use audio that is **distributed publicly on the Creator Store**, **owned by the experience owner**, or **explicitly granted to the universe**.
  - Audio is not governed by the Asset Privacy toggle. It has its own private-by-default upload rules, and grants are made per experience in the Permissions tab [doc privacy].
- Own uploads:
  - Formats: mp3/ogg/wav/flac, under 20 MB and 7 min, ≤48 kHz.
  - Quota: 100 per 30 days unverified, 2,000 verified [doc audio].
  - If the game ends up group-owned, grant the group universe.
- Partner libraries **ProSoundEffects, APMOfficial and DistrokidOfficial** are Roblox-licensed, free and stable. Community uploads can disappear after DMCA takedowns.
  - Skip rips such as ULTRAKILL, Deltarune, Geometry Dash, Sonic, GMod and "Sandbox Evolution" coins.
- Wiring: nothing to insert. Set `AudioPlayer.Asset = "rbxassetid://ID"` from a config module, using AudioPlayer → Wire → AudioEmitter.
  - For engine loops, use `Looping` + **`LoopRegion`** to cut a steady section out of the longer race-car recordings, and pitch with `PlaybackSpeed`.
  - `AssetService:SearchAudioAsync` exists for runtime search but has a low HTTP limit.
- Durations below are the toolbox API's integer field, with the description's decimal value in brackets where it was given. Every row is free and on the Creator Store.

### Audio candidates

| ID | Name | Creator | Dur (s) | Use |
|---|---|---|---|---|
| 9112782019 | Formula One Race Car 1 (SFX) | ProSoundEffects | 36 | Main car engine. Idle, revs and accel in one take, tagged "Loop". Cut a steady piece with LoopRegion and pitch it by RPM. |
| 9112782186 | Formula One Race Car 2 (SFX) | ProSoundEffects | 49 | Second engine layer (high band) or AI-driver variant |
| 87475280380738 | F1 Revloop3 | Elliegamer2468 (community) | 1 | Short rev loop for pitch-shifting; check its provenance |
| 76040561271027 | Race car engine idle | Giomaker17 (community) | 4 | Idle loop in the garage or showroom |
| 108310914849076 | Race car engine | diman's group (community) | 5 | Backup engine loop |
| 9113003275 | 1992 Pontiac Grand Prix Race Car Pass By 1 (SFX) | ProSoundEffects | 1 (1.5) | AI car passing the grandstand |
| 9113003030 | 1992 Pontiac Grand Prix Race Car Pass By 5 (SFX) | ProSoundEffects | 3 (2.6) | Longer pass-by, start/finish straight |
| 9119562527 | Stadium Crowd 2 (SFX) | ProSoundEffects | 74 (73.8) | Grandstand ambience loop, volume scaled by fan count |
| 9112766176 | Crowd Cheer And Applause 1 (SFX) | ProSoundEffects | 41 (41.5) | Loopable cheering bed for race end and rebirth |
| 9120973900 | Wrestling Crowd 2 (SFX) | ProSoundEffects | 21 (20.8) | Short punchy cheers for lap complete and trophy unlock |
| 9113728648 | Cash Register 4 (SFX) | ProSoundEffects | 4 (3.9) | Vault collect (beeps, drawer, change) |
| 9113728042 | Cash Register 1 (SFX) | ProSoundEffects | 2 (2.1) | Purchase confirm (drawer) |
| 101396758527961 | Cash Register Cha Ching - Sound Effect (HD) | maxjay_jay (community) | 4 | Classic "ka-ching" on buy. PSE has no bell version. |
| 9113849492 | Coins Or Keys Jingle 6 (SFX) | ProSoundEffects | 1 (2.0) | Cash tick and income pop |
| 9113704038 | Candy Machine Coin Drops Insert Vending 4 (SFX) | ProSoundEffects | 2 (1.6) | Dropping cash into the vault, dev-product purchase |
| 9126073001 | Synth Sparkle Tone High Pitch Bell Tone Ding 4 (SFX) | ProSoundEffects | 1 (1.2) | Shared-drop pickup chime |
| 9126073318 | Synth Sparkle Tone High Pitch Bell Tone Ding 1 (SFX) | ProSoundEffects | 2 (1.6) | Alternate pickup or notification |
| 9119717523 | Switch Click On Or Off Toggle Button 2 (SFX) | ProSoundEffects | 0 (0.4) | UI button click |
| 9114282006 | Electronic Beeps Single Blurty Tone Blats 2 (SFX) | ProSoundEffects | 1 (1.1) | UI confirm or error blip |
| 9126229255 | Whoosh By Fast Airy Swooshing Whipping Thuds (SFX) | ProSoundEffects | 1 (1.2) | Panel open, button-build pop-in |
| 9125805579 | Rising Whoosh Hissing Build Up Ascending Swoosh (SFX) | ProSoundEffects | 1 (1.1) | Rebirth or upgrade build-up |
| 9119816710 | Synth Power Up Multi Tone Wind Ups Rise 2 (SFX) | ProSoundEffects | 3 (2.9) | Upgrade bought, level up |
| 9117297453 | Phasey Synth Power Up High Pitched Rise 2 (SFX) | ProSoundEffects | 3 (3.2) | Boost or 2x cash activated |
| 9114075665 | Diesel Truck Horn Air Horn Exterior 1 (SFX) | ProSoundEffects | 3 (2.7) | Race start or finish horn |
| 9113661285 | Cadillac Peel Out Tire Screech 2 (SFX) | ProSoundEffects | 3 (2.7) | Tyre screech on hard braking or launch |
| 9117060347 | Nasa Transmission Beep 1 (SFX) | ProSoundEffects | 1 (1.0) | Start-lights countdown beep (pitch up on "go") and lap beep |
| 9117703983 | Pneumatic Impact Wrench Drill On Off 1 (SFX) | ProSoundEffects | 1 (1.4) | Pit-stop wheel gun, car upgrade |
| 9114447104 | Fireworks Fast 2 (SFX) | ProSoundEffects | 5 (5.3) | Trophy or rebirth celebration |
| 9045698513 | Born To Be Great | APMOfficial | 12 (11) | Motor-racing rock sting for rebirth or win |
| 1836371100 | Super Racer | APMOfficial | 179 | Racing background music |
| 1842277723 | Speedway | APMOfficial | 129 (125) | Orchestral race or chase music |
| 1836459953 | Speed 1 | APMOfficial | 130 | Energetic driving music |
| 100001805913571 | Lofi Jazz Hip Hop Abstract Chill Beat | DistrokidOfficial | 212 | Lo-fi tycoon or menu music |
| 123173764707481 | Chill Lofi Hip Hop for Late Nights | DistrokidOfficial | 194 | Night-cycle music |

Other options found: Cash Register 1/3/5 (9113728625, 9113728764, 9113728195), Pass By 2/4/6–10, Skids 9119186275 (11 s), Ferrari-308-named horns (9114402206…; avoid the brand in-game names), and APM "Rallye Test" 9042431493 (267 s) and "Driving Forward" 1846593477 (63 s).

---

## 9. How we should use asset generation for an F1 tycoon

1. **Code-first world:**
   - Track, kerbs, barriers, grandstands, garages, buildings, sponsor boards, the laser door and plot shells stay as **procedural parts from `src/shared/Build`**. That gives deterministic per-team tinting from one palette table, good collisions and cheap streaming.
   - Use `generate_procedural_model` sparingly (50/day) to **harvest generator code** for complex structures like a grandstand truss or pit gantry. Port it into Rojo modules.
2. **AI meshes only for hero props:**
   - Good fits: trophies (500–1.5k tris), helmets, tyre stacks, fuel rigs, toolboxes, drop crates, the showroom or display car bodies (4–8k), and the flying-car game-pass body.
   - Use explicit `partNames` and a sized bounding box, and run `async` batches.
   - Use brand-free prompts. Stay below 20k tris everywhere.
3. **Liveries:**
   - Generate cars in white/neutral and segment them into primary, secondary and carbon panels.
   - Make sure each tintable panel has a SurfaceAppearance, then tint with `SurfaceAppearance.Color` at runtime (already verified, per DESIGN.md).
   - For premium or exclusive cars, use `generate_texture` (Quality) on duplicates and swap the SurfaceAppearance templates or TextureIDs.
4. **Materials:**
   - Use `generate_material` for asphalt tiers (dirt to tarmac to premium), carbon fibre, painted concrete, pit-lane epoxy, rubber, brushed metal and gravel.
   - Prompt with "grayscale" so team colour tints them.
   - Apply them by setting `Material` + `MaterialVariant` together from code.
5. **Collision:**
   - Set CollisionFidelity in Studio on every template: Box for props, Hull for showroom cars.
   - Keep the visual mesh non-colliding on driven cars, with physics on primitives.
   - Store templates in `ServerStorage.Assets`, or in `ReplicatedStorage.Assets` for client previews. Never put them under `Shared`.
6. **Persisting in the repo:**
   - After a generation batch, save the place to a local `.rbxl` and `rojo syncback` the `Assets` folders and MaterialService into `assets/*.rbxm`, so `rojo build` reproduces them.
   - Keep raw mesh and texture IDs in `Config/Assets.luau` as a fallback (`CreateMeshPartAsync`).
   - After the first generation, check with `inspect_instance` that MeshId is `rbxassetid://` and that the asset renders after a save and reopen.
7. **No runtime GenerationService:** it isn't persistent, needs Mesh/Image APIs enabled, has rate limits and needs a content-ratings disclosure, and it doesn't fit the curated tycoon. Revisit only for a "design your own car" novelty feature.
8. **Audio:** use the partner-library IDs from the table, set in `src/shared/Config/Sounds.luau`.
   - Engine: two AudioPlayers (low and high from Formula One Race Car 1/2) with LoopRegion, crossfaded by RPM.
   - Crowd bed volume scales with fan count.
   - Use partner-library tracks first. Community uploads like the ka-ching have takedown risk.
9. **Budget the quota:**
   - Procedural models: 50/day.
   - Assistant/MCP mesh generations have an undisclosed daily cap, so batch them.
   - Every generation creates inventory assets plus a package Model. Expect inventory clutter.

## Open design questions for the owner
- Music direction: racing rock/orchestral (APM) during driving and lo-fi in the facility, or one style throughout?
- Should premium or exclusive cars get AI-textured unique liveries (more assets), or should all cars use tinted shared liveries?
- Is a player-facing "generate your own trophy or car shell" feature wanted? It would be per-server only, rate-limited, and needs a content-ratings disclosure.
- Will the game be published under the user account or a group? This affects asset and audio permissions.

## Sources
- [GenerationService](https://create.roblox.com/docs/reference/engine/classes/GenerationService.md)
- [Model generation](https://create.roblox.com/docs/parts/model-generation.md)
- [Procedural models](https://create.roblox.com/docs/parts/procedural-models.md)
- [ProceduralModel](https://create.roblox.com/docs/reference/engine/classes/ProceduralModel.md)
- [Assistant guide](https://create.roblox.com/docs/assistant/guide.md)
- [Studio MCP](https://create.roblox.com/docs/studio/mcp.md)
- [Texture Generator](https://create.roblox.com/docs/studio/texture-generator.md)
- [Material Generator](https://create.roblox.com/docs/studio/material-generator.md)
- [Materials](https://create.roblox.com/docs/parts/materials.md)
- [SurfaceAppearance guide](https://create.roblox.com/docs/art/modeling/surface-appearance.md)
- [TriangleMeshPart](https://create.roblox.com/docs/reference/engine/classes/TriangleMeshPart.md)
- [Collisions](https://create.roblox.com/docs/workspace/collisions.md)
- [MeshPart](https://create.roblox.com/docs/reference/engine/classes/MeshPart.md)
- [AssetService](https://create.roblox.com/docs/reference/engine/classes/AssetService.md)
- [EditableMesh](https://create.roblox.com/docs/reference/engine/classes/EditableMesh.md)
- [Mesh specifications](https://create.roblox.com/docs/art/modeling/specifications.md)
- [Asset privacy](https://create.roblox.com/docs/projects/assets/privacy.md)
- [Audio assets](https://create.roblox.com/docs/audio/assets.md)
- [Creator Store](https://create.roblox.com/docs/production/creator-store.md)
- [Generative AI rules](https://create.roblox.com/docs/generative-AI.md)
- [DF Cube 3D beta](https://devforum.roblox.com/t/beta-cube-3d-generation-tools-and-apis-for-creators/3558947)
- [DF Cube update](https://devforum.roblox.com/t/beta-cube-3d-model-updates-better-quality-and-bounding-box-control/3828156)
- [DF 4D Generation](https://devforum.roblox.com/t/beta-4d-generation-unlock-new-types-of-gameplay/4331818)
- [DF Assistant/MCP mesh gen](https://devforum.roblox.com/t/assistant-updates-mesh-generation-new-mcp-server-tools-screenshot-tool-and-more/4527258)
- [DF Procedural Models beta](https://devforum.roblox.com/t/studio-beta-introducing-procedural-models-build-parametrized-3d-models-with-code-or-ai/4592056)
- [DF CreateDataModelContent](https://devforum.roblox.com/t/full-release-introducing-createdatamodelcontent-convert-editable-mesh-and-image-data-into-static-content/4541898)
- Audio durations: `https://apis.roblox.com/toolbox-service/v1/items/details?assetIds=…`

Relevant local files:
- /Users/jmulhall/Documents/paddock-tycoon/default.project.json
- /Users/jmulhall/Documents/paddock-tycoon/DESIGN.md
- /Users/jmulhall/Documents/paddock-tycoon/docs/research/visuals.md
- /Users/jmulhall/Documents/paddock-tycoon/docs/research/vehicles.md
