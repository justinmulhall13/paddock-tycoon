# Roblox Tycoon Design: Research Report for an F1-Themed Tycoon/Simulator

Compiled 2026-11-14. About confidence: everything marked **[LIVE API]** came straight from Roblox's public endpoints today. That covers game info, every for-sale game pass and every developer product of 24 reference games, so those prices and server sizes are current and authoritative. Fan guides and DevForum posts are lower confidence, and where they disagree I say so.

- Live API endpoints used: `https://games.roblox.com/v1/games?universeIds=…`, `https://apis.roblox.com/game-passes/v1/universes/{universeId}/game-passes?passView=Full&pageSize=100`, `https://apis.roblox.com/developer-products/v2/universes/{universeId}/developerproducts?limit=100`.
- Raw JSON is saved in `/private/tmp/claude-501/-Users-jmulhall--claude-spares-spare-vLq9Zl/3c941854-5ec0-49c0-8b7d-ae98caed6b02/scratchpad/gp/`.

---

## 0. Reference set (live, 2026-11-14) [LIVE API]

| Game | CCU now | Visits | Max players/server (≈ plots) | Like % | Passes for sale |
|---|---|---|---|---|---|
| Steal a Brainrot | 90,591 | 74.5B | 8 | 85.1 | 3 |
| Steal An Egg (released 2026-07) | 995,367 | 11.2B | 7 | 91.3 | 2 |
| Grow a Garden | 18,803 | 36.0B | 4 | 89.9 | 0 |
| War Tycoon | 13,417 | 1.14B | 18 | 91.2 | 20 |
| Military Army Tycoon (released 2026-08) | 9,042 | 48.5M | 6 | 97.5 | 0 (all dev products) |
| Elemental Powers Tycoon | 8,029 | 1.32B | 12 | 88.8 | 11 |
| Car Dealership Tycoon | 4,817 | 2.54B | 15 | 92.9 | 3 (10 more off-sale) |
| Theme Park Tycoon 2 | 4,472 | 1.63B | 6 | 89.0 | 5 |
| Lumber Tycoon 2 | 3,124 | 1.34B | 6 | 87.7 | 3 |
| Military Tycoon | 2,421 | 1.02B | 12 | 91.4 | 19 |
| Restaurant Tycoon 2 | 1,939 | 1.65B | 9 | 93.1 | 11 |
| Formula Apex Racing (F1-style racing) | 1,569 | 172M | 5 | 87.7 | 5 |
| Retail Tycoon 2 | 1,216 | 341M | 6 | 88.4 | 6 |
| Dealership Tycoon (Cars) | 704 | 188M | 14 | 95.5 | 9 |
| Race Clicker | 470 | 981M | 25 | 96.1 | 19 |
| Car Factory Tycoon | 49 | 88.9M | 6 | 95.2 | 6 |
| Build a Racetrack (closest concept, launched 2025-11) | 29 | 2.4M | 6 | 92.6 | 8 |
| NASCAR Tycoon (official licence, Dubit) | 0 | 8.2M | 6 | 89.4 | 5 |

Sources: game pages such as https://www.roblox.com/games/109983668079237, https://www.roblox.com/games/102515807161964 (Build a Racetrack) and https://www.roblox.com/games/12734143030 (NASCAR Tycoon), all checked through the endpoints above.

What the table shows:
- **Server size:** Plot-based tycoons cluster at **6–8 players per server**, with a median of 6. Bigger servers (12–18) are mostly PvP military tycoons.
- **Monetization has shifted:** The 2025–26 megahits (Steal a Brainrot, Steal An Egg, Grow a Garden) sell only **0–3 game passes**. They make their money from many consumable developer products: luck boosts, lucky blocks, spins, server-wide boosts and eggs. Classic tycoons still sell 10–20 passes.
- **The racing niche is open:** No successful F1 *tycoon* exists. Build a Racetrack (29 CCU) is an idle track-builder where AI cars drive. NASCAR Tycoon, despite the licence, is at 0 CCU. Formula Apex Racing (1.5k CCU) is a pure racing sim that uses **fictional team names** for its cars, such as Theron, Ascolt, Montane, Karl-Ringer, Bolting Bisons and Saetta GP [LIVE API dev product list]. Its names sit close to real teams. Ours should be clearly original.

---

## 1. Plot claiming, owner doors, plots per server

