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
             robot_energy=20000.0, with_toolbox=True, extra_config="", plain_sides=False, spots_in_cfg=False,
             charge_cells=1, park_cells=1):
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
    r.supply.put(*[W.make_tool("screwdriver") for _ in range(6)], *[W.make_tool("softMallet") for _ in range(6)],
                 W.make_tape(16))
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
       pool_spots(charge_cells, park_cells),
       "\n".join(spot_cfg),
       "\n".join(farm_cfg), ", ".join('"F%d"' % (i + 1) for i in range(farms)),
       hatch_spot, hatch_cfg, ", ".join('"%s"' % a for a in robot_addrs), res, extra_config)
    r.main.hdd.put("/ifarm/config.lua", r.cfg)
    if start_main: r.main.start()
    for m in r.robots: m.start()
    return r


def pool_spots(charge_cells, park_cells):
    """Config lines for the extra cells of the "charger" and "base" pools. The Charger block is at (0,64,0): its
    first cell is south of it (0,64,1); more cells east (1,64,0) and west (-1,64,0). Park cells: base is (0,64,3),
    base2.. are (1,64,3), (2,64,3), ... (where the robots start)."""
    extra = [((1, 64, 0), "west"), ((-1, 64, 0), "east")]
    lines = []
    for k in range(2, charge_cells + 1):
        pos, face = extra[k - 2]
        lines.append('    charger%d = %s,' % (k, lua_pos(pos, face)))
    for k in range(2, park_cells + 1):
        lines.append('    base%d = { x = %d, y = 64, z = 3 },' % (k, k - 1))
    return "\n".join(lines)


# ---------------------------------------------------------------- the full-size base

def load_crop_data(repo):
    """data/crops.lua as plain Python dicts (read with a throw-away Lua state)."""
    import os
    from lupa import lua53
    L = lua53.LuaRuntime(unpack_returned_tuples=True, register_eval=False)
    with open(os.path.join(repo, "data", "crops.lua"), "rb") as f: src = f.read().decode("utf-8")
    t = L.execute(src)

    def conv(v):
        if lua53.lua_type(v) == "table":
            keys = list(v.keys())
            if keys and all(isinstance(k, int) for k in keys): return [conv(v[k]) for k in sorted(keys)]
            return {k: conv(v[k]) for k in keys}
        return v
    data = conv(t)
    # the file is compact (drops = item keys, items = names, stacks only when not 64): give the sim the full shape
    stacks = data.get("stacks") or {}
    items = data.get("items") or {}
    data["items"] = {k: ({"name": v, "stack": stacks.get(k, 64)} if isinstance(v, str) else v) for k, v in items.items()}
    for c in data.get("crops", {}).values():
        c["drops"] = [({"key": d, "name": data["items"].get(d, {}).get("name", d), "stack": stacks.get(d, 64)}
                       if isinstance(d, str) else d) for d in c.get("drops", [])]
    return data


def _item_from_key(key, label, stack=64):
    name, damage = key.rsplit(":", 1)
    return W.Item(name, int(damage), label, 1, stack)


