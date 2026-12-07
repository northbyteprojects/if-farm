"""OpenComputers machine simulator: raw machine API only (no OpenOS), one LuaRuntime (Lua 5.3) per machine.

Time is counted in ticks (0.05 s). A machine runs inside a Lua coroutine; computer.pullSignal yields to the scheduler,
which jumps the shared virtual clock to the next wake-up (machine timeout, queued signal or world event). Everything
that takes a real tick in OC (a pullSignal, a slow component call) takes one here, so a loop that calls
pullSignal(0) cannot starve the others.
"""
import heapq
import math
import os
import random
import time
import uuid as _uuid
from collections import Counter, deque

import lupa
from lupa import lua53

TICK = 0.05
BOOT_TICKS = 20
RAM_SCALE = 1.8                  # OC's ramScaleFor64Bit: the Lua state gets stickBytes * 1.8 real bytes
INDIRECT_OBJ = {"getAvailableItems", "makeRequest", "getItemAmount"}   # Logistics Pipes calls that take a game tick


class OCError(Exception):
    """An error a component method raises inside the machine (becomes a Lua error with this message)."""


class Skip(Exception):
    """A scenario cannot run here (a repo file it needs is missing)."""


# ---------------------------------------------------------------- value conversion

def tn(v):
    """Type name as OC error messages use it."""
    if v is None: return "nil"
    if isinstance(v, bool): return "boolean"
    if isinstance(v, (int, float)): return "number"
    if isinstance(v, (bytes, str)): return "string"
    return "table"


def s(v):
    """Lua string (bytes) -> str, for paths, names and the like."""
    if isinstance(v, bytes): return v.decode("utf-8", "replace")
    return v


def b(v):
    return v if isinstance(v, bytes) else str(v).encode("utf-8")


def arg_str(args, i, default=...):
    v = args[i - 1] if len(args) >= i else None
    if v is None and default is not ...: return default
    if isinstance(v, bytes): return v.decode("utf-8", "replace")
    if isinstance(v, (int, float)) and not isinstance(v, bool): return str(v)
    raise OCError("bad argument #%d (string expected, got %s)" % (i, tn(v)))


def arg_int(args, i, default=...):
    v = args[i - 1] if len(args) >= i else None
    if v is None and default is not ...: return default
    if isinstance(v, bool) or not isinstance(v, (int, float)):
        raise OCError("bad argument #%d (number expected, got %s)" % (i, tn(v)))
    if isinstance(v, float):
        if v != v or v in (math.inf, -math.inf): return 2 ** 31 - 1 if v > 0 else -(2 ** 31)
        if v != int(v): raise OCError("bad argument #%d (number has no integer representation)" % i)
    return int(v)


def arg_num(args, i, default=...):
    v = args[i - 1] if len(args) >= i else None
    if v is None and default is not ...: return default
    if isinstance(v, bool) or not isinstance(v, (int, float)):
        raise OCError("bad argument #%d (number expected, got %s)" % (i, tn(v)))
    return v


def arg_bool(args, i, default=...):
    v = args[i - 1] if len(args) >= i else None
    if v is None and default is not ...: return default
    if not isinstance(v, bool):
        raise OCError("bad argument #%d (boolean expected, got %s)" % (i, tn(v)))
    return v


# ---------------------------------------------------------------- component base

class Component:
    """A fake component. Methods are Python methods named m_<name>; DELAYS maps a method to the ticks it
    costs the calling machine (OC's indirect calls)."""
    type = "component"
    DELAYS = {}
    slot = -1

    def __init__(self, address=None):
        self.address = address
        self.machine = None

    def attach(self, machine):
        self.machine = machine
        if self.address is None:
            self.address = machine.sim.new_uuid()

    def method_names(self):
        return sorted(n[2:] for n in dir(self) if n.startswith("m_"))

    def on_boot(self): pass
    def on_halt(self): pass

    @property
    def sim(self):
        return self.machine.sim


# ---------------------------------------------------------------- machine

