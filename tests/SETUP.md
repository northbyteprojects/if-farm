# Setting up the in-game tests, step by step

This builds everything the tests need, in a creative single-player world, next to your two wallshared HV Industrial
Farms. Work through the parts in order: later parts use what earlier parts built.

Words used below:

- **Right-click** a block: use it with an empty hand, unless an item is named.
- **Sneak-right-click**: hold sneak (Shift by default) while right-clicking.
- **OC**: OpenComputers.

---

## Part 0. Items to take from the creative inventory

Search each name in the creative inventory (or NEI) and take the amount shown.

**Power and cabling**

| Item | How many |
|---|---|
| Power Converter | 1 |
| Capacitor | 3 |
| Cable (the OpenComputers one) | 32 |
| A GregTech cable that can carry your farms' voltage (e.g. 1x Annealed Copper Cable) | 16 |

**Main test computer**

| Item | How many |
|---|---|
| Computer Case (Creative) | 1 |
| Central Processing Unit (CPU) (Tier 3) | 1 |
| Memory (Tier 3.5) | 2 |
| Graphics Card (Tier 3) | 1 |
| Hard Disk Drive (Tier 2) | 1 |
| EEPROM (Lua BIOS) | 1 |
| Internet Card | 1 |
| Redstone Card (Tier 2) | 1 |
| Screen (Tier 3) | 4 |
| Keyboard | 1 |
| Disk Drive (the block) | 1 |
| OpenOS (Operating System) (a floppy disk) | 1 |

**Test robot**

| Item | How many |
|---|---|
| Electronics Assembler | 1 |
| Computer Case (Creative) | 1 |
| Central Processing Unit (CPU) (Tier 3) | 1 |
| Memory (Tier 3.5) | 2 |
| Graphics Card (Tier 1) | 1 |
| Hard Disk Drive (Tier 2) | 1 |
| EEPROM (Lua BIOS) | 1 |
| Internet Card | 1 |
| Screen (Tier 1) | 1 |
| Keyboard | 1 |
| Inventory Upgrade | 1 |
| Inventory Controller Upgrade | 1 |
| Navigation Upgrade | 1 |
| Empty Map | 1 |
| Paper (to zoom the map out, Part 3) | 8 per zoom |
| Charger | 1 |
| Lever | 1 |

**Second robot** (only for the charger test, 15.10): Computer Case (Tier 1), Central Processing Unit (CPU) (Tier 1),
Memory (Tier 1), EEPROM (Lua BIOS).

**Logistics Pipes and storage**

| Item | How many |
|---|---|
| Drawer Controller | 1 |
| Any 2x2 drawers (Storage Drawers) | 4 |
| Logistics Chassis Mk2 | 1 |
| Provider module | 1 |
| Polymorphic ItemSink module | 1 |
| Basic Logistics Pipe | 16 |
| Request Logistics Pipe | 2 |
| Logistics Power Junction | 1 |
| Seeds of at least 2 different crops (any CropsNH seeds you have) | 16 of each |
| Any common item (e.g. Cobblestone) | 200 |

**Transposer, maintenance and tools**

| Item | How many |
|---|---|
| Transposer | 1 |
| Chest (any) | 1 |
| Wireless Needs Maintenance Cover | 1 |
| Advanced Redstone Receiver | 1 |
| HV Machine Hull | 1 |
| Maintenance Hatch | 1 spare |
| Field Engineer's Toolbox | 2 |
| GregTech Wrench, Wire Cutter, Screwdriver, Soft Mallet, Hard Hammer, Crowbar | 1 of each, plus 4 extra Screwdrivers |
| Soldering Iron (LV) | 1 |
| A GregTech battery that fits the soldering iron, e.g. Small Lithium Battery or Small Sodium Battery | 2 |
| Solder wire (Tin or Soldering Alloy "Wire" / "Solder" items that NEI lists for the soldering iron) | 16 |
| BrainTech Aerospace Advanced Reinforced Duct Tape FAL-84 | 16 |
| HV Energy Hatch | 2 (one extra per farm, for 15.9) |

---

## Part 1. Power for the OpenComputers blocks

OC blocks take EU straight from a GregTech cable at any voltage. A computer case only takes power slowly from outside,
so everything is fed through a Power Converter with Capacitors as a buffer.

