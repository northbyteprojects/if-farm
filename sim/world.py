"""The fake world: block grid, inventories, items, storage behind Logistics Pipes, Industrial Farms with their
modes and maintenance, hatches, detectors, robots and chargers. All timing goes through sim.at / sim.after
(ticks); the world never steps by itself.

Directions are absolute ForgeDirection numbers (0 down, 1 up, 2 north = -z, 3 south = +z, 4 west = -x, 5 east = +x).
Robot-relative sides are OC's: 0 bottom, 1 top, 2 back, 3 front, 4 right, 5 left.
"""
import math

import nbt as nbtlib
from oc import OCError

DIRS = {"down": 0, "up": 1, "north": 2, "south": 3, "west": 4, "east": 5}
DIRNAMES = {v: k for k, v in DIRS.items()}
VEC = {0: (0, -1, 0), 1: (0, 1, 0), 2: (0, 0, -1), 3: (0, 0, 1), 4: (-1, 0, 0), 5: (1, 0, 0)}
OPP = {0: 1, 1: 0, 2: 3, 3: 2, 4: 5, 5: 4}
RIGHT = {2: 5, 5: 3, 3: 4, 4: 2}
LEFT = {v: k for k, v in RIGHT.items()}
COLOURS = {"white": 0, "orange": 1, "magenta": 2, "lightBlue": 3, "yellow": 4, "lime": 5, "pink": 6, "gray": 7,
           "silver": 8, "cyan": 9, "purple": 10, "blue": 11, "brown": 12, "green": 13, "red": 14, "black": 15}
PROBLEMS = ("wrench", "screwdriver", "softMallet", "hardHammer", "crowbar", "solderingIron")


def dirn(d):
    if isinstance(d, str): return DIRS[d]
    return int(d)


def add(pos, d, n=1):
    v = VEC[d]
    return (pos[0] + v[0] * n, pos[1] + v[1] * n, pos[2] + v[2] * n)


def rel_to_abs(facing, side):
    """Robot-relative side -> absolute direction."""
    if side in (0, 1): return side
    if side == 3: return facing
    if side == 2: return OPP[facing]
    if side == 4: return RIGHT[facing]
    return LEFT[facing]


def abs_to_rel(facing, d):
    for s_ in range(6):
        if rel_to_abs(facing, s_) == d: return s_
    raise ValueError(d)


def canon(v):
    if isinstance(v, dict): return tuple(sorted((k, canon(x)) for k, x in v.items()))
    if isinstance(v, list): return tuple(canon(x) for x in v)
    return v


# ---------------------------------------------------------------- items

TOOL_META = {"wrench": 16, "screwdriver": 22, "softMallet": 14, "hardHammer": 12, "crowbar": 20,
             "solderingIron": 160, "wireCutter": 18}
TOOL_NAMES = {"wrench": "Wrench", "screwdriver": "Screwdriver", "softMallet": "Soft Mallet", "hardHammer": "Hard Hammer",
              "crowbar": "Crowbar", "solderingIron": "Soldering Iron", "wireCutter": "Wire Cutter"}
TOOL_MAX_WEAR = {"wrench": 12800, "screwdriver": 25600, "softMallet": 12800, "hardHammer": 12800, "crowbar": 41500,
                 "solderingIron": 25600, "wireCutter": 25600}
TOOLBOX_SLOT = {"wrench": 0, "wireCutter": 1, "screwdriver": 2, "softMallet": 3, "hardHammer": 8, "crowbar": 9,
                "solderingIron": 10}
ELECTRIC = ("wrench", "screwdriver", "hardHammer", "solderingIron")


