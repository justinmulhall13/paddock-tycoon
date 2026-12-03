# How long does it take to max Paddock Tycoon?

2026-12-02, branch `analysis/1202-time-to-max`. Model numbers only: nobody played in Studio for this.
No game code or prices were changed for this report. The price changes in "What to change" were
tested on a scratch copy of the config. Fixes 1-5 were then applied: see "Applied 2026-12-02" at
the end. The rest of the report keeps its before numbers.

## The short answer

- **A perfect player** who never stops maxes all content (Season 4 complete) in **about 4.7 h**.
  DESIGN.md's old "3.6 h" was too low (see "The greedy baseline").
- **A real young player** who keeps coming back needs **about 4 h of play over about 5 weeks** for
  Season 4 complete. The true end, Season 10, takes **about 8 h of play over about 10 weeks**.
- **Most young players never get there.** In the churn model, a typical casual kid plays
  about 10 minutes in total. 0% of them finish Season 4. 0.3% finish Season 1.
- **Cash is not what slows real players down.** Offline AI pay gives casual kids more money than
  they can spend. What sets their pace is how many days they play and how long they take to walk to
  about 800 buy pads.
- **Biggest problem for kids:** passive income (the first AI driver) arrives after 45 minutes of
  play, on about day 7. By then most kids have already gone.

## What "maxed" means

| Milestone | What it is |
|---|---|
| Season 1 complete | Everything you can buy in Season 1, then the first New Season |
| Season 4 complete | All content. Every car, track and building. The Sky Shuttle ($100B) is left out, as `Progress.isComplete` does |
| Season 10 complete | The real end. New Season refuses after this (`Purchases.FINAL_REBIRTH`). Seasons 5-10 add no new content |

## Time to max by player type

Median active play (h:mm in the game) / calendar day it happens. Day 1 is the first day played.
This is "habit mode": the player keeps their play pattern until done. 200 runs per type.

| | Casual kid | Regular | Grinder | AFK idler |
|---|---|---|---|---|
| Who | 8-12, phone or tablet | 11-15, PC or mixed | 12-16, PC, core user | 9-14, leaves the game open |
| Share of new players (assumed) | 55% | 30% | 10% | 5% |
| Typical session | 10 min, 1.3 a day | 20 min, 2 a day | 45 min, 3 a day | 15 min, 3 a day, then left open |
| First vehicle | 0:04 / day 1 | 0:04 / day 1 | 0:04 / day 1 | 0:04 / day 1 |
| Kart Circuit | 0:26 / day 3 | 0:21 / day 1 | 0:17 / day 1 | 0:20 / day 1 |
| First AI driver | 0:45 / day 7 | 0:33 / day 1 | 0:23 / day 1 | 0:33 / day 1 |
| GP-1 | 1:16 / day 12 | 1:06 / day 2 | 0:54 / day 1 | 1:03 / day 2 |
| Season 1 complete | 1:24 / day 13 | 1:18 / day 3 | 1:04 / day 1 | 1:14 / day 2 |
| Season 4 complete (all content) | **4:09 / day 37** | **3:50 / day 10** | **3:14 / day 2** | **3:38 / day 6** |
| Season 10 complete (final) | 8:09 / day 74 | 7:34 / day 21 | 6:22 / day 3 | 7:08 / day 12 |

Spread (p10-p90) for Season 4 complete:

| | Active play | Calendar day |
|---|---|---|
| Casual kid | 3:43 - 4:28 | 28 - 47 |
| Regular | 3:30 - 4:10 | 6 - 16 |
| Grinder | 3:00 - 3:28 | 1 - 2 |
| AFK idler | 3:01 - 4:01 | 5 - 8 |

Each later season is shorter in play time but still takes days:

| Season starts at | Casual kid | Regular |
|---|---|---|
| Season 2 | 1:24 / day 13 | 1:19 / day 3 |
| Season 3 | 2:25 / day 21 | 2:16 / day 5 |
| Season 4 | 3:19 / day 30 | 3:04 / day 8 |
| Season 5 | 4:09 / day 37 | 3:50 / day 10 |
| Season 10 | 7:33 / day 68 | 7:00 / day 20 |

