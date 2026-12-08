"""Fake components that live in the world: transposer, logisticspipe, and the robot's robot / navigation /
inventory_controller. They read and change world.py's objects."""
import math

from oc import Component, OCError, arg_str, arg_int, arg_num, arg_bool, tn, b
import world as W


def _side(a, i=1):
    sd = arg_int(a, i)
    if sd < 0 or sd > 5: raise OCError("invalid side")
    return sd


def _stack(it):
    return it.oc() if it is not None else None


# ---------------------------------------------------------------- transposer

class Transposer(Component):
    """Absolute sides. Items go into a bus only through its insert face (PLAN.md 15.7); reads work from any face."""
    type = "transposer"
    DELAYS = {"transferItem": 10, "transferFluid": 10}

    def __init__(self, world, pos, address=None):
        super().__init__(address)
        self.world, self.pos = world, tuple(pos)

    def _blk(self, side): return self.world.blocks.get(W.add(self.pos, side))

    def _inv(self, side):
        bl = self._blk(side)
        return bl.inventory if bl is not None else None

    def m_getInventoryName(self, *a):
        inv = self._inv(_side(a))
        return b(inv.name) if inv is not None else None

    def m_getInventorySize(self, *a):
        inv = self._inv(_side(a))
        return len(inv.slots) if inv is not None else None

    def m_getSlotStackSize(self, *a):
        inv = self._inv(_side(a))
        if inv is None: return None
        st = inv.stack(arg_int(a, 2) - 1)
        return st.size if st else 0

    def m_getStackInSlot(self, *a):
        inv = self._inv(_side(a))
        if inv is None: return None
        slot = arg_int(a, 2)
        if slot < 1 or slot > len(inv.slots): raise OCError("invalid slot")
        return _stack(inv.stack(slot - 1))

    def m_getAllStacks(self, *a):
        inv = self._inv(_side(a))
        if inv is None: return None
        m = self.machine
        stacks = [_stack(inv.stack(i)) or {} for i in range(len(inv.slots))]
        state = {"i": 0}

        def nxt(*_):
            if state["i"] >= len(stacks): return None
            v = stacks[state["i"]]
            state["i"] += 1
            return v

        obj = m.lua_obj({"getAll": lambda *_: {i: v for i, v in enumerate(stacks)},
                         "count": lambda *_: len(stacks), "reset": lambda *_: state.update(i=0)})
        mk = m.L.eval(b"function(o, it) return setmetatable(o, {__call = function() return it() end}) end")
        return mk(obj, m.mkfn(m._wrapcb(nxt)))

    def m_getTankCount(self, *a):
        bl = self._blk(_side(a))
        return len(bl.tanks) if bl is not None and bl.tanks else 0

    def _tanks(self, a):
        bl = self._blk(_side(a))
        return bl.tanks if bl is not None and bl.tanks else None

    @staticmethod
    def _fluid(t):
        if t.amount <= 0: return {"amount": 0, "capacity": t.capacity}
        return {"name": t.name, "label": t.label, "amount": t.amount, "capacity": t.capacity, "hasTag": False}

    def m_getFluidInTank(self, *a):
        tanks = self._tanks(a)
        if tanks is None: return None
        if len(a) > 1 and a[1] is not None:
            i = arg_int(a, 2)
            if i < 1 or i > len(tanks): raise OCError("invalid tank index")
            return self._fluid(tanks[i - 1])
        d = {i + 1: self._fluid(t) for i, t in enumerate(tanks)}
        d["n"] = len(tanks)
        return d

    def m_getTankLevel(self, *a):
        tanks = self._tanks(a)
        return tanks[arg_int(a, 2) - 1].amount if tanks else 0

    def m_getTankCapacity(self, *a):
        tanks = self._tanks(a)
        return tanks[arg_int(a, 2) - 1].capacity if tanks else 0

    def m_transferItem(self, *a):
        src_side, sink_side = _side(a, 1), _side(a, 2)
        count = arg_int(a, 3, 64)
        src, sink = self._inv(src_side), self._inv(sink_side)
        if src is None or sink is None: raise OCError("no inventory")
        slot = arg_int(a, 4, 0) if len(a) > 3 and a[3] is not None else None
        sink_slot = arg_int(a, 5, 0) if len(a) > 4 and a[4] is not None else None
        face = W.OPP[sink_side]
        moved = 0
        for i in ([slot - 1] if slot else range(len(src.slots))):
            if moved >= count: break
            st = src.stack(i)
            if st is None: continue
            part = src.take_slot(i, count - moved)
            put = sink.insert_slot(sink_slot - 1, part, face) if sink_slot else sink.insert(part, face)
            if put < part.size:
                back = part.copy(part.size - put)
                if src.slots[i] is None: src.slots[i] = back
                else: src.slots[i].size += back.size
            moved += put
        return moved


# ---------------------------------------------------------------- logistics pipes