class Item:
    """An item stack. kind marks what the world logic treats specially: a GT tool kind, "toolbox", "tape"."""

    def __init__(self, name, damage=0, label=None, size=1, max_size=64, nbt=None, kind=None, wear=0, max_wear=0,
                 charge=None, max_charge=None):
        self.name, self.damage, self.label = name, damage, label or name
        self.size, self.max_size = size, max_size
        self.nbt = nbt
        self.kind = kind
        self.wear, self.max_wear = wear, max_wear
        self.charge, self.max_charge = charge, max_charge
        # toolbox contents
        self.tools = {}
        self.battery = None
        self.solder = 0

    def ident(self):
        if self.kind in ("toolbox",) or self.max_wear:
            return (self.name, self.damage, id(self))        # stateful items never merge
        return (self.name, self.damage, canon(self.nbt))

    def key(self):
        k = "%s:%d" % (self.name, self.damage)
        if self.nbt and "crop" in self.nbt: k += "#" + self.nbt["crop"]
        return k

    def copy(self, n=None):
        c = Item(self.name, self.damage, self.label, self.size if n is None else n, self.max_size, self.nbt, self.kind,
                 self.wear, self.max_wear, self.charge, self.max_charge)
        c.tools = dict(self.tools)
        c.battery = self.battery
        c.solder = self.solder
        return c

    def toolbox_nbt(self):
        """The GT toolbox's NBT as far as it was read in game (PLAN.md 15.6): `gt5u.toolbox:Contents`, Size 14,
        per slot the item id, Damage (= tool meta) and GT.ToolStats, the battery's GT.ItemCharge. The exact nesting
        is a guess (the in-game logs are not in the repo): Contents is a compound {Size, Items = list of
        {Slot, id, Count, Damage, tag}}, which is what src/robot/agent.lua reads."""
        items = []
        for kind, t in self.tools.items():
            tag = {"GT.ToolStats": {"PrimaryMaterial": "Steel", "SecondaryMaterial": "Wood",
                                    "MaxDamage": nbtlib.Long(t.max_wear), "Damage": nbtlib.Long(t.wear)}}
            if kind in ELECTRIC and t.charge is not None: tag["GT.ItemCharge"] = nbtlib.Long(int(t.charge))
            items.append({"Slot": nbtlib.Byte(TOOLBOX_SLOT[kind]), "id": nbtlib.Short(19000 + t.damage),
                          "Count": nbtlib.Byte(1), "Damage": nbtlib.Short(t.damage), "tag": tag})
        if self.solder:
            items.append({"Slot": nbtlib.Byte(4), "id": nbtlib.Short(19100), "Count": nbtlib.Byte(self.solder),
                          "Damage": nbtlib.Short(0), "tag": {}})
        if self.battery is not None:
            items.append({"Slot": nbtlib.Byte(7), "id": nbtlib.Short(19200), "Count": nbtlib.Byte(1),
                          "Damage": nbtlib.Short(0),
                          "tag": {"GT.ItemCharge": nbtlib.Long(int(self.battery.charge))}})
        return {"gt5u.toolbox:Contents": {"Size": nbtlib.Int(14), "Items": items}}

    def durability(self):
        """OC's robot.durability(): remaining fraction, or (None, reason)."""
        if self.max_wear: return max(0.0, 1.0 - self.wear / float(self.max_wear))
        return None

    def oc(self):
        d = {"name": self.name, "damage": self.damage, "maxDamage": 0, "size": self.size, "maxSize": self.max_size,
             "label": self.label, "hasTag": False}
        if self.kind == "toolbox":
            d["hasTag"] = True
            d["tag"] = nbtlib.dumps(self.toolbox_nbt())
            if self.battery is not None:
                d["charge"] = float(self.battery.charge)
                d["maxCharge"] = float(self.battery.max_charge)
        else:
            if self.nbt:
                d["hasTag"] = True
                d["tag"] = nbtlib.dumps(self.nbt_tree())
            if self.charge is not None:
                d["charge"], d["maxCharge"] = float(self.charge), float(self.max_charge)
        return d

    def nbt_tree(self):
        def conv(v):
            if isinstance(v, bool): return nbtlib.Byte(v)
            if isinstance(v, dict): return {k: conv(x) for k, x in v.items()}
            return v
        return conv(self.nbt)

    def __repr__(self):
        return "<%dx %s%s>" % (self.size, self.label, "" if not self.max_wear else " wear %d/%d" % (self.wear, self.max_wear))


def make_tool(kind, electric=False, wear=0):
    meta = TOOL_META[kind]
    if electric and kind in ELECTRIC: meta = {"wrench": 120, "screwdriver": 150, "hardHammer": 130, "solderingIron": 160}[kind]
    t = Item("gregtech:gt.metatool.01", meta, "%s (Steel)" % TOOL_NAMES[kind], 1, 1, kind=kind, wear=wear,
             max_wear=TOOL_MAX_WEAR[kind])
    if electric and kind in ELECTRIC:
        t.charge, t.max_charge = 100000, 100000
    return t


def make_toolbox(electric=True, battery_charge=100000, solder=8, tools=None):
    tb = Item("gregtech:gt.Toolbox", 0, "Toolbox", 1, 1, kind="toolbox")
    kinds = tools if tools is not None else ["wrench", "wireCutter", "screwdriver", "softMallet", "hardHammer",
                                              "crowbar", "solderingIron"]
    for k in kinds: tb.tools[k] = make_tool(k, electric=electric)
    tb.battery = Item("gregtech:gt.metaitem.01", 32500, "Lithium Battery", 1, 1, charge=battery_charge, max_charge=100000)
    tb.solder = solder
    return tb


def make_tape(n=16):
    return Item("gregtech:gt.metaitem.01", 32764, "Duct Tape", n, 64, kind="tape")


# ---------------------------------------------------------------- inventories, storage