### Why a casual kid needs fewer play hours than a perfect player

Offline pay, daily rewards and playtime gifts are paid per session or per day, not per minute.
Short sessions collect them more often. A casual kid's cash comes:

| Source | Casual kid | Regular | Grinder | AFK idler |
|---|---|---|---|---|
| Offline AI pay (25%, 8 h cap) | 83% | 55% | 18% | 41% |
| AI pay while online | 9% | 14% | 14% | 10% |
| AI pay while left running | 0% | 2% | 3% | 36% |
| Races | 3% | 21% | 58% | 7% |
| Laps | 1% | 2% | 3% | 1% |
| Daily rewards and gifts | 4% | 6% | 5% | 5% |

So the kid has money waiting on each join. What holds them back is days played and walking to
pads. Doubling the days played halves the calendar time. Doubling the time to notice and walk to a
pad adds about 1 hour of play for a casual kid.

## Who actually gets there (with churn)

Same players, but they can quit. 60 days, 1000 runs per type.

| Share who ever reach | Casual kid | Regular | Grinder | AFK idler | All new players |
|---|---|---|---|---|---|
| A vehicle | 64.5% | 100% | 100% | 100% | 80.5% |
| Kart Circuit | 25.3% | 100% | 100% | 97% | 58.8% |
| First AI driver | 4.5% | 100% | 100% | 46.3% | 44.8% |
| Season 1 complete | 0.3% | 99.2% | 100% | 46.3% | 42.2% |
| Season 4 complete | 0% | 45.4% | 95.2% | 37.0% | 25.0% |
| Season 10 complete | 0% | 4.0% | 95.2% | 35.1% | 12.5% |
| Median lifetime play | 10 min | 3:35 | 6:20 | 0:38 | |

Read the "all new players" column as a best case. It implies day-1 / day-7 / day-30 retention of
27% / 16% / 7%. GameAnalytics' 2025 median for Roblox games is 10% / 1.6% / 0.5%, and even the top
1% of games only reach 22% / 9% / 4.7%. Real numbers will be lower.

## The greedy baseline

`tools/sim.luau` plays one perfect player: always buys the cheapest item, laps non-stop at 82% of
the ideal lap, 4 s per purchase, joins half the races.

| Model | Season 1 | Season 4 complete | Season 10 complete |
|---|---|---|---|
| `tools/sim.luau` (race prizes smoothed into a steady rate) | 1:22 | 3:37 (3.62 h) | 6:14 (6.23 h) |
| Same, all 16 trophies from the start | | 3:18 | 5:45 |
| Same player, prizes paid when each race ends (as the game does) | 1:48 | **4:44** | **8:22** |

The third row is the right one. The game pays each race prize as a lump when the race ends.
Early in a season income grows about tenfold every 12 minutes, so a lump every half hour is worth
much less than the same cash paid as a steady rate. With races off the two models agree
(5:34 vs 5:44 to Season 4).

The greedy sim also leaves out offline pay, daily rewards, gifts, trophies, the group bonus and
Seasons 5-10. Those were added in `tools/sim_players.luau`.

## Where young players quit

### 1. Before the first vehicle

Half of casual kids leave inside 5 minutes (Roblox's own guidance: show the fun in the first 5
minutes). The first vehicle, the Rusty Roadster ($90), comes at about 4 minutes, after 6 cheaper
pads. The model assumes kids who leave the first session without a vehicle do not come back.
35% of casual kids never get one.

### 2. The kart-era car ladder (minutes 10-35)

These are the longest stretches with nothing to buy and no race. Active minutes, p50 / p90:

| Longest quiet stretch, Season 1 | p50 | p90 | Ends at (most often) |
|---|---|---|---|
| Casual kid | 7 min | 12 min | Cigar Classic 25%, Shifter Kart 21%, Rental Kart 14% |
| Regular | 4 min | 7 min | Cigar Classic, Shifter Kart, Rental Kart |
| AFK idler | 5 min | 9 min | Cigar Classic 29%, Shifter Kart 16%, Rental Kart 14% |
| Grinder | 3 min | 4 min | The tutorial before the first buy |
| Greedy sim | 4 min (246 s) | | Hire Fifth Driver ($20M), the last Season 1 buy |