BOOTSTRAP = rb"""
local H, mk = ...
local rawgc = collectgarbage
local limit             -- absolute bytes the Lua state may use (memory-limited machines); set by setlimit
local rawload, rawpcall, rawerror = load, pcall, error
local raw = { create = coroutine.create, resume = coroutine.resume, yield = coroutine.yield,
              status = coroutine.status, running = coroutine.running, isyieldable = coroutine.isyieldable }
local sethook, traceback, getinfo = debug.sethook, debug.traceback, debug.getinfo
local SYS = {}
local budget = 0
local COUNT = H.hookcount and H.hookcount() or 100000
local MAXBUDGET = 300000000 // COUNT
local function hook()
  budget = budget + 1
  if budget > MAXBUDGET then rawerror("too long without yielding", 0) end
  -- OC's allocator fails when the state is full after a last full collection; the error is raised in whoever allocates
  if limit and rawgc("count") * 1024 > limit then
    rawgc()
    if rawgc("count") * 1024 > limit then rawerror("not enough memory", 0) end
  end
end
local function sysyield(kind, a) return raw.yield(SYS, kind, a) end

-- a yield for the machine passes up through user coroutines (as OC does)
local function pass(co, ok, ...)
  if ok and (...) == SYS then return pass(co, raw.resume(co, raw.yield(...))) end
  return ok, ...
end
local function resume(co, ...) return pass(co, raw.resume(co, ...)) end

local co = {}
function co.create(f)
  local c = raw.create(f)
  sethook(c, hook, "", COUNT)
  return c
end
co.resume = resume
co.status = raw.status
co.running = raw.running
co.isyieldable = raw.isyieldable
co.yield = raw.yield
function co.wrap(f)
  local c = co.create(f)
  return function(...)
    local r = table.pack(resume(c, ...))
    if not r[1] then rawerror(r[2], 0) end
    return table.unpack(r, 2, r.n)
  end
end

local env = {}
for _, k in ipairs({"assert","error","getmetatable","ipairs","next","pairs","pcall","rawequal","rawget","rawlen",
                    "rawset","select","setmetatable","tonumber","tostring","type","xpcall","_VERSION"}) do
  env[k] = _G[k]
end
env._G = env
env.string, env.table, env.math, env.utf8 = string, table, math, utf8
env.coroutine = co
env.os = { time = function(t) if t then return os.time(t) end return H.epoch() end,
           clock = function() return H.uptime() end, date = os.date, difftime = os.difftime }
env.debug = { traceback = traceback, getinfo = getinfo }
env.collectgarbage = function(opt, ...)
  if opt == nil or opt == "collect" or opt == "count" then return collectgarbage(opt, ...) end
  rawerror("collectgarbage: only collect and count are allowed", 2)
end
env.load = function(chunk, name, mode, ...)
  local e = env
  if select("#", ...) > 0 then e = (...) end
  return rawload(chunk, name, mode or "bt", e)
end

function env.checkArg(n, have, ...)
  have = type(have)
  local want = {...}
  for i = 1, #want do if have == want[i] then return true end end
  rawerror(string.format("bad argument #%d (%s expected, got %s)", n, table.concat(want, " or "), have), 3)
end
local checkArg = env.checkArg

-- computer
local computer = {}
function computer.pullSignal(timeout)
  checkArg(1, timeout, "number", "nil")
  return sysyield("pull", timeout)
end
function computer.pushSignal(name, ...)
  checkArg(1, name, "string")
  H.push(name, ...)
  return true
end
function computer.shutdown(reboot) sysyield("shutdown", reboot and true or false) end
for _, k in ipairs({"uptime","address","tmpAddress","freeMemory","totalMemory","energy","maxEnergy","beep",
                    "getBootAddress","setBootAddress","users","isRobot","getArchitecture","getDeviceInfo"}) do
  local f = H[k]
  computer[k] = function(...) return f(...) end
end
env.computer = computer
if H.cpu then env.__cpu, env.__prof = H.cpu, H.prof end    -- only in profiling runs (hardware.py)

-- component
local component = {}
local lmeta = { __call = function(t, _, k) return next(t, k) end }
function component.list(filter, exact)
  checkArg(1, filter, "string", "nil")
  return setmetatable(H.list(filter, exact and true or false), lmeta)
end
local function ret(delay, ok, ...)
  if delay and delay > 0 then sysyield("sleep", delay) end
  if not ok then rawerror((...), 0) end
  return ...
end
function component.invoke(addr, method, ...)
  checkArg(1, addr, "string")
  checkArg(2, method, "string")
  return ret(H.invoke(addr, method, ...))
end
function component.type(addr)
  checkArg(1, addr, "string")
  local t = H.ctype(addr)
  if not t then return nil, "no such component" end
  return t
end
function component.slot(addr)
  checkArg(1, addr, "string")
  local t, slot = H.ctype(addr)
  if not t then return nil, "no such component" end
  return slot
end
function component.methods(addr)
  checkArg(1, addr, "string")
  local m = H.cmethods(addr)
  if not m then return nil, "no such component" end
  return m
end
function component.doc(addr, method) return nil end
function component.proxy(addr)
  checkArg(1, addr, "string")
  local t, slot = H.ctype(addr)
  if not t then return nil, "no such component" end
  local p = { address = addr, type = t, slot = slot }
  for name in pairs(H.cmethods(addr)) do
    p[name] = function(...) return component.invoke(addr, name, ...) end
  end
  return p
end
env.component = component

local U = {}
for _, k in ipairs({"len","sub","char","upper","lower","reverse","wlen","wtrunc","isWide"}) do
  local f = H["u_" .. k]
  U[k] = function(...) return f(...) end
end
env.unicode = U

local main
local function step(...)
  budget = 0
  local r = table.pack(raw.resume(main, ...))
  if not r[1] then return "error", tostring(r[2]) end
  if r[2] == SYS then return "yield", r[3], r[4] end
  if raw.status(main) == "dead" then return "dead", r[2] end
  return "error", "unexpected yield outside the machine API"
end

local function start(code)
  local f, err = rawload(code, "=eeprom", "t", env)
  if not f then return nil, err end
  main = co.create(function()
    local ok, e = xpcall(f, function(m) return traceback(tostring(m), 2) end)
    if not ok then rawerror(e, 0) end
    return "halted"
  end)
  return true
end
return step, start, function(n) limit = n end
"""


