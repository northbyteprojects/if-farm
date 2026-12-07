"""No click position on the farm and no spot on the maintenance group: both come from spots["click:F1"] and
spots["maint:M1"] and the work (loading, clicking, maintenance) goes the same."""
import rigs

NAME = "click and maintenance spots from cfg.spots"


def run():
    r = rigs.base_rig(farms=1, robots=1, tier=2, spots_in_cfg=True)
    rig = r.rig
    rig.need("src/mod/maint.lua", "src/mod/jobs.lua", "src/robot/agent.lua")
    assert '["click:F1"]' in r.cfg and '["maint:M1"]' in r.cfg and "click = " not in r.cfg
    f = r.farms[0]
    rig.run_until(lambda: f.mode == "farm" and f.seed_count > 0 or bool(rig.sim.errors), timeout=900,
                  what="farm F1 running\n" + rig.screen_text(r.main)[:900])
    rig.run(30)
    f.add_problem("wrench")
    rig.run_until(lambda: not f.problems or bool(rig.sim.errors), timeout=1200,
                  what="the robot to clear the problem\n" + rig.screen_text(r.main)[:900])
    rig.assert_no_crash()
    assert [c for c in r.hatch.clicks if c[1] == "toolbox"], "no toolbox click on the hatch"
    assert not rig.screen_has(r.main, "No place for"), "a missing-spot alert is shown"
