# LFM HUD for Assetto Corsa

A compact Lua overlay for the original **Assetto Corsa** with **Custom Shaders Patch (CSP)** and **Real Penalty**. It estimates the impact of your current race on Low Fuel Motorsport (LFM) ratings. This is an independent project. Only LFM determines the official result.

![Simulated overlay showing incident points and projected SR and Elo changes](preview.svg)

| Field | What it means |
| --- | --- |
| **INC PTS** | Estimated incident points so far. An asterisk indicates incomplete data. |
| **Δ SR EST.** | Projected Safety Rating change if you finish without further incidents. |
| **Δ ELO EST.** | Projected Elo change if you finish in your current position. |

The preview uses synthetic data. Changing position updates the Elo estimate locally. Pit stops, penalties, retirements and final classification changes can affect the outcome.

## Install

1. Close Assetto Corsa. Extract the installable ZIP into the game directory. If installing from source, copy the `apps` folder into that directory.
2. Check that `assettocorsa/apps/lua/lfm_hud/manifest.ini` sits alongside five Lua files and `.env.example`.
3. Set your numeric LFM driver ID once as described below. This is the only setting needed for LFM races.
4. Launch the game normally. Open **LFM | Incidents, SR and Elo** in the sidebar. **LFM | Settings** is optional. The app keeps counting when the overlay is hidden.

Updates can replace the application files while preserving your local `.env`. To uninstall, close the game and remove only `apps/lua/lfm_hud/`. Back up your local configuration first if you want to keep it.

## Configure a driver

The app starts offline unless you configure an ID. For automatic SR and Elo, copy [`.env.example`](apps/lua/lfm_hud/.env.example) to **`.env` next to `manifest.ini`** in the installed app. Enter the numeric part of your LFM profile URL after the equals sign.

```dotenv
LFM_USER_ID=
```

Save the file as UTF-8. On Windows, check that the filename is exactly `.env` and has no `.txt` extension. Start the game or select **Reload .env**. The app reads this one setting directly from the file. No shell, dotenv library or system environment variable is required.

| Control | Action |
| --- | --- |
| **Reload .env** | Read the file again and replace any temporary ID. A missing, empty, duplicate or invalid ID selects offline mode. |
| **Refresh** | Retry the current profile lookup and request the grid again during an LFM race. |
| **LFM ID → Use ID** | Use a numeric ID for the current game session without editing the file. |
| **Go offline** | Stop automatic lookups for the session. Set **Manual SR** before each race. Elo requires an online grid. |

For permanent offline use, remove the local file or leave the ID blank. When upgrading from a version that stored an ID in CSP settings, configure it again using one of the methods above. The app ignores the old stored ID.

### Automatic race settings

With an ID configured, the HUD reads the race ID and split from the LFM server name. The same `raceMinified/{race_id}` response used for Elo supplies the starting SR for your entry, the layout's turn count (`track.turns`), its weight (`track.turn_factor`) and the event threshold (`event.sr_threshold_factor`). The public profile provides a fallback starting SR. The SR calculation can run even if the event awards no Elo.

- **Lap races** use the scheduled distance from Assetto Corsa.
- **Timed races** use your pace after a completed lap, remaining time, current lap progress and any additional lap. The estimate updates during the race. At the finish the HUD uses your actual lap count.
- **LFM | Settings** displays the detected values. If an online race cannot be identified or its metadata is missing or invalid, SR shows `--`. The app discards previous race settings at session changes.

For offline sessions or with no ID configured, **Turns per lap** is stored per layout and **Total laps** can override the automatic distance. Set the latter to zero for automatic detection. These local estimates use a track weight of 1.00 and an event threshold of 1.40. With no ID, set **Manual SR** as well.

## How the estimates work

### Incidents and Safety Rating

The app reads the current Real Penalty log in `apps/python/RealPenalty/logs/` using the format observed in version 4.09.02. It matches the race and track, counts local track limit warnings and penalties, and ignores chat echoes and other drivers. CSP body damage increases serve as a proxy for contact. A hit that causes no increase can go undetected.

The model counts one point for a track limit incident and four for damage. It applies a shared ten-second cooldown, processes delayed events in timestamp order and prioritizes damage on an exact tie. For ten seconds after the finish, the reader still accepts entries timestamped before the finish.