1. Pick a spot close to the farms' controllers, with about 10 x 10 free floor.
2. Place the **Power Converter**.
3. Run a GregTech cable from your farms' power source (or any EU source) to the Power Converter.
4. Place the 3 **Capacitors** in a row touching the Power Converter (capacitors touching each other share power).
5. From now on, connect every OC block (computer case, screen, disk drive, assembler, charger, transposer) to the
   Power Converter or a Capacitor with OC **Cable**, or by placing the blocks touching each other. OC blocks pass power
   and data to blocks they touch.

---

## Part 2. The main test computer

1. Place the **Computer Case (Creative)** touching a Capacitor (or run OC Cable from it to the case).
2. Right-click the case to open it. Put in:
   - Central Processing Unit (CPU) (Tier 3)
   - 2 x Memory (Tier 3.5)
   - Graphics Card (Tier 3)
   - Hard Disk Drive (Tier 2)
   - EEPROM (Lua BIOS)
   - Internet Card
   - Redstone Card (Tier 2)

   Each item goes into the slot that matches its type; shift-clicking puts it in the right slot.
3. Place the **4 Screens (Tier 3)** as a 2 wide x 2 high wall, touching the case (or connected by OC Cable). They merge
   into one screen.
4. Place the **Keyboard** on the front of the screen (right-click a screen face with it).
5. Place the **Disk Drive** touching the case.
6. Right-click the Disk Drive and put in the **OpenOS (Operating System)** floppy.
7. Right-click the case and press its power button (bottom left of the case window). The screen shows OpenOS starting
   from the floppy.
8. Click the screen to use it, then type `install` and press Enter.
9. It asks which disk to install to. Pick the one that is **not** the floppy (it is labelled with a short random
   address; the floppy is labelled `openos`). Answer `y` to confirm, then `y` to reboot when it finishes.
10. Take the floppy out of the Disk Drive. Keep it: you need it again for the robot's disk (Part 4).
11. After the reboot, type `cd /home` and press Enter.
12. Download the test loader:
    ```
    wget -f https://raw.githubusercontent.com/northbyteprojects/if-farm/main/tests/get.lua
    ```
13. Type `get` and press Enter. It lists each test file with its size. If any line says FAILED, tell me what it says.
14. **Test 15.8 (internet):** type `net_fetch`. It should end with "Response: 200" and "Received ... bytes".

Always `cd /home` before running a test (after a reboot the shell starts in `/home` anyway).

---

## Part 3. Making the robot's map and navigation upgrade

The upgrade only works inside the map's area: `getPosition` answers "out of range" anywhere else. A new map covers a
fixed 128 × 128 square of the world grid (64 blocks each way from its centre), so it can't be moved to fit the base.
Only the robot's position matters, not the computer's: the map has to cover everywhere the robot goes (charger, chests,
farms).

1. Stand where the robot will mostly work. Hold the **Empty Map** and right-click the air. It becomes a filled **Map**
   of the 128 × 128 square you are in.
2. If the farms, charger or robot's path reach past that square, zoom the map out: in a crafting table put the filled
   Map in the centre slot and **8 Paper** around it, and take the map out. Each zoom doubles the size around the
   **same centre**: once covers 128 blocks each way (256 × 256), twice 256 each way, up to 4 times. Zoom until it covers
   everything; you don't need to open or fill in the zoomed map.
3. Put the **Navigation Upgrade** and the (zoomed) **Map** anywhere in the crafting grid (shapeless) and take the
   Navigation Upgrade out.

Later, every robot will need a copy of the same map, so they all share one set of coordinates (copy a map with an Empty
Map in a crafting table).

---

## Part 4. The robot's hard disk

The robot needs OpenOS on its own hard disk, installed using the main computer.

1. Turn the main computer off (case window, power button).
2. Right-click the case and add the robot's **Hard Disk Drive (Tier 2)** in a second hard disk slot. Leave the
   computer's own disk where it is. (If the case has no free hard disk slot: take the computer's own disk out, put the
   robot's disk in its place, do steps 3 to 7, then put the computer's own disk back.)
3. Put the **OpenOS** floppy back in the Disk Drive.
4. Turn the computer on. It may start from either disk; that's fine.
5. Type `install`. When it asks for the target, pick the new, empty disk (the one with no files: not `openos`, and not
   the disk the computer usually runs from; if unsure, type `df` first to see each disk and how full it is).