class Machine:
    def __init__(self, sim, name, energy=None, ram=None, profile=False):
        self.sim = sim
        self.ram = ram                # memory sticks in (apparent) bytes; None = unlimited, reports 4 MB
        self.profile = profile
        self.reset_stats()
        self.name = name
        self.address = sim.new_uuid()
        self.components = {}          # address -> Component, in insertion order
        self.tmpfs = None
        self.state = "off"            # off | booting | running | sleeping | sleeping_call | crashed | halted
        self.signals = deque()
        self.wake = None
        self.wait_kind = None
        self.error = None
        self.L = None
        self._step = None
        self.boot_tick = 0
        self.boots = 0
        self.beeps = []
        self.boot_address = None
        self.is_robot = False
        self.energy_fn = energy       # () -> (energy, max); None = mains powered
        self._started = False
        self._zero = 0
        self._cb_mark = 0.0
        self.eeprom_code_override = None
        self.on_stop = None           # callback(machine) when the machine stops running (crash/halt/shutdown)

    def reset_stats(self):
        self.calls = Counter()        # "type.method" -> component calls
        self.objcalls = Counter()     # method of a returned object (Logistics Pipes values) -> calls
        self.indirect_calls = 0       # calls that cost the machine a game tick (slow component calls, LP requests)
        self.indirect_ticks = 0
        self.peak_used = 0            # real bytes in the Lua state (garbage included), sampled at every pullSignal
        self.peak_live = 0            # same after a full collection, sampled every live_every seconds
        self.live_every = 30
        self._next_live = 0
        self.lua_time = 0.0           # seconds of Lua execution (component code excluded)
        self.cb_time = 0.0
        self.prof = {}                # tag -> [count, total seconds, max seconds] (profiling runs)
        self._t0 = None

    @property
    def calls_total(self):
        return sum(self.calls.values()) + sum(self.objcalls.values())

    @property
    def limit_real(self):
        return int(math.ceil(self.ram * RAM_SCALE)) if self.ram else None

    # ---- memory
    def used_real(self):
        """Real bytes the program uses in the Lua state (the bootstrap's own footprint left out)."""
        if self.L is None: return 0
        return int(self._cnt() * 1024) - self._zero

    def total_memory(self):
        return self.ram if self.ram else 4 * 1024 * 1024

    def free_memory(self):
        """computer.freeMemory() as OC reports it: real free bytes divided by the 1.8 scale."""
        if not self.ram: return max(0, 4 * 1024 * 1024 - int(self._cnt() * 1024))
        return max(0, int((self.limit_real - self.used_real()) / RAM_SCALE))

    def _sample_mem(self):
        u = self.used_real()
        if u > self.peak_used: self.peak_used = u
        if self.sim.seconds >= self._next_live:
            self._next_live = self.sim.seconds + self.live_every
            live = int(self._live() * 1024) - self._zero
            if live > self.peak_live: self.peak_live = live

    # ---- components
    def add(self, comp, slot=-1):
        comp.attach(self)
        comp.slot = slot
        self.components[comp.address] = comp
        return comp

    def find(self, type_, nth=0):
        n = 0
        for c in self.components.values():
            if c.type == type_:
                if n == nth: return c
                n += 1
        return None

    def findall(self, type_):
        return [c for c in self.components.values() if c.type == type_]

    def detach(self, comp):
        self.components.pop(comp.address, None)
        self.push_signal("component_removed", comp.address, comp.type)

    def attach_live(self, comp, slot=-1):
        self.add(comp, slot)
        self.push_signal("component_added", comp.address, comp.type)
        return comp

    # ---- lifecycle
    def start(self, delay=0):
        """Power on (or reboot). The EEPROM code runs after BOOT_TICKS."""
        if self.state not in ("off", "crashed", "halted"): return
        self.error = None
        self.signals.clear()
        self.state = "booting"
        self.wake = self.sim.clock + delay + BOOT_TICKS
        self.wait_kind = "boot"

    def _boot(self):
        self.boots += 1
        self.boot_tick = self.sim.clock
        if self.tmpfs is not None: self.tmpfs.clear()
        for c in list(self.components.values()): c.on_boot()
        self._build()
        stepf, startf = self._stepf, self._startf
        eeprom = self.find("eeprom")
        code = self.eeprom_code_override if self.eeprom_code_override is not None else (eeprom.code if eeprom else b"")
        r = startf(code)
        ok, err = (r if isinstance(r, tuple) else (r, None))
        if not ok:
            self._crash("eeprom code did not compile: %s" % s(err))
            return
        self._step = stepf
        self.state = "running"
        self.trace("boot", "#%d" % self.boots)

    def _build(self):
        self.L = lua53.LuaRuntime(unpack_returned_tuples=True, encoding=None, register_eval=False,
                                  register_builtins=False)
        self._cnt = self.L.eval(b"function() return collectgarbage('count') end")
        self._live = self.L.eval(b"function() collectgarbage() return collectgarbage('count') end")
        host = self._host()
        self._mk = None
        mk = self.L.eval(b"function(f) return function(...) return f(...) end end")
        table_ = self.L.table_from({b(k): mk(v) for k, v in host.items()})
        self._stepf, self._startf, setlimit = self.L.execute(BOOTSTRAP, table_, mk)
        self._next_live = 0
        # what the bootstrap (our stand-in for machine.lua) holds is not charged to the sticks
        self._zero = int(self._live() * 1024)
        if self.ram: setlimit(self._zero + self.limit_real)

    def stop(self, reason="stopped"):
        if self.state in ("off",): return
        for c in list(self.components.values()): c.on_halt()
        self.state = "off"
        self.wake = None
        self.L = None
        self._step = None
        self.trace("stop", reason)
        if self.on_stop: self.on_stop(self)

    def _crash(self, msg):
        self.error = msg
        for c in list(self.components.values()): c.on_halt()
        self.state = "crashed"
        self.wake = None
        self.L = None
        self._step = None
        self.sim.errors.append((self.name, msg))
        self.trace("CRASH", msg.replace("\n", " | ")[:300])
        if self.on_stop: self.on_stop(self)

    def uptime(self):
        return (self.sim.clock - self.boot_tick) * TICK

    # ---- signals
    def push_signal(self, name, *args):
        """Queue a signal (Python values: bytes/str, numbers, bool, None)."""
        if self.state in ("off", "crashed", "halted"): return
        self.signals.append((name,) + args)
        if self.state == "sleeping":
            at = self.sim.clock if self.sim.phase == "events" else self.sim.clock + 1
            if self.wake is None or self.wake > at: self.wake = at

    # ---- scheduler entry
    def step(self):
        self._t0, cb0 = time.perf_counter(), self.cb_time
        try:
            self._step_inner()
        except (lua53.LuaMemoryError, MemoryError):    # the host side ran out (not the sticks' limit)
            self._crash("not enough memory")
        finally:
            self.lua_time += time.perf_counter() - self._t0 - (self.cb_time - cb0)
            self._t0 = None

    def lua_cpu(self):
        """Seconds of Lua execution so far, for this machine only (called from Lua while a step runs)."""
        if self._t0 is None: return self.lua_time
        return self.lua_time + time.perf_counter() - self._t0 - (self.cb_time - self._cb_mark)

    def _step_inner(self):
        self._cb_mark = self.cb_time
        if self.state == "booting":
            if self.energy_fn and self.energy_fn()[0] <= 0:
                self.stop("no energy at boot")
                return
            self._boot()
            if self.state != "running": return
            res = self._step()
        else:
            if self.state not in ("sleeping", "sleeping_call"): return
            kind = self.wait_kind
            self.state = "running"
            if kind == "pull" and self.signals:
                sig = self.signals.popleft()
                res = self._step(*[self._to_lua(x) for x in sig])
            else:
                res = self._step()
        if self._step is None: return          # stopped from inside a component call (robot out of energy)
        self._handle(res)

    def _handle(self, res):
        if not isinstance(res, tuple): res = (res,)
        status, kind, a = (res + (None, None, None))[:3]
        status = s(status)
        if isinstance(kind, bytes) and status == "yield": kind = s(kind)
        if status == "yield":
            if kind == "pull":
                if self.L is not None: self._sample_mem()
                self.wait_kind = "pull"
                self.state = "sleeping"
                if a is None:
                    self.wake = None if not self.signals else self.sim.clock + 1
                else:
                    t = max(1, int(math.ceil(float(a) / TICK - 1e-9)))
                    self.wake = self.sim.clock + t
                if self.signals: self.wake = self.sim.clock + 1
            elif kind == "sleep":
                self.wait_kind = "sleep"
                self.state = "sleeping_call"
                self.wake = self.sim.clock + max(1, int(math.ceil(float(a))))
            elif kind == "shutdown":
                reboot = bool(a)
                self.stop("shutdown(%s)" % ("reboot" if reboot else "off"))
                if reboot: self.start()
            else:
                self._crash("bad yield kind %r" % (kind,))
        elif status == "dead":
            self.stop("program returned")
            self.state = "halted"
        elif status == "error":
            self._crash(s(kind))
        else:
            self._crash("unexpected step result %r" % (res,))

    # ---- python <-> lua
    def _to_lua(self, v):
        L = self.L
        if v is None or isinstance(v, (bool, int, float, bytes)): return v
        if isinstance(v, str): return v.encode("utf-8")
        if isinstance(v, dict):
            return L.table_from({self._to_lua(k): self._to_lua(x) for k, x in v.items() if x is not None})
        if isinstance(v, (list, tuple)):
            return L.table_from({i + 1: self._to_lua(x) for i, x in enumerate(v)})
        if lua53.lua_type(v) is not None: return v
        if callable(v): return self.mkfn(v)
        raise TypeError("cannot convert %r to Lua" % (v,))

    def mkfn(self, f):
        """A Python callable as a real Lua function (type() says function, as for OC's component objects)."""
        if self._mk is None:
            self._mk = self.L.eval(b"function(f) return function(...) return f(...) end end")
        return self._mk(f)

    _mk = None

    def lua_obj(self, d):
        """A Lua table of methods (name -> Python callable) like the objects OC components return. Python
        callables get arguments as Lua values and may return a tuple for several results."""
        t = {}
        for k, v in d.items():
            if callable(v) and not isinstance(v, (dict, list)):
                t[b(k)] = self.mkfn(self._wrapcb(v, k))
            else:
                t[b(k)] = self._to_lua(v)
        return self.L.table_from(t)

    def _wrapcb(self, f, name=None):
        def cb(*a):
            if name is not None: self._count_obj(name)
            t = time.perf_counter()
            try:
                r = f(*a)
            except OCError as e:
                return (None, b(str(e)))
            finally:
                self.cb_time += time.perf_counter() - t
            if isinstance(r, tuple): return tuple(self._to_lua(x) for x in r)
            return self._to_lua(r)
        return cb

    def _count_obj(self, name):
        self.objcalls[name] += 1
        if name in INDIRECT_OBJ:
            self.indirect_calls += 1
            self.indirect_ticks += 1

    def proxy_factory(self, names, dispatch):
        """Light Lua objects (like OC's wrapped Java values): a table of fields with one shared metatable whose
        __index makes the method closure on access. dispatch(obj_table, name, *args) -> result (tuple = several).
        Returns a Python callable fields_dict -> Lua object."""
        names = {b(n) for n in names}

        def has(k): return k in names

        def call(t, k, *a):
            self._count_obj(s(k))
            t0 = time.perf_counter()
            try:
                r = dispatch(t, s(k), *a)
            except OCError as e:
                return (None, b(str(e)))
            finally:
                self.cb_time += time.perf_counter() - t0
            if isinstance(r, tuple): return tuple(self._to_lua(x) for x in r)
            return self._to_lua(r)

        mk = self.L.eval(b"""function(has, call)
          local meta = {}
          meta.__index = function(t, k) if has(k) then return function(...) return call(t, k, ...) end end end
          return function(fields) return setmetatable(fields, meta) end
        end""")
        make = mk(has, call)
        return lambda fields: make(self.L.table_from({b(k): self._to_lua(v) for k, v in fields.items()}))

    # ---- host functions for the bootstrap
    def _host(self):
        sim = self.sim
        m = self

        def invoke(addr, method, *args):
            addr, method = s(addr), s(method)
            comp = m.components.get(addr)
            if comp is None: return (0, False, b"no such component")
            fn = getattr(comp, "m_" + method, None)
            if fn is None: return (0, False, b"no such method")
            delay = comp.DELAYS.get(method, 0)
            m.calls[comp.type + "." + method] += 1
            if delay:
                m.indirect_calls += 1
                m.indirect_ticks += delay
            t0 = time.perf_counter()
            try:
                res = fn(*args)
            except OCError as e:
                return (delay, False, b(str(e)))
            except Exception as e:     # a bug in the simulator: report it loudly
                import traceback
                sim.errors.append((m.name, "sim error in %s.%s: %s" % (comp.type, method, traceback.format_exc())))
                return (delay, False, b("simulator error: %r" % (e,)))
            finally:
                m.cb_time += time.perf_counter() - t0
            if sim.trace_calls: sim.trace(m.name, "call", "%s.%s%r -> %r" % (comp.type, method, tuple(args), res))
            if not isinstance(res, tuple): res = (res,)
            return (delay, True) + tuple(m._to_lua(x) for x in res)

        def clist(filter_=None, exact=False):
            f = s(filter_) if filter_ is not None else None
            out = {}
            for a, c in m.components.items():
                if f is None or (c.type == f if exact else f in c.type): out[a.encode()] = c.type.encode()
            return m.L.table_from(out)

        def ctype(addr):
            c = m.components.get(s(addr))
            if c is None: return None
            return (c.type.encode(), c.slot)

        def cmethods(addr):
            c = m.components.get(s(addr))
            if c is None: return None
            return m.L.table_from({n.encode(): True for n in c.method_names()})

        def push(name, *args):
            m.signals.append((name,) + args)
            return True

        def totalmem(): return m.total_memory()

        def freemem(): return m.free_memory()

        def energy():
            return m.energy_fn()[0] if m.energy_fn else 5000.0

        def maxenergy():
            return m.energy_fn()[1] if m.energy_fn else 5000.0

        def beep(freq=440, dur=0.1):
            m.beeps.append((freq, dur))
            return True

        def getboot(): return m.boot_address.encode() if m.boot_address else None

        def setboot(a):
            m.boot_address = s(a) if a is not None else None
            return True

        def tmpaddr(): return m.tmpfs.address.encode() if m.tmpfs else None

        host = {
            "hookcount": lambda: 1000 if m.ram else 100000,
            "invoke": invoke, "list": clist, "ctype": ctype, "cmethods": cmethods, "push": push,
            "uptime": lambda: m.uptime(),
            "epoch": lambda: 1700000000 + int(m.uptime()),
            "address": lambda: m.address.encode(),
            "tmpAddress": tmpaddr,
            "freeMemory": freemem, "totalMemory": totalmem,
            "energy": energy, "maxEnergy": maxenergy,
            "beep": beep, "getBootAddress": getboot, "setBootAddress": setboot,
            "users": lambda: None, "isRobot": lambda: m.is_robot, "getArchitecture": lambda: b"Lua 5.3",
            "getDeviceInfo": lambda: m.L.table_from({}),
        }
        if self.profile:
            host["cpu"] = lambda: m.lua_cpu()

            def prof(tag, dt):
                e = m.prof.setdefault(s(tag), [0, 0.0, 0.0])
                e[0] += 1
                e[1] += dt
                if dt > e[2]: e[2] = dt
            host["prof"] = prof
        for k in ("len", "sub", "char", "upper", "lower", "reverse", "wlen", "wtrunc", "isWide"):
            host["u_" + k] = getattr(self, "_u_" + k)
        return host

    # ---- unicode
    @staticmethod
    def _u(v): return v.decode("utf-8", "replace") if isinstance(v, bytes) else str(v)
    def _u_len(self, x): return len(self._u(x))
    def _u_upper(self, x): return self._u(x).upper().encode()
    def _u_lower(self, x): return self._u(x).lower().encode()
    def _u_reverse(self, x): return self._u(x)[::-1].encode()

    def _u_sub(self, x, i, j=-1):
        t = self._u(x)
        n = len(t)
        i, j = int(i), int(j)
        if i < 0: i = max(n + i + 1, 1)
        elif i == 0: i = 1
        if j < 0: j = n + j + 1
        elif j > n: j = n
        return t[i - 1:j].encode() if i <= j else b""

    def _u_char(self, *cps): return "".join(chr(int(c)) for c in cps).encode()

    @staticmethod
    def _wide(ch):
        import unicodedata
        return unicodedata.east_asian_width(ch) in ("W", "F")

    def _u_isWide(self, x):
        t = self._u(x)
        return bool(t) and self._wide(t[0])

    def _u_wlen(self, x): return sum(2 if self._wide(c) else 1 for c in self._u(x))

    def _u_wtrunc(self, x, n):
        t, w, out = self._u(x), 0, ""
        n = int(n)
        for c in t:
            w += 2 if self._wide(c) else 1
            if w >= n: break
            out += c
        return out.encode()

    def trace(self, kind, text=""):
        self.sim.trace(self.name, kind, text)