A casual kid has 6 quiet stretches over 3 minutes in Season 1 (p90 8). The guideline is no more
than 3-5 minutes without a purchase, a race or a visible milestone.

Why: kids save for the next car and walk past cheaper pads. The Rental Kart ($2.2K), Shifter Kart
($20K) and Cigar Classic ($60K) are each a big step over what they earn at that point. In the
greedy sim, the Rental Kart to Club Circuit stretch (10:48 to 30:10) has waits of 80-117 s per
item, against 15-25 s in the first 7 minutes.

### 3. No passive income in the first sessions

The Reserve Driver ($11K) needs the Rental Kart and the Kart Circuit. A casual kid hires it at
0:45 of play, on about day 7, which is 4-5 sessions in. Before that, offline pay is zero, so there
is nothing waiting when they come back. Only 4.5% of casual kids ever hire a driver.

### 4. New Season

New Season wipes cash and the plot. The model assumes 30% of casual kids and regulars quit at
their first one. Seasons 5-10 add no new content: six more runs of the same plot, about 40 minutes
of play and about a week of days each for a casual kid.

## How it compares to other Roblox tycoons

| Game | Length |
|---|---|
| Devforum consensus for a tycoon | 30 min to 3 h; "1-2 h before players get bored" |
| Car Factory Tycoon | 3+ h, popular |
| Skyscraper Tycoon | Advertises 7+ h for about 250 buttons |
| Military Tycoon | First rebirth at $250K cash |
| Escape Tsunami for Brainrots | Rebirth 2 in 1-2 h, rebirth 20 in 70+ h |
| **Paddock Season 1** | **1:04 - 1:24 of play** (normal tycoon length) |
| **Paddock Season 4 complete** | **3:14 - 4:09 of play** (long end of normal) |
| **Paddock Season 10 complete** | **6:22 - 8:09 of play** (like Skyscraper Tycoon) |

Play time per game, GameAnalytics 2025: median 17-22 minutes a day, median session about 7-10
minutes. At that rate even Season 1 takes 1-2 weeks of calendar time. Only core players
(the top 10%, 65-125 minutes a day) can max inside a week.

Season 1 is the right length. The problem is not the length. It is how slowly the first 45
minutes hand out vehicles and passive income.

## What to change (ranked)

All numbers are from `tools/sim_players.luau` on a scratch copy of the config, 120 runs per type
(1000 for churn). Differences under about 3 minutes or 1 point are noise. Each row changes only
what it says.

### 1. Make the first driver cheaper: $11K to $4K

Same requirements (Rental Kart + Kart Circuit), so it unlocks right after the Kart Circuit.

| | Before | After |
|---|---|---|
| Casual kid: first driver | 0:45 / day 7 | 0:30 / day 5 |
| Casual kid: Season 4 complete | 4:07 / day 37 | 3:43 / day 33 |
| Casual kids who ever hire a driver | 4.5% | **19.1%** |
| AFK idlers who ever hire a driver | 46% | **90%** |
| AFK idlers who finish Season 10 | 35% | 67% |
| All new players: hire a driver / Season 4 / Season 10 | 44.8% / 25.0% / 12.5% | 55.0% / 27.5% / 14.2% |
| Greedy sim, Season 4 complete | 3.62 h | 3.52 h |

The single best change. Passive income is what makes kids come back, and offline pay is most of
their cash once they have it.

### 2. Cheaper kart-era cars

Rental Kart $2.2K to $1.2K, Shifter Kart $20K to $12K, Cigar Classic $60K to $35K.

| | Before | After |
|---|---|---|
| Casual kid: longest quiet stretch, Season 1 (p50 / p90) | 7 / 12 min | 6 / 8 min |
| Casual kid: Season 4 complete | 4:07 | 3:54 |
| Casual kids who reach the Kart Circuit / hire a driver | 25.3% / 4.5% | 29.6% / 8.1% |
| Greedy sim, Season 4 complete | 3.62 h | 3.34 h |

