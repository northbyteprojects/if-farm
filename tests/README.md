# In-game tests

Small scripts that check, in a creative world, the things the plan relies on but the mod code can't settle
(PLAN.md, section 15). They run under OpenOS, unlike the final system: they're throwaway checks.

**To set everything up and run them, follow [SETUP.md](SETUP.md) from the top.**

## The scripts

| Script | Runs on | Test |
|---|---|---|
| `get` | either | Downloads (or updates) all the scripts from GitHub |
| `drive` | robot | Drives the robot (`drive f 3 l f 2`); never break a robot in creative mode, it drops nothing |
| `ifmode` | robot | A robot cycling a farm's mode with a screwdriver (passed) |
| `lp_stock` | computer | 15.1: Logistics Pipes item list, true drawer counts, seeds told apart |
| `lp_request` | computer | 15.2: requesting items into a farm's input bus through its cabled request pipe |
| `robot_nav` | robot | 15.3: navigation upgrade position, blocked moves, flight height |
| `robot_inv` | robot | 15.4 and 15.6: tool wear, IC2 charge, toolbox contents (its NBT); `watch` mode for charging |
| `robot_maint` | robot | 15.5: fixing a maintenance hatch with the toolbox, then duct tape |
| `transposer` | computer | 15.7 and 15.12: input bus, input hatch fluid, supply chest |
| `net_fetch` | computer | 15.8: downloading from GitHub (run it on the server too) |
| `redstone_watch` | computer | 15.11: the wireless maintenance signal reaching the computer |
| `setgist` | either | Optional: turns on log uploads (below) |

`tlib.lua` holds the shared code: logging, safe calls, and a small gzip and NBT reader (OpenComputers gives item NBT
gzipped, and the data card can't unpack gzip).

## Logs

Every test saves what it printed in `/home/logs/<test name>.txt` on the machine that ran it. In single player that is
inside the world folder, `.minecraft/saves/<world>/opencomputers/<disk address>/home/logs/`, which I can read directly.

## Optional: uploading logs to a secret gist

Only needed once the computers run on a server, where the log files aren't on your PC. Off unless you set it up.

How it works: each finished test posts its log as a comment on a secret gist (a GitHub page only reachable by its
link). Posting needs a GitHub token, which is stored on the in-game computer's disk.

What that means:

- The token should be one that can **only** write gists (nothing else on the account).
- Anyone who can open that in-game computer's files, or the server's admins, could read the token. With it they could
  post or edit gists on the project account, and nothing more. You can delete the token on GitHub at any time.
- Anyone with the gist's link can read the logs. The logs hold test output only: item names, counts, component
  addresses.

To turn it on:

1. On github.com, signed in as the project account: Settings, Developer settings, Personal access tokens, Tokens
   (classic), Generate new token (classic). Name it, pick an expiry, tick **only** `gist`, generate it and copy it.
2. On the in-game computer or robot: `setgist`. Paste the gist id (I'll give it to you) and the token (paste with the
   middle mouse button or Insert). It posts a test comment and says whether it worked.
3. `setgist off` removes the saved settings again.