class Inventory:
    def __init__(self, name="inventory", size=27, insert_face=None):
        self.name = name
        self.slots = [None] * size
        self.insert_face = insert_face      # absolute face that accepts items from outside (None = any)
        self.listeners = []
        self.pre_access = None              # hook(self) called before every read (lazy charging)

    def _touch(self):
        if self.pre_access: self.pre_access(self)

    def _changed(self):
        for f in list(self.listeners): f(self)

    def insert(self, item, face=None):
        """Insert a copy of `item` (all of item.size); returns the number actually inserted. `face` is the
        face of this inventory the source touches."""
        self._touch()
        if self.insert_face is not None and face is not None and face != self.insert_face: return 0
        left = item.size
        idn = item.ident()
        for i, st in enumerate(self.slots):
            if left <= 0: break
            if st is not None and st.ident() == idn and st.size < st.max_size:
                n = min(left, st.max_size - st.size)
                st.size += n
                left -= n
        for i, st in enumerate(self.slots):
            if left <= 0: break
            if st is None:
                n = min(left, item.max_size)
                self.slots[i] = item.copy(n)
                left -= n
        moved = item.size - left
        if moved: self._changed()
        return moved

    def insert_slot(self, i, item, face=None):
        """Insert into one given slot only (OC dropIntoSlot); returns the number inserted."""
        self._touch()
        if self.insert_face is not None and face is not None and face != self.insert_face: return 0
        if not 0 <= i < len(self.slots): return 0
        st = self.slots[i]
        if st is None:
            n = min(item.size, item.max_size)
            self.slots[i] = item.copy(n)
        elif st.ident() == item.ident():
            n = min(item.size, st.max_size - st.size)
            st.size += n
        else:
            return 0
        if n: self._changed()
        return n

    def count(self, pred):
        self._touch()
        return sum(st.size for st in self.slots if st is not None and pred(st))

    def total(self):
        self._touch()
        return sum(st.size for st in self.slots if st is not None)

    def take(self, pred, n):
        """Remove up to n items matching pred; returns list of removed Items (stack copies)."""
        self._touch()
        out = []
        for i, st in enumerate(self.slots):
            if n <= 0: break
            if st is not None and pred(st):
                k = min(n, st.size)
                out.append(st.copy(k))
                st.size -= k
                n -= k
                if st.size <= 0: self.slots[i] = None
        if out: self._changed()
        return out

    def take_slot(self, slot, n):
        self._touch()
        st = self.slots[slot]
        if st is None: return None
        k = min(n, st.size)
        out = st.copy(k)
        st.size -= k
        if st.size <= 0: self.slots[slot] = None
        self._changed()
        return out

    def stack(self, slot):
        self._touch()
        return self.slots[slot] if 0 <= slot < len(self.slots) else None

    def put(self, *items):
        for it in items: self.insert(it)
        return self

    def clear(self):
        self.slots = [None] * len(self.slots)
        self._changed()


class Tank:
    def __init__(self, name, label, amount, capacity):
        self.name, self.label, self.amount, self.capacity = name, label, amount, capacity


class Storage:
    """Everything the Logistics Pipes network (or AE2) can see: ident -> [template, count]."""

    def __init__(self):
        self.items = {}

    def add(self, item, n=None):
        n = item.size if n is None else n
        if n <= 0: return
        idn = item.ident()
        if idn in self.items: self.items[idn][1] += n
        else: self.items[idn] = [item.copy(1), n]

    def count(self, pred):
        return sum(c for t, c in self.items.values() if pred(t))

    def count_key(self, key): return self.count(lambda t: t.key() == key)

    def take(self, idn, n):
        e = self.items.get(idn)
        if not e: return 0
        k = min(n, e[1])
        e[1] -= k
        if e[1] <= 0: del self.items[idn]
        return k

    def listing(self):
        return [(idn, t, c) for idn, (t, c) in self.items.items()]


class AE2Network:
    """A stub for an ME network: shares a Storage and offers an export-bus style transfer. Extend when the AE2
    backend gets written (components me_interface / me_exportbus are not faked yet)."""

    def __init__(self, world, storage=None):
        self.world = world
        self.storage = storage or world.storage

    def export(self, key, n, inventory, face=None):
        moved = 0
        for idn, t, c in self.storage.listing():
            if t.key() != key: continue
            k = min(n - moved, c)
            put = inventory.insert(t.copy(k), face)
            self.storage.take(idn, put)
            moved += put
            if moved >= n: break
        return moved


class LPPipe:
    def __init__(self, world, uuid, inventory=None, face=None, request=True):
        self.world, self.uuid, self.inventory, self.face, self.request = world, uuid, inventory, face, request
        self.requests = []                 # log of (key, amount)