6. When it finishes, answer `n` to the reboot question.
7. Turn the computer off, take the robot's disk out of the case, and take the floppy out of the Disk Drive.
8. Turn the computer back on.

---

## Part 5. Building the robot

1. Place the **Electronics Assembler** touching a Capacitor (or connected by OC Cable).
2. Right-click it. Put the **Computer Case (Creative)** in the big slot on the left. The other slots open up.
3. Add, each in a slot that accepts it (shift-click works):
   - Central Processing Unit (CPU) (Tier 3)
   - 2 x Memory (Tier 3.5)
   - Graphics Card (Tier 1)
   - The robot's **Hard Disk Drive** with OpenOS (from Part 4)
   - EEPROM (Lua BIOS)
   - Internet Card
   - Screen (Tier 1)
   - Keyboard
   - Inventory Upgrade
   - Inventory Controller Upgrade
   - Navigation Upgrade (the one crafted with the map in Part 3)
4. Press **Assemble**. Wait until the progress finishes, then take the robot out of the output slot.

---

## Part 6. Placing the robot and its charger

1. Place the robot on the ground near the computer, inside the map area, with a clear path to the farms. (It faces the
   way you face when you place it.) From here on, move it only with the `drive` script (Part 10).
2. Place the **Charger** touching the robot, and connect the Charger to the Power Converter / Capacitors with OC Cable.
3. Place the **Lever** on the Charger and switch it on. A Charger only works with a redstone signal.
4. Right-click the robot to open it, and press its power button. Its screen shows OpenOS starting.
5. Put a **Screwdriver** in the robot's tool slot (the slot beside its inventory grid).
6. Click the robot's screen, then type:
   ```
   cd /home
   wget -f https://raw.githubusercontent.com/northbyteprojects/if-farm/main/tests/get.lua
   get
   ```

---

## Part 7. The Logistics Pipes network and storage

1. Place the **Drawer Controller**, and the **4 drawers** touching it (or touching each other in a group that touches
   it).
2. Put items in the drawers: right-click a drawer face holding the items. Put **16 seeds of each crop** in separate
   drawer slots, and **200 Cobblestone** in another slot (more than 64, to check the counts).
3. Place the **Logistics Chassis Mk2** touching the Drawer Controller.
4. Right-click the chassis with a GregTech wrench (or LP's wrench) until it points into the Drawer Controller (the
   chassis shows which way it faces when you look at it).
5. Right-click the chassis with an empty hand to open it. Put the **Provider module** in one module slot and the
   **Polymorphic ItemSink module** in another. Close it.
6. From the chassis, lay **Basic Logistics Pipes** towards the main computer.
7. At the end, place **Request Logistics Pipe A** so it touches an OC Cable that leads to the main computer (or touches
   the computer case directly).