class LogisticsPipe(Component):
    """In 1.5.39 the component has the single method getPipe(); the returned object carries the commands. Every call
    on the object works with dot syntax. makeRequest rejects integer amounts like the real game."""
    type = "logisticspipe"

    def __init__(self, world, pipe, address=None):
        super().__init__(address)
        self.world, self.pipe = world, pipe
        self.idents = world.lp_idents      # shared: an identifier from one pipe works on every pipe

    @staticmethod
    def _tagtype(v):
        if isinstance(v, bool): return "NBTTagByte"
        if isinstance(v, int): return "NBTTagInt"
        if isinstance(v, float): return "NBTTagDouble"
        if isinstance(v, dict): return "NBTTagCompound"
        return "NBTTagString"

    def _conv(self, v):
        if isinstance(v, dict): return {"type": "NBTTagCompound", "value": {k: self._conv(x) for k, x in v.items()}}
        return {"type": self._tagtype(v), "value": v}

    def _factories(self):
        """Light proxy objects for ItemIdentifier and the (identifier, count) pairs, one set per Lua state (they
        behave like OC's wrapped Java values: a small table, methods made on access)."""
        m, world = self.machine, self.world
        if getattr(self, "_fact_for", None) is not m.L:
            tm = world.__dict__.setdefault("lp_tmpls", {})

            def ident(t, name, *_):
                tmpl = tm[b(t[b"_k"]).decode()]
                if name == "getName": return tmpl.label
                if name == "getIdName": return tmpl.name
                if name == "getData": return tmpl.damage
                if name == "hasTagCompound": return bool(tmpl.nbt)
                if name == "getTagCompound": return self._conv(tmpl.nbt) if tmpl.nbt else None
                raise OCError("no method " + name)

            mk_ident = m.proxy_factory(["getName", "getIdName", "getData", "hasTagCompound", "getTagCompound"], ident)

            def pair(t, name, *_):
                if t[b"_bad"]: raise OCError("not enough memory")
                if name == "getValue1": return mk_ident({"_k": b(t[b"_k"])})
                return t[b"_n"]

            self._fact = (mk_ident, m.proxy_factory(["getValue1", "getValue2"], pair))
            self._fact_for = m.L
        return self._fact

    def m_getPipe(self):
        m, pipe, world = self.machine, self.pipe, self.world
        d = {"getRouterUUID": lambda *_: pipe.uuid, "canAccess": lambda *_: True}
        if pipe.request:
            def available(*_):
                out = []
                _, mk_pair = self._factories()
                tm = world.lp_tmpls
                bad = 0
                if getattr(world, "lp_oom_lists", 0) > 0:      # test hook: this many listings run out of memory
                    world.lp_oom_lists -= 1
                    bad = 1
                for idn, tmpl, cnt in sorted(world.storage.listing(), key=lambda e: (e[1].label, e[1].key())):
                    k = world.lp_key(idn)
                    tm[k] = tmpl
                    out.append(mk_pair({"_k": k, "_n": cnt, "_bad": bad}))
                return out

            def _ident_of(item):
                try: return self.idents[b(item[b"_k"]).decode()]
                except Exception: raise OCError("bad argument #1 (ItemIdentifier expected)")

            def amount(*a):
                if not a: raise OCError("not enough arguments")
                return world.storage.items.get(_ident_of(a[-1]), [None, 0])[1]

            def request(*a):
                if len(a) > 2: a = a[-2:]       # called with the object as first argument (colon syntax)
                if len(a) < 2: raise OCError("not enough arguments")
                item, amt = a
                if isinstance(amt, bool) or not isinstance(amt, (int, float)):
                    return (None, b"Method 'makeRequest(ItemIdentifier, %s)' not found" % tn(amt).encode())
                if isinstance(amt, int):
                    return (None, b"Method 'makeRequest(ItemIdentifier, Long)' not found (only makeRequest(ItemIdentifier, Double) exists)")
                idn = _ident_of(item)
                status, lst = world.lp_request(pipe, idn, math.floor(amt))
                return (status, [m.lua_obj({"getName": (lambda t=t: t.label), "getAmount": (lambda n=n: n)}) for t, n in lst])

            d["getAvailableItems"] = available
            d["getItemAmount"] = amount
            d["makeRequest"] = request
        return m.lua_obj(d)


def _is_num(x): return isinstance(x, (int, float)) and not isinstance(x, bool)


# ---------------------------------------------------------------- robot

