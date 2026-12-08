# if-farm: plan

An OpenComputers system that runs every crop in GregTech: New Horizons Industrial Farms. You set a minimum, a stop
level and a priority for every crop product. The system decides which crop each farm grows, swaps seeds and sub-soil
blocks in and out, sends robots to change farm modes and fix maintenance, and makes extra seeds as farms grow.

Pack versions this is written against: GTNH 2.9.1 (CropsNH 2.0.142, GregTech 5.09.54.275, OpenComputers
1.12.71-GTNH, Logistics Pipes 1.5.39-GTNH, Storage Drawers 2.2.31-GTNH, AE2 rv3-beta-1104-GTNH).

Status: first version built (see ARCHITECTURE.md, INSTALL.md); passes the simulator, not yet tested in game.

---

## 1. What the design relies on

Everything here was read from the mod jars (class names given) or tested in game. Section 15 lists what still needs a
test.

### Industrial Farm (`MTEIndustrialFarm`, `BlockSeedBed`)

- One crop per farm. Three modes, cycled by a screwdriver click or the GUI button, always in this order:
  **Input -> Farm -> Output -> Input**. Nothing else in the pack can set or read the mode: no cover, no OpenComputers
  driver (every jar was searched for callers of `setMachineMode`).
- **Input mode** loads seeds from the input bus, every 5 ticks, up to the farm's capacity. It loads one crop only. If
  the crop needs a sub-soil block it takes one block per seed, and loads `min(seeds, blocks)`.
- **Farm mode** runs a 100-tick cycle. Output goes to the output bus every cycle.
- **Output mode** finishes the current cycle, then pushes all seeds and their sub-soil blocks to the output bus at
  once (tested in game). Leaving Farm mode throws away part-made drops, under one item of each drop.
- Capacity per tier = (2 * (3 + 2 * tier) + 1)^2: MV 225, HV 361, EV 529, IV 729. Every seed bed and upgrade must be
  the same tier. Output scales with the number of seeds loaded; a part-full farm works.
- Some crops need a minimum seed bed tier (Platina: HV). Light and soil are ignored; only the sub-soil block counts.
- Power: base `VP[tier]` (HV 480 EU/t), plus 125% per Growth Acceleration Unit and 50% for the Fertilization Unit.
  HV with both is **1,320 EU/t**. One HV energy hatch takes 2 A = 1,024 EU/t, so **each HV farm needs two HV energy
  hatches** (or one EV hatch with EV glass). Input and Output modes use no power.
- Out of water: the farm stops. Out of enriched fertiliser with a Fertilization Unit: the farm stops ("Not enough
  Enriched Fertilizer"). Regular fertiliser isn't accepted with that unit.

### A mode change wakes nothing (`MTEIndustrialFarm.setMachineMode`, CropsNH 2.0.142)

GregTech's `MTEMultiBlockBase.setMachineMode` calls `scheduleRecipeCheckImmediate()`; the Industrial Farm overrides it
without that call (still so on CropsNH master and 2.1.1; GTNH 2.9.2 ships the same 2.0.142 jar), and it has no periodic
checks (`doPeriodicChecks` false). So after a screwdriver click an idle farm checks nothing until something else does:
a hatch whose contents change (`MTEHatch.notifyWatchers`, which is why input mode loads by itself), switching it on
(`hasWorkJustBeenEnabled`), or its GUI (marks the inventory changed). A running farm re-checks at the end of each
cycle, so farm -> output while farming works. The controller adds a "kick" to the last click of a change to farm
mode, and to output mode when the farm never started: robots click a soft mallet twice (GregTech tool mode 0 toggles,
1 only enables, 2 only disables), manual prompts say to open and close the GUI. Restart jobs check the farm is
really off before their mallet click, so a toggling mallet never switches a running farm off.

### Clicking with a robot (`BaseMetaTileEntity.onRightclick`)

- A screwdriver right-click on a machine reaches `onScrewdriverRightClick` from a robot (tested: `tests/ifmode.lua`
  cycles the mode, no sneaking). The click also goes to any cover on the clicked face, so **the click face must have
  no cover**. Covers can't go on a controller's front face anyway (`MTEMultiBlockBase.allowCoverOnSide`).
- A GregTech tool that breaks disappears. The click that breaks it still works.
- OpenComputers reports the screwdriver's wear as a percentage (tested), so the robot can see when it's about to break.

### Maintenance (`MTEHatchMaintenance`, `CoverNeedMaintainance`)

- The hatch accepts robots by name: fake players are refused unless the name ends in `.robot` (OpenComputers' robot
  name format is `$player$.robot`).
- A right-click on the hatch's **front face** fixes problems only when holding a **toolbox** (GregTech or IC2: each
  tool inside fixes its own problem) or **duct tape** (one roll fixes everything). A single tool only opens the GUI.
- The GregTech toolbox has tool slots (wrench, wire cutter, screwdriver, soft mallet, hard hammer, crowbar, soldering
  iron), 6 general slots (solder goes here) and a battery slot. The battery charges tools inside only while the toolbox
  ticks in a player's inventory; robots probably don't tick it (test 15.4). The soldering iron needs over 1,000 EU and
  uses 10,000 EU per fix.
