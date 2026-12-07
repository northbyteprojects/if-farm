"""The Industrial Farm does not check its recipe after a screwdriver mode change (CropsNH 2.0.142), so a farm loaded
in input mode and switched to farm mode stays idle until woken. Without robots the prompt says to open and close its
GUI, and the farm only starts once that is done. With a robot, it clicks a (toggling) soft mallet twice after the
switch: the farm runs, ends up switched on, the robot keeps a mallet with it (it stocks one when idle), and the kick's
brief "switched off" signal asks for no restart."""
import rigs
import world as W

NAME = "an idle farm is woken after a mode change (GUI prompt, or two mallet clicks)"


def top(m):
    lines = [l for l in m.screen.lines() if l.strip()]
    return lines[0] if lines else ""


def run():
    # ---- by hand
    r = rigs.base_rig(farms=1, robots=0, tier=2, seeds=120)
    rig, m, w = r.rig, r.main, r.rig.world
    f = r.farms[0]
    rig.run_until(lambda: "from input to farm" in top(m), timeout=400, what="the start click prompt")
    assert "open and close its GUI" in top(m), top(m)
    f.click(W.make_tool("screwdriver"), f.front)          # the player's screwdriver click
    rig.press(m, ord("c"), 46)
    rig.run(150)
    assert f.mode == "farm" and w.storage.count_key("minecraft:carrot:0") == 0, "the farm started without being woken"
    f.open_gui()
    rig.run_until(lambda: w.storage.count_key("minecraft:carrot:0") > 0, timeout=300, what="carrots once the GUI was opened")
    rig.assert_no_crash()

    # ---- a robot does it
    r2 = rigs.base_rig(farms=1, robots=1, tier=2, seeds=120)
    rig2, w2 = r2.rig, r2.rig.world
    f2 = r2.farms[0]
    body = r2.robots[0].body
    rig2.run_until(lambda: w2.storage.count_key("minecraft:carrot:0") > 0, timeout=900,
                   what="carrots with a robot doing the clicks\n" + rig2.screen_text(r2.main)[:900])
    rig2.run(60)
    rig2.assert_no_crash()
    mallet = [c for c in body.clicks if c[3] == "softMallet" and c[4]]
    assert len(mallet) >= 2, "the robot did not click the soft mallet twice: %s" % body.clicks[-6:]
    assert f2.enabled, "the farm was left switched off"
    assert f2.mode == "farm" and not getattr(f2, "asleep", False)
    carried = [s for s in body.slots if s is not None and s.kind == "softMallet"]
    assert carried, "the robot does not carry a soft mallet"
    # the kick's second-long "switched off" is no reason for a restart job (maint waits OFF_FOR seconds)
    log = (r2.main.hdd.get_text("/ifarm/log.old.txt") or "") + (r2.main.hdd.get_text("/ifarm/log.txt") or "")
    assert "restart requested" not in log, [l for l in log.splitlines() if "restart" in l]
