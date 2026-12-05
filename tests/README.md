# In-game tests

Small scripts that check, in a creative world, the things the plan relies on but the mod code can't settle
(PLAN.md, section 15). They run under OpenOS, unlike the final system: they're throwaway checks.

Every script prints to the screen and saves the same text in `/home/logs/<test>.txt` on the machine that ran it. In a
single-player world those files are on your PC at:

```
.minecraft/saves/<world name>/opencomputers/<disk address>/home/logs/
```

So you don't need to copy anything off the screen: tell me the world name and I can read the logs from there.

## Getting the scripts

The computer or robot needs an internet card and OpenOS. Once:

```
wget -f https://raw.githubusercontent.com/northbyteprojects/if-farm/main/tests/get.lua
```

Then `get` downloads every test, or updates them after a change. Run tests from the directory you downloaded them to
(they load `tlib.lua` from there).

## What to build

**Main test computer** (the OpenOS computer from the mode test, extended): add an **Internet Card** and a **Redstone
Card (Tier 2)** (or place a Redstone I/O block cabled to it). OC cable from it to: one Logistics Pipes request pipe,
a transposer (15.7/15.12), and the Redstone I/O block if used.

**Test robot**, rebuilt in the Electronics Assembler. Everything from before (creative case, CPU, memory, graphics card,
EEPROM (Lua BIOS), the OpenOS hard disk, screen, keyboard), plus:

- Internet Card
- Inventory Upgrade
- Inventory Controller Upgrade
- Navigation Upgrade. It needs a map: make a map of the test area (right-click an empty map), then craft the
  navigation upgrade with it (recipe in NEI). The map's area is the range it works in.

**Logistics Pipes test network:** a drawer controller with a few 2x2 drawers holding seeds of 2+ crops and more than
64 of some item; an LP chassis on the controller with a **Provider** module and a **Polymorphic Item Sink**; a
**request pipe** touching a farm's input bus; another request pipe cabled to the test computer; a Power Junction if
your pipes need power.

## The tests

| Test | Script | Where | Setup and what to look for |
|---|---|---|---|
| 15.1 Stock | `lp_stock`, `lp_stock seed` | Computer | Lists the LP components and the network's items. Do counts over 64 show correctly? Do different crops' seeds show separately? |
| 15.2 Request through the network | `lp_request id`, then `lp_request <uuid> "<item>" <n>` | Computer | First run `lp_request id` with a temporary cable on the farm's request pipe to get its UUID, remove the cable, then request items: do they arrive in the farm's input bus? |
| 15.3 Navigation | `robot_nav`, `robot_nav f 5`, `robot_nav u 10` | Robot | Position and facing reported? Moves into a block refused cleanly? Where does flying up stop? |
| 15.4 Toolbox charging | `robot_inv watch 300` | Robot | GregTech toolbox in the robot's inventory with a part-drained soldering iron and a charged battery inside. Does the iron's charge rise over 5 minutes? |
| 15.5 Maintenance fix | `robot_maint toolbox`, `robot_maint tape` | Robot | Robot facing a maintenance hatch's front face. Break and replace the hatch first (a new hatch has all 6 problems). After each click, which problems are left? |
| 15.6 Reading the toolbox | `robot_inv` | Robot | Does the log show the toolbox's contents (its NBT), with each tool? |
| 15.7 Bus and hatch | `transposer` | Computer | Transposer touching a farm's input bus and an input hatch. Items and fluid amounts shown? |
| 15.8 Internet | `net_fetch` | Computer, **on the server** | Does it download from GitHub there? (Also fine to try in single player.) |
| 15.9 Power | none | Farm | Add a second HV energy hatch to a farm, load some seeds, switch to Farm mode. Does it keep running? |
| 15.10 Charger | none | Robots | Two or more robots touching one Charger with a redstone signal: do they all charge? |
| 15.11 Maintenance signal | `redstone_watch 300` | Computer | Wireless Maintenance Detector on a controller face other than the front; Advanced Redstone Receiver on the same frequency next to the Redstone I/O or card. Start the script, then break and replace the farm's maintenance hatch. Does a signal change appear? |
| 15.12 Supply chest | `transposer` | Computer | Transposer touching a chest with screwdrivers, tape and a toolbox: counted correctly? |

`ifmode` (the mode-switch test) already passed.

## Sending results

Tell me the world name, which tests you ran and anything you saw on screen or in the game that the logs wouldn't
show (an item arriving, a hatch's problems, a robot charging). I'll read the logs from the world save.
