# Installing if-farm

Step-by-step setup for the Industrial Farm controller: first in your creative test world, then in the server world.
Part A is Logistics Pipes storage. Part B switches the same system to AE2.

You need nothing from OpenOS once it's installed: the computer and the robots run only if-farm. OpenOS is used for
two minutes at the start, to write ("flash") the if-farm chips.

---

## What you need

### The main computer

| Part | Notes |
|---|---|
| Computer Case (Tier 3) | 3 card slots, 2 memory, 2 hard disks, 1 floppy |
| Central Processing Unit (Tier 3) | Supports 16 components (enough for about 2-3 farms; see "Growing past 3 farms"). 2 farms with transposers use about 12-13, so a Tier 2 CPU (12) is right at the edge |
| Memory: 2 x Tier 2.5 (1 MB) | Tier 2.5 is the biggest stick made below EV. A full config (every product of every crop listed) held about 0.9 MB in game before the memory cuts of Dec 2026; the simulator now puts it near 700 KB at its highest. Check `min_free_kb` in `perf.log`; if memory runs short, use a Tier 2 Server in a Rack (3 memory slots, 1.5 MB, also HV). See "Trying lower tiers" |
| Hard Disk Drive (Tier 2) | if-farm installs itself onto it: about 0.5 MB of program, plus logs (up to 0.25 MB) and, during an update, the changed files. A Tier 1 (1 MB) is too tight once the logs have grown |
| Graphics Card (Tier 3) | |
| Internet Card | Downloads if-farm from GitHub |
| Wireless Network Card (Tier 2) | Talks to the robots (range 400 blocks) |
| Screen (Tier 3), at least 2 x 2 blocks; Keyboard | A Tier 2 graphics card and screen (80 x 25) is the practical minimum; Tier 1 (50 x 16) works but cuts columns off |
| Redstone I/O block | Reads the maintenance and "switched off" signals (the case has no free card slot for a redstone card) |
| Power: Power Converter + Capacitors, as in the tests | |
| 2 x EEPROM (blank) + OpenOS floppy, Lua BIOS EEPROM | Only for flashing at the start; plus one blank EEPROM per robot |

### Each robot (start with one)

Built in the Electronics Assembler:

| Part | Notes |
|---|---|
| Computer Case (Tier 2) | The smallest that holds the parts below |
| Central Processing Unit (Tier 1) | |
| 1 x Memory (Tier 1) | The simulator says one Tier 1 stick is plenty (the robot uses under half of it); check its "min free" on page 6 |
| EEPROM flashed with the if-farm robot loader | See step D3 |
| Wireless Network Card (Tier 2) | In the Tier 2 card slot |
| Inventory Upgrade | |
| Inventory Controller Upgrade | |
| Navigation Upgrade crafted with the zoomed-out map | The same map for every robot (copy it with an Empty Map) |

No hard disk, screen or keyboard: the robot gets its program from the main computer over wireless each time it starts.

### The base

| Part | Notes |
|---|---|
| Charger | The robot's home. Right-click it once with a screwdriver (or wrench) so it charges with no redstone signal. Up to 5 robots can touch one Charger (one side takes the power cable) |
| GregTech Battery Charger, any tier that fits your toolbox battery | The shared toolbox pool. Put 1 toolbox in to start; more later |
| Supply chest | Screwdrivers, soft mallets (left in their default **toggle** mode: the robots use them to switch a farm off and on again, see below), duct tape |
| Refill chest | A toolbox missing a tool is dropped here for you to restock |
| Field Engineer's Toolbox, filled | Wrench, screwdriver, soft mallet, hard hammer (or jackhammer), crowbar, soldering iron, solder, charged battery. Electric versions work |
| Soft mallet in the toolbox | Set to mode "enable only" if you can (a toggling mallet also works) |

### Each farm