With change 1 as well: casual kid first driver at 0:26 / day 4, Season 1 at 1:08, 24% hire a
driver; all new players 58% driver, 28.6% Season 4, 15.0% Season 10; greedy sim 3.24 h.

### 3. Make the Rusty Roadster the first buy: $90 to $25

| | Before | After |
|---|---|---|
| First vehicle | 0:04 | 0:03 |
| Casual kids who ever get a vehicle | 64.5% | **72.4%** |
| All new players who get a vehicle | 80.5% | 84.8% |
| Time to max | | no change |

Cheap and safe. It puts a vehicle in the hands of kids who would leave in the first 5 minutes.

### 4. Cut the walk to buy pads in half

For example: a beam or arrow to the next affordable pad, pads grouped closer together, or a pad
appearing near the player when something becomes affordable. Modelled as half the time to notice
and walk to a pad. Keeps walk-over pads.

| | Before | After |
|---|---|---|
| Casual kid: Season 4 / Season 10 complete | 4:07 / 8:09 | 3:42 / **7:03** |
| Regular: Season 4 / Season 10 complete | 3:50 / 7:36 | 3:32 / 6:41 |
| Casual kids who ever get a vehicle / hire a driver | 64.5% / 4.5% | 68.0% / 6.5% |
| Greedy sim | | no change (it already buys in 4 s) |

The largest effect on play time. There are 314 purchases to Season 4 complete and about 812 to
Season 10.

### 5. Shorten the dirt-track-to-Kart-Circuit stretch

East Lot $1.2K to $600, Hand-Painted Sponsor Sign $1.5K to $800, Carbon Spikes $2K to $1K, Rental
Kart $2.2K to $1.2K, Kart Circuit $5.5K to $3K. In the greedy sim this stretch (7:01 to 12:14) runs
at only $25/s.

| | Before | After |
|---|---|---|
| Casual kid: Kart Circuit | 0:25 | 0:21 |
| Casual kids who reach the Kart Circuit / hire a driver | 25.3% / 4.5% | **34.9%** / 8.2% |
| Greedy sim, Season 4 complete | 3.62 h | 3.51 h |

### 6. All of 1-5 together

| | Before | After |
|---|---|---|
| Casual kid: first driver | 0:45 / day 7 | **0:20 / day 3** |
| Casual kid: Season 1 complete | 1:23 / day 13 | 0:58 / day 9 |
| Casual kid: Season 4 complete | 4:07 / day 37 | 2:58 / day 26 |
| Casual kid: Season 10 complete | 8:09 / day 76 | 5:56 / day 52 |
| Casual kid: quiet stretches over 3 min in Season 1 | 6 | 3 |
| Regular: Season 4 / Season 10 complete | 3:50 / 7:36 | 3:06 / 6:02 |
| Casual kids: vehicle / Kart Circuit / driver | 64.5% / 25.3% / 4.5% | 76.2% / 44.6% / **34.4%** |
| All new players: vehicle / driver / Season 4 / Season 10 | 80.5 / 44.8 / 25.0 / 12.5% | 86.9 / 63.9 / 29.5 / 17.1% |
| Greedy sim: Season 4 / Season 10 complete | 3.62 / 6.23 h | 3.19 / 5.60 h |

The greedy sim stays inside DESIGN's "3-5 h". Casual kids still never finish Season 1 in the churn
model (1.8%), because their lifetime is so short. That is normal for Roblox; the goal is more of
them reaching passive income and coming back.

### 7. Do NOT fill the dead zones with more cheap pads

Tested: six cheap prestige pads ($3.5K to $48K) in the kart era. It made things worse.

| | Before | After |
|---|---|---|
| Casual kid: Season 4 complete | 4:07 | 4:26 |
| Casual kids who reach the Kart Circuit | 25.3% | 21.8% |
| Longest quiet stretch, casual kid | 7 / 12 min | 7 / 13 min |
| Greedy sim | 3.62 h | 3.87 h |

