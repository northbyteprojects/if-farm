"""All six problems at once switch a farm off. The robot fixes the hatch with the toolbox, then soft-mallets the
controller front; the farm runs again."""
import rigs
import world as W

NAME = "switched-off farm is repaired and restarted"


def run():
    r = rigs.base_rig(farms=1, robots=1, tier=2)
    rig = r.rig
    rig.need("src/mod/maint.lua", "src/mod/jobs.lua", "src/robot/agent.lua")
    f = r.farms[0]
    rig.run_until(lambda: f.mode == "farm" and f.seed_count > 0, timeout=900, what="farm F1 running")
    rig.run(30)
    for p in W.PROBLEMS: f.problems.add(p)
    f.refresh()
    assert not f.enabled
    rig.run(3)
    assert r.main.redstone.bund[2][W.COLOURS["orange"]] == 15, "the 'switched off' colour did not come on"
    rig.run_until(lambda: (f.enabled and not f.problems) or bool(rig.sim.errors), timeout=1800,
                  what="the farm to be repaired and switched on\nproblems %s enabled %s\n%s" % (sorted(f.problems), f.enabled, rig.screen_text(r.main)[:900]))
    rig.assert_no_crash()
    rig.run(300)
    assert f.enabled and not f.problems and f.mode == "farm", "farm state: mode %s enabled %s problems %s" % (f.mode, f.enabled, f.problems)
    clicks = [c for c in r.robots[0].body.clicks if c[4]]
    kinds = [c[3] for c in clicks]
    assert "softMallet" in kinds, "no accepted soft mallet click: %s" % kinds
    assert r.main.redstone.bund[2][W.COLOURS["orange"]] == 0