| Part | Where |
|---|---|
| Two HV energy hatches | Anywhere a hatch fits |
| Input bus with two free faces | The front face for the request pipe, a side face for the transposer |
| Request Logistics Pipe | On the input bus's FRONT face (items only enter a bus through its front) |
| OC Cable | From the main computer to that request pipe. Cable must touch only request pipes: every pipe an OC block touches becomes a component |
| Transposer (recommended) | On the input bus's side face, cabled to the computer. Lets the computer see the bus is empty after loading, and warns when water or fertiliser runs low if it also touches the input hatches |
| Output bus, with a Conveyor Module and a Basic Logistics Pipe | The conveyor on the bus's FRONT face (export, the default) with the pipe against it: a bus does not push items out by itself. Products and returned seeds go back into storage. Any tier works; if the bus ever fills, use a faster conveyor |
| A free block in front of the controller | Where the robot stands to click |
| Wireless Needs Maintenance Cover | On a hidden controller face (grid click), mode "1 issue". One per farm, also for wallshared farms: each controller keeps its own list of problems, so a cover only reports its own farm. In the config each farm gets its own maintenance group; farms sharing a hatch give their groups the same spot |
| Wireless Activity Detector Cover | On another hidden controller face, mode "Machine enabled", inverted. One per farm |
| Advanced Redstone Receiver (External) per signal | On a machine hull next to the Redstone I/O block (or a bundled cable into it); see C3 |

Storage: your drawer controllers, each with a Logistics Chassis Mk2 (or bigger) holding a Provider module (MK2 sends a
stack at a time, so it loads faster) and a Polymorphic ItemSink module. Plus a **Logistics Power Junction**, powered: a
Logistics Pipes network without power refuses every request. See C5.

---

## Part A: Logistics Pipes

### C. Building

**C1. Farms.** Build or rearrange each farm as in the table above. For wallshared farms, check every robot spot is a
free block: the block in front of each controller, the block in front of the shared maintenance hatch. Robots fly
at most 8 blocks above the block under them; flying over the farms is fine.

