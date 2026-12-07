"""Self tests of the fake components: each selftest/<name>.lua runs as an EEPROM program on a bare machine with a
`simtest` component (check(name, ok, detail), done()). SETUPS gives each test its extra machines and world."""
import os
import sys
import traceback

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(HERE))

from oc import Component, OCError, arg_str, Skip   # noqa: E402
import components as C   # noqa: E402
import world as W        # noqa: E402
import wcomponents as WC  # noqa: E402
from harness import Rig  # noqa: E402


class SimTest(Component):
    type = "simtest"

    def __init__(self):
        super().__init__()
        self.results = []
        self.finished = False

    def m_check(self, *a):
        self.results.append((arg_str(a, 1), bool(a[1]), arg_str(a, 3, "")))
        return True

    def m_done(self, *a):
        self.finished = True
        return True


def lua(name):
    with open(os.path.join(HERE, name + ".lua"), "rb") as f: return f.read()


def machine(rig, name, lua_name, modem=True, fs=True):
    m = rig.add_plain_machine(name, lua(lua_name), with_modem=modem)
    m.simtest = m.add(SimTest())
    if fs:
        m.hdd = m.add(C.Filesystem(label="disk"))
    m.start()
    return m


def setup_basic(rig):
    return [machine(rig, "basic", "basic")]


def setup_modem(rig):
    a = machine(rig, "a", "modem_a")
    b = machine(rig, "b", "modem_b")
    return [a, b]


def setup_gpu(rig):
    m = machine(rig, "gpu", "gpu")
    m.screen = m.add(C.Screen(80, 25))
    m.gpu = m.add(C.Gpu(80, 25))
    m.keyboard = m.add(C.Keyboard())
    m.screen.keyboards.append(m.keyboard.address)
    rig.sim.after_s(2, lambda: rig.press(m, 97, 30))
    return [m]


def setup_internet(rig):
    m = machine(rig, "net", "internet")
    m.internet = m.add(C.Internet())
    return [m]


def setup_redstone(rig):
    m = machine(rig, "rs", "redstone")
    m.redstone = m.add(C.Redstone())
    f = rig.world.add_farm("F1", 3, (10, 64, 10), "south", (12, 64, 10), (13, 64, 10))
    rig.world.bind_detector("maint", f, m.redstone, 2, "white")
    rig.sim.after_s(10, lambda: f.add_problem("wrench"))
    rig.sim.after_s(20, lambda: (f.problems.clear(), f.refresh()))
    rig.farm = f
    return [m]


def setup_robot(rig):
    w = rig.world
    w.add_plain((0, 64, -2))            # a wall piece two north of the robot
    chest = w.add_chest((-1, 64, 0), "supply")
    chest.put(W.Item("minecraft:stick", 0, "Stick", 20))
    f = w.add_farm("F1", 1, (2, 64, 2), "north", (6, 64, 5), (7, 64, 5), problems=list(W.PROBLEMS))
    f.refresh()
    w.add_hatch("M1", (3, 64, 0), "west", [f])
    rig.farm = f
    m = rig.add_robot("r1", (0, 64, 0), "north", eeprom_code=lua("robot"), start=False)
    m.simtest = m.add(SimTest())
    m.body.slots[0] = W.make_toolbox()
    m.body.slots[1] = W.make_tape(4)
    m.body.slots[2] = W.make_tool("screwdriver")
    m.body.slots[3] = W.make_tool("softMallet")
    m.start()

    def post(rig):
        out = []
        if f.problems: out.append("hatch click left problems %s" % sorted(f.problems))
        if f.mode != "farm": out.append("screwdriver click did not cycle the mode (mode %s)" % f.mode)
        if not f.enabled: out.append("soft mallet click did not switch the farm on")
        tb = m.body.slots[0]
        if "softMallet" in tb.tools and tb.tools["softMallet"].wear != 100: out.append("toolbox mallet wear %s" % tb.tools["softMallet"].wear)
        if m.body.slots[1].size != 3: out.append("tape rolls %d" % m.body.slots[1].size)
        return out
    rig.post = post
    return [m]