### Claiming flow (observed patterns)
- **Classic walk-in claim:** The plot entrance has a "Touch to claim" pad or door. The first player to touch it becomes owner, and only the owner is paid (https://how-to-make-a-tycoon-in-roblox-studio.pages.dev/, https://coddy.tech/learn/courses/roblox_game_factory_tycoon/claim_the_factory).
- **Modern auto-assign:** The plot is assigned on join and the player is teleported to it. Steal a Brainrot has 8 bases per server, one per player (https://allthings.how/steal-a-brainrot-roblox-efficient-stealing-events-and-rebirths). Templates also support both modes (https://www.creation.dev/templates/tycoon-template).
- **Reset on leave, rebuild on rejoin:** When the owner leaves, the plot regenerates. Saved progress is rebuilt when the plot is claimed again (https://www.creation.dev/templates/tycoon-template, https://coddy.tech/learn/courses/roblox_game_factory_tycoon/rebuild_on_claim). Always autosave. A DevForum framework thread names autosave as non-negotiable because players invest hours (https://devforum.roblox.com/t/tycoon-frameworksystem/426073).
- **VIP-only plots:** Elemental Powers Tycoon's VIP pass (299 R$) includes "Be able to play locked tycoons" [LIVE API].

### Owner door mechanics
- **Kill door (classic):** The door kills anyone who is not the owner. The owner's UserId is stored on the door (https://devforum.roblox.com/t/how-to-make-a-admin-bypass-for-this-door/862369).
- **Kill or teleport, with a friends check:** VIP-door logic either kills or teleports a player who fails the check, and a reply suggests adding a friends check (https://devforum.roblox.com/t/why-is-it-so-hard-to-make-a-vip-door/627348).
- **Owner-only buttons:** Every button must check `player.UserId == plot.OwnerId` on the server. Without that check, anyone can buy on your base (https://devforum.roblox.com/t/how-to-make-plot-owner-buy-and-only-do-things-on-their-own-plot/2009662). Removing intruders from a plot is covered in https://devforum.roblox.com/t/how-to-kick-players-out-of-a-player-owned-plot/1946061.
- **Timed lock (modern):** Steal a Brainrot locks the base for **30 s on join**. After that the owner can re-lock for **60 s**, and each rebirth adds **+10 s** (https://allthings.how/steal-a-brainrot-roblox-efficient-stealing-events-and-rebirths, https://beebom.com/steal-a-brainrot-rebirth-guide-levels-and-rewards/amp/). In a PVE game, a lock exists for privacy, not defence.
- **Permission whitelists:** Lumber Tycoon 2 lets owners whitelist trusted players (https://lumber-tycoon-2.pages.dev/). Its menu has player and global permissions (https://allthings.how/roblox-lumber-tycoon-2-how-to-play-from-first-axe-to-first-sawmill/).

### Buttons (pads) vs GUI shop, and dependency chains
- **Classic kits:** Each pad has a Price, the object it builds and a Dependency, which is the pad that must be bought first. Buying a pad hides it and reveals its dependents. Guard against double purchase, because some kits fired the purchase on every touch (https://devforum.roblox.com/t/tycoon-animations/833635).
- **Hybrid layouts:** Car Dealership Tycoon, Restaurant Tycoon 2 and Retail Tycoon 2 use a GUI build or shop mode for placement and cosmetics. Classic tycoons keep physical pads for the main build path. Players criticise pure pads-plus-droppers as boring and ask for non-linear progression and customisation (https://devforum.roblox.com/t/what-do-you-want-to-see-in-a-tycoon/1048161).

---

## 2. Income loops

### Active vs passive
- **Classic loop:** dropper → conveyor → upgrader → collector, with each upgrade making the loop faster (https://rowatcher.com/news/tycoon-games-the-genre-that-built-roblox-and-still-hasn-t-peaked).
- **Driving and racing as active income:** Car Dealership Tycoon pays for driving around the map and for winning races, plus "a driving money boost every ten minutes" (https://destructoid.com/?p=423332). Dealership Tycoon pays for driving, racing and cars on display platforms [LIVE API game description].
- **Clicker loop:** Race Clicker has a short phase where clicks build acceleration, then an auto-run race, and wins scale with distance. Each rebirth gives +10% wins and acceleration and resets wins. 60 rebirths give +900% acceleration and +2400% wins (https://itemlevel.net/race-clicker-ultimate-hatching-guide-wins-grinding-guide/).
- **Active vs idle:** Active tycoons need presence, which sets them apart from idle games. One design guide advises committing to idle or active rather than half-doing both (https://rowatcher.com/news/tycoon-games-the-genre-that-built-roblox-and-still-hasn-t-peaked).
- **Side activities while saving:** Suggestions include obby islands that pay cash, hidden codes, chests and badges (https://devforum.roblox.com/t/what-should-every-tycoon-have-to-keep-players-hooked-to-the-game/1614527). Oil Warfare Tycoon adds periodic money supply drops (https://devforum.roblox.com/t/tycoon-pricing-calculations/1728117).

### Offline earnings
- **Standard implementation:** Save `os.time()` on leave and compute elapsed time on join. Then pay income per second × elapsed time, clamped (example cap **24 h**) and often reduced by a divisor such as ÷5 (https://devforum.roblox.com/t/how-do-steal-a-games-calculate-offline-cash/3854950).
- **Typical caps:** Other games cap offline earnings at around **3 h** (https://www.creation.dev/learn/roblox-passive-income-guide). Build a Racetrack advertises offline earnings as a headline feature [LIVE API description].

### How multipliers stack (observed)
- **Additive per rebirth:** +1× per rebirth in Steal a Brainrot (x1 to x19 over 19 rebirths), and +0.5 per rebirth in a common tutorial model (https://coddy.tech/learn/courses/roblox_game_factory_tycoon/rebirth_bonus).
- **Multiplicative per item:** Military Tycoon oil containers give x1.25 each, stacking. Each captured territory gives +10% permanently (https://allthings.how/military-tycoon-how-to-rebirth-fast-and-progress-in-roblox/).
- **Flat social bonuses:** Group membership +10% (Build a Racetrack, Dealership Tycoon) and Premium +20% (Dealership Tycoon) [LIVE API descriptions].
- **VIP bonuses:** Car Dealership VIP gives +25% walk speed. Dealership Tycoon VIP gives +25% cash. Driving Empire VIP gives +50% cash while driving. Drive World VIP gives +20% cash while driving plus $500k once [LIVE API].
- **2x pass:** Almost always a flat ×2 that multiplies everything else.

---

## 3. Economy curve

### Hard numbers from developers
- **Classic dropper tycoon:** At max upgrades it earned about 55 cash every 1.5–3 s. Most items cost under 100,000 and the average was 5,000–10,000. Average playtime was ~15 min ("not great"), with a goal of 15–20 min of buying (https://devforum.roblox.com/t/tips-for-good-pricing-and-earnings-for-tycoon-games/2076918).
- **Second-floor benchmark:** By the second floor a player should earn about 10/s, and droppers should cost 5k–8k. Price slightly below popular tycoons (https://devforum.roblox.com/t/tycoon-pricing-calculations/1728117).
- **Cost vs reward growth:** Idle-game balancing commonly grows costs exponentially and rewards more slowly. One shipped game used about 1.1× per level for both. Stepped milestones are easier to balance than pure exponential (https://gamedeveloper.com/design/balancing-tips-how-we-managed-math-on-idle-idol, https://dev.to/hiroshi_takamura_c851fe71/game-economy-balancing-how-to-tune-rewards-costs-and-progression-2ale).
- **Rebirth cost models:** Exponential rebirth price `1e6 * 3^n` (https://cloud-script.github.io/Roll-a/rebirth-config.html) and arithmetic-series pricing (https://devforum.roblox.com/t/unlimited-rebirths-formula/1848726).

### Steal a Brainrot rebirth ladder (the most-played tycoon of 2025–26)
Source: https://beebom.com/steal-a-brainrot-rebirth-guide-levels-and-rewards/amp/. Fan-compiled; other guides give different early values.

| Rebirth | 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 | 10 | 12 | 15 |
|---|---|---|---|---|---|---|---|---|---|---|---|
| Cash required | 500K | 1.5M | 12.5M | 35M | 100M | 350M | 1B | 5B | 125B | 3.5T | 100T |
| Multiplier | x1 | x2 | x3 | x4 | x5 | x6 | x7 | x8 | x10 | x12 | x15 |

- **Cost growth:** About **×4.2 per rebirth on average** from R1 to R12, with individual steps between ×2.5 and ×10.
- **Multiplier growth:** Linear, **+1 per rebirth**.
- **Other rewards per rebirth:** A starting-cash grant that grows ($5K to $25T), +10 s lock time, +1 slot, and new gear.
- **New floors:** **Rebirth 2 unlocks the second floor and Rebirth 10 the third.** This is a direct precedent for our "additional floors" tied to rebirth.
- **Requirements:** Cash plus specific collected items.

### Other rebirth designs
- **War Tycoon:** Finish the base, then pay 500,000. Money and base reset. Each rebirth unlocks vehicles, weapons and titles, and perks keep coming until rebirth 69 (https://www.sportskeeda.com/roblox-news/war-tycoon-rebirth-guide). Its live description says the B-21 Raider "Unlocks at Rebirth 7" [LIVE API].
- **Military Tycoon:** R1 costs $250K and R2 $500K. Money and upgrades reset, Robux items are kept, and each rebirth unlocks a new squad (https://allthings.how/military-tycoon-how-to-rebirth-fast-and-progress-in-roblox/).
- **Player opinions are split:** Some say "NO REBIRTHS, just more content" (https://devforum.roblox.com/t/what-do-you-want-to-see-in-a-tycoon/1048161). Others say prestige turns a finite tree into a repeatable cycle and works as a status marker (rowatcher).
- **Rebirth sells:** NASCAR Tycoon's only dev product is INSTANT REBIRTH (499 R$). Build a Racetrack sells Skip Rebirth (199 R$) [LIVE API].

---

## 4. Random drops, events and collectibles

| Game | Mechanic | Cadence or price |
|---|---|---|
| Steal a Brainrot | Rarity-tiered spawns on the shared conveyor | Legendary ~every 5 min, Mythic ~every 15 min, "God" tier at milestones and not in private servers (allthings.how, linked above) |
| Grow a Garden 2 | Random weather events with multipliers and mutations | 10+ types, each lasting 2–5 min. Rain is cited as "every 20 min" in GaG1. Fan sources conflict (https://progameguides.com/roblox/grow-a-garden-2-weather-events-effects-durations/, https://beebom.com/grow-a-garden-weather-events/amp) |
| Unnamed tycoon | Drop crates | Every 3 min, with a random chance of cash, weapon or GODLY crate (search summary via https://www.droidgamers.com/guides/tycoon-rng-meteors-guide/) |
| Tycoon RNG | Meteor cutscene drops whose colour sets the rarity tier | Random (same source) |
| Car Dealership Tycoon | Driving money boost | Every 10 min (destructoid) |
| Car Factory Tycoon | "Collect loot drops" listed as a core feature | [LIVE API description] |
| Elemental Powers Tycoon | Server-wide drop events **sold as dev products**: Crate Rain **99 R$**, Meteor Shower **149 R$** | [LIVE API] |
| Jailbreak | **Spawn Airdrop 99 R$** dev product | [LIVE API] |
| Build a Racetrack / Grow a Garden | Restocking shop: track pieces rotate every 5 min; Restock Shop dev product 25 R$ | [LIVE API] |

Other event patterns:
- **Scheduled live events drive concurrency:** The Grow a Garden vs Steal a Brainrot "Admin Abuse War" on Saturday 2025-08-23 at 3 PM EST pushed Roblox to about **47.3M CCU**, and GaG alone to about 22–23M (https://www.tubefilter.com/2025/08/25/roblox-grow-garden-steal-brainrot-admin-war-record/amp/).
- **Events tied to updates:** GaG updates drop at a fixed time (10 AM EST), with the event about 30 min before.
- **Events are essential:** "No events, no game" (https://appquantum.com/news/october-2025/once-again-on-how-to-make-tycoons-in-2025-with-links-and-examples.html).
- **Anti-camping:** I found no published standard. Industry practice (my synthesis, not sourced):
  - spawn at weighted random points with a minimum distance from players
  - despawn after a short time
  - give each player their own drops
  - scale value to current income, not a fixed amount
  - give no drops to AFK players
  - validate pickups on the server

---

## 5. Retention systems

- **Daily rewards:**
  - One DevForum example uses a 7-day streak of 100 / 250 / 500 / 1,000 / 1,750 / 3,000 / 7,500 cash on a 24 h cooldown, wrapping after day 7 (https://devforum.roblox.com/t/daily-reward-system-for-tycoon/1376855).
  - Car Dealership Tycoon sells **"Daily Rewards: Skip Regular Day" for 49 R$** [LIVE API], so streak recovery can be monetised.
  - Caveat: login rewards are "scaffolding". Retention commonly falls in the **day 14–21** window unless social or mastery loops start before day 7. Rewards that unlock abilities beat flat coins (https://rowatcher.com/news/why-roblox-reward-schedules-break-after-day-14). Many tycoons fall apart by day 7 (appquantum).
- **Playtime gifts:** Gifts come every few minutes at first, then the gap grows to 5, 10 and eventually ~60 min, with the best rewards at 45 and 60 min (Pet Sim 99, fan source: https://pet-simulator-99-auto-claim-free-gifts-script.pages.dev). The timer works as a "sunk cost" hook (https://robloxplaytimerewardsscript.pages.dev). Playtime must persist between sessions.
- **Group and Premium rewards:** "Join the group for 10% extra cash" (Build a Racetrack). +10% for group members and +20% for Premium (Dealership Tycoon). A free starter boost for joining the group (Military Army Tycoon). Some codes require liking the game and joining the group (Military Tycoon "JOINED" code) [LIVE API descriptions, allthings.how].
- **Codes:** Codes are almost universally unlocked at like milestones: "NEW CODE AT 4,000 LIKES" (Build a Racetrack), "New Code at 1.1M Likes" (War Tycoon), "150KLIKES" (Car Factory Tycoon) [LIVE API descriptions].
- **Season pass:** The official guidance is a free track plus a premium track, where premium is a superset. Preview rewards, show time remaining and space rewards to session length (https://create.roblox.com/docs/production/game-design/monetization-foundations). Car Dealership Tycoon runs seasons, and Race Clicker sells "10 Season Pass Spins".
- **Onboarding (official):**
  - teach the core loop
  - keep early thresholds low
  - give starter currency
  - show short-, mid- and long-term goals in the world
  - **end onboarding with a designed moment of joy**
  - track Day 1 retention with funnel events
  
  Source: https://create.roblox.com/docs/production/game-design/onboarding. Community benchmarks are core onboarding in 60–90 s and D1 retention of 20–30% as good (https://rowatcher.com/news/your-first-90-seconds-are-destroying-roblox-retention).
- **Payout incentive:** Creator Rewards replaced engagement-based payouts on 2025-07-24. The game earns **5 R$ per Active Spender per day if they spend ≥10 min in it**, counted only for the first 3 games they visit that day. It also earns 35% of new users' spend in their first 2 months (https://devforum.roblox.com/t/introducing-creator-rewards-earn-more-by-growing-the-community/3777628, https://roblox.fandom.com/wiki/Creator_Rewards). **Design sessions to cross 10 minutes easily.**
- **Social:** Ambient comparison between neighbouring plots helps retention without PvP (rowatcher). Leaderboards and friend-visible progress should arrive by day 3 (rowatcher, day-14 article).

---

## 6. Monetization: real price points [LIVE API]

### Game-pass archetypes across the reference games

| Archetype | Observed prices (R$) | Median |
|---|---|---|
| **2x Money / Cash** | Build a Racetrack 199 · Race Clicker x2 Wins 250 · Steal a Brainrot 299 · War Tycoon 299 · Steal An Egg 299 · NASCAR 299 (x3 for 399) · Military Army 345 (dev product) · Elemental 349 · Car Factory 499 · Dealership 650 | **~299** |
| **VIP** (cash bonus, tag, exclusive car) | Elemental 299 · NASCAR 299 · Build a Racetrack 299 · Race Clicker 300 · Steal a Brainrot 375 · Drive World 399 · Dealership 450 · CDT 500 · Driving Empire 500 · Jailbreak 750 · Car Factory 999 | **~375–450** |
| **Auto Collect / automation** | Elemental 149 · War Tycoon 149 · NASCAR 199 · RT2 200 · Military Tycoon 249 · Race Clicker Auto Clicker 399 | **~199** |
| **Premium vehicle** | Speedy Humvee 49 · Formula Apex car eras 150–700 · Dealership car packs 200–800 · Drive World packs 599–1,699 · Military Tycoon Tank 749 / Apache 1,249 / A-10 1,499 · War Tycoon Mi-28 799 / AbramsX 1,499 / F-35 bundle 1,999 | flagship aircraft and vehicles **~999–1,999** |
| **Plot / space expansion** | Build a Racetrack Bigger Plot 199 · TPT2 24 extra plots 374 · Retail More Land 399 · RT2 Second Floor 1,600 and MEGA Plot 3,200 (dev products) | — |
| **Cosmetic colours / paint** | RT2 Paint Vehicles 60 · CDT Special Colors 80 · TPT2 Extra colors 90 · Drive World Underglow 169 · Retail Custom Palettes 299 | ~80–150 |
| **Radio / music** | Driving Empire 15 · Dealership 20 · Retail 149 · Jailbreak 200 | ~20–150 |
| **Walk speed** | Build a Racetrack 29 · NASCAR 89 | ~29–89 |
| **Starter pack** | Build a Racetrack 99 · Drive World 99 (car + $150k) · RT2 175 discounted / 250 | ~99–250 |
| **Pass bundle** | Race Clicker 399 · Build a Racetrack 799 | — |

### Developer-product patterns
- **Timed 2x boosts:**
  - War Tycoon: 10 min 29, 30 min 79, 1 h 129, 2 h 199
  - Restaurant Tycoon 2: 2x for 10 min 80, 30 min 150, 2 h 400, 8 h 800 (1.5x tiers at about half price)
  - Car Dealership Tycoon: 2x for 15 min 29
  - Dealership Tycoon: 5 min 30, 15 min 80, 30 min 150
  - Longer durations get a volume discount of roughly 40–80% per minute.
- **Cash packs with bulk bonus:**
  - Restaurant Tycoon 2: 75 R$ → 250 up to 1,500 R$ → 10,000, which is **2× value per Robux at the top**
  - Theme Park Tycoon 2: 8 R$ → $5,000 up to 1,500 R$ → $1.75M (+87%)
  - Retail Tycoon 2: +50%
  - Car Factory Tycoon: +55%
  - Steal a Brainrot cash packs: 59 / 379 / 659 / 1,249 / 2,499
- **Income-scaled packs (best for tycoons):** Build a Racetrack sells **"10 Minutes of Cash" for 29 R$** and **"1 Hour of Cash" for 149 R$**, plus "Catch Up" for 15 R$. These stay useful at every stage of the game.
- **Server-wide (social) boosts:**
  - Build a Racetrack: 2x Server Cash Boost 119
  - Steal a Brainrot: 2x / 4x / 8x Server Luck at 249 / 999 / 2,999
  - Elemental Powers: Crate Rain 99, Meteor Shower 149
  
  These make one buyer the hero of the server, which suits a PVE game.
- **Gifting:** Elemental Powers sells a "Gift:" dev product for every pass at the same price. Car Dealership Tycoon sells gift versions of its boosts.
- **Rewarded video:** Launched in 2025. Early expectation was up to 3% of earnings, with a long-term goal of +5–10% revenue. Only users 13+ see ads, and the creator controls frequency (https://devforum.roblox.com/t/more-creators-can-now-use-rewarded-video-ads/3838678, https://devforum.roblox.com/t/ads-for-creators-rdc-recap-and-what%E2%80%99s-next/3929106). Jailbreak already has an "Ad Reward (2x Cash)" product [LIVE API].
- **Subscriptions:** Tiers are $2.99 / $4.99 / $7.99 / $14.99 per month. Monthly value should match a one-time purchase, and subscribers can claim already-earned season rewards (https://create.roblox.com/docs/production/game-design/subscription-design).
- **Price optimization and regional pricing:**
  - Requires about **60,000 transactions in 30 days**. Tests take about 3 weeks and re-run at least every 90 days.
  - **Prices must be read dynamically through MarketplaceService, not hard-coded in the UI.**
  - Source: https://create.roblox.com/docs/production/monetization/price-optimization
- **Paid random items (crates, spins):** Exact odds must be shown, boost effects explained, and live odds updated. Use `PolicyService` (`ArePaidRandomItemsRestricted`) to block ineligible users (https://create.roblox.com/docs/production/monetization/paid-random-items).

### Fair vs pay-to-win (what players and developers say)
- **Rules of thumb (DevForum monetization guide):**
  - never paywall progression
  - sell boosters and currency as dev products, not passes
  - avoid donation passes
  - start with a cheap first purchase (100 R$, then 300)
  - tie offers to milestones
  - use uneven currency tiers
  - put a "best seller" tag on a slightly discounted bundle
  - don't pitch purchases the moment a player joins
  
  Price bands: entry 50–400 R$, gameplay 400–6,000, whale 6,000+. About 75% of revenue comes from 1–5% of players. Source: https://devforum.roblox.com/t/roblox-game-monetization-guide/1235207.
- **Bad examples:** Elemental Powers sells **"Infinite Money" for 1,349 R$** (999M cash every join, "complete a tycoon a hundred times over") [LIVE API]. That trivialises the game. Steal a Brainrot sells Admin Commands for 7,999 R$.
- **The complaint pattern:** Copy-paste dropper loops, repetitive grind and paid multipliers that make free progression feel pointless (https://devforum.roblox.com/t/simulator-or-tycoon/588855, https://devforum.roblox.com/t/is-making-a-tycoon-worth-it/456568).
- **The official line:** Non-payers must still earn rewards, and descriptions must be accurate (monetization-foundations doc).

---

## 7. Polish ("juice") vs cheap feel

- **Build-in animation (standard):** Store each part's final CFrame and transparency, drop it about 8 studs, set it invisible, then tween it back part by part and wait on the last tween (https://coddy.tech/learn/courses/roblox_game_factory_tycoon/build_animation, https://devforum.roblox.com/t/how-to-tween-parts-in-a-model-for-a-tycoon-game/1393412).
- **Run tweens on the client:** Server-side tweens caused visible lag (https://devforum.roblox.com/t/tycoon-animations/833635?page=2).
- **Visible confirmation of passes:** Elemental Powers' x2 pass turns dropper output golden [LIVE API description]. That is cheap and effective.
- **Performance:** Droppers and physics parts are the usual bottleneck, so cap active parts per plot (https://devforum.roblox.com/t/are-there-any-problems-while-making-a-tycoon/2913765).
- **What players praise:** Satisfying button sounds, clean animations, bold UI and believable physics (https://appquantum.com/news/october-2025/once-again-on-how-to-make-tycoons-in-2025-with-links-and-examples.html, https://rowatcher.com/news/tycoon-games-the-genre-that-built-roblox-and-still-hasn-t-peaked).
- **Why tycoons feel cheap:**
  - Toolbox kits with a generic look
  - pads-plus-droppers with no hook
  - linear single-path progression
  - no customisation
  - instant pop-in of purchases
  - silent purchases
  - weak sense of the next goal
  - long dead time between purchases
  - pay walls

---

## 8. Recommendations for our game

### 8.1 Plots, claiming and owner door
- **Server size:** **6 plots per server** (max 6 players), the median of every racing and car tycoon checked. Lay the plots out as a ring around a central **Paddock hub** with the shop, leaderboards, daily and playtime gift stands, codes terminal, drop zone and Robux showroom. Six full racetracks need a lot of space, so use StreamingEnabled and a low per-plot part budget.
- **Six fictional teams:** Each plot is permanently themed as one team, with livery colours, logo, garage signage and team radio voice. Keep names far from real teams (no "Ferrucha"-style near-misses).
- **Claim flow (hybrid):**
  1. On spawn, a 10–15 s "Choose your team" camera fly-over shows the free plots, and the player taps one.
  2. With no choice made, auto-assign the nearest free plot and teleport the player to its gate.
  3. The gate doubles as a classic "Touch to claim" pad if the player walks up instead.
  4. Rebuild saved progress on claim, with a fast staggered build cinematic of about 3 s. Regenerate the plot when the owner leaves.
- **Owner door (PVE-friendly):**
  - Use a laser gate across the paddock entrance in team colours.
  - Non-whitelisted players are **pushed back with a bounce and a toast** rather than killed. This keeps a kid-friendly PVE tone while keeping the classic feel.
  - Owner toggle: **Only Me / Friends / Everyone**, plus per-player whitelist and kick.
  - Visitors who are let in can walk around and watch but cannot press buttons. Every purchase checks the owner on the server.
  - Optional: a 30 s "privacy" grace on join, as in Steal a Brainrot, is unnecessary in PVE. Default to Friends.
- **Cars only on your own track:** The server spawns cars only inside the owner's plot volume. Leaving the plot boundary despawns the car or rubber-bands it back. The car seat accepts only the owner and whitelisted friends.
- **Flying car airspace:** Restrict the flying car to the player's plot airspace, using an invisible ceiling and walls. **Confirm with the user** whether flight may extend over the hub.

### 8.2 Purchase layout and dependency tree
- **Physical pads for the build path:** Use pads for track, facility and floors, where the tycoon feeling matters. Use an in-world **Team HQ tablet GUI** for cars, car upgrades, liveries and Robux items.
- **Parallel branches, not one line:**

  | Branch | Steps |
  |---|---|
  | Track | dirt oval → asphalt → kerbs → run-off/barriers → pit lane → grandstand A/B → floodlights → layout extensions (chicane, hairpin, back straight) → night lighting → DRS zone |
  | Garage and facility | shed → workshop → garage bay 2 → floor 2 (offices) → trophy room → floor 3 (sim room) → hospitality → rooftop lights |
  | Cars | each tier needs its garage tier and its track tier |
  | Prestige decor | trophies, banners, statues, fountains |

- **Limit the choices on screen:** Show only the **next 2–3 pads per branch**. Show locked high tiers as **ghost holograms** with a price so the long-term goal is always visible, as the official onboarding guidance recommends.

### 8.3 Income loop (active laps first, passive grows)
- **On foot:**
  - The tiny starter loop is about 120–150 studs.
  - At walk speed 16 a lap takes about 8–10 s and pays **$3–5 per lap**.
  - **The first pad ($10–25) must be affordable after 2–3 laps.**
  - Sector checkpoints must be crossed in order, with a server-side minimum lap time per vehicle class.
- **Vehicle tiers** (each needs its garage and track prerequisites):

  | Tier | Lap value multiplier |
  |---|---|
  | Go-kart | ×3 |
  | Junior formula | ×3 |
  | F3-style | ×3 |
  | F2-style | ×3 |
  | F1-style | ×3–4 |

  Each tier is a planned "joy moment": an unveil cinematic, garage door roll-up and engine start.
- **Passive income:** Grandstand ticket sales, sponsors on facility walls, merch stand, hospitality, and an AI reserve driver doing laps at about 30–50% of the player's rate. Target the passive share to grow from about 10% early to about 40% late.
- **Offline earnings:** Pay **25% of passive income/s**, **capped at 8 h**, shown on return as an "Overnight Team Report" card. Optionally offer a ×2 claim through a rewarded video for users 13+.
- **Multiplier stack** (show the full breakdown in the UI):

  ```
  lapValue = base(trackTier, lapLength) × carTier × (1 + 0.5·rebirths)
             × (2 if 2x pass) × (1.2 if VIP) × (1.1 if group) × activeBoosts
  ```

### 8.4 Economy curve (hits 3–5 h to a maxed plot)
- **Model:** Pad cost `C(n) = 25 × 1.16^n`, rounded to "nice" numbers. Tune income so time per purchase follows `t(n) ≈ 25 s × 1.03^n`: about 25 s at first, about 3.3 min for the last pad. With about 70 pads in run 1:

  | Run | Length |
  |---|---|
  | Run 1 | **≈ 96 min** (final pad ≈ $800K, end income ≈ $4K/s) |
  | Run 2 (×1.5) | ≈ 64 min |
  | Run 3 (×2.0) | ≈ 48 min |
  | Run 4 (×2.5) | ≈ 38 min |

  Cumulative time is **≈ 4.1 h**, plus about 15 min of new rebirth-gated pads per run, which gives **≈ 4.5–5 h to fully max**.
- **Milestones:**
  - first purchase < 30 s
  - 5 purchases < 3 min
  - **go-kart at 8–12 min** (the end-of-onboarding joy moment)
  - junior formula at about 30 min
  - F3-style near the end of run 1
- **Rebirth ("New Season"):**
  - Requirements: finish the plot plus cash of about 2× the last pad.
  - Resets: cash and plot purchases.
  - Kept: rebirth count, trophies, liveries and cosmetics, Robux items, fastest laps, and a growing starting-cash grant (as in Steal a Brainrot).
  - Multiplier: **+0.5× per rebirth, additive**.
- **Rebirth-gated content** (Steal a Brainrot puts floors at R2 and R10, War Tycoon puts its B-21 at R7):

  | Rebirth | Unlocks |
  |---|---|
  | R1 | F2-style tier and floor 2 |
  | R2 | F1-style tier and floor 3 / trophy hall |
  | R3 | Night racing lights and the full GP layout |
  | R4+ | Prestige only: liveries, trophies, leaderboard rank, a cosmetic "Champion" garage. Optionally ×3 rebirth cost growth for endless prestige |

### 8.5 Random drops (run-to-grab), PVE-safe
- **Per-player drops:** Each player sees and collects their own drops, spawned on the client and validated on the server. That removes stealing and camping between players. Spawn them across the **player's own plot plus the hub**.
- **Cadence and value** (value scales with current income per second):

  | Rarity | Cadence | Value |
  |---|---|---|
  | Common (cash bag) | every 45–60 s | ≈ 20 s of income |
  | Rare (sponsor crate) | ~every 5 min | ≈ 2 min of income |
  | Epic (pit-stop chest) | ~every 15 min | ≈ 10 min of income, or a 2x boost for 5 min |
  | Legendary "Safety Car Cash Rain" | server-wide event every 30–45 min, announced | ≈ 30 min of income in total, spread across 20–40 pickups |

- **Anti-camping and anti-exploit:**
  - weighted random spawn points at least 60 studs from the player
  - despawn after 30–45 s
  - no reuse of the same point within 3 spawns
  - no drops after 5 min without input (AFK)
  - pickup accepted only within 10 studs, checked on the server
  - a pity timer guarantees a Rare within 7 min
- **Monetise the social version:** A **"Cash Rain" dev product at 99–149 R$** triggers a server-wide shower that benefits everyone (Elemental Powers sells Crate Rain at 99 and Meteor Shower at 149).

### 8.6 Retention
- **Daily streak:** 7 days, income-scaled, with a day-7 car livery or trophy rather than only cash. Offer a "Save my streak" product for 49 R$, as Car Dealership Tycoon does.
- **Playtime gifts:** At 2, 5, 10, 15, 20, 30, 45 and 60 min. Make sure a session crosses **10 minutes**, since Creator Rewards pays 5 R$ per Active Spender per day after 10 min.
- **Group and Premium:** +10% cash for group members, +20% for Premium, a group chest every 24 h, and like-milestone codes advertised in the description.
- **Leaderboards (PVE-competitive):**
  - **fastest lap per car class** on a standardised layout, set on the player's own track and skill-based, with pass multipliers having no effect
  - total earnings
  - rebirths
  - weekly reset boards in the hub
  - optional ghost replay of the #1 lap
- **Quests:** 3 daily and 1 weekly (laps, drops, purchases). Run a seasonal **Race Pass** with a free and a premium track.
- **Live ops:** A weekly scheduled "Grand Prix Weekend" server event with 2x drops and Cash Rain storms, at a fixed time each week. Fresh hub shop rotations.

### 8.7 Robux shop (prices from the observed medians)
- **Game passes:**

  | Pass | Price (R$) | Notes |
  |---|---|---|
  | 2x Cash | **299** | |
  | VIP | **399** | +20% cash, VIP paddock lounge, chat tag, gold livery |
  | **Flying F1 car** | **999** | Precedent: Apache 1,249, A-10 1,499, F-35 bundle 1,999, Mi-28 799. Earns no more per lap than the best earned car, to stay fun rather than pay-to-win. Plot airspace only |
  | Pit Crew Autopilot (AI drives laps while idle on own plot) | **349** | Race Clicker Auto Clicker 399 |
  | Faster Walking (+25%) | **49** | Light boost to on-foot laps |
  | Custom Livery Studio | **149** | |
  | Team Radio / music | **49** | |
  | Bigger Garage (extra showroom bay) | **199** | |
  | Bundle | **799** | |
  | Starter Pack | **99** | Go-kart unlocked early plus starter cash, offered after the first lap, not on join |

- **Developer products:**

  | Product | Price (R$) |
  |---|---|
  | 2x Cash boost | 15 min 49 · 30 min 79 · 1 h 129 · 2 h 199 |
  | "Minutes of income" packs | 10 min 29 · 1 h 149 · 6 h 599 · 24 h 1,799 (scaled to current income, so they never go stale) |
  | Cash Rain (server-wide) | 99 |
  | 2x Server Cash for 15 min | 119 |
  | Instant Rebirth | 299 |
  | Streak save | 49 |
  | Gift versions of every pass | same price as the pass |

- **Rewarded video (13+):** Use it for "double your offline report" and a 5-minute 2x.
- **Implementation:** Read every price through `MarketplaceService:GetProductInfo` so price optimization works later. If any paid crate exists, show odds and gate it with `PolicyService`. Never sell "infinite money".

### 8.8 Juice checklist
- **Build-ins (client-side):**
  - staggered per-part rise and fade of 0.25–0.4 s each, with a total cap of about 2.5 s
  - a whoosh plus a "ka-ching" sound
  - a particle burst in team colours
  - a camera nudge
- **Pad readability:** Pads pulse and colour-code by affordability (gold when affordable, dimmed when not). A beam or arrow points to the next affordable pad.
- **Cash feedback:** Floating "+$" numbers on each lap or sector. A cash counter that rolls up. A lap-complete chime with split time and a delta against the personal best.
- **Big moments** (new car tier, new floor, rebirth) get a 3–5 s cinematic, confetti and a trophy placed in the trophy room.
- **Proof of purchases:** Robux perks must be visible in the world: a golden car trail for 2x, VIP lounge lights.
- **Baseline:** Original procedural art in a consistent palette per team, no Toolbox models, autosave every 60 s and on leave, and a per-plot part budget.

### 8.9 Questions to settle with the user
1. May the flying car leave the plot's airspace, for example to fly over the hub, or is it strictly own-plot?
2. Should the owner door bounce intruders back (recommended) or use the classic kill door?
3. Is the target **3–5 h to fully max including rebirths** (this report's model, about 4.5 h), or 3–5 h for the first run alone?
4. Should leaderboard lap times be pass-neutral and skill-only (recommended)?
5. Any limit on monetisation aggressiveness, for example no paid random crates at all? That would avoid the odds and PolicyService work.
