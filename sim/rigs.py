"""Ready-made worlds for scenarios: a base with a charger, toolbox charger and supply chest, N farms on one
maintenance hatch, cabled Logistics Pipes, detectors on the main computer's bundled redstone, robots.

    r = base_rig(farms=2, robots=1)         # r.rig, r.main, r.robots, r.farms, r.cfg (config text)
    r.rig.run(600, until=...)

Layout (y = 64 everywhere, ground below): robots stand at "spots" and face the block they use, so each block is one
step beyond its spot in the facing direction. Farm i's controller is at (10 + 4i, 64, 6) with its front to the north;
the click spot is the cell north of it (z = 5, facing south). The shared hatch is at (12, 64, 6)... see below.
"""
from harness import Rig
import world as W
from world import dirn, add, OPP

RED = {"white": 0, "orange": 1, "yellow": 4, "lime": 5, "pink": 6, "cyan": 9}


class Built:
    pass


def lua_pos(p, face=None):
    s = "x = %d, y = %d, z = %d" % p
    if face: s += ', face = "%s"' % face
    return "{ " + s + " }"


def seed_pair(rig, crop_id, name, drop_key, drop_label, rate=0.2, soil=None, min_tier=-1):
    name_, damage = drop_key.rsplit(":", 1)
    drop = W.Item(name_, int(damage), drop_label)
    return rig.world.add_crop(crop_id, name, [(drop, rate)], soil=soil, min_tier=min_tier)


def base_rig(farms=1, robots=1, tier=2, resources=None, crops=None, seeds=60, rig=None, start_main=True,
             robot_energy=20000.0, with_toolbox=True, extra_config="", plain_sides=False, spots_in_cfg=False):
    """Build the world and machines. `resources` is the Lua text inside `resources = { ... }`;
    `crops` = list of (crop id, crop name, drop key, drop label) added to the world with `seeds` seeds each.
    plain_sides: the signals come on plain sides of the computer (group side "back", farms "left", "right", ...)
    instead of coloured wires. spots_in_cfg: click and hatch spots are given as spots["click:F1"] / spots["maint:M1"]."""
    rig = rig or Rig()
    w = rig.world
    r = Built()
    r.rig = rig
    r.farms = []
    crops = crops if crops is not None else [("cropsnh:carrot", "Carrot", "minecraft:carrot:0", "Carrot")]
    for cid, cname, dkey, dlabel in crops:
        seed_pair(rig, cid, cname, dkey, dlabel)
        if seeds: w.storage.add(w.seed(cid, seeds))

    # base: robots stand at the spot, the thing they use is one block ahead (facing north = -z)
    r.charger = w.add_charger((0, 64, 0))
    r.toolbox_charger = w.add_toolbox_charger((2, 64, 0), slots=4)
    r.supply = w.add_chest((3, 64, 0), "supply", 27)
    r.refill = w.add_chest((4, 64, 0), "refill", 27)
    r.supply.put(W.make_tool("screwdriver"), W.make_tool("screwdriver"), W.make_tool("screwdriver"),
                 W.make_tool("screwdriver"), W.make_tool("softMallet"), W.make_tool("softMallet"), W.make_tape(16))
    if with_toolbox: r.toolbox_charger.put(W.make_toolbox())

    r.main = rig.add_main(preinstall=True, start=False)
    farm_cfg = []
    colours = ["orange", "yellow", "lime", "pink"]
    off_sides = ["left", "right", "top", "bottom"]          # OC side names (util.sides) -> 5, 4, 1, 0
    side_no = {"bottom": 0, "top": 1, "back": 2, "front": 3, "right": 4, "left": 5}
    spot_cfg = []
    for i in range(farms):
        name = "F%d" % (i + 1)
        cx = 10 + 4 * i
        ctrl = (cx, 64, 6)
        click = (cx, 64, 5)
        f = w.add_farm(name, tier, ctrl, "north", (cx, 64, 9), (cx + 1, 64, 9), in_front="north")
        uuid = "00000000-0000-0000-0000-%012d" % (i + 1)
        rig.lp_pipe(r.main, uuid, inventory=f.in_bus, face=f.in_front)
        r.farms.append(f)
        signal = 'offSide = "%s"' % off_sides[i] if plain_sides else 'offColour = "%s"' % colours[i]
        if spots_in_cfg:
            spot_cfg.append('    ["click:%s"] = %s,' % (name, lua_pos(click, "south")))
            farm_cfg.append('    { name = "%s", tier = %d, maint = "M1", inputPipe = "%s", %s },' % (name, tier, uuid, signal))
        else:
            farm_cfg.append('    { name = "%s", tier = %d, click = %s, maint = "M1", inputPipe = "%s", %s },'
                            % (name, tier, lua_pos(click, "south"), uuid, signal))
    # one hatch shared by all farms, to the east of them
    hx = 10 + 4 * farms
    r.hatch = w.add_hatch("M1", (hx, 64, 6), "north", r.farms)
    w.add_plain((hx + 2, 64, 6))
    for i, f in enumerate(r.farms):
        if plain_sides: w.bind_detector("off", f, r.main.redstone, side_no[off_sides[i]], None)
        else: w.bind_detector("off", f, r.main.redstone, 2, colours[i])
    if plain_sides: w.bind_detector("maint", r.farms, r.main.redstone, side_no["back"], None)
    else: w.bind_detector("maint", r.farms, r.main.redstone, 2, "white")
    hatch_cfg = 'side = "back"' if plain_sides else 'colour = "white"'
    if spots_in_cfg:
        spot_cfg.append('    ["maint:M1"] = %s,' % lua_pos((hx, 64, 5), "south"))
        hatch_spot = ""
    else:
        hatch_spot = "spot = %s, " % lua_pos((hx, 64, 5), "south")

    r.robots = []
    robot_addrs = []
    for k in range(robots):
        m = rig.add_robot("robot%d" % (k + 1), (k, 64, 3), "north", start=False, energy=robot_energy)
        r.robots.append(m)
        robot_addrs.append(m.modem.address)

    res = resources if resources is not None else '["Carrot"] = { min = 100, stop = 400, priority = 50 },'
    r.cfg = """return {
  storage = "lp",
  pollSeconds = 10,
  modemPort = 4711,
  spots = {
    base = { x = 0, y = 64, z = 3 },
    charger = %s,
    toolboxCharger = %s,
    supply = %s,
    refill = %s,
%s
  },
  supplies = { mode = "manual", min = { screwdriver = 2, softMallet = 1, ductTape = 4 } },
  farms = {
%s
  },
  maintGroups = {
    M1 = { farms = { %s }, %s%s },
  },
  robots = { %s },
  resources = { %s },
  ui = { refreshSeconds = 1 },
%s}
""" % (lua_pos((0, 64, 1), "north"), lua_pos((2, 64, 1), "north").replace(" }", ", slots = 4 }"),
       lua_pos((3, 64, 1), "north"), lua_pos((4, 64, 1), "north"),
       "\n".join(spot_cfg),
       "\n".join(farm_cfg), ", ".join('"F%d"' % (i + 1) for i in range(farms)),
       hatch_spot, hatch_cfg, ", ".join('"%s"' % a for a in robot_addrs), res, extra_config)
    r.main.hdd.put("/ifarm/config.lua", r.cfg)
    if start_main: r.main.start()
    for m in r.robots: m.start()
    return r