def setup_lp(rig):
    w = rig.world
    w.add_crop("cropsnh:carrot", "Carrot", [(W.Item("minecraft:carrot", 0, "Carrot"), 0.1)])
    f = w.add_farm("F1", 1, (5, 64, 0), "west", (7, 64, 0), (8, 64, 0))
    w.storage.add(w.seed("cropsnh:carrot", 40))
    w.storage.add(W.Item("minecraft:cobblestone", 0, "Cobblestone", 200))
    rig.farm = f
    m = machine(rig, "lp", "lp")
    rig.lp_pipe(m, "uuid-farm-1", inventory=f.in_bus, face=f.in_front)
    rig.lp_pipe(m, "uuid-basic", request=False)
    return [m]


def setup_transposer(rig):
    w = rig.world
    chest = w.add_chest((1, 64, 0), "chest", 9)
    chest.put(W.Item("minecraft:cobblestone", 0, "Cobblestone", 70))
    w.add_tank((-1, 64, 0), "water", "Water", 1500, 8000)
    bus = w.add_farm("F1", 1, (5, 64, 5), "south", (0, 64, 1), (9, 64, 9), in_front="up")
    m = machine(rig, "tp", "transposer")
    rig.transposer(m, (0, 64, 0))
    rig.world.add_chest((0, 65, 0), "top", 4)
    rig.chest = chest
    return [m]


def py_farm_model(rig):
    """The world's farm model, driven from Python (no Lua): load, cycle modes, produce, return."""
    w = rig.world
    bad = []
    carrot = W.Item("minecraft:carrot", 0, "Carrot")
    block = W.Item("gregtech:gt.blockmetal1", 5, "Block of Aluminium")
    w.add_crop("cropsnh:carrot", "Carrot", [(carrot, 0.1)])
    w.add_crop("cropsnh:platina", "Platina", [(W.Item("gregtech:gt.metaitem.01", 1, "Platinum Dust"), 0.05)],
               soil=[block], min_tier=3)
    f = w.add_farm("F1", 1, (5, 64, 0), "west", (7, 64, 0), (8, 64, 0))
    pipe = w.add_lp_pipe("u1", f.in_bus, f.in_front)
    screwdriver = W.make_tool("screwdriver")
    mallet = W.make_tool("softMallet")
    w.storage.add(w.seed("cropsnh:carrot", 100))
    idn = [i for i, tm, c in w.storage.listing()][0]
    st, _ = w.lp_request(pipe, idn, 100)
    rig.sim.run(seconds=5)
    if st != "DONE" or f.seed_count != 100: bad.append("input mode loaded %d of 100 seeds (status %s)" % (f.seed_count, st))
    if f.capacity != 121: bad.append("tier 1 capacity %d" % f.capacity)
    if f.click(screwdriver, W.OPP[f.front])[0]: bad.append("a click on the wrong face was accepted")
    if not f.click(screwdriver, f.front)[0] or f.mode != "farm": bad.append("screwdriver did not switch to farm mode")
    # like MTEIndustrialFarm.setMachineMode: an idle farm checks nothing after a mode change until woken
    rig.sim.run(seconds=12)
    if w.storage.count_key("minecraft:carrot:0") != 0: bad.append("an idle farm started by itself after a mode change")
    # a toggling mallet: off, then on wakes it (hasWorkJustBeenEnabled)
    f.click(mallet, f.front)
    if f.enabled: bad.append("a toggling mallet did not switch the farm off")
    f.click(mallet, f.front)
    if not f.enabled: bad.append("a toggling mallet did not switch the farm on again")
    rig.sim.run(seconds=61)                         # 12 cycles of 5 s, and the bus drains 0.5 s later
    got = w.storage.count_key("minecraft:carrot:0")
    if got != 12 * 10: bad.append("carrots after 12 cycles: %d (want 120)" % got)
    f.add_problem("wrench")
    rig.sim.run(seconds=10)
    got2 = w.storage.count_key("minecraft:carrot:0")
    if not 18 <= got2 - got <= 20: bad.append("one problem should cost 10%% output, got %d in 2 cycles" % (got2 - got))
    for p in W.PROBLEMS: f.problems.add(p)
    f.refresh()
    if f.enabled: bad.append("six problems did not switch the farm off")
    f.problems.clear()
    f.refresh()
    if f.enabled: bad.append("switched-off farm came back without a mallet")
    f.click(mallet, f.front)
    if not f.enabled: bad.append("mallet did not enable")
    only_on = W.make_tool("softMallet")
    only_on.mode = 1                                # GregTech tool mode 1: enable only
    f.click(only_on, f.front)
    if not f.enabled: bad.append("an enable-only mallet switched the farm off")
    f.click(screwdriver, f.front)                   # -> output
    rig.sim.run(seconds=12)
    if f.mode != "output" or f.seed_count != 0: bad.append("output mode kept %d seeds" % f.seed_count)
    if w.storage.count_key("cropsnh:genericSeed:0#cropsnh:carrot") != 100: bad.append("seeds did not return to storage")
    f.click(screwdriver, f.front)                   # -> input
    # a crop with sub-soil: only as many seeds as blocks load; tier too low for min_tier 3
    w.storage.add(w.seed("cropsnh:platina", 30))
    w.storage.add(block, 20)
    for idn, tm, c in w.storage.listing():
        if tm.key() in ("cropsnh:genericSeed:0#cropsnh:platina", "gregtech:gt.blockmetal1:5"): w.lp_request(pipe, idn, c)
    rig.sim.run(seconds=5)
    if f.crop is not None and f.crop.id == "cropsnh:platina": bad.append("tier 1 farm loaded a tier 3 crop")
    return bad


