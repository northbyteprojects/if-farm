"""The signals arrive on plain sides of the computer instead of bundled colours (group side "back", farm offSide
"left"): maintenance problems and a switched-off farm are noticed and repaired exactly as with colours."""
import rigs
import world as W

NAME = "plain redstone sides instead of colours"


def run():
    r = rigs.base_rig(farms=1, robots=1, tier=2, plain_sides=True)
    rig = r.rig
    rig.need("src/mod/maint.lua", "src/mod/jobs.lua", "src/robot/agent.lua")
    assert "offSide" in r.cfg and "side = \"back\"" in r.cfg and "colour" not in r.cfg.split("farms = {")[1].split("robots")[0]
    f = r.farms[0]
    rig.run_until(lambda: f.mode == "farm" and f.seed_count > 0, timeout=900, what="farm F1 running")
    rig.run(30)
    f.add_problem("wrench")
    rig.run(3)
    assert r.main.redstone.inp[2] == 15, "the maintenance signal did not reach side back (2)"
    assert not any(r.main.redstone.bund[2]), "a bundled colour came on"
    rig.run_until(lambda: not f.problems or bool(rig.sim.errors), timeout=1200,
                  what="the robot to clear the problem\n" + rig.screen_text(r.main)[:900])
    rig.assert_no_crash()
    assert [c for c in r.hatch.clicks if c[1] == "toolbox"], "no toolbox click on the hatch: %s" % (r.hatch.clicks,)
    rig.run(60)
    # now every problem: the controller switches itself off (side left, 5) and is restarted
    for p in W.PROBLEMS: f.problems.add(p)
    f.refresh()
    assert not f.enabled
    rig.run(3)
    assert r.main.redstone.inp[5] == 15, "the switched-off signal did not reach side left (5)"
    rig.run_until(lambda: (f.enabled and not f.problems) or bool(rig.sim.errors), timeout=1800,
                  what="the farm to be repaired and switched on\n" + rig.screen_text(r.main)[:900])
    rig.assert_no_crash()
    rig.run(300)
    assert f.enabled and f.mode == "farm", "farm state: mode %s enabled %s" % (f.mode, f.enabled)
    assert r.main.redstone.inp[5] == 0 and r.main.redstone.inp[2] == 0
