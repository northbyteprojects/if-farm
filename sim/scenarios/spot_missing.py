"""A robot is registered but the farm's click spot is not saved yet: the click job waits (no failure, no FAULT, the
"No place for click:F1" alert says why) and no manual prompt appears while the robot is online. With the robot
switched off, the prompt for doing it by hand appears. Once the spot is saved, the robot does the click."""
import re
import rigs

NAME = "unsaved click spot: the job waits; manual prompts only with no robot online"


def top(m):
    lines = [l for l in m.screen.lines() if l.strip()]
    return lines[0] if lines else ""


def f1_row(m):
    rows = [l for l in m.screen.lines() if l.startswith("F1 ")]
    return rows[0] if rows else ""


def run():
    r = rigs.base_rig(farms=1, robots=1, tier=2, seeds=120, start_main=False)
    rig, m, w = r.rig, r.main, r.rig.world
    f = r.farms[0]
    nospot = re.sub(r'click = \{[^}]*\}, ', '', r.cfg, count=1)
    assert nospot != r.cfg
    m.hdd.put("/ifarm/config.lua", nospot)
    m.start()
    rig.run_until(lambda: "No place for click:F1" in rig.screen_text(m), timeout=600, what="the missing spot alert")
    rig.run(120)
    rig.assert_no_crash()
    assert "FAULT" not in f1_row(m), f1_row(m)
    assert "switch the farm" not in top(m), "a manual prompt while the robot is online: " + top(m)
    log = m.hdd.get_text("/ifarm/log.txt") or ""
    assert "failed: unknown spot" not in log, [l for l in log.splitlines() if "failed" in l]
    # the robot goes off: the prompt for doing it by hand appears
    r.robots[0].stop("switched off")
    rig.run_until(lambda: "switch the farm from input to farm" in top(m), timeout=200, what="the manual prompt with the robot off")
    # the robot comes back and the spot is saved: the robot does the click
    r.robots[0].start()
    m.stop("config edit")
    m.hdd.put("/ifarm/config.lua", r.cfg)
    m.start()
    rig.run_until(lambda: f.mode == "farm", timeout=600, what="the robot to click F1 once the spot exists")
    rig.assert_no_crash()