class Crop:
    def __init__(self, id_, name, drops, soil=None, min_tier=-1, stack=64):
        self.id, self.name = id_, name
        self.drops = drops                 # list of (Item template, drops per seed per 100-tick cycle)
        self.soil = soil                   # list of Item templates (any one) or None
        self.min_tier = min_tier


# ---------------------------------------------------------------- blocks

class Block:
    """Anything occupying a cell. click() answers a right-click on one face."""
    solid = True
    inventory = None
    tanks = None

    def click(self, item, face, sneak):
        return False, "air"


class InvBlock(Block):
    def __init__(self, inv, tanks=None):
        self.inventory = inv
        self.tanks = tanks


class TankBlock(Block):
    def __init__(self, tanks): self.tanks = tanks


class Charger(Block):
    def __init__(self, active=True): self.active = active


class PlainBlock(Block):
    pass


class ControllerBlock(Block):
    def __init__(self, farm): self.farm = farm
    def click(self, item, face, sneak): return self.farm.click(item, face)


class HatchBlock(Block):
    def __init__(self, hatch): self.hatch = hatch
    def click(self, item, face, sneak): return self.hatch.click(item, face)


class PipeBlock(Block):
    pass


# ---------------------------------------------------------------- the farm

class Farm:
    """MTEIndustrialFarm as PLAN.md section 1 describes it."""
    CYCLE = 100
    LOAD_PERIOD = 5

    def __init__(self, world, name, tier, pos, front, in_pos, out_pos, in_front=None, mode="input", problems=()):
        self.world, self.name, self.tier = world, name, tier
        self.pos, self.front = pos, dirn(front)
        self.in_pos, self.out_pos = in_pos, out_pos
        self.in_front = dirn(in_front) if in_front is not None else self.front
        self.mode = mode
        self.problems = set(problems)
        self.enabled = True
        self.power_ok = True
        self.hatch = None
        self.crop = None
        self.seeds = []                    # loaded seed Items
        self.soil = []                     # loaded soil Items
        self.gen = 0
        self.frac = {}
        self.load_pending = False
        self.cycles_done = 0
        self.log = []
        self.in_bus = Inventory("gregtech:gt.blockmachines.bus.in", 17, insert_face=self.in_front)
        self.out_bus = Inventory("gregtech:gt.blockmachines.bus.out", 16)
        self.in_bus.listeners.append(lambda inv: self.schedule_load())
        self.out_bus.listeners.append(lambda inv: world.schedule_drain(self.out_bus))
        world.blocks[pos] = ControllerBlock(self)
        world.blocks[in_pos] = InvBlock(self.in_bus)
        world.blocks[out_pos] = InvBlock(self.out_bus)
        self.cycle_end = 0
        self._from_farm = False
        if mode == "input": self.schedule_load()

    # ---- numbers
    @property
    def capacity(self): return (2 * (3 + 2 * self.tier) + 1) ** 2

    @property
    def seed_count(self): return sum(i.size for i in self.seeds)

    @property
    def soil_count(self): return sum(i.size for i in self.soil)

    def running(self):
        return self.mode == "farm" and self.enabled and self.power_ok and self.seed_count > 0

    def note(self, text):
        self.log.append((self.world.sim.clock, text))

    # ---- state checks
    def refresh(self):
        """stopMachine in the three cases PLAN.md lists: all 6 problems, power loss (incomplete structure not modelled)."""
        if self.enabled and (len(self.problems) >= 6 or not self.power_ok):
            self.enabled = False
            self.note("switched off")
        self.world.refresh_signals()

    def add_problem(self, name=None):
        free = [p for p in PROBLEMS if p not in self.problems]
        if not free: return
        self.problems.add(name or free[self.world.sim.rng.randrange(len(free))])
        self.refresh()

    def set_power(self, ok):
        self.power_ok = ok
        self.refresh()

    # ---- clicks
    def click(self, item, face):
        if face != self.front: return False, "wrong face"
        if item is None: return False, "air"
        if item.kind == "screwdriver":
            self._wear(item)
            self.set_mode({"input": "farm", "farm": "output", "output": "input"}[self.mode])
            return True, "block_activated"
        if item.kind == "softMallet":
            # GregTech tool modes: 0 toggles, 1 only enables, 2 only disables (BaseMetaTileEntity.onRightclick)
            self._wear(item)
            mode = getattr(item, "mode", 0) or 0
            was = self.enabled
            self.enabled = True if mode == 1 else (False if mode == 2 else not was)
            self.refresh()
            self.note("%s by mallet" % ("enabled" if self.enabled else "disabled"))
            if self.enabled and not was: self.wake("switched on")
            return True, "block_activated"
        return False, "block_activated"

    def _wear(self, item):
        item.wear += 1

    def set_mode(self, new):
        """A screwdriver click. Like MTEIndustrialFarm.setMachineMode, it schedules no recipe check: a farm that is
        busy (farm mode, running) picks the new mode up at the end of its cycle, but an idle one (loaded in input
        mode, or never started) stays idle until something wakes it (a mallet switching it on, its GUI, or a change
        in a hatch, which input mode gets from the arriving seeds)."""
        busy = self.mode == "farm" and self.running_for_output()
        old, self.mode = self.mode, new
        self.gen += 1
        self.note("mode %s -> %s" % (old, new))
        if new != "input" and not busy:
            self.asleep = True
            self.note("idle after the mode change: no recipe check until woken")
            self.world.refresh_signals()
            return
        self.asleep = False
        self._start(old, new)

    def wake(self, why):
        """Something made GregTech check the recipe (hasWorkJustBeenEnabled, the GUI, a hatch change)."""
        if not getattr(self, "asleep", False): return
        self.asleep = False
        self.note("woken (%s)" % why)
        self.gen += 1
        self._start("input" if self.mode == "output" else None, self.mode)

    def open_gui(self):
        self.wake("GUI opened and closed")

    def _start(self, old, new):
        w = self.world
        self._from_farm = old == "farm"
        gen = self.gen
        if new == "input":
            self.schedule_load()
        elif new == "farm":
            self.cycle_end = w.sim.clock + self.CYCLE
            w.sim.after(self.CYCLE, lambda: self._cycle(gen))
        elif new == "output":
            if old == "input":
                w.sim.after(self.LOAD_PERIOD, lambda: self._cycle(gen))
            # from farm mode the pending cycle event of the old generation finishes the output; re-arm it
            else:
                w.sim.after(self._ticks_to_cycle_end(), lambda: self._cycle(gen))
        w.refresh_signals()

    def _ticks_to_cycle_end(self):
        return max(1, self.cycle_end - self.world.sim.clock)

    # ---- input mode
    def schedule_load(self):
        if self.mode != "input" or self.load_pending: return
        self.load_pending = True
        self.world.sim.after(self.LOAD_PERIOD, self._load)

    def _load(self):
        self.load_pending = False
        if self.mode != "input": return
        bus = self.in_bus
        crop = self.crop
        if crop is None:
            for st in bus.slots:
                if st is not None and st.nbt and "crop" in st.nbt and st.nbt["crop"] in self.world.crops:
                    c = self.world.crops[st.nbt["crop"]]
                    if c.min_tier <= self.tier:
                        crop = c
                        break
        if crop is None: return
        is_seed = lambda s_: s_.name == "cropsnh:genericSeed" and s_.nbt and s_.nbt.get("crop") == crop.id
        room = self.capacity - self.seed_count
        n = min(room, bus.count(is_seed))
        soil_pred = None
        if crop.soil:
            if self.soil:
                soil_pred = lambda s_: s_.ident() == self.soil[0].ident()
            else:
                for st in bus.slots:
                    if st is not None and any(st.ident() == t.ident() for t in crop.soil):
                        soil_pred = lambda s_, i=st.ident(): s_.ident() == i
                        break
            if soil_pred is None: return
            n = min(n, bus.count(soil_pred))
        if n <= 0: return
        self.crop = crop
        for it in bus.take(is_seed, n): self._merge(self.seeds, it)
        if soil_pred:
            for it in bus.take(soil_pred, n): self._merge(self.soil, it)
        self.note("loaded %d %s" % (n, crop.name))
        self.world.refresh_signals()

    @staticmethod
    def _merge(lst, item):
        for x in lst:
            if x.ident() == item.ident():
                x.size += item.size
                return
        lst.append(item)

    # ---- farm / output mode
    def _cycle(self, gen):
        if gen != self.gen: return
        w = self.world
        if (self.mode == "farm" or (self.mode == "output" and self._from_farm)) and self.running_for_output():
            self._produce()
        self.cycle_end = w.sim.clock + self.CYCLE
        self.refresh()
        if self.mode == "farm":
            w.sim.after(self.CYCLE, lambda: self._cycle(gen))
        elif self.mode == "output":
            for it in self.seeds + self.soil: self.out_bus.insert(it)
            self.note("output: %d seeds and %d soil returned" % (self.seed_count, self.soil_count))
            self.seeds, self.soil, self.crop = [], [], None
            w.refresh_signals()

    def running_for_output(self):
        return self.enabled and self.power_ok and self.seed_count > 0 and self.crop is not None

    def _produce(self):
        eff = 1.0 - 0.1 * len(self.problems)
        n = self.seed_count
        for tmpl, rate in self.crop.drops:
            x = self.frac.get(tmpl.ident(), 0.0) + n * rate * eff
            whole = int(x)
            self.frac[tmpl.ident()] = x - whole
            if whole > 0: self.out_bus.insert(tmpl.copy(whole))
        self.cycles_done += 1


