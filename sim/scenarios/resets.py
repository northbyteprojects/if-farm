"""Soft and hard reset from the Setup page (page 6), each behind several confirmations.
Soft: two warnings, then every farm is forgotten (EMPTY, input), the waiting click is cancelled, a red line says what
to do and nothing loads until "Reset done" is confirmed; then the farm loads again.
Hard: three warnings, then the robots and the computer restart; config.lua is the example again (the old one kept as
config.before-reset.lua), the state is wiped, the red line asks for the farms to be emptied and the robots unloaded."""
import importlib.util
import os
import rigs

_spec = importlib.util.spec_from_file_location("ui_setup", os.path.join(os.path.dirname(__file__), "ui_setup.py"))
ui_setup = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(ui_setup)

NAME = "soft and hard reset with confirmations"


def top(m):
    lines = [l for l in m.screen.lines() if l.strip()]
    return lines[0] if lines else ""


def enter(rig, m, n):
    for _ in range(n):
        rig.press(m, 13, 28)
        rig.run(1)


def run():
    # ---- soft
    r = rigs.base_rig(farms=1, robots=0, tier=2, seeds=120)
    rig, m, w = r.rig, r.main, r.rig.world
    pipe = list(w.pipes.values())[0]
    rig.run_until(lambda: "from input to farm" in top(m), timeout=400, what="the start click prompt")
    sent = list(pipe.requests)
    rig.press(m, ord("6"), 7)
    rig.run(2)
    ui_setup._goto(rig, m, "Soft reset")
    enter(rig, m, 2)                                      # two warnings: nothing happens yet
    assert "SOFT RESET" not in top(m), top(m)
    assert "Enter 2 of 3" in rig.screen_text(m), rig.screen_text(m)
    enter(rig, m, 1)                                      # third Enter acts
    rig.run(3)
    assert "SOFT RESET" in top(m), top(m)
    rig.press(m, ord("1"), 2)
    rig.run(2)
    rows = [l for l in m.screen.lines() if l.startswith("F1 ")]
    assert rows and "EMPTY" in rows[0] and "input" in rows[0], "\n".join(m.screen.lines())
    rig.run(90)
    assert pipe.requests == sent, "items were sent during the reset"
    # the player empties the farm into storage and leaves the controller in input mode
    f = r.farms[0]
    for it in f.seeds + f.soil: w.storage.add(it)
    for st in [x for x in (f.in_bus.stacks() if hasattr(f.in_bus, "stacks") else []) if x]: w.storage.add(st)
    f.seeds, f.soil, f.crop, f.mode = [], [], None, "input"
    if hasattr(f.in_bus, "slots"): f.in_bus.slots = [None] * len(f.in_bus.slots)
    rig.press(m, ord("6"), 7)
    rig.run(2)
    ui_setup._goto(rig, m, "Reset done")
    enter(rig, m, 2)                                      # one warning, then done
    rig.run(3)
    assert "SOFT RESET" not in top(m), top(m)
    rig.run_until(lambda: len(pipe.requests) > len(sent), timeout=120, what="the farm to load again after the reset")
    rig.assert_no_crash()

    # ---- hard
    r2 = rigs.base_rig(farms=1, robots=1, tier=2, seeds=120)
    rig2, m2 = r2.rig, r2.main
    rig2.run(60)
    if not m2.hdd.get_text("/ifarm/config.example.lua"):         # an install from GitHub brings it along
        with open(os.path.join(os.path.dirname(__file__), "..", "..", "config.example.lua"), encoding="utf-8") as fh:
            m2.hdd.put("/ifarm/config.example.lua", fh.read())
    example = m2.hdd.get_text("/ifarm/config.example.lua")
    before = m2.hdd.get_text("/ifarm/config.lua")
    assert example and before and example != before
    rig2.press(m2, ord("6"), 7)
    rig2.run(2)
    ui_setup._goto(rig2, m2, "Hard reset")
    enter(rig2, m2, 3)
    assert m2.hdd.get_text("/ifarm/config.lua") == before, "the config changed before the last confirmation"
    enter(rig2, m2, 1)
    rig2.run(30)
    rig2.wait_text(m2, "HARD RESET", timeout=120)
    assert m2.hdd.get_text("/ifarm/config.lua") == example, "config.lua is not the example after a hard reset"
    assert m2.hdd.get_text("/ifarm/config.before-reset.lua") == before
    state = m2.hdd.get_text("/ifarm/state.lua") or ""
    assert "nav=" not in state or "blocked={}" in state, state[:400]
    assert "hard" in state, state[:400]
    rig2.press(m2, ord("6"), 7)
    rig2.run(2)
    ui_setup._goto(rig2, m2, "Reset done")
    enter(rig2, m2, 2)
    rig2.run(3)
    assert "HARD RESET" not in top(m2), top(m2)
    rig2.assert_no_crash()
