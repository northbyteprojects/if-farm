"""The toolbox lacks a tool (no crowbar): the toolbox click cannot clear the signal, so the robot clicks duct tape,
and the system raises an alert (PLAN.md decision: tape use is always an alert)."""
import rigs
import world as W

NAME = "missing tool: tape fallback and alert"


def run():
    r = rigs.base_rig(farms=1, robots=1, tier=2, with_toolbox=False)
    rig = r.rig
    rig.need("src/mod/maint.lua", "src/mod/jobs.lua", "src/robot/agent.lua")
    r.toolbox_charger.put(W.make_toolbox(tools=["wrench", "wireCutter", "screwdriver", "softMallet", "hardHammer", "solderingIron"]))
    f = r.farms[0]
    rig.run_until(lambda: f.mode == "farm" and f.seed_count > 0, timeout=900, what="farm F1 running")
    rig.run(30)
    f.add_problem("crowbar")
    rig.run_until(lambda: not f.problems or bool(rig.sim.errors), timeout=1800,
                  what="the crowbar problem to be cleared\n" + rig.screen_text(r.main)[:900])
    rig.assert_no_crash()
    assert [c for c in r.hatch.clicks if c[1] == "tape"], "no duct tape click: %s" % (r.hatch.clicks,)
    rig.press(r.main, ord("5"), 6)
    rig.run(3)
    text = rig.screen_text(r.main).lower()
    assert "tape" in text, "no duct tape alert on the Alerts page:\n" + rig.screen_text(r.main)[:900]