8. Lay more Basic Logistics Pipes from the network to **one farm's input bus**, and end with **Request Logistics Pipe
   B** touching that input bus. Run **OC Cable** from the main computer to Pipe B as well (the pipes themselves don't
   carry the computer's network). In the final system every farm's pipe is cabled like this.
9. Place the **Logistics Power Junction** touching any pipe of the network, and power it from a GregTech cable. (If
   your pipes don't need power, it does no harm.)
10. Put the farm whose input bus Pipe B touches into **Output** mode with a screwdriver, so it won't load anything
    during the test.

**Test 15.1 (stock), on the main computer:**

```
lp_stock
lp_stock seed
```

**Test 15.2 (delivering into a farm's input bus):**

1. On the computer, run `lp_request id`. It lists each cabled pipe with its router UUID. Pipe B's UUID is the one that
   isn't Pipe A's (to tell them apart, break the cable to Pipe B for a moment and run it again).
2. Run (with Pipe B's UUID, and the name of one of your seeds):
   ```
   lp_request <the UUID> "Oak Bonsai Seeds" 8
   ```
3. Look in the farm's input bus: did 8 seeds arrive?
4. Take them back out by hand afterwards.

---

## Part 8. The transposer and supply chest

1. Place the **Transposer** so it touches **the same farm's input bus** and **one of that farm's input hatches**. If
   both can't be reached from one spot, put it on the input bus; the hatch part is a bonus.
2. Connect the Transposer to the main computer with OC Cable.
3. Put a few items in the input bus by hand (e.g. 5 seeds), and make sure the hatch has some water in it.
4. Place the **Chest** touching another side of the Transposer. Put in 4 Screwdrivers, 16 Duct Tape and a Field
   Engineer's Toolbox.

**Tests 15.7 and 15.12, on the main computer:** `transposer`

Take the items back out of the input bus afterwards.

---

## Part 9. The maintenance signal

The Wireless Needs Maintenance Cover goes on a controller face other than the front. Covers are placed through
GregTech's grid: when you hold a cover and look at a machine's face, a grid shows. Clicking near an **edge** of the
face puts the cover on the side next to that edge; clicking the middle puts it on the face itself.

1. Hold the **Wireless Needs Maintenance Cover** and look at one farm's controller front.
2. Right-click near the **top edge** of the controller's front face. The cover goes on the controller's top side.
   (Any side except the front works; you can't put a cover on the front itself.)
3. Open the cover's settings: sneak-right-click near the same top edge with an empty hand. Set a **frequency** (for
   example 1), and the mode to trigger on **1 issue**. Close it.
4. Place the **HV Machine Hull** so it touches the main computer's case.
5. Hold the **Advanced Redstone Receiver** and right-click the face of the hull that touches the computer case (the
   middle of that face; you may need to look at it from the side). The cover goes on that face.
6. Open the receiver's settings (sneak-right-click that face) and set the **same frequency** as the detector. If it
   offers internal and external modes, pick the one that outputs redstone to the outside.

**Test 15.11, on the main computer:**

1. Type `redstone_watch 300`.
2. While it runs, break that farm's **Maintenance Hatch** and place the spare one in the same spot. A new hatch starts
   with all 6 problems.
3. The script should print a change on one side of the computer within a few seconds. It stops by itself after 300 s.
4. Fix the hatch afterwards by hand (open it and use the tools), or leave it for test 15.5.

---

## Part 10. Robot tests

**Test 15.3 (navigation), on the robot:**

1. `robot_nav` shows its position and facing.
2. Place any block 3 blocks in front of the robot, then run `robot_nav f 5`. It should move 2 forward, report the
   third move as refused, and come back.
3. `robot_nav u 12` checks how high it can fly; it comes back down afterwards.

**Preparing the toolbox (for 15.4, 15.5 and 15.6):**

1. Hold a **Field Engineer's Toolbox** and right-click the air to open it.
2. Put each tool in its own marked slot: Wrench, Wire Cutter, Screwdriver, Soft Mallet, Hard Hammer, Crowbar,
   Soldering Iron.
3. Put a **charged battery** in the battery slot.
4. Put the **solder** in one of the general slots.
5. Close it. Put the toolbox, the **Duct Tape** and the **second battery** in the robot's inventory (open the robot,
   drag them into its inventory grid).

The soldering iron must be partly empty for 15.4. A soldering iron from the creative inventory may be full or empty:
look at its charge bar. If it's full, use it on something a few times first (fixing a maintenance problem by hand uses
some charge), or swap in an empty one.

**Test 15.6 (reading the toolbox), on the robot:** `robot_inv`

**Test 15.4 (does the iron recharge inside the robot?), on the robot:** `robot_inv watch 300` (5 minutes; it prints
every 15 s).

**Test 15.5 (fixing maintenance) and 15.13 (restarting a farm):**

This uses the toolbox as prepared above. Electric tools (electric wrench, electric screwdriver, jackhammer) work in
place of the plain ones as long as they're charged; using them here is what tests them.

*Getting the farm ready.* The maintenance problems live in the farm's **controller**, not the hatch: replacing the
hatch changes nothing, and a newly placed controller starts with all 6 problems (and switched off).

1. Pick the farm whose controller has the two covers on it (the Wireless Needs Maintenance Cover on its top face, and
   the Wireless Activity Detector Cover).
2. Make sure the **other** farm (the one sharing the hatch) has no problems: its controller GUI shows them. A shared
   hatch hands each fix to whichever controller needs it first, so the other farm must be fully fixed for this test.
3. Break this farm's controller and place it back in the same spot, facing the same way.
4. Its covers dropped when you broke it. Put them back with the grid click, on the same faces as before:
   - **Wireless Needs Maintenance Cover**: frequency **1**, mode **1 issue**.
   - **Wireless Activity Detector Cover**: frequency **2**, mode **Machine enabled**, **inverted**.
5. On the main computer, start the signal log and leave it running through all the steps below (15 minutes):
   ```
   redstone_watch 900
   ```
   Within a few seconds both inputs should be on: maintenance needed, and the farm switched off. (If it runs out
   before you finish, just start it again; the previous log is kept as `redstone_watch.prev.txt`.)

*Fixing it with the robot.* **Never break the robot to move it: in creative mode a broken block drops nothing, so the
robot would be gone.** Move it with the `drive` script, for example `drive f 3 l f 2` (forward 3, turn left, forward 2);
`drive` with nothing after it lists the moves and prints what's in front ("In front: solid" when it faces a block).
Robots can fly up to 8 blocks above the ground, so `drive u 2` lifts it to a hatch higher up. (Not `go`: that is a different, built-in robot command.)

6. Drive the robot so it is directly in front of the **Maintenance Hatch's front face** (the face with the hatch's
   picture), facing it.
7. On the robot, run `robot_inv` (the "before" picture of the toolbox), then straight away:
   ```
   robot_maint toolbox
   ```
   The hatch itself never shows problems, and a switched-off controller doesn't show the fix yet, so don't check
   anything here.
8. On the robot, run `robot_inv` again. Comparing it with the "before" run (kept as `robot_inv.prev.txt`) shows which
   tools the click used: each tool that fixed a problem lost durability, or 1,000 EU (which the toolbox refills from
   its battery at once, so the battery shows it). Don't run `robot_inv` between these two.

*Restarting the farm (15.13).* A farm that hit all 6 problems stays off until it's switched on with a soft mallet, and
only then shows what's left.

9. Open the robot and swap the **Screwdriver** in its tool slot for a **Soft Mallet** (put the screwdriver in the
   robot's inventory).
10. Drive the robot so it is directly in front of this farm's **controller front**, facing it.
11. On the robot:
    ```
    ifmode 1
    ```
    The mallet click switches the farm on (if the mallet is in its default mode it toggles, so from off it goes on).
12. Open the controller's GUI: is it running, and which problems (if any) does it list? Also watch the computer
    screen: do both inputs go off within a few seconds and stay off?

*Duct tape.*

13. Drive the robot back in front of the **Maintenance Hatch's front face**.
14. On the robot:
    ```
    robot_maint tape
    ```
    (This uses one roll even if nothing was left to fix.)
15. Open the controller's GUI again: are all problems gone? If the farm switched itself off again, drive back to the
    controller and run `ifmode 1` once more, then check again.
16. Swap the soft mallet back out for the **Screwdriver**.
17. Let `redstone_watch` finish (or stop it with Ctrl+C), so its log is complete.

Tell me when you've done these, with what you saw in steps 12 and 15. The logs (`robot_maint`, `robot_inv` on the
robot, `redstone_watch` on the computer) I read myself.

---

## Part 11. Power and charger checks

**Test 15.9 (power):**

1. Add the extra **HV Energy Hatch** to each farm, in any spot a hatch is allowed, and power it like the first.
2. Load some seeds into one farm (Input mode, put seeds in the input bus), then switch it to Farm mode. Pick a crop
   that needs no block under it, so you don't need sub-soil blocks for this.
3. Watch it for a minute: does it keep running, or stop with a power error?

**Test 15.10 (several robots on one charger):**

1. In the Electronics Assembler, build the **second robot** from the Computer Case (Tier 1), CPU (Tier 1), Memory
   (Tier 1) and EEPROM (Lua BIOS). It doesn't need to run anything.
2. Place it touching the same Charger as the first robot (lever on).
3. Open each robot and look at its energy bar: do both fill up?

---

## Part 12. Sending me the results

Every test saves what it printed in `/home/logs/<test name>.txt` on the machine that ran it. In single player those
files are inside your world folder on your PC, so I can read them directly. Tell me:

1. The **world's name** (the folder name under `saves`).
2. Which tests you ran.
3. Anything only you could see: items arriving in the bus (15.2), which maintenance problems were left (15.5), whether
   the farm switched back on (15.13), whether the farm kept running (15.9), whether both robots charged (15.10).

Uploading logs to a GitHub gist is also built in, for later when the computers run on the server, where I can't read
the files. It's off unless you set it up, and the tests work the same without it. See `README.md` in this folder.
