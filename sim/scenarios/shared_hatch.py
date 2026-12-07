"""Two farms on one maintenance hatch need different repairs. One toolbox click carries every tool, so the hatch
flags move to whichever controller needs them and both signals go off. Duct tape must not be needed."""
import rigs

NAME = "shared hatch, two farms"


def run():
    crops = [("cropsnh:carrot", "Carrot", "minecraft:carrot:0", "Carrot"),
             ("cropsnh:potato", "Potato", "minecraft:potato:0", "Potato")]
    r = rigs.base_rig(farms=2, robots=1, tier=2, crops=crops, resources=(
        '["Carrot"] = { min = 100, stop = 400, priority = 50 }, ["Potato"] = { min = 100, stop = 400, priority = 50 },'))
    rig = r.rig
    rig.need("src/mod/maint.lua", "src/mod/jobs.lua", "src/robot/agent.lua")
    f1, f2 = r.farms
    rig.run_until(lambda: f1.running() and f2.running() or bool(rig.sim.errors), timeout=1800,
                  what="both farms running\n" + rig.screen_text(r.main)[:900])
    f1.add_problem("wrench")
    f1.add_problem("softMallet")
    f2.add_problem("hardHammer")
    f2.add_problem("crowbar")
    rig.run_until(lambda: (not f1.problems and not f2.problems) or bool(rig.sim.errors), timeout=1800,
                  what="both farms repaired\nF1 %s F2 %s\n%s" % (sorted(f1.problems), sorted(f2.problems), rig.screen_text(r.main)[:900]))
    rig.assert_no_crash()
    assert [c for c in r.hatch.clicks if c[1] == "toolbox"], "no toolbox click: %s" % (r.hatch.clicks,)
    assert not [c for c in r.hatch.clicks if c[1] == "tape"], "tape was used"
