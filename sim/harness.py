"""Scenario builder: machines, world, repo files. See README.md.

    rig = Rig()
    main = rig.add_main(preinstall=True, config=text)
    robot = rig.add_robot("r1", pos=(0, 64, 0), facing="north")
    rig.run(60, until=lambda: rig.screen_has(main, "Overview"))
"""
import os
import subprocess
import sys
import tempfile

import oc
from oc import Sim, Skip, Machine, TICK
import components as C
import wcomponents as WC
import world as W

WARNINGS = []                      # (text) collected by run.py and printed under the scenario's result
DEFAULTS = {"trace": False, "trace_calls": False}      # set by run.py (--trace, --calls)
REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SIZE_LIMIT = 4096


class Rig:
    def __init__(self, seed=1, trace=None, trace_calls=None, ground_y=63, repo=None):
        trace = DEFAULTS["trace"] if trace is None else trace
        trace_calls = DEFAULTS["trace_calls"] if trace_calls is None else trace_calls
        self.repo = repo or os.environ.get("IFSIM_REPO") or REPO
        self.sim = Sim(seed=seed, trace=trace, trace_calls=trace_calls, repo_root=self.repo)
        self.world = W.World(self.sim, ground_y=ground_y)
        self.mains = []
        self.robots = []
        self.notes = []

    # ---- repo files
    def path(self, rel): return os.path.join(self.repo, *rel.split("/"))

    def have(self, *rels): return all(os.path.isfile(self.path(r)) for r in rels)

    def need(self, *rels):
        """Skip the scenario if a repo file it needs is missing."""
        missing = [r for r in rels if not os.path.isfile(self.path(r))]
        if missing: raise Skip("missing repo file(s): " + ", ".join(missing))

    def read(self, rel):
        self.need(rel)
        with open(self.path(rel), "rb") as f: return f.read()

    def eeprom_code(self, rel):
        """EEPROM source from the repo; if it is over 4096 bytes it goes through tools/minify.py as the real
        flashing does (a note is kept either way). A file still over the limit is flashed anyway, with a note."""
        code = self.read(rel)
        if len(code) <= SIZE_LIMIT: return code
        mini = self.path("tools/minify.py")
        if os.path.isfile(mini):
            with tempfile.TemporaryDirectory() as td:
                out = os.path.join(td, "out.lua")
                src = os.path.join(td, "in.lua")
                with open(src, "wb") as f: f.write(code)
                r = subprocess.run([sys.executable, mini, src, out, "--limit", str(SIZE_LIMIT)], capture_output=True)
                if os.path.isfile(out):
                    with open(out, "rb") as f: code = f.read()
        if len(code) > SIZE_LIMIT:
            self.notes.append("%s is %d bytes after minify: over the %d byte EEPROM limit" % (rel, len(code), SIZE_LIMIT))
        return code

    # ---- machines
    def _base(self, name, eeprom_code, **kw):
        m = self.sim.add_machine(name, **kw)
        m.tmpfs = m.add(C.Filesystem(label="tmpfs", capacity=64 * 1024))
        m.eeprom = m.add(C.Eeprom(eeprom_code))
        return m

    def add_main(self, name="main", eeprom="eeprom/main.lua", eeprom_code=None, preinstall=False, config=None,
                 files=None, internet=True, redstone=True, screen=(160, 50), hdd=True, start=True, ram=None,
                 profile=False, hdd_bytes=4 * 1024 * 1024):
        """The main computer: gpu, screen, keyboard, hard disk, internet card, wireless card, redstone card.
        preinstall=True copies src/ and data/ from the repo to /ifarm/ (what the installer would download)."""
        code = eeprom_code if eeprom_code is not None else self.eeprom_code(eeprom)
        m = self._base(name, code, ram=ram, profile=profile)
        m.is_main = True
        if hdd:
            m.hdd = m.add(C.Filesystem(label=None, capacity=hdd_bytes))
        m.screen = m.add(C.Screen(*screen))
        m.gpu = m.add(C.Gpu(*screen))
        m.keyboard = m.add(C.Keyboard())
        m.screen.keyboards.append(m.keyboard.address)
        if internet: m.internet = m.add(C.Internet())
        m.modem = m.add(C.Modem())
        if redstone: m.redstone = m.add(C.Redstone())
        if hdd:
            if preinstall: self.install_files(m.hdd)
            if config is not None: m.hdd.put("/ifarm/config.lua", config)
            for p, d in (files or {}).items(): m.hdd.put(p, d)
        self.mains.append(m)
        if start: m.start()
        return m

    def install_files(self, fs):
        """What a finished install holds: /ifarm/src (from src/), /ifarm/data (from data/), /ifarm/config.lua."""
        for sub in ("src", "data"):
            d = self.path(sub)
            if os.path.isdir(d): fs.load_tree(d, "/ifarm/" + sub)
        if self.have("config.example.lua") and fs.get("/ifarm/config.lua") is None:
            fs.put("/ifarm/config.lua", self.read("config.example.lua"))
        if self.have("manifest.txt"): fs.put("/ifarm/version.txt", b"sim")

    def add_robot(self, name, pos, facing="north", eeprom="eeprom/robot.lua", eeprom_code=None, start=True, ram=None, profile=False, **body_kw):
        code = eeprom_code if eeprom_code is not None else self.eeprom_code(eeprom)
        body = self.world.add_robot(name, pos, facing, **body_kw)
        m = self._base(name, code, energy=body.energy_pair, ram=ram, profile=profile)
        m.is_robot = True
        m.body = body
        body.machine = m
        m.modem = m.add(C.Modem())
        m.robot = m.add(WC.RobotComp(body))
        m.navigation = m.add(WC.Navigation(body))
        m.inventory_controller = m.add(WC.InventoryController(body))
        self.robots.append(m)
        if start: m.start()
        return m

    def add_plain_machine(self, name, code, with_modem=True):
        """A bare machine running `code` (bytes) as its EEPROM, for self tests."""
        m = self._base(name, code if isinstance(code, bytes) else code.encode())
        if with_modem: m.modem = m.add(C.Modem())
        return m

    def lp_pipe(self, machine, uuid, inventory=None, face=None, request=True, pos=None):
        """A Logistics Pipes pipe cabled to `machine` (one component each)."""
        pipe = self.world.add_lp_pipe(uuid, inventory, face, request, pos)
        comp = machine.add(WC.LogisticsPipe(self.world, pipe))
        return pipe, comp

    def transposer(self, machine, pos):
        self.world.add_plain(pos)
        return machine.add(WC.Transposer(self.world, pos))

    # ---- running
    def run(self, seconds, until=None):
        return self.sim.run(seconds=seconds, until=until)

    def run_until(self, until, timeout=60, what="condition"):
        if not self.sim.run(seconds=timeout, until=until):
            raise AssertionError("timed out after %ss waiting for %s" % (timeout, what))

    def screen_text(self, m): return m.screen.text()
    def screen_has(self, m, needle): return m.screen.contains(needle)

    def wait_text(self, m, needle, timeout=60):
        self.run_until(lambda: m.screen.contains(needle), timeout, "screen text %r\n--- screen ---\n%s" % (needle, "\n".join(m.screen.lines()[:12])))

    # ---- input
    def press(self, m, char=0, code=0, player="tester"):
        """key_down then key_up. Letters: press(m, ord('b'), 48); Enter: press(m, 13, 28); Ctrl: press(m, 0, 29)."""
        kb = m.keyboard.address
        m.push_signal("key_down", kb, char, code, player)
        m.push_signal("key_up", kb, char, code, player)

    def type_text(self, m, text):
        for ch in text: self.press(m, ord(ch), 0)

    def touch(self, m, x, y, button=0, player="tester"):
        m.push_signal("touch", m.screen.address, x, y, button, player)

    # ---- checks
    def crashes(self): return list(self.sim.errors)

    def assert_no_crash(self):
        if self.sim.errors:
            raise AssertionError("machine crash / simulator error: %s" % "; ".join("%s: %s" % e for e in self.sim.errors)[:1500])

    def warn(self, text):
        """A finding that does not fail the scenario (printed as NOTE by run.py)."""
        WARNINGS.append(text)

    def trace_tail(self, n=40): return "\n".join(self.sim.trace_lines[-n:])