class MaintHatch:
    """A maintenance hatch, possibly shared by several farms (each fix goes to the first farm that needs it)."""

    def __init__(self, world, group, pos, front, farms):
        self.world, self.group, self.pos, self.front = world, group, pos, dirn(front)
        self.farms = list(farms)
        for f in self.farms: f.hatch = self
        world.blocks[pos] = HatchBlock(self)
        self.clicks = []                   # log of (tick, what)

    def _fix(self, kind):
        for f in self.farms:
            if kind in f.problems:
                f.problems.discard(kind)
                return True
        return False

    def click(self, item, face):
        w = self.world
        if face != self.front: return False, "wrong face"
        if item is None: return False, "air"
        if item.kind == "tape":
            if item.size <= 0: return False, "empty"
            item.size -= 1
            for k in PROBLEMS: self._fix(k)
            self.clicks.append((w.sim.clock, "tape"))
        elif item.kind == "toolbox":
            self._toolbox(item)
            self.clicks.append((w.sim.clock, "toolbox"))
        else:
            return True, "block_activated"     # a single tool only opens the GUI
        for f in self.farms: f.refresh()
        w.refresh_signals()
        return True, "block_activated"

    def _toolbox(self, tb):
        bat = tb.battery
        for kind in PROBLEMS:
            t = tb.tools.get(kind)
            if t is None: continue
            if not any(kind in f.problems for f in self.farms): continue
            if kind == "solderingIron":
                if tb.solder < 1 or bat is None or bat.charge < 10000: continue
                bat.charge -= 10000
                tb.solder -= 1
            elif kind in ELECTRIC and t.charge is not None:
                if bat is None or bat.charge < 100: continue
                bat.charge -= 100
            else:
                t.wear += 100
                if t.wear >= t.max_wear: del tb.tools[kind]
            self._fix(kind)


