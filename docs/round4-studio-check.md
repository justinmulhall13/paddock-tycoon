## Round 4 Studio check (2026-11-16)

I checked commit 2b85db0 in Studio Play, synced from HEAD with World deleted in Edit. The place was never saved or published, no repo file was edited, and Studio is back in Edit with no review objects left. Every fix item checked works, though items 3 and 10 have caveats (see not_checked). Items 1 (spawn verge) and 2 (berms) were checked earlier in the session. The new findings:
1. On a straight run into the pit box, the bay arrow is drawn behind the top-centre PIT LANE panel. The YOUR BAY board is also (correctly) faded the whole way, so the driver sees neither from 75 down to 23 studs.
2. The first bike spawn can come with no wheel mounts.
3. A jump-start penalty was given to a car that never moved.
4. Lit night areas are brighter than noon, while unlit night is about 20% of day brightness, not the 40% the code comment says.
5. Hay-barrier colliders stand right past the berm foot.
6. Getting off a bike can drop the rider on top of a garage display.
There are also a few console warnings. Screenshots are in /private/tmp/claude-501/-Users-jmulhall--claude-spares-spare-vLq9Zl/3c941854-5ec0-49c0-8b7d-ae98caed6b02/scratchpad/r4shots/.

Working:
- Item 1, verge by the spawn (checked earlier in the session): SpawnMark sits at plot-local (-8, 0.1, -141), size 9x9. The verge profile is the same at x = -24, -16, -8, 0 and 8: Edge up to z -132, Verge strips 0.44, 0.28 and 0.12 at z -133, -134 and -135, grass from -136. The mat starts at -137, so the spawn is clear of the verge (shot 01).
- Item 2, berms (checked earlier in the session): the wheel gap never went above 0.09 stud, with up vector at least 0.994, over the hairpin berms. Runs at 19 to 31 studs/s: E straight across, N at a shallow angle, and lawn-back. At 30 studs/s chassis Y moved smoothly from 2.92 to 2.56. A grid scan of all 6 berm ends found a worst 0.5-stud step of 0.080, which equals the verge slope, so there are no end faces (shot 04).
- Item 3, GP pit call: admin wear 35 gave TRACTION 65%, PitCall true, and PitHud showed 'BOX BOX / Pit this lap for new tyres'.
- Item 3, YOUR BAY board: Enabled stays false while its screen box overlaps the top-centre PitHud column (board at viewport y 91 to 186 for the whole run-in). With the camera moved so the board is clear, it fades in: pill transparency 0.47 then 0.00 within about 0.15 s (shot 19).
- Item 3, bay arrow: it always faces the camera. Measured angle 0.4 to 11.4 degrees, which is within the 0.2 rad sway, so it is never edge-on (shot 19 shows the chevron face).
- Item 3, pit stop: PitState went Lane, then Service after 0.43 s (Hold true), then Out at 5.41 s with PitServed true. TyreWear went from 35.5 to 0 and TyreGrip from 0.73 to 1.
- Item 4, sent home at race end (checked earlier in the session): standing on foot in the garage at (20, 3.7, -245) through Results, at Idle I was teleported to (-688, 3.1, 539), which is plot-local (-8, -141).
- Item 5, bike re-entry (checked earlier in the session): the bike is anchored for 0.25 s, then released, with chassis y steady at 2.917, so no hop. The race toast reads 'Get back on your bike within 10 seconds or you retire from the race'.
- Item 5, re-entry next to a display: E next to a parked RustyBike beside a garage display put me back on the bike, and the display was not taken.
- Item 6, bikes and pits (checked earlier in the session): the race bike carries only PitLimit = 62.5, with no TyreWear, TyreGrip or PitCall, and PitHud is empty. AI bikes plan no stops. In code, RaceService syncTyres (line 654) returns early for bikes and playerPit (line 680) does nothing for them.
- Item 7, rack prompt: the anchor is at plot-local (34, 4.30, -191.94), 0.5 stud above the RackSign top (sign at (34, 3.2, -189), top 3.80). PromptShown fired from 8 spots on both sides at 3.5 to 10.0 studs, with clear rays from the head and the camera to the anchor (shot 26).
- Item 7, showcase loft caps: the zscan2 logic run on Showcase_AeroFormula (502 parts) found 0 coplanar pairs. The nose close-up looks clean (shot 27).
- Item 7, display stand-down (tier 4, RustyBike parked next to Parked_F4):
- - 0.77 stud from the bike and 2.38 from F4: F4 prompt Enabled false, only 'Ride' shown.
- - 1.69 from the bike and 1.41 from F4: F4 prompt still false.
- - 2.48 from the bike and 0.69 from F4 (display nearer by more than 1 stud): F4 prompt Enabled true.
- Item 8, pad labels under the side menu (menu box x 8 to 184, y 8 to 507):
- - RobuxPad_CashX2, RobuxPad_FlyingCar and Pad_t_startline overlapped the menu and had Enabled false.
- - Turning the camera 10 degrees cleared them and set Enabled true; hiding the TopBar re-enabled them all (shot 17).
- - Pad_shoes3 overlapped but stayed enabled only because it was 112 studs away, past its MaxDistance of 90, so it does not draw anyway.
- Item 9, circuit floodlights:
- - 63 lights (61 SurfaceLight, 2 PointLight), all enabled at night, Shadows off.
- - Start straight, lights on vs the same 63 disabled on the client (RGB): track (101,100,109) vs (7,9,16); stands (216,194,198) vs (53,44,65); pit side (86,104,97) vs (28,44,42) (shots 22 and 23).
- - 0 coplanar pairs in Floodlights (375 parts plus 27 touching parts), Grandstands (1316), PitBuilding (193) and Bridges (162).
- Item 9, Yard Lights at tier 0:
- - 209 parts and 14 PointLights, 0 coplanar pairs including the 8 parts they touch.
- - Dirt Track ground at night is (100,69,43) with the lights vs (14,13,15) without (earlier shots 09 and 10).
- Item 9, Yard Lights at tier 4: 3 poles with cross-arms and twin lamp heads, a 10-bulb string and 4 PointLights. The generator sits on its pallet at (92.6, -166) with rails, exhaust, fuel cap and cable to the pole. Visually clean with no flicker seen (shots 24 and 25).
- Item 10, kart camera rest view: the RentalKart chase camera sits 6.80 studs over the chassis, which is 7.76 studs above the ground, and 13.5 studs back. While driving, turning and braking it stayed 7.58 to 7.76 above the ground (shot 20).
- Item 10, right mouse: a right-button press switches MouseBehavior to LockCurrentPosition and release puts it back to Default, so the binding works.