**C2. Base.** Place the Charger, cabled to power, and right-click it once with a screwdriver: it then charges with no
redstone signal (a second click switches it back to needing one; with no redstone touching it, the robot's energy
bar filling up tells you which way it is). Place the toolbox Battery Charger, the supply chest and the refill chest,
each with a free block in front where the robot can stand facing it. Put the filled toolbox in the Battery Charger,
and 2 screwdrivers and 2 soft mallets per robot (each robot carries one of each, the rest replace worn-out ones)
and 16 duct tape in the supply chest. Keep the base and the farms on the same map
(the navigation upgrade's map; zoom it out until it covers both).

**C3. Signals.** Each signal is one Advanced Redstone Receiver (External) on a GregTech machine hull, on the same
frequency as its cover:
- one "needs maintenance" signal per farm (its Needs Maintenance cover's frequency),
- one "switched off" signal per farm (the Activity Detector's frequency).

Two ways to bring them to the computer (pick one; the config says which per signal):
- **Sides** (simple, up to 6 signals): put each receiver's hull against a different side of the Redstone I/O block,
  receiver on the touching face. In the config that signal gets `side = "north"` etc. (the Redstone I/O block's
  sides are compass directions: "down", "up", "north", "south", "west", "east").
- **Bundled cable** (many signals): each receiver's hull feeds a ProjectRed insulated wire of its own colour into one
  bundled cable that touches the Redstone I/O block. In the config that signal gets `colour = "white"` etc.

In the config, a maintenance group's signal is `side` or `colour`, a farm's "switched off" signal is `offSide` or
`offColour`. Your creative test world already has the receivers touching the computer case itself (it has a redstone
card): that works too, with the case's own side names, as the old redstone_watch test showed them (for example
`side = "left"`, `offSide = "top"`).

**C4. The main computer.** Place the case, screen, keyboard and the Redstone I/O block, all touching (or joined by OC
cable), with power. Run OC cable from the case to each farm's request pipe and transposer. Fill the case with
everything from the table except the if-farm EEPROM: put the **Lua BIOS** EEPROM in for now, and the OpenOS floppy in
the floppy slot.

**C5. Storage and power.** Join the drawer controllers to the same Logistics Pipes network as the farms' request pipes
and output-bus pipes (chassis with Provider + Polymorphic ItemSink on each controller). Connect a Logistics Power Junction
to that network and power it (EU or RF). Without power the screen shows the alert "The Logistics Pipes network has no
power" and nothing is sent; it carries on by itself once the junction is powered. Seeds and sub-soil blocks go in the
drawers too (a slot per seed type; seeds with different stats need separate slots). No pipe needs to touch the computer:
it counts storage and sends items through the farms' request pipes.

### D. Flashing the chips (OpenOS, once)

**D1.** Turn the computer on. OpenOS starts from the floppy (it says the home folder is read-only; that's fine).

**D2.** Download both chip programs into the temporary folder:
```
wget -f https://raw.githubusercontent.com/northbyteprojects/if-farm/main/eeprom/robot.min.lua /tmp/robot.lua
wget -f https://raw.githubusercontent.com/northbyteprojects/if-farm/main/eeprom/main.min.lua /tmp/main.lua
```

**D3. Robot chips.** Open the case, take out the Lua BIOS EEPROM and put a blank EEPROM in its place (the computer
keeps running). Then:
```
flash -q /tmp/robot.lua if-farm-robot
```
Take that EEPROM out: it's a robot chip. Repeat with a new blank EEPROM for each robot (or copy a robot chip by
crafting it together with a blank EEPROM).

**D4. Main chip.** Put another blank EEPROM in and:
```
flash -q /tmp/main.lua if-farm
```
Leave this one in. Take the OpenOS floppy out.

**D5.** Restart the computer (power button off and on). The if-farm chip finds no program on the hard disk, so it
downloads everything from GitHub onto it (a few seconds), then starts. The status screen appears.

If it shows an error instead, read it out to me (or the file `/ifarm/crash.txt` on the hard disk, which I can read in
single player).

### E. First start and the config

The screen has 7 pages: press **1-7** (or F1-F7), or touch the tab names.

**P** (on any page) pauses planning: no farm is loaded, swapped or unloaded until you press P again, so you can set
priorities without farms changing under you. Farms keep running, and maintenance and restarts go on. The top line
shows PAUSED meanwhile, and the pause is kept across a restart.

| Page | What |
|---|---|
| 1 Overview | Farms, robots, alerts |
| 2 Resources | Each product's stock, min, stop and priority; edit them in place: Enter starts with an empty field, type the value, Enter saves (an arrow key, or Enter with nothing typed, keeps the old value). A min above the stop raises the stop to it; a stop below the min lowers the min |
| 3 Seeds | Seeds and sub-soil blocks against their targets, and what to make |
| 4 Jobs | The robot job queue |
| 5 Alerts | Alerts and the log |
| 6 Setup | Components with their addresses, robots, spots, driving a robot, updates |
| 7 Config | The config file in an editor: Ctrl+S saves (it's checked first; mistakes are shown by line), Ctrl+Q leaves |

On the first start the config is a copy of the example, with placeholders. It sets no spots on purpose (made-up
coordinates would send a robot off into the distance): you save them in F4. Until then a registered robot stays where
it is. If an older config still has the example's spot numbers (x = 0..4, y = 64), delete those lines. Fill it in:

**E1. Addresses.** Page 6 lists every component with its full address, and for each request pipe its **router
UUID**. On page 7, set for each farm:
- `inputPipe` = the router UUID of the request pipe on its input bus,
- `transposer` = the transposer's address, `busSide` = the transposer side touching the bus, `hatchSides` = sides
  touching input hatches (sides of a transposer are compass directions: 0 down, 1 up, 2 north, 3 south, 4 west,
  5 east),
- `tier` (3 for HV),
- the signals: `offSide` or `offColour` for its Activity Detector, and in `maintGroups` the hatch's `side` or
  `colour` and the list of its farms.

You don't need to type whole addresses: the first 8 characters are enough as long as no other component starts
the same way (router UUIDs too). Pasting with the middle mouse button also works in the editor.

**E2. Resources.** In `resources`, list the products you want made, by their in-game names, with `min`, `stop` and
`priority` (see the comments in the file). Start small for the test: two or three products.

**E3. Save** with Ctrl+S. If it's refused, the bottom of the editor says which line and why.

### F. Testing in the creative world

Do these in order; each builds on the one before.

**A farm in FAULT** (red on page 1, with an alert saying why) waits for you. Fix the cause, then on page 1 pick the
farm with Up/Down, press Enter, and say which mode its controller is in now (I input, F farm, O output, U don't know;
check it on the controller, but don't click it with a screwdriver: that changes the mode). The farm then starts over
from empty.

**A farm idle after a mode change.** The Industrial Farm (CropsNH 2.0.142, also in GTNH 2.9.2) does not check
its recipe after a screwdriver mode change, so a farm that was idle stays idle: after loading, switched to farm mode,
it just sits there. A farm switched while it runs is fine. With no robots, the click prompt for those changes ends
"then open and close its GUI so it starts": do that. Robots instead click the soft mallet twice (off, then on), which
makes it check; that needs a toggling mallet (the default mode).

**F1. Counting.** Page 2 should show the stock of your listed products and page 3 your seeds, with real drawer
counts. Page 6 should say "ok" for each farm (its request pipe found).

**F2. Manual mode (no robots yet).** With no robot registered, the computer asks you to do each click. Make one
product fall below its `min` (set `min` higher than your stock on page 2). Within ~10 s:
1. A farm gets that crop: sub-soil blocks (if needed) then seeds arrive in its input bus.
2. The top line says e.g. "Click F1: input -> farm with a screwdriver, then press C". Click the controller with a
   screwdriver, press C.
3. The farm runs; products arrive in storage; page 1 shows it FARMING.
4. Raise the `stop` and `min` of another product with a higher priority: the system unloads the first farm (asks for
   the click to Output, then to Input) and loads the other crop.

**F3. A robot.** Build the robot (Tier 2 case, parts above), place it touching the Charger, and turn it on. Within
~10 s page 6 shows "new robot ... [Enter: register]": select it, press Enter. The robot gets its program and shows
as "up".

**F4. Spots.** On page 6, pick the robot (Left/Right) and choose "Drive robot": arrow keys move it one block north,
south, west, east; PgUp/PgDn up and down; Q/E turn it. Drive it to each spot, facing the thing it uses, and choose
"save here" for that spot:
- `charger` (facing the Charger), `base` (a cell out of the way where a robot with nothing to do waits; not the
  charger spot itself),
- `toolboxCharger`, `supply`, `refill` (facing each),
- `click:F1`, `click:F2`, ... (facing each controller front),
- `maint:M1`, ... (facing each maintenance hatch front).

Positions are the navigation map's coordinates, not F3 coordinates, so always save them with the robot there.
While you drive a robot it does no jobs: one it was doing waits and carries on from wherever you leave the robot
once you leave drive mode (Backspace, or another page). Esc never reaches the computer: Minecraft closes the
screen with it, so nothing here uses it (an arrow key cancels an edit on page 2, Backspace a prompt or drive mode,
Ctrl+Q leaves the editor). The numpad types digits everywhere, and in drive mode 8 / 2 / 4 / 6 move, 9 goes up, 3 down.

**F5. Robot clicks.** Repeat F2: this time the robot does the clicks. Watch page 4 (jobs) and page 1. If the robot
bumps into something it didn't know about, it marks it and goes around.

**F6. Maintenance.** Break and replace a farm's controller (it comes back with all 6 problems, switched off; put its
two covers back). The robot should: fetch the toolbox from the Battery Charger, fix the hatch, mallet the controller
on, check the signals are off, and put the toolbox back. Page 5 shows an alert if it had to use duct tape (it
shouldn't).

**F7. A full planner run.** Set realistic `min`/`stop`/`priority` for 4-5 products across both farms and leave it for
an hour. Then tell me the world name: I read `/ifarm/log.txt`, `/ifarm/state.lua` and `/ifarm/config.lua` from the
save to check what it did.

### G. Moving to the server

1. **Internet first.** The server's settings decide whether the internet card works. Before building anything there,
   run the old `net_fetch` test (tests/SETUP.md, Part 2) on an OpenOS computer on the server. If it fails, tell me:
   there's an install-from-floppy fallback to set up instead.
2. Build everything as in C (survival recipes; same parts), flash the chips the same way (D).
3. **Config:** copy your test world's config text (it's at
   `saves/<world>/opencomputers/<disk>/ifarm/config.lua` on your PC), open page 7 on the server computer, and paste
   it with the middle mouse button. Then change what differs: router UUIDs and addresses (page 6), and re-save the
   spots by driving the robot (F4), because the map is different.
4. Keep the area chunkloaded (ServerUtilities) so robots don't stop mid-route.
5. Logs: on the server I can't read the files. Tell me what page 5 shows, or set up the optional gist upload later.

### Growing past 3 farms

Each farm adds 1-2 components (request pipe, transposer). A Tier 3 CPU allows 16 in total, and the computer itself
uses about 8 (graphics, screen, keyboard, disk, EEPROM, internet, wireless, Redstone I/O). Past that:
- one transposer can serve two farms if it touches both input buses (wallshared farms), or leave transposers off
  some farms (loading then waits a fixed time instead of checking the bus);
- or move to a Server Rack with a Tier 3 server: 16 components from its CPU plus 16 from each of its 3 component
  buses (64 in total).

### More robots

Add robots one at a time: build it, register it on page 6 (F3), and it starts taking jobs. To OpenComputers a robot
is a block, so robots cannot pass through each other; the controller handles that:
- routes go around the other robots, and a move that bumps into one waits a moment and tries again (it is never
  learned as a wall);
- a robot waits while another one stands at the spot it needs (supply chest, toolbox charger, a controller), and a
  robot that is idle or only waiting moves aside when another one needs its cell;
- the Charger is first come, first served: robots that need charging queue for a free charge cell in the order they
  asked, and a robot that is charged leaves the Charger at once, for its next job or, with nothing to do, for a
  free park cell. A robot with nothing to do joins the queue when it falls below 75% and charges to 95%;
- page 6 lists `charger2`, `base2`, ... for each extra robot. Save a charge cell on another side of the Charger (it
  charges every robot touching it; keep the power side free) so more robots charge at once, and a park cell per
  robot so each has somewhere to wait. With one charge cell they simply take turns (a charge takes seconds).

The log shows each wait and step-aside ("waits for supply (robot ... there)", "waits its turn for the Charger",
"is charged and leaves the Charger", "steps aside for robot ..."). A robot
that waits more than 15 minutes for a spot gives up the job with an alert naming the robot in the way.

### Performance log

The main computer writes `/ifarm/perf.log` (rotated at 64 KB to `perf.old.log`): a header line, a `# hardware:` line a few
seconds after boot, then one line a minute. In single player it is in the world save, in the folder of the main
computer's hard disk (`saves/<world>/opencomputers/<disk address>/ifarm/perf.log`); on a server you can't read it, so
read the Performance block on page 6 instead. Every ten minutes it adds `# tasks` and `# component calls` lines.
Columns (memory in KB, times in ms, "min" and "max" since boot or over the last minute as named):

| Column | Meaning |
| --- | --- |
| `uptime_s` | seconds since the computer started |
| `free_kb`, `min_free_kb`, `total_kb` | free memory now, the lowest free memory seen since boot (sampled every 10 s), installed memory |
| `used_low_kb` | the least memory in use during that minute: about what the program really holds (OpenComputers lets no program force a garbage collection, so garbage counts until Lua frees it on its own) |
| `components` | components the computer sees (a T1 CPU allows 8, T2 12, T3 16) |
| `energy_pct` | the computer's energy buffer |
| `worst_task`, `worst_task_ms` | the task with the longest single run of CPU time in the last minute |
| `lag_max_ms` | the most a timer or sleeping task started after its due time in the last minute |
| `poll_*`, `planner_*` | average and longest `stock.poll` and `planner.pass` in the last minute (real time) |
| `calls_per_min` | component calls per minute |
| `robot_min_free_kb` | per robot (`address start=lowest free memory`) |

### Trying lower tiers

What the simulator measured, running the real program (`sim/hardware_report.md` has the full tables). Treat these as
a starting point; the in-game perf log is what counts.

| Part | 2 farms (your test world) | 10 farms, 3 robots |
|---|---|---|
| Main computer memory | 1 x Tier 3 (768 KB) passes with ~140 KB free; 2 x Tier 2 the same | 1 x Tier 3.5 or 2 x Tier 2.5 (1024 KB); 768 KB runs out |
| CPU | Tier 3 (about 12-13 components) | 29 components: a Tier 3 server with component buses, or share transposers |
| Hard disk | Tier 2 (a Tier 1 holds the program but leaves little room for logs and updates) | Tier 2 |
| Graphics card + screen | Tier 2 or 3 | Tier 2 or 3 |
| Robot memory | 1 x Tier 1 | 1 x Tier 1 |

A ladder to try in the test world, one step at a time, each for at least 20 minutes of normal running (loads,
swaps, a maintenance fix), checking page 6 and `perf.log` between steps:
1. Main computer 2 x Tier 3.5, robot 1 x Tier 1 (the start).
2. Main computer 1 x Tier 3.5.
3. Main computer 1 x Tier 3.
4. Main computer 2 x Tier 2.
Stop at the first step where `used_low_kb` rises above about 85% of `total_kb` or the `perf:memory` alert appears,
and go back one step. Then send me the `perf.log` files (they say which memory was in), so I can correct the
simulator's numbers.

To find out what the system needs, try cheaper parts (a lower RAM or CPU tier, fewer components), let it run for
a while, and send me `perf.log` (and say which parts were in the computer). Page 6 shows the same numbers live, and
raises the alerts `perf:memory` (memory the program holds above 85%) and `perf:lag` (timers running more than 2 s late).

Free memory itself swings a lot: Lua leaves garbage lying around until its collector runs, so `min_free_kb` can
dip to almost nothing and jump back. That is normal and no risk (Lua collects before an allocation would fail).
The figure that matters is `used_low_kb`, and the "mem" figure at the top of the screen is free memory without the
garbage, so it stays steady.

### Updating

Page 6, "Check for update", then "Install update" (the computer restarts). Robots pick up the new program when they
restart: "Restart all robots" on the same page.

### The robots' map

The main computer keeps the map the robots learn (walls they bumped into, cells they flew through) in its saved state,
so it survives restarts and soft resets. A wall is only forgotten when a robot stands in that cell, and routes go round
known walls, so after you take blocks away (a rebuild, a new shortcut) the robots keep going round the gap. Page 6,
"Forget the learned map" (the row shows how many walls are known; Enter twice) wipes it; the robots learn it again as
they go. A hard reset wipes it too.

### Resetting

Page 6, section "Reset". Both need several Enters on the same row, each with its own warning (moving off the row starts
over):

- **Soft reset** (Enter 3 times): the program forgets what is in every farm and which mode each is in. Waiting farm
  clicks are cancelled (a robot doing one stops). Your config, robots, spots, the navigation map and any maintenance
  job stay.
- **Hard reset** (Enter 4 times): everything goes back to its defaults. `config.lua` becomes a copy of the example
  (yours is kept as `config.before-reset.lua`), and the saved state is wiped (farms, jobs, navigation map, alerts). The
  robots restart and come back unregistered, then the computer restarts. The logs are kept.

Either way a red line at the top then says what to do, and nothing loads until you have done it:
1. Turn the computer off.
2. Empty every farm into storage: seeds, sub-soil blocks, products.
3. Set every controller to input mode.
4. After a hard reset, also take the tools and toolboxes out of the robots: the toolbox into the toolbox charger,
   screwdrivers, soft mallets and tape into the supply chest.
5. Turn the computer on. On page 6, choose "Reset done" (Enter twice).
6. After a hard reset, set up again: the config (E), register the robots (F3), save the spots (F4).

To unload a single crop instead, give it `disabled = true` under `crops` in the config: its farm unloads at once
(the screen asks for the clicks to output, "step 1 of 2"), and deleting the line lets it load again.

---

## Part B: AE2

The planner, farms, robots and maintenance stay exactly the same. Only counting and sending change.

**B1. Reading the network.** Place an **Adapter** touching your ME Controller (or an ME Interface), joined to the
computer by OC cable. If you have several, the config can name one (`ae2.controller = "address"`).

**B2. Your drawers.** Put an ME Storage Bus on each drawer controller (Storage Drawers counts correctly through AE2).

**B3. Each farm's input bus.** Instead of the request pipe:
1. An ME cable (with a channel) touching the input bus's FRONT face.
2. An **ME Export Bus** on that cable, pointing at the input bus.
3. An **Adapter** touching that cable block, joined to the computer by OC cable.
4. No Speed Cards in the export bus: then each export moves exactly 1 item, so loads are exact. (A 361-seed load
   takes about 2 minutes. With Speed Cards it's faster but moves in steps of 8/32/64, so the load is rounded down;
   tell the config with `exportPerCall`.)

The system sets each export bus to "redstone controlled, needs signal" so it doesn't fill the input bus on its own.

**B4. Config.** On page 7:
- `storage = "ae2"`,
- per farm: `exportBus = "<address of the me_exportbus component>"` (page 6 lists it; the first 8 characters are
  enough) and `exportSide = "<direction from the cable to the input bus>"` ("north", "up", ...),
- remove the `inputPipe` lines (or leave them; they're ignored with AE2).

**B5. Test** with F1, F2 and F5 again: counts on page 2, a load arriving in the input bus, the robot clicks.

The output bus can stay on Logistics Pipes, or use an ME Import Bus into the network: the system only reads totals.