# ---------------------------------------------------------------- robots

class RobotBody:
    """The robot in the world: position, facing, inventory, tool slot, energy."""
    DRAIN_PER_TICK = 0.75            # 15 per second while switched on
    MOVE_COST = 15.0
    TURN_COST = 2.5
    CHARGE_PER_TICK = 100.0

    def __init__(self, world, name, pos, facing, inv_size=16, energy=20000.0, max_energy=20000.0, creative=False):
        self.world, self.name = world, name
        self.pos, self.facing = tuple(pos), dirn(facing)
        self.slots = [None] * inv_size
        self.tool = None
        self.selected = 1
        self.energy, self.max_energy = energy, max_energy
        self.creative = creative
        self.last_sync = world.sim.clock
        self.machine = None
        self.moves = []                  # log of positions
        self.clicks = []                 # log of (tick, pos, face, tool kind, accepted)
        world.robots.append(self)

    def sync(self):
        w = self.world
        dt = w.sim.clock - self.last_sync
        self.last_sync = w.sim.clock
        if dt <= 0 or self.creative: return
        on = self.machine is not None and self.machine.state in ("running", "sleeping", "sleeping_call", "booting")
        if on: self.energy -= self.DRAIN_PER_TICK * dt
        if self._charging(): self.energy += self.CHARGE_PER_TICK * dt
        self.energy = min(self.max_energy, self.energy)
        if self.energy <= 0 and on:
            self.energy = 0.0
            self.machine.stop("out of energy")

    def _charging(self):
        for d in range(6):
            b_ = self.world.blocks.get(add(self.pos, d))
            if isinstance(b_, Charger) and b_.active: return True
        return False

    def spend(self, amount):
        self.sync()
        if self.creative: return True
        if self.energy < amount: return False
        self.energy -= amount
        return True

    def insert(self, item):
        """Put a stack into the robot's inventory, selected slot first; returns the number moved."""
        left = item.size
        order = [self.selected - 1] + [i for i in range(len(self.slots)) if i != self.selected - 1]
        for i in order:
            st = self.slots[i]
            if left > 0 and st is not None and st.ident() == item.ident() and st.size < st.max_size:
                n = min(left, st.max_size - st.size)
                st.size += n
                left -= n
        for i in order:
            if left > 0 and self.slots[i] is None:
                n = min(left, item.max_size)
                self.slots[i] = item.copy(n)
                left -= n
        return item.size - left

    def energy_pair(self):
        self.sync()
        return (self.energy, self.max_energy)

    # ---- movement
    def move(self, side):
        w = self.world
        d = rel_to_abs(self.facing, side)
        tgt = add(self.pos, d)
        if w.solid(tgt): return (None, b"solid")
        # a robot is a block to OpenComputers: moving into one fails as "solid" (WorldAware.blockContent)
        if w.robot_collide and w.robot_at(tgt) is not None: return (None, b"solid")
        if d != 0 and not w.flight_ok(tgt): return (None, b"impossible move")
        if not self.spend(self.MOVE_COST): return (None, b"not enough energy")
        self.pos = tgt
        self.moves.append(tgt)
        return True

    def turn(self, clockwise):
        if not self.spend(self.TURN_COST): return (None, b"not enough energy")
        self.facing = RIGHT[self.facing] if clockwise else LEFT[self.facing]
        return True

    # ---- clicking
    def use(self, side, face, sneak):
        d = rel_to_abs(self.facing, side)
        tgt = add(self.pos, d)
        blk = self.world.blocks.get(tgt)
        item = self.tool
        if blk is None:
            self.clicks.append((self.world.sim.clock, tgt, None, item.kind if item else None, False))
            return (False, b"air")
        if face is not None:
            faces = [rel_to_abs(self.facing, face)]
        else:
            # OC tries the far face, then the side faces; never the face that looks at the robot
            faces = [d] + [x for x in range(6) if x not in (d, OPP[d])]
        for f in faces:
            ok, how = blk.click(item, f, sneak)
            self.clicks.append((self.world.sim.clock, tgt, f, item.kind if item else None, ok))
            if ok:
                if item is not None and item.kind in ("screwdriver", "softMallet") and item.wear >= item.max_wear:
                    self.tool = None
                if item is not None and item.kind == "tape" and item.size <= 0: self.tool = None
                return (True, b(how))
        return (False, b(how))