More pads spend the same scarce cash and add more walking. Kids saving for a car skip them anyway.

Instead, put free rewards in the dead zones (not simulated): a cash gift when the Kart Circuit
opens, a "first lap on a new track" bonus, a visible progress bar to the next car, or one of the
existing playtime gifts moved to land inside the kart era. Target: casual kid's longest quiet
stretch in Season 1 from 7 min to 3-4 min.

### 8. Give Seasons 5-10 a reason, or stop at Season 4

Seasons 5-10 are about half of all play time (casual kid: 4:09 to 8:09, day 37 to day 74) with no
new content. Options:
- Show Season 4 complete as "max" and treat later seasons as prestige.
- Give each later season something new to see: a livery, a trophy, a garage colour, a car badge.
- Lower `REBIRTH_CASH_GROWTH` (1.6) for seasons past 4. Not simulated.

### 9. Lower priority

- **Races** hardly matter for kids. A casual kid who never races maxes 16 minutes sooner (races
  take session time, and the cash isn't needed). Races are 58% of a grinder's cash. Keep them for
  the core players.
- **Driving skill** matters little. Lap and race skill at 0.8x adds 18 minutes for a casual kid.
  About 80% of income comes from ideal lap times, whatever the player's skill.
- **The group bonus** (x1.1) only applies when the game is owned by a group
  (`PlayerData.luau:440`). If it is owned by a user account, nobody gets it. A few percent.

## How confident is this?

- **Firm:** the economy. The sims run the live `Progress`, `Economy`, `Races`, `Rewards`,
  `Catalog` and `LapTimes` modules. A review checked income, offline pay, race prizes and New
  Season against the server code.
- **Assumptions:** the four player types (session length, days played, walk time, race finish,
  churn). They come from GameAnalytics' 2025 Roblox benchmarks and Roblox's age split, not from
  Paddock's own players. Change them at the top of `tools/sim_players.luau`.
- **Optimistic:** the churn model keeps players longer than the median Roblox game does.
- **Not modelled:** free roam on the island, the map itself (walk times are a single number),
  Robux passes (2x Cash roughly halves the time), the Sky Shuttle (another 17.7 h even at
  final-season income).
- **Biased toward purchases:** the casual kid's churn rule (50% chance to leave per 2 minutes
  without a purchase or race) rewards anything that adds purchases. Change 7 shows it is not
  blind to that: more pads still did worse.

Best next check: real data. Once live, log time to first vehicle, first driver, Kart Circuit and
Season 1 complete per player, and compare with the table above.

## How to rerun

From the repo root (`/Users/jmulhall/Developer/paddock-maxtime`):

```sh
luau tools/sim.luau -a -v                        # greedy perfect player, purchase by purchase
                                                 # (plain -v is rejected by the luau CLI)
luau tools/sim_players.luau                      # 4 player types, 200 runs + 1000 churn runs, ~100 s
luau tools/sim_players.luau -a 60 200            # quicker: fewer runs
luau tools/sim_players.luau -a sens 60           # sensitivity: one input moved at a time
luau tools/test_progress.luau                    # checks still pass
```

To test a price change without touching the game:

```sh
W=/tmp/paddock-whatif && rm -rf $W && mkdir -p $W/src
cp -R tools $W/ && cp -R src/shared $W/src/
# edit $W/src/shared/Config/Catalog.luau (prices), or the ARCHES table in $W/tools/sim_players.luau
(cd $W && luau tools/sim_players.luau -a 120 1000)
```

Player types, their sources and every assumption are in the `ARCHES` table at the top of
`tools/sim_players.luau`.

## Owner change 2026-12-03
The Running Shoes come before the bike: Running Shoes $60 to $25 (the first buy of every season),
Rusty Roadster $25 to $40 and it now requires the Running Shoes (the second buy).
`tools/test_progress.luau` checks both. `luau tools/sim_players.luau -a 100`: the casual kid's
first vehicle moves from 0:03 to 0:04 active (p90 0:04 to 0:05); Kart Circuit and the first AI
driver are unchanged within noise.

## Applied 2026-12-02