# ---------------------------------------------------------------- simulation (clock + scheduler)

class Sim:
    def __init__(self, seed=1, trace=False, trace_calls=False, repo_root=None):
        self.clock = 0
        self.machines = []
        self._events = []
        self._seq = 0
        self.rng = random.Random(seed)
        self.errors = []              # (machine name, text): crashes and simulator bugs
        self.trace_on = trace
        self.trace_calls = trace_calls
        self.trace_lines = []
        self.phase = "idle"
        self.repo_root = repo_root or os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
        self.world = None
        self.modems = []
        self.packets = []             # every modem packet sent: (tick, sender name, port, payload tuple, address or None)

    # ids
    def new_uuid(self):
        return str(_uuid.UUID(int=self.rng.getrandbits(128), version=4))

    # time
    @property
    def seconds(self): return self.clock * TICK

    def at(self, tick, fn):
        self._seq += 1
        heapq.heappush(self._events, (max(tick, self.clock), self._seq, fn))

    def after(self, ticks, fn):
        self.at(self.clock + max(0, int(ticks)), fn)

    def after_s(self, seconds, fn):
        self.after(int(math.ceil(seconds / TICK - 1e-9)), fn)

    def trace(self, who, kind, text=""):
        line = "%8.2fs %-10s %-8s %s" % (self.clock * TICK, who, kind, text)
        if self.trace_on or self.trace_lines is not None and kind == "CRASH":
            self.trace_lines.append(line)
            if len(self.trace_lines) > 20000: del self.trace_lines[:5000]
        if self.trace_on == "print": print(line)

    def add_machine(self, name, **kw):
        m = Machine(self, name, **kw)
        self.machines.append(m)
        return m

    def next_time(self):
        t = None
        if self._events: t = self._events[0][0]
        for m in self.machines:
            if m.wake is not None and m.state in ("booting", "sleeping", "sleeping_call"):
                if t is None or m.wake < t: t = m.wake
        return t

    def run(self, seconds=None, until=None, ticks=None):
        """Advance the simulation. Stops after `seconds` of virtual time, or as soon as until() is true.
        Returns True if until() became true (or no condition was given)."""
        end = None
        if seconds is not None: end = self.clock + int(math.ceil(seconds / TICK - 1e-9))
        if ticks is not None: end = self.clock + ticks
        if until is not None and until(): return True
        while True:
            t = self.next_time()
            if t is None or (end is not None and t > end):
                if end is not None: self.clock = max(self.clock, end)
                return until is None
            self.clock = max(self.clock, t)
            self.phase = "events"
            while self._events and self._events[0][0] <= self.clock:
                _, _, fn = heapq.heappop(self._events)
                fn()
            self.phase = "machines"
            for m in list(self.machines):
                if m.wake is not None and m.wake <= self.clock and m.state in ("booting", "sleeping", "sleeping_call"):
                    m.step()
            self.phase = "idle"
            if until is not None and until(): return True