def b(x): return x.encode() if isinstance(x, str) else x


# ---------------------------------------------------------------- the world

class World:
    def __init__(self, sim, ground_y=63, nav_origin=(0, 0, 0), lp_delay=20):
        self.sim = sim
        sim.world = self
        self.ground_y = ground_y         # every cell with y <= ground_y is solid
        self.holes = set()
        self.solids = set()
        self.blocks = {}
        self.storage = Storage()
        self.ae2 = AE2Network(self)
        self.crops = {}
        self.farms = {}
        self.hatches = {}
        self.robots = []
        self.pipes = {}
        self.lp_idents = {}              # identifier key -> item ident, shared by every pipe
        self._lp_keys = {}
        self.lp_delay = lp_delay
        self.lp_powered = True           # False: every request is refused with NO_POWER (no Logistics Power Junction)
        self.nav_origin = nav_origin
        self.nav_range = 128
        self.bindings = []               # (kind, targets, redstone component, side, colour)
        self._sig_pending = False
        self._drain_pending = set()
        self.flight_limit = 8
        self.robot_collide = True        # False: robots pass through each other (only for memory tests)
        sim.at(0, self._tick_robots)

    # ---- grid
    def solid(self, pos):
        if pos in self.holes: return False
        if pos[1] <= self.ground_y: return True
        if pos in self.solids: return True
        b_ = self.blocks.get(pos)
        return b_ is not None and b_.solid

    def flight_ok(self, pos):
        x, y, z = pos
        return any(self.solid((x, y - k, z)) for k in range(1, self.flight_limit + 1))

    def robot_at(self, pos):
        for r in self.robots:
            if r.pos == pos: return r
        return None

    def wall(self, x0, x1, y0, y1, z0, z1):
        for x in range(x0, x1 + 1):
            for y in range(y0, y1 + 1):
                for z in range(z0, z1 + 1): self.solids.add((x, y, z))

    def inventory_at(self, pos):
        b_ = self.blocks.get(pos)
        return b_.inventory if b_ is not None else None

    # ---- building
    def add_crop(self, id_, name, drops, soil=None, min_tier=-1):
        self.crops[id_] = Crop(id_, name, drops, soil, min_tier)
        return self.crops[id_]

    def seed(self, crop_id, n=1, gr=1, ga=1, re=1):
        c = self.crops[crop_id]
        return Item("cropsnh:genericSeed", 0, c.name + " Seeds", n, 64,
                    nbt={"crop": crop_id, "gr": gr, "ga": ga, "re": re, "scan": 4})

    def add_farm(self, name, tier, pos, front, in_pos, out_pos, **kw):
        f = Farm(self, name, tier, tuple(pos), front, tuple(in_pos), tuple(out_pos), **kw)
        self.farms[name] = f
        return f

    def add_hatch(self, group, pos, front, farms):
        h = MaintHatch(self, group, tuple(pos), front, [self.farms[f] if isinstance(f, str) else f for f in farms])
        self.hatches[group] = h
        return h

    def add_chest(self, pos, name="chest", size=27, face=None):
        inv = Inventory(name, size, insert_face=face)
        self.blocks[tuple(pos)] = InvBlock(inv)
        return inv

    def add_charger(self, pos, active=True):
        c = Charger(active)
        self.blocks[tuple(pos)] = c
        return c

    def add_toolbox_charger(self, pos, slots=4, rate=128.0):
        inv = Inventory("toolbox_charger", slots)
        st = {"last": self.sim.clock}

        def update(_inv):
            dt = self.sim.clock - st["last"]
            st["last"] = self.sim.clock
            if dt <= 0: return
            for it in _inv.slots:
                if it is not None and it.kind == "toolbox" and it.battery is not None:
                    it.battery.charge = min(it.battery.max_charge, it.battery.charge + rate * dt)
                    for t in it.tools.values():
                        if t.charge is not None and it.battery.charge >= 100 and t.charge < t.max_charge:
                            need = min(t.max_charge - t.charge, rate * dt)
                            t.charge += need
        inv.pre_access = update
        self.blocks[tuple(pos)] = InvBlock(inv)
        return inv

    def add_tank(self, pos, name, label, amount, capacity):
        self.blocks[tuple(pos)] = TankBlock([Tank(name, label, amount, capacity)])

    def add_plain(self, *positions):
        for p in positions: self.blocks[tuple(p)] = PlainBlock()

    def add_lp_pipe(self, uuid, inventory=None, face=None, request=True, pos=None):
        p = LPPipe(self, uuid, inventory, face, request)
        self.pipes[uuid] = p
        if pos is not None: self.blocks[tuple(pos)] = PipeBlock()
        return p

    def add_robot(self, name, pos, facing="north", **kw):
        return RobotBody(self, name, pos, facing, **kw)

    # ---- LP requests
    def lp_key(self, idn):
        k = self._lp_keys.get(idn)
        if k is None:
            k = self._lp_keys[idn] = "id%d" % len(self._lp_keys)
            self.lp_idents[k] = idn
        return k

    def lp_request(self, pipe, idn, amount):
        """Returns "DONE" and the requested list, or an error status. Items leave storage now and arrive after
        lp_delay ticks (back into storage if the inventory is full)."""
        if not self.lp_powered: return "NO_POWER", []
        have = self.storage.items.get(idn)
        amount = int(amount)
        if have is None or amount <= 0: return "MISSING", []
        tmpl = have[0]
        if have[1] < amount: return "MISSING", [(tmpl, amount - have[1])]
        if pipe.inventory is None: return "NO_DESTINATION", []
        self.storage.take(idn, amount)
        pipe.requests.append((tmpl.key(), amount))

        def deliver():
            put = pipe.inventory.insert(tmpl.copy(amount), pipe.face)
            if put < amount: self.storage.add(tmpl, amount - put)
        self.sim.after(self.lp_delay, deliver)
        return "DONE", [(tmpl, amount)]

    def schedule_drain(self, inv):
        """An output bus with a basic LP pipe on it: whatever lands there goes back to storage."""
        if id(inv) in self._drain_pending: return
        self._drain_pending.add(id(inv))

        def drain():
            self._drain_pending.discard(id(inv))
            for i, st in enumerate(inv.slots):
                if st is not None:
                    self.storage.add(st)
                    inv.slots[i] = None
        self.sim.after(10, drain)

    # ---- signals
    def bind_detector(self, kind, targets, redstone, side, colour):
        """kind "maint": signal 15 while any target farm has >= 1 problem; "off": while any is switched off."""
        farms = [self.farms[t] if isinstance(t, str) else t for t in (targets if isinstance(targets, (list, tuple)) else [targets])]
        if isinstance(colour, str): colour = COLOURS[colour]      # None = a plain (not bundled) signal on `side`
        self.bindings.append((kind, farms, redstone, side, colour))
        self.refresh_signals()

    def refresh_signals(self):
        if self._sig_pending: return
        self._sig_pending = True

        def apply():
            self._sig_pending = False
            for kind, farms, rs, side, colour in self.bindings:
                if kind == "maint": on = any(len(f.problems) >= 1 for f in farms)
                else: on = any(not f.enabled for f in farms)
                if colour is None: rs.set_input(side, 15 if on else 0)     # a plain signal on that side
                else: rs.set_bundled(side, colour, 15 if on else 0)
        self.sim.after(1, apply)

    # ---- periodic
    def _tick_robots(self):
        for r in self.robots: r.sync()
        self.sim.after(200, self._tick_robots)

    def random_problems(self, farm, mean_seconds):
        """New maintenance problems for `farm` at random times (exponential, mean_seconds apart)."""
        def nxt():
            dt = self.sim.rng.expovariate(1.0 / mean_seconds)
            self.sim.after_s(dt, fire)

        def fire():
            farm.add_problem()
            nxt()
        nxt()