- The **Needs Maintenance cover** gives an on/off redstone signal when the problem count passes a threshold you set. It
  doesn't say which tools are needed. It must sit on the controller, and not on the front face. It sends its signal into
  the block next to the covered face, and on a formed farm the controller's other faces sit against casings, so no cable
  could pick it up.
- The **Wireless Maintenance Detector** cover (`CoverWirelessMaintenanceDetector`) does the same job but sends the
  signal on a wireless frequency (optionally private to the player). An **Advanced Redstone Receiver** cover on any
  GregTech block elsewhere turns that frequency back into redstone. So the detector can sit on a hidden controller face
  (you reach covers there by sneak-right-clicking that side), and the receivers sit beside the main computer.

### Storage and counting (Storage Drawers, Logistics Pipes, AE2, OpenComputers)

- A drawer read as a plain inventory shows at most one stack per slot (`InventoryStack.syncOutStack`). So an
  OpenComputers transposer can't count drawers.
- Logistics Pipes (`StorageDrawersInventoryHandler`), ProjectRed and AE2 (Storage Drawers ships its own AE2 handler)
  all see the true counts.
- Logistics Pipes pipes are OpenComputers components (`LogisticsTileGenericPipe` implements OC `Environment`). In
  1.5.39 the component has a single method, `getPipe()`; the object it returns carries the commands. A request pipe
  offers `getAvailableItems()`, `getItemAmount(item)` and `makeRequest(item, amount)`, which delivers to the inventory
  the pipe touches. Item identifiers expose the registry name, meta and NBT (`getTagCompound`), so seeds of different
  crops are told apart.