def big_rig(farms=10, robots=3, tier=3, main_ram=None, robot_ram=None, screen=(160, 50), n_seeds=156, n_drops=206,
            n_soil=42, n_resources=60, seeds=400, profile=False, start_main=True, seed=7, problem_mean_s=2400,
            hdd_bytes=4 * 1024 * 1024, rig=None, robot_collide=False, charge_cells=1, park_cells=1):
    """The biggest base the controller is meant for: `farms` farms in wallshared pairs (a maintenance hatch per
    pair), `robots` robots, ~400 distinct items in storage (seed types with NBT, drops, sub-soil blocks), a
    resources list of `n_resources` products with min / stop / priority, the real data/crops.lua, a transposer on
    every input bus. main_ram / robot_ram are memory sticks in apparent bytes (None = unlimited)."""
    import random
    rng = random.Random(seed)
    rig = rig or Rig(seed=seed)
    w = rig.world
    w.robot_collide = robot_collide
    r = Built()
    r.rig = rig
    data = load_crop_data(rig.repo)
    r.crop_data = data
    crops = data["crops"]
    items = data["items"]
    ids = sorted(crops)
    # which crops exist in the world: every crop of the data, with its real drops and sub-soil
    drop_label = {}
    for cid in ids:
        c = crops[cid]
        drops = []
        for d in c["drops"]:
            it = _item_from_key(d["key"], d["name"], d.get("stack", 64))
            drop_label[d["key"]] = d["name"]
            drops.append((it, 0.05))
        soil = None
        if c.get("soil"):
            soil = [_item_from_key(k, items.get(k, {}).get("name", k)) for k in c["soil"]]
        w.add_crop(cid, c["name"], drops, soil=soil, min_tier=c.get("minTier", -1))
    # storage: seed types (with NBT), drops, sub-soil
    seed_ids = ids[:]
    rng.shuffle(seed_ids)
    seed_ids = sorted(seed_ids[:n_seeds])
    for cid in seed_ids: w.storage.add(w.seed(cid, seeds))
    soil_keys = []
    for cid in seed_ids:
        for k in (crops[cid].get("soil") or [])[:1]:
            if k not in soil_keys: soil_keys.append(k)
    soil_keys = soil_keys[:n_soil]
    for k in soil_keys: w.storage.add(_item_from_key(k, items.get(k, {}).get("name", k)), 4000)
    made = []                                  # drops a stored crop with a usable sub-soil can make
    for cid in seed_ids:
        c = crops[cid]
        if c.get("soil") and not any(k in soil_keys for k in c["soil"]): continue
        if c.get("minTier", -1) > tier: continue
        for d in c["drops"]:
            if d["key"] not in made: made.append(d["key"])
    all_drops = sorted(drop_label)
    extra = [k for k in all_drops if k not in made]
    rng.shuffle(extra)
    stored = (made + extra)[:n_drops] if len(made) < n_drops else made[:n_drops]
    # resources: unique names among the products
    seen, res_keys = set(), []
    pool = made[:]
    rng.shuffle(pool)
    for k in pool:
        if len(res_keys) >= n_resources: break
        if drop_label[k] in seen or k not in stored: continue
        seen.add(drop_label[k])
        res_keys.append(k)
    r.resources = {}
    res_lines = []
    for k in res_keys:
        mn = rng.choice([200, 500, 1000, 2000])
        stop = mn * rng.choice([3, 4, 6])
        pr = rng.choice([10, 30, 50, 50, 70, 90])
        r.resources[k] = (mn, stop)
        res_lines.append('    ["%s"] = { min = %d, stop = %d, priority = %d },' % (drop_label[k].replace('"', '\\"'), mn, stop, pr))
    for k in stored:
        if k in r.resources:
            mn, stop = r.resources[k]
            n = rng.randint(0, mn // 2) if rng.random() < 0.5 else rng.randint(mn, stop)
        else:
            n = rng.randint(0, 5000)
        if n > 0: w.storage.add(_item_from_key(k, drop_label[k]), n)
    r.products = res_keys

    # base block
    r.charger = w.add_charger((0, 64, 0))
    r.charger2 = w.add_charger((6, 64, 0))
    r.toolbox_charger = w.add_toolbox_charger((2, 64, 0), slots=4)
    r.supply = w.add_chest((3, 64, 0), "supply", 27)
    r.refill = w.add_chest((4, 64, 0), "refill", 27)
    r.supply.put(*[W.make_tool("screwdriver") for _ in range(12)], *[W.make_tool("softMallet") for _ in range(12)],
                 W.make_tape(64))
    for _ in range(min(robots + 1, 4)): r.toolbox_charger.put(W.make_toolbox())

    r.main = rig.add_main(preinstall=True, start=False, ram=main_ram, profile=profile, screen=screen,
                          hdd_bytes=hdd_bytes)
    colours = sorted(W.COLOURS)
    groups = (farms + 1) // 2
    assert farms + groups <= 16, "at most 16 bundled colours"
    r.farms, r.hatches = [], []
    farm_cfg, group_cfg = [], []
    for g in range(groups):
        members = list(range(2 * g, min(2 * g + 2, farms)))
        hx = 12 + 8 * g
        names = ["F%d" % (i + 1) for i in members]
        fs = []
        for i in members:
            cx = 10 + 8 * g + 4 * (i - 2 * g)
            name = "F%d" % (i + 1)
            f = w.add_farm(name, tier, (cx, 64, 6), "north", (cx, 64, 9), (cx + 1, 64, 9), in_front="north")
            uuid = "00000000-0000-0000-0000-%012d" % (i + 1)
            rig.lp_pipe(r.main, uuid, inventory=f.in_bus, face=f.in_front)
            t = rig.transposer(r.main, (cx, 64, 10))        # south of the input bus: the bus is on its north side
            w.bind_detector("off", f, r.main.redstone, 2, colours[i])
            farm_cfg.append('    { name = "%s", tier = %d, click = %s, maint = "M%d", inputPipe = "%s", offColour = "%s",'
                            ' transposer = "%s", busSide = 2 },'
                            % (name, tier, lua_pos((cx, 64, 5), "south"), g + 1, uuid, colours[i], t.address[:8]))
            r.farms.append(f)
            fs.append(f)
        h = w.add_hatch("M%d" % (g + 1), (hx, 64, 6), "north", fs)
        r.hatches.append(h)
        w.add_plain((hx + 1, 64, 6))
        mc = colours[farms + g]
        w.bind_detector("maint", fs, r.main.redstone, 2, mc)
        group_cfg.append('    M%d = { farms = { %s }, spot = %s, colour = "%s" },'
                         % (g + 1, ", ".join('"%s"' % n for n in names), lua_pos((hx, 64, 5), "south"), mc))
    r.robots, addrs = [], []
    for k in range(robots):
        m = rig.add_robot("robot%d" % (k + 1), (k, 64, 3), "north", start=False, energy=20000.0, ram=robot_ram,
                          profile=profile)
        r.robots.append(m)
        addrs.append(m.modem.address)
    r.cfg = """return {
  storage = "lp",
  pollSeconds = 10,
  modemPort = 4711,
  guardMinutes = 1,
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
%s
  },
  robots = { %s },
  resources = {
%s
  },
  ui = { refreshSeconds = 1 },
}
""" % (lua_pos((0, 64, 1), "north"), lua_pos((2, 64, 1), "north").replace(" }", ", slots = 4 }"),
       lua_pos((3, 64, 1), "north"), lua_pos((4, 64, 1), "north"), pool_spots(charge_cells, park_cells),
       "\n".join(farm_cfg), "\n".join(group_cfg),
       ", ".join('"%s"' % a for a in addrs), "\n".join(res_lines))
    r.main.hdd.put("/ifarm/config.lua", r.cfg)
    if problem_mean_s:
        for f in r.farms: w.random_problems(f, problem_mean_s)
    r.consumed = 0

    def churn():
        """Players use up products: a few resources lose 20-70% of their stock every two minutes."""
        for k in rng.sample(r.products, min(4, len(r.products))):
            tot = w.storage.count(lambda t, k=k: t.key() == k)
            take = int(tot * rng.uniform(0.2, 0.7))
            for idn, t, c in w.storage.listing():
                if t.key() == k and take > 0:
                    got = w.storage.take(idn, take)
                    take -= got
                    r.consumed += got
        rig.sim.after_s(120, churn)
    rig.sim.after_s(120, churn)
    if start_main: r.main.start()
    for m in r.robots: m.start()
    return r