Problems:
- [medium] On a straight approach to the box, the bay arrow is drawn behind the top-centre PitHud panel ('PIT LANE / Stop in your box'). The YOUR BAY board is correctly faded the whole time, so in the default GP-1 chase view the driver sees neither the arrow nor the board from 75 down to 23 studs. Only the chevron tip shows below the panel. Where: src/client/UI/PitHud.luau, arrow height constants ARROW_HEIGHT 11, ARROW_LOW 7.5, LOW_FAR 60, LOW_NEAR 12 (lines 46-51), and stepArrow (around 520-550). Likely cause: The arrow height was tuned so the chevron 'stays under the HUD'. With the GP-1 chase camera (DriveCamera: up 4 + length*0.2, pitch 13 degrees) it lands exactly in the screen band of the TRACTION and PIT LANE panels, which stack down to y 236. The arrow needs to sit lower over the box, or the board/arrow needs to avoid the column the way stepBoard does.
- [high] On the first plot spawn of the bike, DriveController could not find any wheel mounts. The bike sat sunk on its belly and could not be driven until I got off and back on. Where: src/client/Controllers/DriveController.luau: start() (around 646-657, warn at 657), buildMounts at 244, waits for only Chassis, Force and Torque (811-813). Likely cause: With StreamingEnabled the Wheels folder and Motor6Ds have not replicated when start() runs. Only Chassis, Force and Torque are waited for, and buildMounts never retries.
- [medium] A 5-second jump-start penalty was given in GP race 1 while the car never moved off its grid slot. Where: src/server/Services/RaceService.luau, raceTick jump-start check (around 1206-1224, JUMP_START_DISTANCE 2.5), gridPos captured around line 1323. Likely cause: gridPos is recorded before the freshly spawned car settles, or while the bike-to-car hand-off and anchoring is still moving it. The settle drop then counts as more than 2.5 studs of movement.
- [low] Lit night areas come out brighter than noon. Tier-0 Yard Lights make the Dirt Track and grass brighter at night than they are at midday. Where: src/server/Build/YardLights.luau (PointLight brightness 0.9-1.5, range 28-60) together with src/server/Services/DayNight.luau NIGHT_LOOK. Likely cause: The light brightness and range were tuned for a darker night or without NIGHT_LOOK's brightness 2 and exposure 0.5 boosting everything.
- [low] The unlit night is darker than the design comment says: about 18-23% of daytime on screen, not about 40%. Unlit asphalt is near black. The moon also renders very large. Where: src/server/Services/DayNight.luau, NIGHT_LOOK (ambient (72,80,108), outdoor (96,108,146), brightness 2, exposure 0.5) and its '~40% / 28%' comment; Sky MoonAngularSize 18. Likely cause: Values were tuned under a different quality level or lighting technology. Quality is Automatic here, and the progressive light-grid update takes 25 s or more to settle.
- [low] Hay-barrier colliders stand about 1.5 studs past the new, wider berm foot. A bike that runs wide over a hairpin berm hits them at full speed. Where: Plot_1.Layers.Barriers.Colliders.Collider (CarBarrier group, about 1.6x4x18.4) near plot-local (104.4, -127.6) and (91.7, -139); built by src/server/Build/TrackLayers.luau and the barriers layer. Likely cause: The barrier offsets were not moved out when the BERM profile was widened to 9.73 studs.
- [low] Getting off a bike parked beside a garage display drops the rider on top of the display car. Where: src/server/Services/VehicleService.luau exitRemote (1463-1505): side = chassis + left*(Size.X/2 + 3) + 2.5 up, with no obstacle check. Likely cause: The exit spot is a fixed offset to the left with no clearance check against displays, walls or other parts.
- [low] The Grand Prix ends at once when the only human retires. Where: src/server/Services/RaceService.luau, race finish and retire handling. Likely cause: The race finishes when no human entrants are left. This may be intended, but AI standings are cut short.
- [low] Admin 'wear' accepts a bike and sets its traction. Where: src/server/Services/RaceService.luau devWear (1917-1932), shown in flags.tyre (around 1121). Likely cause: devWear has no car.bike check.
- [low] Console warnings at startup: three 'Infinite yield possible' warnings, plus an unrelated asset-type warning. Where: Infinite-yield callers:
- VehicleFX line 1502
- DriveController line 846 (watchPrompts)
- GarageGate line 140. Likely cause: The server creates workspace.Vehicles after a client controller reaches WaitForChild, and the server takes more than 5 s to start.
- [low] The place still uses legacy chat, although the commit says it moves to the new TextChatService chat. Where: Place setting TextChatService.ChatVersion (build/PaddockTycoon.rbxlx). Likely cause: MCP cannot set this property. CLAUDE.md says it has to be set by hand in Properties.

Not checked:
- Kart free look after a real right-mouse drag. user_mouse_input sends zero Delta while MouseBehavior is LockCurrentPosition, so the view never left rest. Only the rest and driving height (7.76 studs above the ground) and the right-button binding were checked, not the ease-back after a drag.
- Driving a real pit entry from the track. Keyboard driving through MCP overshot the box by about 20 studs because of tool latency, so the car was teleported onto the pit lane and into the box. The server-side stop sequence then ran on its own.
- Default ProximityPrompt UI in screenshots. It never appears in MCP screen captures. The rack prompt was judged from its anchor position, the PromptShown events and line-of-sight rays.
- Tier-4 Yard Lights z-fighting. The scan ran at tier 0 only; tier 4 was checked visually.
- Lofts on other bodies. The z-fight scan covered only the tier-0 showcase (Aero-Formula), not the GP cars parked as displays at tier 4.
- zscan2 through the Edit/HTTP route. Its logic was pasted into the Client context instead, since the MCP Server context has no HTTP permission.
- Phone and touch layouts: the pad-label and side-menu overlap, the YOUR BAY board toLocal safe-area path, and right-stick free look were not checked.
- Two-player behaviour (another player's displays and prompts, a race with two humans) was not checked.
