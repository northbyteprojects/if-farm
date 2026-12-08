-- if-farm configuration. This is a Lua file that returns one table; "--" starts a comment.
-- Every value below is an example: replace the placeholders (marked REPLACE) with your own.
-- Edit it on the Config page of the status screen (F7). On save it is checked; a mistake is shown with its line number
-- and the old file stays in place. The last file that passed the check is kept as /ifarm/config.last-good.lua.
--
-- Coordinates are whole-block world coordinates (the position the robot's navigation upgrade reports).
-- "face" is the compass direction the robot looks when it stands there: "north" (toward -z), "south" (+z),
-- "east" (+x) or "west" (-x).

return {
  -- Which storage network holds your seeds and products.
  --   "lp"  = Logistics Pipes (request pipes ask your drawers for items)
  --   "ae2" = Applied Energistics 2 (export buses)
  storage = "lp",

  -- How often, in seconds, the computer counts what is in storage. 10 is a good value; lower costs more load.
  pollSeconds = 10,

  -- How many stacks fit in ONE drawer slot of your storage drawers (basic drawer size times your upgrades).
  -- The same number is used for every drawer. 8 * 16 = 128 stacks. Used to turn a percentage like "50%" into an item count.
  drawerStacksPerSlot = 8 * 16,

  -- Anti-flicker guard, in minutes. A farm that just started a crop is not switched to another crop until this
  -- time has passed, so a count hovering around a limit does not make the robots run back and forth.
  -- A single crop can use its own value (see "crops" below). 0 = no guard.
  guardMinutes = 1,

  -- The wireless network port the computer and the robots talk on. Any free port from 1 to 65535.
  modemPort = 4711,

  -- Only used when storage = "ae2". The address of the export bus on each farm's input bus, by farm name.
  -- (A farm can also have it as its own "exportBus" field below.)
  ae2 = {
    exportBuses = {},
    -- exportBuses = { F1 = "00000000-0000-0000-0000-000000000000" },   -- REPLACE with the real address
    -- or with the side of the cable the export bus sits on: { F1 = { addr = "00000000-...", side = "up" } }
  },

  -- The redstone card (or Redstone I/O block) that reads the maintenance and "switched off" signals: a bundled
  -- cable (a colour per signal) or plain redstone on the sides of the computer (a side per signal), see farms
  -- (offColour / offSide) and maintGroups (colour / side). Leave address out to use the first one found.
  redstone = {
    -- address = "00000000-0000-0000-0000-000000000000",   -- REPLACE, or leave out
  },

  -- Named places the robots go to. You can set them from the Setup page ("save here" with a robot standing there).
  --   base            where a robot with nothing to do waits (not the charger spot)
  --   charger         a cell next to the robot Charger; the robot faces the charger
  -- More cells of each: charger2, charger3, ... (other sides of the same Charger, which charges every robot touching
  -- it, or another Charger) and base2, base3, ... A robot always takes the free one nearest to it, so even one robot
  -- gains from several (it needn't cross the base). The Charger is first come, first served: a robot that is charged
  -- leaves it at once (for its next job, or a free park cell), so with one charge cell the robots just take turns.
  --   toolboxCharger  charger holding the shared GregTech toolboxes; slots = how many toolboxes it holds
  --   supply          chest holding screwdrivers, soft mallets and duct tape
  --   refill          the robot drops a toolbox with a missing tool here, so you can restock it
  -- No spot is set here on purpose: a robot goes wherever a spot says, and made-up coordinates send it off into the
  -- distance (they are navigation-map coordinates, counted from the map's centre). Save each one from the Setup page
  -- with the robot standing there; the page writes the line into this table. What they look like:
  --   base           = { x = 0, y = 64, z = 3 },
  --   charger        = { x = 0, y = 64, z = 1, face = "north" },
  --   charger2       = { x = 1, y = 64, z = 0, face = "west" },    -- a second robot: east side of the same Charger
  --   base2          = { x = 1, y = 64, z = 3 },
  --   toolboxCharger = { x = 2, y = 64, z = 1, face = "north", slots = 4 },
  --   supply         = { x = 3, y = 64, z = 1, face = "north" },
  --   refill         = { x = 4, y = 64, z = 1, face = "north" },
  spots = {
    -- Where a robot stands to click one farm's controller or one group's maintenance hatch can be set here too,
    -- instead of in the farm / group (a name given here wins). The face is required:
    -- ["click:F1"] = { x = 10, y = 64, z = 5, face = "south" },
    -- ["maint:M1"] = { x = 12, y = 64, z = 5, face = "south" },
  },

  -- Tools and tape the robots fetch from the supply chest.
  supplies = {
    -- "manual" = you keep the chest stocked yourself; "lp" = a Logistics Pipes supplier keeps it stocked.
    mode = "manual",
    -- Only if a transposer watches the supply chest: its address and the side the chest is on (0..5, or a name
    -- like "top"). Every 30 seconds the chest is counted and an alert is raised for anything below "min". Leave out otherwise.
    -- transposer = "00000000-0000-0000-0000-000000000000",
    -- side = 1,
    -- You are warned when the chest holds fewer than this many of each:
    min = { screwdriver = 2, softMallet = 2, ductTape = 16 },   -- spares: every robot already carries one of each
  },

  -- Your Industrial Farms. One entry per farm. Names must be different from each other.
  farms = {
    {
      name = "F1",                  -- any short name you like; used on the screen and in the other sections
      tier = 3,                     -- seed bed tier of this farm: 1 = LV, 2 = MV, 3 = HV, 4 = EV, 5 = IV ... (1 to 9).
                                    -- Sets how many seeds fit: MV 225, HV 361, EV 529, IV 729. All beds and upgrades must match.
      -- click = { x = 10, y = 64, z = 5, face = "south" },  -- where a robot stands to click the controller, facing its
                                    -- front. Better: leave it out and save spots["click:F1"] from the Setup page
      maint = "M1",                 -- the maintenance group this farm belongs to (see maintGroups); leave out if none
      inputPipe = "00000000-0000-0000-0000-000000000001",  -- REPLACE. Logistics Pipes only: the router UUID of the request
                                    -- pipe that touches this farm's input bus
      -- exportBus = "...",         -- AE2 only: address of the export bus on the input bus (or use ae2.exportBuses)
      -- transposer = "...",        -- optional: a transposer next to the input bus, so the computer can see what is inside it
      -- busSide = 1,               -- side of that transposer touching the input bus (0..5 or a name like "top")
      -- hatchSides = { 2, 3 },     -- sides of that transposer touching input hatches, if any
      offColour = "orange",         -- colour of this farm's "switched off" signal on the bundled cable (Wireless Activity Detector).
                                    -- One of: white orange magenta lightBlue yellow lime pink gray silver cyan purple blue brown green red black
      -- offSide = "left",          -- INSTEAD of offColour: the signal comes on a plain side of the redstone card / computer case
                                    -- (no bundled cable). A side name as OC reports it (bottom top back front right left; for a computer
                                    -- case relative to its facing) or 0..5. On when the input is above 0. Use offColour or offSide, not both;
                                    -- two signals must not share a side.
    },
    {
      name = "F2",
      tier = 3,
      maint = "M2",
      inputPipe = "00000000-0000-0000-0000-000000000002",               -- REPLACE
      offColour = "yellow",
    },
  },

  -- Maintenance groups: one "needs maintenance" signal each. When it turns on, a robot fetches a toolbox, goes to
  -- the spot, fixes the problem, then checks the group's farms that were switched off.
  -- Give every farm its own group: a Needs Maintenance cover reports only the controller it sits on (each controller
  -- keeps its own problems), even when two farms share one hatch. Farms sharing a hatch give their groups the same spot.
  maintGroups = {
    M1 = {
      farms = { "F1" },                                                -- the farm whose cover sends this signal
      -- spot = { x = 12, y = 64, z = 5, face = "south" },             -- where the robot stands to click the hatch.
                                                                       -- Better: leave it out, save spots["maint:M1"]
      colour = "white",                                                -- colour of the "needs maintenance" signal. Must differ
                                                                       -- from every other colour used above and below
      -- side = "back",                                                -- INSTEAD of colour: a plain redstone side (see offSide above)
    },
    M2 = {
      farms = { "F2" },
      -- F2 shares F1's hatch here: save spots["maint:M2"] at the same place as spots["maint:M1"]
      colour = "lime",
    },
  },

  -- The addresses of your robots. Leave empty and register them from the Setup page.
  -- With no robots, the screen asks YOU to do each click by hand (handy for testing).
  robots = {},
  -- robots = { "00000000-0000-0000-0000-000000000003" },              -- REPLACE

  -- What you want of each crop product. The name is the item name as the game shows it.
  --   min      keep at least this many; below it, a farm is put on a crop that makes this item
  --   stop     once this many are in storage, stop making more (must be at least min). stop = 0: never grown,
  --            not even to fill an idle farm, and no "make more seeds" alert (an entry kept for later)
  --   priority higher numbers are looked after first when several items are low (default 50)
  -- min and stop are item counts, or a percentage of one drawer slot's capacity, such as "5%"
  -- (drawerStacksPerSlot x the item's stack size). Items not listed here are not made on purpose.
  resources = {
    ["Tine Twig"] = { min = 2000, stop = 20000, priority = 50 },
    ["Rose Red"]  = { min = "5%", stop = "50%", priority = 10 },
  },

  -- Settings for one crop, by the crop's name as the game shows it.
  --   guardMinutes  the anti-flicker guard for this crop alone (replaces the global value above)
  --   disabled      true = never plant this crop
  crops = {
    ["Platina"] = { guardMinutes = 5, disabled = false },
  },

  -- The status screen.
  ui = {
    refreshSeconds = 1,          -- redraw at most this often (seconds)
  },
}
