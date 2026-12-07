"""A running farm gets maintenance problems: the Wireless Maintenance Detector colour comes on, a robot fetches a toolbox
from the toolbox charger, clicks the hatch front, the signal goes off and the toolbox is back in the charger."""
import rigs
import world as W

NAME = "maintenance: toolbox fix and return"


def run():
    r = rigs.base_rig(farms=1, robots=1, tier=2)
    rig = r.rig
    rig.need("src/mod/maint.lua", "src/mod/jobs.lua", "src/robot/agent.lua")
    f = r.farms[0]
    rig.run_until(lambda: f.mode == "farm" and f.seed_count > 0, timeout=900, what="farm F1 running")
    rig.run(30)
    f.add_problem("wrench")
    f.add_problem("crowbar")
    rig.run_until(lambda: not f.problems or bool(rig.sim.errors), timeout=1200,
                  what="the robot to clear the maintenance problems\n" + rig.screen_text(r.main)[:900])
    rig.assert_no_crash()
    assert [c for c in r.hatch.clicks if c[1] == "toolbox"], "no toolbox click on the hatch: %s" % (r.hatch.clicks,)
    assert not [c for c in r.hatch.clicks if c[1] == "tape"], "duct tape used although the toolbox could fix everything"
    rig.run(120)
    boxes = [s for s in r.toolbox_charger.slots if s is not None and s.kind == "toolbox"]
    robot_boxes = [s for s in r.robots[0].body.slots + [r.robots[0].body.tool] if s is not None and s.kind == "toolbox"]
    assert boxes and not robot_boxes, "toolbox not returned to the charger (charger %d, robot %d)" % (len(boxes), len(robot_boxes))
    assert f.enabled and f.mode == "farm"
    # the maintenance signal is off again on the bundled cable
    assert main_colour(r, "white") == 0, "maintenance colour still on"


def main_colour(r, name):
    return r.main.redstone.bund[2][W.COLOURS[name]]