The owner said yes to fixes 1-5. Branch `playtest/1202-pacing` merges two lanes:

- **Prices** (fixes 1, 2, 3 and 5, `Config/Catalog.luau`): Rusty Roadster $90 to $25 (the first
  buy of every season), East Lot $1,200 to $600, Hand-Painted Sponsor Sign $1,500 to $800, Carbon
  Spikes $2,000 to $1,000, Rental Kart $2,200 to $1,200, Kart Circuit $5,500 to $3,000, Reserve
  Driver $11,000 to $4,000 (same requirements), Shifter Kart $20,000 to $12,000, Cigar Classic
  $60,000 to $35,000. Hand-set, so `tools/calibrate.luau` would undo them.
- **Pad guide** (fix 4, `Controllers/PadGuide`): when a pad is affordable, a trail of yellow lights
  on the ground leads to it, with a ring and an arrow on the pad. Walk-over pads stay. Its effect
  is still the report's assumption, half the time to notice and walk to a pad
  (`tools/sim_players.luau ... guide`, `GUIDE_FACTOR = 0.5`); nobody has measured it yet.
  **2026-12-03: on demand.** The owner found the always-on trail too much, so it now only shows
  when the player presses FIND NEXT (side menu, or DPadLeft), and ends once that pad is bought.
  The assumption above modelled an always-on guide, so the `guide` runs below are now a ceiling:
  they hold only for a player who presses FIND NEXT before every pad. A player who never presses
  it is the run without the guide (`-a 120 1000`); real players land in between, by how often
  they press it. Play-test data on presses per pad is what would settle it.

Rerun on the merged tree (`luau tools/sim_players.luau -a 120 1000 guide`, `luau tools/sim.luau`):

| | Before | Fix-6 prediction | Applied |
|---|---|---|---|
| Casual kid: first driver | 0:45 / day 7 | 0:20 / day 3 | 0:20 / day 3 |
| Casual kid: Season 1 complete | 1:23 / day 13 | 0:58 / day 9 | 0:58 / day 9 |
| Casual kid: Season 4 complete | 4:07 / day 37 | 2:58 / day 26 | 2:58 / day 26 |
| Casual kid: Season 10 complete | 8:09 / day 76 | 5:56 / day 52 | 5:56 / day 52 |
| Casual kid: quiet stretches over 3 min in Season 1 (p50) | 6 | 3 | 3 |
| Casual kid: longest quiet stretch in Season 1 (p50 / p90) | 7 / 12 min | | 5 / 7 min |
| Regular: Season 4 / Season 10 complete | 3:50 / 7:36 | 3:06 / 6:02 | 3:06 / 6:02 |
| Casual kids: vehicle / Kart Circuit / driver | 64.5 / 25.3 / 4.5% | 76.2 / 44.6 / 34.4% | 76.2 / 44.6 / 34.4% |
| Casual kids: finish Season 1 | 0.3% | 1.8% | 1.8% |
| All new players: vehicle / driver / Season 4 / Season 10 | 80.5 / 44.8 / 25.0 / 12.5% | 86.9 / 63.9 / 29.5 / 17.1% | 86.9 / 63.9 / 29.5 / 17.1% |
| Greedy sim: Season 4 / Season 10 complete | 3.62 / 6.23 h | 3.19 / 5.60 h | 3.19 / 5.60 h |

Every number matches the prediction, as it should: the merged tree runs the same prices and the
same walk assumption the prediction used. Without the guide (`-a 120 1000`, the prices alone) the
casual kid has the first driver at 0:26 / day 4 and Season 4 complete at 3:25 / day 30, and 72.4% /
39.3% / 31.0% get a vehicle / the Kart Circuit / a driver. Grinder and AFK idler, with the guide:
Season 4 complete 2:42 and 2:46, Season 10 5:19 and 5:24. The greedy sim's first driver is now at
9:03 (was 19:32) and Season 1 done at 70:34 (82:04).

Still to do from the list: fix 7's free rewards in the dead zones, fix 8 (Seasons 5-10), and real
play-test data to replace the guide's assumed effect.