- `getPipeForUUID(uuid)` (reaching another pipe through the cabled one) needs a CC Remote Control Upgrade in the
  cabled pipe, which has no recipe in GTNH. So every farm's request pipe is cabled to the main computer with OC cable
  (LP pipes don't carry the OC network). Each one counts against the computer's component limit.

### Seed Generator (`MTESeedGenerator`, `MTEBasicMachine`)

- 2 input slots: the seed, which is **not used up**, and the catalyst (53 of your 156 crops need one per copy). It
  copies every 160 ticks at 30 EU/t (40 ticks at HV) while it has enriched fertiliser (36 mB per stat point, 3,348 mB at
  31/31/31) and the catalyst.
- Automation can only take items from a basic machine's **output** slots (`allowPullStack`). So the original seed can't
  be pulled back out by pipes, transposers or robots. So seed making stays with you; the system tells you what to make
  (section 9).

### Robots (OpenComputers config)

- Robots fly up to 8 blocks above a solid block (`limitFlightHeight=8`). EEPROM: 4 KB of code, 256 bytes of data.
  Internet filter allows public addresses. Item NBT is readable (`allowItemStackNBTTags=true`), so a robot with an
  inventory controller and a data card can see which slots of its toolbox are full.
- One Charger charges every robot touching it. By default it needs a redstone signal; right-clicked once with a
  screwdriver or wrench it inverts (`invertSignal`) and charges at full speed with none (speed = (15 - signal) / 15).

---

## 2. Hardware layout

### Per farm

| Part | Where | Why |
|---|---|---|
| Click spot | Air block in front of the controller's front face | Where a robot stands to click |
| Maintenance spot | Air block in front of the maintenance hatch's front face | Where a robot stands to fix |
| Wireless Maintenance Detector | Any controller face except the front | Sends "needs maintenance" on the farm's own frequency |
| Advanced Redstone Receiver | On a GregTech block (e.g. a machine hull) beside the main computer, one per frequency | Turns the frequency back into redstone, wired into the bundled cable (one colour per farm, 16 per cable) |
| LP request pipe | Touching the input bus | The main computer requests seeds and blocks into the bus |
| LP basic pipe | Touching the output bus | Products, and returned seeds and blocks, go back to storage |
| Transposer (optional) | Touching the input bus and the input hatches | Checks the bus is empty; warns before fluids run out |
| 2nd HV energy hatch | Anywhere a hatch is allowed | 1,320 EU/t needs more than one 2 A hatch |

Wallshared pairs share one maintenance hatch, so one maintenance spot serves both farms. Each controller still needs
its own Needs Maintenance cover and frequency (a controller keeps its own problems, and the cover reports only those),
and its own click spot. In the config that is one maintenance group per farm, the groups sharing the hatch's spot.

### Storage

- About 404 drawer slots for your current 156 crops: 156 seed types, 206 different drops and 42 sub-soil blocks.
  That's about 101 2x2 drawers, so 3 drawer controllers at 50 drawers each (2 would hold 400 slots, just short). Drawers have one set of
  upgrades everywhere, including void upgrades, so one number sets capacity for all.
- Each drawer controller gets an LP chassis with a **Provider** module (requests can take from it) and a
  **Polymorphic Item Sink** (items go back to the drawer that already holds them).
- One overflow chest with a default-route Item Sink catches anything that has no drawer yet, and raises an alert.

### Robot base

- One Charger, inverted with a screwdriver so it needs no redstone. Up to 5 robots charge at once (one face takes the
  power cable); more wait their turn, or use a second Charger.
- A **toolbox charger** (GT Battery Charger): the shared pool of toolboxes. Starts with 1; put another toolbox in
  and the system uses it too.
- A supply chest: screwdrivers, soft mallets, duct tape. A transposer touching it lets the main computer count
  what's left. Two ways to keep it stocked, chosen in config:
  - **Manual:** you fill it.
  - **Logistics Pipes:** an Active Supplier pipe on the chest keeps it topped up from storage.

  Either way there's a minimum per item, and an alert when the chest falls below it.
- A "toolboxes to refill" chest for toolboxes that have lost a tool (or they stay in the charger, flagged on the
  screen, if you prefer).

### Main computer

Tier 3 case, tier 3 CPU, 2 sticks of tier 3.5 memory, hard disk, tier 3 graphics card with a tier 3 screen (several
blocks wide for the status screen), keyboard. Cards: internet card, wireless network card (tier 2), redstone card
(tier 2) or a Redstone I/O block for the bundled cable from the maintenance receivers, data card (tier 2: hashes for updates). An OC cable
touches one LP pipe; the program reaches every other LP pipe through it. The EEPROM holds our boot code, not Lua BIOS.

### Robots

Case with: CPU, 1-2 memory sticks, EEPROM (our network loader), wireless network card, data card (tier 1, to read
toolbox NBT); upgrades: inventory upgrade, inventory controller upgrade, navigation upgrade (map crafted in, covering
the farm area). No hard disk, no screen. I'll confirm the exact case tier and slot fit in the assembler before you
build them.

---

## 3. Items: Logistics Pipes now, AE2 later

The program talks to storage through one small interface, so switching to AE2 later means a new backend, not new
logic.

```
stock.list()                 -> { [itemKey] = count }      every item in storage, true counts
stock.count(itemKey)         -> count
stock.send(itemKey, n, dest) -> ok                         deliver n items to a destination (a farm's input bus)
```

`itemKey` is `registryName:meta`, plus the crop id for seeds (from the NBT), e.g. `cropsnh:genericSeed:0#cropsnh:tine`.

- **Logistics Pipes backend:** `list` = `getAvailableItems()` on any request pipe, polled every 10 s by default.
  `send` = `makeRequest` on the destination's request pipe, which is cabled to the main computer. Destinations are set
  up once on the status screen, by noting each request pipe's router UUID.
- **AE2 backend (later):** a storage bus on each drawer controller (true counts through Storage Drawers' own AE2
  handler). `list` comes from the ME network, and `send` uses an export bus per destination, driven from
  OpenComputers.

---

## 4. Software

No OpenOS and no Lua BIOS. Everything is our own code, loaded from GitHub.

### Main computer

- **EEPROM boot code** (under 4 KB): finds the hard disk, loads `/boot.lua`, and runs it. Holding a key during boot
  opens a recovery console (Lua prompt, file list, "download latest code", "reset config to last good").
- **Runtime:** our own module loader, one event loop over `computer.pullSignal`, timers, and cooperative tasks
  (coroutines). No multitasking library needed.
- **Modules:**

| Module | Job |
|---|---|
| `store` | State saved to disk after every change (write a temp file, then rename), loaded at boot |
| `config` | Reads and checks the config file; points at the bad line instead of running with it |
| `crops` | The crop table: drops, sub-soil options, catalysts, minimum seed bed tier, max stack sizes |
| `stock` | Counting and sending items (section 3) |
| `farms` | One state machine per farm (section 5) |
| `planner` | Decides which crop goes where, and when to swap (section 6) |
| `jobs` | Robot job queue and dispatch (section 7) |
| `robots` | Wireless protocol, robot code delivery, heartbeat |
| `nav` | The learned obstacle map and A* routes |
| `maint` | Reads the maintenance signals |
| `seeds` | Seed and sub-soil targets, the reserved seed, "make more" alerts (section 9) |
| `ui`, `editor` | Status screen with forms; built-in text editor for the config file |
| `update` | Pulls new code from GitHub (manifest with hashes) and sends robots theirs |
| `log` | Ring buffer on disk, shown on the screen |

### Robots

- **EEPROM:** a network loader (about 1.5 KB). On start it announces itself over wireless, receives the robot program
  from the main computer, and runs it from memory. Updating a robot means restarting it.
- **Robot program:** runs commands from the main computer: move along a route, click a face, equip an item, take from
  or put into a chest, read its inventory, report energy, position and tool wear. It never decides anything itself.
- **Robot journal:** the robot keeps its last command's id and whether it finished in the EEPROM's 256 data bytes.
  After a crash or reboot on either side, the main computer asks, so a click is never done twice or lost.

### Protocol

Wireless messages on one port, each with a sequence number and an acknowledgement. Commands: `route`, `click(face)`,
`equip(slot)`, `takeFrom(side, item, n)`, `putInto(side, slot, n)`, `status`, `abort`. Long commands such as `route`
can be interrupted between steps by `abort`. A click is atomic: it finishes, then the abort takes effect.

---

## 5. Farm state machine

Each farm has a tracked mode, which the program updates only on evidence, and a state:

```
EMPTY ──load──> LOADING ──bus empty──> STARTING ──first output──> FARMING
  ^                                                                  │
  └──── RESETTING <──seeds back── UNLOADING <──────── stop/swap ─────┘
```

1. **LOADING** (farm in Input mode): `send` sub-soil blocks, then seeds, up to `min(seed stock, capacity, free
   blocks)`. Done when the seed count in storage has dropped by that many and the input bus is empty (transposer), or
   after a set time without a transposer.
2. **STARTING:** a robot clicks Input -> Farm. Confirmed when the first products reach storage.
3. **FARMING** until the planner stops or swaps it.
4. **UNLOADING:** a robot clicks Farm -> Output. Done when the seeds and blocks are back in storage (their counts are
   back up). That takes up to one 5 s cycle plus travel time.
5. **RESETTING:** a robot clicks Output -> Input. The farm is EMPTY and ready to load.

A swap is UNLOADING -> RESETTING -> LOADING -> STARTING: three clicks. If the next crop is already known, the same
robot does all three in one visit.

**When the evidence doesn't match.** If seeds don't come back within the timeout after a click to Output, the farm was
probably in another mode. The program works out which from what happens next (products appearing = Farm, the bus
draining = Input), and corrects the tracked mode. If that's still unclear after two tries, it stops using that farm and
asks you to check it.

**Tier changes:** you edit the farm's tier in config. On the next load the program compares how many seeds the farm
took with the expected capacity, and warns if they differ.

---

## 6. Planner

### Per resource (every product)

| Setting | Meaning |
|---|---|
| `min` | Below this, the resource is **needed** |
| `stop` | A needed resource stays needed until it reaches this |
| `priority` | Higher numbers win |

Levels can be counts or a percentage of drawer capacity. Capacity = (stacks per drawer slot, one number for all your
drawers) x the item's max stack size. A resource with `min = 0` never causes a planting.

### Per crop

- A crop is **needed** while any of its resources is needed. It stays needed until **every** resource with
  `min > 0` reaches its stop level.
- Its priority is the highest priority among its needed resources.

### Each planning pass (after every stock poll)

1. List needed crops, highest priority first.
2. For each, skip it if it's already running, has no seeds, has no free sub-soil blocks, or needs a higher seed bed
   tier than every free farm.
3. Give it the largest free farm, or the one that best fits its seed count, of a high enough tier.
4. **Preemption:** if no farm is free, compare with the lowest-priority running crop. If the new crop's priority is
   higher, that farm is swapped. The same goes for sub-soil clashes: if the new crop needs blocks a running crop holds,
   and that crop has lower priority, it's swapped out.
5. **Filling idle farms:** with no needed crops left, free farms grow the highest-priority crops whose drawers aren't
   full yet. A crop counts as full once any of its wanted products holds 90% of its drawer slot (waiting for all of
   them would overfill the fast ones; the rest of the slot takes what the farm makes before it is switched over); it
   is then swapped for the next. Farms with nothing to grow are unloaded and sit
   empty, using no power.
6. A guard stops a just-started crop being swapped straight away: 1 minute by default. One global setting, which any
   crop can override with its own value (0 turns it off). Maintenance never waits for the guard.

Rules held at all times: one farm per crop; one set of each sub-soil block in total; a crop can only take as many seeds
as there are free blocks.

---

## 7. Robots and jobs

### Jobs

| Job | Priority | What the robot does |
|---|---|---|
| Fix maintenance | Highest | Collect a toolbox from the charger (unless carrying one), go to the hatch, click with the toolbox; if the signal stays on, click once with duct tape; soft mallet the controller if the farm is off; return the toolbox unless more maintenance is queued |
| Farm clicks (unload, reset, start) | By the crop's priority | Go to the click spot, click |
| Get a screwdriver | Before any click, when needed | Go to base, take one |
| Return toolbox | After maintenance, or when its battery is low | Put it back in the charger (or the refill chest if a tool is missing) |
| Restock duct tape | When low | Go to base, take tape |
| Charge | When energy is below 30% | Go to the Charger, wait until full |

- One queue for all jobs. Each job goes to the robot that can finish it soonest (route length plus that robot's
  queue).
- Jobs are chained: a robot goes from job to job without going home in between. New jobs can be added while it works.
- A higher-priority job interrupts the current one between steps (never mid-click). The interrupted job goes back in
  the queue with its state, so nothing is left half done. Example: a robot is on its way to unload farm 3, and farm 1
  needs maintenance. It goes to farm 1 first, then carries on to farm 3.
- Adding a robot: place it, register it on the screen, and the scheduler uses it.

### Tools

- **Screwdriver:** used until it breaks. Before each click the robot checks its tool slot. If it's empty, or the click
  fails, it fetches a new one from base first. No worn tools ever go back into a chest.
- **Toolbox:** shared, kept in the charger. The robot reads its NBT to see which tool slots are full and how worn
  each tool is, and the charge of its battery. A toolbox missing a tool goes to the refill chest and the screen shows
  which tool to replace; the system picks another from the charger if there is one. Duct tape covers anything the
  toolbox can't fix. (The iron does recharge inside a robot, test 15.4.)
- **Soft mallet:** carried for restarting farms that switched themselves off; replaced from the supply chest when it
  breaks, like the screwdriver.

### Getting around

- The navigation upgrade gives each robot its exact position.
- The main computer plans routes with A* over a map of known blocked spots. A failed move marks that spot as blocked,
  and the route is planned again. The map is saved, so robots learn the area over time.
- Spots (each farm's click spot and maintenance spot, the base, the Charger, the chests) are set once on the screen:
  drive a robot there and press "save here".
- Several robots: to OpenComputers a robot is a block, so a move into another robot fails as "solid", exactly like
  a wall (`WorldAware.blockContent`; only living entities and minecarts give "entity"). The main computer knows where
  every robot stands and is heading, so it routes around them, treats a failed move next to one as "wait and try
  again" (never a wall), and lets one robot at a time use a spot; idle or waiting robots step aside when asked.
  The Charger is first come, first served, and a charged robot leaves it at once (for its next job, or a park cell
  when it has none). `charger2`, `base2`, ... give each robot its own charge and park cell.
  Simulated in `sim/scenarios/robots_traffic*.py` (3 robots, full-size base); the old code jammed there.

---

## 8. Maintenance in detail

1. A farm's Wireless Maintenance Detector turns on. Its receiver beside the main computer lights its colour on the
   bundled cable, so the program knows which hatch.
2. A "fix maintenance" job goes into the queue at the highest priority, once per hatch (wallshared pairs share one).
3. The robot collects a toolbox from the charger if it isn't carrying one, goes to the maintenance spot and clicks
   with the toolbox.
4. It clicks once with duct tape if the toolbox couldn't fix everything (missing or flat tool), soft-mallets the
   controller if the farm switched itself off, waits a few seconds and re-reads the signal (it's not trusted
   mid-job). Then it returns the toolbox, unless more maintenance is queued.
5. If it's still on after that, the farm is marked faulty and you get an alert.

---

## 9. Seed making (by you, guided by the system)

The Seed Generator can't be run automatically (section 1), so seed making stays manual. The system's job is to tell
you exactly what to make, and to keep working with what it has meanwhile.

- **Seed target per crop:** the capacity of the largest farm the crop can run in (its seed bed tier allowed), plus the
  reserved seed: 362 for an HV farm, so a crop with exactly 361 asks for one more. When a farm's tier goes up, the
  targets go up.
- **Sub-soil target:** for crops that need a block, as many blocks as that crop's seed target. Crops sharing a block
  share one set, sized for the largest of them.
- **The reserved seed:** the program never loads a crop's last seed into a farm. One always stays in storage for you to
  take to the Seed Generator. Loading uses `min(seeds - 1, capacity, free blocks)`.
- **Alerts:** "Make N more Tine seeds" and "Need N more tin blocks" appear on the screen beside the toolbox and supply
  alerts, highest-priority crops first. They clear once storage reaches the target.
- **Meanwhile** farms keep running with the seeds there are: a part-full farm still works, just slower. Seeds you add
  later go in at the crop's next load.

For scale: filling 156 crops to 361 seeds is about 55,000 copies. That's about 31 hours on one HV Seed Generator
(2 s a copy) and about 185,000 buckets of enriched fertiliser. Doing the highest-priority crops first gets most of the
benefit early.

---

## 10. Config and status screen

The config is one plain text file (a Lua table) on the main computer's disk:

```lua
drawerStacksPerSlot = 8 * 16,      -- one number for all drawers (base stacks x upgrade)
pollSeconds = 10,
guardMinutes = 1,                  -- global; a crop can set its own (0 = off)
supplies = { mode = "manual",      -- or "lp" (Active Supplier keeps the chest stocked)
  min = { screwdriver = 4, softMallet = 1, ductTape = 16 } },
toolboxCharger = { x = .., y = .., z = .., face = "up" },   -- the shared toolbox pool
farms = {
  { name = "F1", tier = 3, clickSpot = {x=.., y=.., z=.., face="north"}, maintSpot = "M1",
    inputPipe = "uuid...", maintColour = "white" },   -- maintColour: the receiver's colour on the bundled cable
  ...
},
robots = { "robot address...", ... },
resources = {
  ["Tine Twig"] = { min = 2000, stop = 20000, priority = 50 },
  ["Rose Red"]  = { min = "5%", stop = "50%", priority = 10 },
  ...
},
crops = {
  ["Platina"] = { guardMinutes = 5 },   -- per-crop overrides
},
```

Status screen pages:

- **Overview:** each farm (crop, mode, state, seeds loaded, time running), each robot (position, energy, current job),
  alerts.
- **Resources:** stock against min and stop, priority. Every value can be edited in place.
- **Seeds:** seed stock against target, sub-soil blocks against target, free and in use, and what to make next.
- **Jobs:** the queue, and who has what.
- **Setup:** add a farm, change a tier, register a robot, set spots, drawer capacity, timings.
- **Config editor:** the whole config file as text. On save it's checked, and errors are shown by line.
- **Log.**

---

## 11. Crop data

`tools/build_crops.py` (runs on a PC, not in game) builds `data/crops.lua` from CropsNH's data dumps and a Recipe
Export item list. For each crop: crop id, seed item key, drops (item keys, names, max stack sizes), sub-soil options
(item keys), Seed Generator catalysts (shown in the "make more" alerts), minimum seed bed tier. Rebuilt when the pack updates.

---

## 12. Growing the system

- **Add a farm:** build it, place its pipes, its Wireless Maintenance Detector (new frequency) and a receiver for that
  frequency, then add it on the Setup page (tier, spots, request pipe, maintenance colour).
- **Upgrade a farm's tier:** change the tier on the Setup page. Capacity, seed targets and power checks follow.
- **Add a robot:** build it with the same EEPROM, place it near base, register it.
- **Move to AE2:** set `storage = "ae2"` and register the export buses. Nothing else changes.

---

## 13. Alerts

Shown on the screen and written to the log:

- Farm stopped: no output in Farm mode for several cycles (power, water, fertiliser).
- Fluids low in an input hatch (with a transposer).
- Maintenance not fixed after toolbox and duct tape.
- Duct tape used (it should never be needed: says which farm and what the toolbox lacked).
- Toolbox missing a tool or a tool nearly worn out; toolbox battery not charging; supply chest below its minimum.
- Robot not answering, stuck (no route), or low on energy with the Charger busy.
- Items in the overflow chest (they need a drawer).
- Farm took fewer seeds than its tier says (tier in config wrong?).
- Make more seeds of a crop, or get more of a sub-soil block (section 9).

---

## 14. Build phases

1. **In-game tests** (section 15), in the creative world.
2. **Crop data** generator and config format.
3. **Main computer core:** boot code, runtime, state saving, a basic status screen, config editor, updater.
4. **One farm, LP backend:** counting, sending, the farm state machine, with clicks done by hand on prompt.
5. **Robots:** loader, robot program, protocol, routes, the job queue. Robots do the clicks.
6. **Planner:** thresholds, priorities, preemption, idle filling.
7. **Maintenance, tools and charging.**
8. **Seed and sub-soil targets** and their alerts.
9. **Scale:** 10 farms, several robots, then the AE2 backend.

Each phase ends with a test in the creative world before the next starts.

---

## 15. In-game tests still needed

| # | Test | Decides |
|---|---|---|
| 15.1 | An OC cable touching an LP pipe makes it a component; `getAvailableItems()` shows true drawer counts, and seeds of different crops as separate items | The LP backend works at all |
| 15.2 | `makeRequest` on a farm's cabled request pipe delivers to the input bus | How seeds and blocks reach a farm |
| 15.3 | A robot with a navigation upgrade reports its position; moves fail cleanly against blocks | Routing |
| 15.4 | A GregTech toolbox in a robot's inventory: does its battery recharge a soldering iron inside? | Whether duct tape is needed for soldering |
| 15.5 | A robot clicking a maintenance hatch's front face with a toolbox, then with duct tape, clears problems | Maintenance |
| 15.6 | A robot reads its toolbox's NBT (inventory controller + data card) | Spotting missing tools |
| 15.7 | A transposer reads a farm's input bus and input hatch levels | Load checks and fluid alerts |
| 15.8 | The internet card on the server can fetch `raw.githubusercontent.com` | Updates from GitHub |
| 15.9 | A farm with two HV energy hatches runs in Farm mode without power loss | Power |
| 15.10 | Several robots charging at one Charger | Base layout |
| 15.11 | A Wireless Maintenance Detector on a hidden controller face, and an Advanced Redstone Receiver on its frequency, light a bundled cable colour the main computer reads | Maintenance detection |
| 15.12 | A transposer counts the supply chest | Supply alerts |
| 15.13 | A robot with a soft mallet (mode "enable only") restarts a farm that shut itself down; a Wireless Activity Detector (mode "Machine enabled", inverted) on a hidden controller face signals the shutdown | Restarting stopped farms |

I'll write a small script for each, like `tests/ifmode.lua`.

### Farms that switch themselves off (`MTEMultiBlockBase`, `BaseMetaTileEntity`)

A multiblock calls `stopMachine`, which also calls `disableWorking()`, in three cases: all 6 maintenance problems at
once (`getRepairStatus() == 0`), power loss (energy hatch can't supply the recipe), or an incomplete structure. It
then stays off until re-enabled, even after the cause is fixed. Running out of water or enriched fertiliser does NOT
switch it off: the recipe check just fails and retries. Each maintenance problem costs 10% efficiency before that; a
new problem is rolled once per ~1000 running ticks at 1 in 6000, so about one per 80 hours of running.

- **Restart:** a soft mallet click on the controller. Its tool mode 1 always enables and never disables
  (`BaseMetaTileEntity`, `sSoftMalletList`), so a robot can click any farm safely. Uses 1 durability.
- **Detect:** a Wireless Activity Detector cover on a hidden controller face (placed with the grid click like the
  maintenance cover), mode "Machine enabled", inverted: signal 15 when the farm is switched off. It goes to an Advanced
  Redstone Receiver and a bundled colour, like the maintenance signal (so up to 2 colours per farm).
- The system restarts a farm after a maintenance fix or power return, and alerts on repeated power-loss shutdowns.
- **Where the problems live:** in the controller (`mWrench`, `mScrewdriver`, ... in `MTEMultiBlockBase`), not the
  hatch. A new controller starts with all 6; a new hatch changes nothing (seen in game). Tools clicked into the hatch
  set flags there, and each tick `checkMaintenance` moves them to a controller that still needs them and clears the
  hatch. With a **shared** hatch, each fix goes to whichever controller ticks first, so when both farms need repair
  the robot must keep clicking until both farms' signals are clear.
- **Seen in game:** after a fix on a switched-off farm (all 6 problems), the signal dropped for a second and came back
  until the farm was switched on with a mallet, then stayed off. So a maintenance job is: toolbox, duct tape, soft
  mallet ("enable only"), wait a few seconds, re-read the signal, repeat if still on. The signal is never trusted
  mid-job.
- (Computronics' adapter driver also has `setWorkAllowed`, but an adapter needs the controller's only free face,
  which the robot uses.)

### Results so far

- **15.1 passed** (7 Dec 2026). `getPipe()` first, then `getAvailableItems()`: 200 Cobblestone in a drawer reads as
  200; seeds of two crops come back as separate items, each with its NBT (`crop`, `gr`, `ga`, `re`, `scan`). Every LP
  pipe touching any OpenComputers block becomes a component, not only cable: in the test a Basic Logistics Pipe under
  a Capacitor showed up (no item methods). Only the request pipes should touch OC blocks, to save component slots.
- **15.2 passed** (7 Dec 2026). `makeRequest(item, amount)` on the farm's cabled request pipe delivered 8 seeds into
  the input bus and returned `"DONE"` plus the list of requested resources. The amount must be a Lua float (`n * 1.0`):
  Lua 5.3 passes whole numbers to Java as Long, and Logistics Pipes only has a Double overload.
- **15.7 and 15.12 passed** (7 Dec 2026). One transposer read the input bus (17 slots, 5 seeds), an input hatch's
  tank (fluid name, amount, capacity) and a chest (every stack with its count). Item and tank reads work from any face
  (OC reads the inventory directly; GT's `getTankInfo` ignores the side), but items only go into a bus through its
  front face, which the request pipe needs. So a farm's input bus wants two outside faces (an edge spot): pipe on the
  front, transposer on a side.
- **15.11 passed** (7 Dec 2026, reported; the log was overwritten by a second run). Wireless Needs Maintenance Cover
  on the controller's top face (mode "1 issue", frequency 1) and an Advanced Redstone Receiver (External) on an HV hull
  touching the computer case: replacing the maintenance hatch turned the computer's redstone input on. Replacing the
  hatch (all 6 problems) also switched the farm off, which is how the shutdown rule above was found.
- **15.13 detection passed** (7 Dec 2026). Wireless Activity Detector on a hidden controller face, mode "Machine
  enabled", inverted, frequency 2, to a second receiver on another hull touching the case: switching the farm off with
  a mallet turned that input to 15, switching it on turned it back to 0. (The robot restart is still to test.)
- **15.3 passed** (7 Dec 2026). With a once-zoomed map, `getRange()` = 128. `getPosition()` gives map-relative block
  centres (x.5, y.5, z.5). A move into a block fails with "solid" and changes nothing. Flying stops at 8 blocks above
  the ground ("impossible move"), as `limitFlightHeight=8` says, so routes may climb at most 8 above the surface below.
- **15.4 passed** (7 Dec 2026). The toolbox charges its soldering iron inside a robot, about 20 times faster than in
  a player's inventory: `ItemGTToolbox.onUpdate` charges when `player.ticksExisted % 20 == 0`, and the robot's fake
  player never counts ticks, so it charges every tick. Energy only moves battery -> iron and stops when the iron is
  full (iron 100,000/100,000, battery steady at 17,280 over the watch). The robot's charger doesn't charge carried
  items, so the toolbox battery is what runs down (10,000 EU per soldering fix): alert when it gets low.
- **15.6 passed** (7 Dec 2026). `inventory_controller.getStackInInternalSlot` gives the toolbox's NBT
  (`gt5u.toolbox:Contents`, `Size` 14): each tool's slot, item id and `Damage` (the tool type: GT metatool meta), its
  `GT.ToolStats` (materials, `MaxDamage`, wear once used) and charge; solder count; the battery's `GT.ItemCharge`. OC
  also reports the toolbox's own `charge`/`maxCharge` as its battery's charge, so battery level needs no NBT parsing.
  Toolbox slots seen: 0, 1, 2, 3 tools, 4 solder, 7 battery, 8, 9 tools, 10 soldering iron.
- **15.5 toolbox part passed** (7 Dec 2026), once the click named the near face. One toolbox click on a farm with
  all 6 problems used every tool: battery 100,000 -> 89,700 EU (soldering iron 10,000, so about 100 EU for each of
  the electric wrench, screwdriver and jackhammer, which took no wear), 1 solder, and 100 damage each on the soft
  mallet (12,800 max, so about 128 fixes) and the crowbar (41,500 max, about 415). The maintenance signal went off
  and stayed off while the farm was still switched off. So a full fix costs about 10,300 EU: a 100,000 EU battery
  does about 9.
- **15.13 passed** (7 Dec 2026). After the toolbox fix, the robot clicked the controller front with a soft mallet
  (`ifmode 1`, near face named): the farm switched on, and the "switched off" signal went from 15 to 0 and stayed off,
  with the maintenance signal staying off. (The earlier report of the signal coming back after a fix on a switched-off
  farm did not happen this time.)
- **15.5 duct tape passed** (7 Dec 2026). The robot's tape click on the hatch front was accepted and used one roll
  (16 -> 15); the hatch shows the taped texture. The farm had no problems at the time, so a roll is used even when
  nothing needs fixing: the system only reaches for tape when the toolbox couldn't clear the signal.
- **Decision (Will):** using duct tape always raises an alert. It should never be needed, so a tape use means
  something went wrong (a missing, broken or flat tool, a flat toolbox battery, or a failed click); the alert says
  which farm and what the toolbox lacked.
- **15.9 passed** (7 Dec 2026, reported). Two HV energy hatches per farm, with the fertiliser upgrade and growth
  accelerator, all HV: the farm keeps running. Two HV energy hatches per farm is the standard build.
- **15.10 settled from the code** (7 Dec 2026; robots start full, so the in-game check couldn't show it). The
  Charger (`li.cil.oc.common.tileentity.Charger`) collects every robot on its 6 sides (`updateConnectors`, once a
  second) and each tick gives each of them the same charge (`chargerChargeRate=100` x speed from the redstone level,
  or full speed with no signal once it is inverted with a screwdriver), while its network has power. The power cable
  takes one side, so up to 5 robots charge at once.
- **Robot energy** (OpenComputers.cfg `power.cost`, `power.buffer`; `Robot` calls `machine.setCostPerTick(robotCost)`,
  which replaces the computer's 0.5): a running robot uses 0.25 per tick, a sleeping one (waiting in `pullSignal`) a
  tenth of that; 15 per block moved, 2.5 per turn, 10 per hunger point of tool use; and each wireless message costs
  strength x 0.05 (20 at the Tier 2 card's default 400 blocks; a robot sends its status every 10 s, so about 2 per
  second). Its buffer holds 20,000 (more with battery upgrades): hours of waiting, about 1,300 blocks of moving. 1 OC
  energy = 2.5 EU (`power.value.IndustrialCraft2=400`); the Power Converter takes at most 500 per tick (1,250 EU/t).
  Idle robots wait on the Charger. A robot built in a **creative** case is refilled to full every tick
  (`Robot.updateEntity`: tier 3 -> `changeBuffer(+inf)`), which is why the test robot never lost energy; real robots
  (tier 1-3 cases) do.

### Robot clicks name the face (`li.cil.oc.server.component.Agent.use`)

`robot.use(sides.front)` clicks the block in front but reports the click on that block's **far** face, then tries its
side faces; it never reports the face the robot looks at unless that face is given as the second argument
(relative to the robot). The maintenance hatch only accepts its front face, so every robot click is
`component.robot.use(sides.front, sides.back)` (the OpenOS `robot.use` wrapper has no face argument). Found in test
15.5: an empty-handed click returned false until the face was named.

### Toolbox charging and tools (`MTEHatchMaintenance`, `MTEBasicBatteryBuffer`, `ItemGTToolbox`)

- A GT Battery Charger charges a whole toolbox (seen in game). It takes any electric item of its tier into an empty
  slot from any side and lets anything be pulled from any side, so a robot can drop a toolbox in and take it back out
  (`inventory_controller.dropIntoSlot` / `suckFromSlot`) and read its charge first (`getStackInSlot(side, slot)`), so
  no timers are needed.
- **Decision (Will):** toolboxes are a shared pool, not one per robot. They live in a charger (or several); the
  system finds them by reading the charger's slots, so adding a toolbox to the charger is all it takes to have more.
  A maintenance job first sends its robot to collect a toolbox (the fullest one), then to the farm; afterwards the
  robot puts it back to charge, unless it has more maintenance queued. If every toolbox is out, maintenance jobs wait
  for one to come back (duct tape still works meanwhile). Starts with 1 toolbox.
- A toolbox click runs every tool slot through the hatch's normal tool check: a tool fixes its problem if it is in
  GT's list for that tool (wrench, screwdriver, soft mallet, hard hammer or jackhammer, crowbar, soldering iron) and
  can take 1 damage or 1,000 EU. So electric wrench, screwdriver and jackhammer should work (not yet tested), and the
  toolbox keeps every electric tool in it charged from its battery. Soft mallet and crowbar stay non-electric.
- Duct tape fixes all 6 problems with one roll (one roll used per click). The toolbox goes first to save tape.

---

## 16. Decisions

1. **Seed making** is manual. The system alerts what to make (seeds and sub-soil blocks), keeps one seed of each crop
   in storage for you, and uses the rest meanwhile (section 9).
2. **Maintenance detection:** the robot clicks only the controller's front face. Detection uses a Wireless Maintenance
   Detector on another controller face, read through a receiver beside the main computer (section 2).
3. **Supply chest:** both manual and Logistics Pipes Active Supplier stocking are supported, chosen in config, with a
   low-stock alert either way.
4. **Swap guard:** 1 minute by default, global, with per-crop overrides.

No open questions. Next step: the in-game test scripts (section 15).