The [LFM Safety Rating guide](https://support.lowfuelmotorsport.com/hc/lfm/en/articles/how-does-the-lfm-safety-rating-sr-work) describes the general rules. The [local model](apps/lua/lfm_hud/lfm_core.lua) estimates the coefficients from historical results. LFM has not confirmed this formula.

```text
weighted turns = projected laps * track.turns * track.turn_factor
incident rate = 100 * points / weighted turns
ratio = incident rate / (base threshold * event.sr_threshold_factor)
```

A larger event factor allows more points at the same starting SR before the base gain becomes a loss. For example, with a starting SR of 5.50, 150 weighted turns, six points and full distance, a factor of 1.00 gives +0.04 SR. A factor of 1.40 gives +0.13 SR.

| Starting SR | Base threshold (points per 100 weighted turns) |
| --- | ---: |
| 1.00 to 3.50 | 6.0 |
| 3.51 to 5.00 | 5.0 |
| 5.01 to 6.50 | 4.5 |
| 6.51 to 8.00 | 4.0 |
| 8.01 to 9.99 | 3.5 |

The model scales gains and losses by starting SR. If the leader has completed more laps than your projected total, gains also scale with your share of the leader's distance. Until the leader finishes, this correction can underestimate the distance gap. The model awards a 0.10 bonus for three points or fewer at an estimated minimum of 75% distance. This cutoff is uncertain. After rounding, it adds 0.25 for crossing from below 5.00 to above it and limits SR to 1.00 through 9.99.

Historical comparisons use final incident points and laps. Live estimates also depend on local incident detection and projected race length. Server decisions, penalties and changes to LFM's calculation can affect the final result.

### Elo

LFM explains [expected finishing position and event weighting](https://support.lowfuelmotorsport.com/hc/lfm/en/articles/how-does-the-elo-rating-work-exactly) and [when Elo applies](https://support.lowfuelmotorsport.com/hc/lfm/en/articles/where-is-the-elo-calculation-active). The [local calculation](apps/lua/lfm_hud/lfm_elo.lua) uses an empirical model inspired by [community iRating calculations](https://clicknack.com/iracing-irating-change-calculator/).

Let R be the starting rating, N the number of registered drivers in the split, P your current position and K the event weight. The sum includes each opponent once, including registered drivers who did not start.

```text
strength(R) = 2^(R / 1600) - 1
expected = 1 + sum(opponent_strength / (driver_strength + opponent_strength))
change = round((expected - P + (P - N/2)/100) * 200 * K / max(8, N))
```

The app freezes the estimate when you finish. The model was checked against single-class races with K = 1. Other weights are extrapolations. Ranked multiclass and team races are unsupported.

## Troubleshooting

| Symptom | What to check |
| --- | --- |
| All fields show `--` | Counting starts at race start. The overlay skips practice, qualifying and replays. |
| Points have an asterisk | The app started late or could not read a matching log. Check Real Penalty and the status in **Settings**. SR is unavailable while points are incomplete. |
| Only SR is missing | Complete a lap in timed races. Check the ID and race data in **LFM | Settings**. Select **Refresh** if the lookup failed. In offline mode, check the manual SR and turn count. |
| Elo shows `--` | Check your ID, server name, split and grid status. Use **Refresh** if the entry list was incomplete. Elo can work without Real Penalty. |
| Elo shows `0` | The predicted change rounds to zero or the event does not award Elo. |

## Privacy and network access

The ID is a public identifier stored in a local plaintext file. Keep passwords, tokens and Steam credentials out of it. The HUD keeps the active ID in memory and saves neither the ID nor the entry list to CSP storage. CSP retains manual SR and track preferences.

With an ID configured, the app sends read-only HTTPS requests to `api3.lowfuelmotorsport.com`. It requests the public profile at race start, including non-LFM races, unless it has just requested it in the last 60 seconds. On recognized LFM servers it also reads the race ID and split from the server name and requests the public entry list and race settings together once per race. Manual refreshes can repeat these requests. The endpoints used by the LFM website may change.

The app does not upload telemetry, read authentication cookies or download race history. The repository excludes local `.env` files through [`.gitignore`](.gitignore). Keep the example blank and use the packaging script to distribute the app.

## Development

From the repository root, run the offline suite with Lua and build the installable ZIP with Python 3.

```sh
lua tests/run.lua
python tools/package.py
```

Tests use synthetic data and simulated CSP and HTTP calls. They do not open the game or contact LFM. The build writes `dist/lfm-hud.zip` from an explicit list of public files, including the blank template. Live behavior still needs verification in the simulator.