PYTESTS = [("farm model", py_farm_model)]

TESTS = [
    ("basic", setup_basic), ("modem", setup_modem), ("gpu", setup_gpu), ("internet", setup_internet),
    ("redstone", setup_redstone), ("robot", setup_robot), ("lp", setup_lp), ("transposer", setup_transposer),
]


def run_one(name, setup, seconds=120, trace=False):
    rig = Rig(trace="print" if trace else False)
    rig.post = None
    machines = setup(rig)
    sims = [m.simtest for m in machines if hasattr(m, "simtest")]
    ok = rig.sim.run(seconds=seconds, until=lambda: all(s.finished for s in sims) or bool(rig.sim.errors))
    problems = []
    for s in sims:
        for n, passed, detail in s.results:
            if not passed: problems.append("%s%s" % (n, " (%s)" % detail if detail else ""))
        if not s.finished: problems.append("a machine did not finish (timeout or crash)")
    if rig.post: problems.extend(rig.post(rig))
    for e in rig.sim.errors: problems.append("crash: %s: %s" % (e[0], e[1][:600]))
    count = sum(len(s.results) for s in sims)
    return problems, count


def run_py(only=None):
    bad = 0
    for name, fn in PYTESTS:
        if only and name not in only: continue
        rig = Rig()
        try:
            problems = fn(rig) + ["crash: %s: %s" % e for e in rig.sim.errors]
        except Exception:
            problems = ["exception: " + traceback.format_exc()]
        if problems:
            bad += 1
            print("FAIL  selftest %-12s" % name)
            for p in problems: print("        - " + p)
        else:
            print("PASS  selftest %-12s" % name)
    return bad


def run_all(only=None, trace=False):
    bad = 0
    for name, setup in TESTS:
        if only and name not in only: continue
        try:
            problems, count = run_one(name, setup, trace=trace)
        except Skip as e:
            print("SKIP  selftest %-12s %s" % (name, e))
            continue
        except Exception:
            problems, count = ["exception: " + traceback.format_exc()], 0
        if problems:
            bad += 1
            print("FAIL  selftest %-12s (%d checks)" % (name, count))
            for p in problems: print("        - " + p)
        else:
            print("PASS  selftest %-12s (%d checks)" % (name, count))
    return bad + run_py(only)


if __name__ == "__main__":
    sys.exit(1 if run_all(sys.argv[1:] or None) else 0)