class RobotComp(Component):
    type = "robot"
    DELAYS = {"move": 8, "turn": 8, "use": 4, "drop": 2, "suck": 2}

    def __init__(self, body, address=None):
        super().__init__(address)
        self.body = body

    def m_move(self, *a): return self.body.move(_side(a))
    def m_turn(self, *a): return self.body.turn(arg_bool(a, 1))
    def m_name(self): return b(self.body.name)
    def m_inventorySize(self): return len(self.body.slots)

    def m_select(self, *a):
        if a and a[0] is not None:
            n = arg_int(a, 1)
            if n < 1 or n > len(self.body.slots): raise OCError("invalid slot")
            self.body.selected = n
        return self.body.selected

    def m_count(self, *a):
        n = arg_int(a, 1, self.body.selected)
        st = self.body.slots[n - 1] if 1 <= n <= len(self.body.slots) else None
        return st.size if st else 0

    def m_durability(self):
        t = self.body.tool
        if t is None: return (None, b"no tool equipped")
        d = t.durability()
        if d is None: return (None, b"tool cannot be damaged")
        return d

    def m_detect(self, *a):
        w = self.body.world
        pos = W.add(self.body.pos, W.rel_to_abs(self.body.facing, _side(a)))
        if w.robot_at(pos) is not None: return (True, b"solid")      # a robot is a block, not an entity
        if w.solid(pos): return (True, b"solid")
        return (False, b"air")

    def m_use(self, *a):
        side = _side(a)
        face = None
        if len(a) > 1 and a[1] is not None:
            face = arg_int(a, 2)
            if face < 0 or face > 5: raise OCError("invalid side")
        sneak = bool(a[2]) if len(a) > 2 and a[2] is not None else False
        return self.body.use(side, face, sneak)

    def m_drop(self, *a):
        body = self.body
        d = W.rel_to_abs(body.facing, _side(a))
        inv = body.world.inventory_at(W.add(body.pos, d))
        st = body.slots[body.selected - 1]
        if inv is None or st is None: return False
        n = min(arg_int(a, 2, 64), st.size)
        put = inv.insert(st.copy(n), W.OPP[d])
        st.size -= put
        if st.size <= 0: body.slots[body.selected - 1] = None
        return put > 0

    def m_suck(self, *a):
        body = self.body
        d = W.rel_to_abs(body.facing, _side(a))
        inv = body.world.inventory_at(W.add(body.pos, d))
        if inv is None: return False
        want = arg_int(a, 2, 64)
        for i, st in enumerate(inv.slots):
            if st is not None:
                part = inv.take_slot(i, want)
                put = body.insert(part)
                if put < part.size: inv.insert(part.copy(part.size - put))
                return put > 0
        return False


class Navigation(Component):
    type = "navigation"

    def __init__(self, body, address=None):
        super().__init__(address)
        self.body = body

    def m_getPosition(self):
        w = self.body.world
        o = w.nav_origin
        rel = [self.body.pos[i] - o[i] for i in range(3)]
        if any(abs(r) >= w.nav_range for r in rel[0::2]) or abs(rel[1]) >= w.nav_range:
            return (None, b"out of range")
        return (rel[0] + 0.5, rel[1] + 0.5, rel[2] + 0.5)

    def m_getFacing(self): return self.body.facing
    def m_getRange(self): return self.body.world.nav_range


class InventoryController(Component):
    type = "inventory_controller"
    DELAYS = {"suckFromSlot": 2, "dropIntoSlot": 2, "equip": 1}

    def __init__(self, body, address=None):
        super().__init__(address)
        self.body = body

    def _slot(self, a, i=1):
        n = arg_int(a, i, self.body.selected)
        if n < 1 or n > len(self.body.slots): raise OCError("invalid slot")
        return n

    def _ext(self, side):
        body = self.body
        d = W.rel_to_abs(body.facing, side)
        return body.world.inventory_at(W.add(body.pos, d)), W.OPP[d]

    def m_getStackInInternalSlot(self, *a):
        n = self._slot(a)
        return _stack(self.body.slots[n - 1])

    def m_getInventorySize(self, *a):
        inv, _ = self._ext(_side(a))
        return len(inv.slots) if inv is not None else None

    def m_getStackInSlot(self, *a):
        inv, _ = self._ext(_side(a))
        if inv is None: return None
        n = arg_int(a, 2)
        if n < 1 or n > len(inv.slots): raise OCError("invalid slot")
        return _stack(inv.stack(n - 1))

    def m_equip(self):
        body = self.body
        i = body.selected - 1
        body.tool, body.slots[i] = body.slots[i], body.tool
        return body.tool is not None or body.slots[i] is not None

    def m_suckFromSlot(self, *a):
        inv, _ = self._ext(_side(a))
        if inv is None: return (None, b"no inventory")
        n = arg_int(a, 2)
        if n < 1 or n > len(inv.slots): raise OCError("invalid slot")
        want = arg_int(a, 3, 64)
        if inv.stack(n - 1) is None: return False
        part = inv.take_slot(n - 1, want)
        put = self.body.insert(part)
        if put < part.size:
            if inv.slots[n - 1] is None: inv.slots[n - 1] = part.copy(part.size - put)
            else: inv.slots[n - 1].size += part.size - put
        return put > 0

    def m_dropIntoSlot(self, *a):
        inv, face = self._ext(_side(a))
        if inv is None: return (None, b"no inventory")
        n = arg_int(a, 2)
        if n < 1 or n > len(inv.slots): raise OCError("invalid slot")
        want = arg_int(a, 3, 64)
        body = self.body
        st = body.slots[body.selected - 1]
        if st is None: return False
        put = inv.insert_slot(n - 1, st.copy(min(want, st.size)), face)
        st.size -= put
        if st.size <= 0: body.slots[body.selected - 1] = None
        return put > 0
