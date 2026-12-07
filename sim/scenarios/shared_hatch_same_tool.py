"""Two farms on one hatch both need the wrench. Only one wrench flag moves per click (PLAN.md section 15: "each fix
goes to whichever controller ticks first"), so a second toolbox click is needed. PLAN.md says the robot keeps
clicking until both signals are clear; ARCHITECTURE.md's maint job goes to duct tape after one toolbox click. The
scenario passes when both farms end up repaired and notes which way the code went."""
import rigs

NAME = "shared hatch, both farms need the same tool"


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
    f2.add_problem("wrench")
    rig.run_until(lambda: (not f1.problems and not f2.problems) or bool(rig.sim.errors), timeout=1800,
                  what="both farms repaired\nF1 %s F2 %s\n%s" % (sorted(f1.problems), sorted(f2.problems),
                                                                  rig.screen_text(r.main)[:900]))
    rig.assert_no_crash()
    kinds = [c[1] for c in r.hatch.clicks]
    if "tape" in kinds:
        rig.warn("both farms needed the wrench: the robot used duct tape after %d toolbox click(s) (hatch clicks: %s); "
                 "PLAN.md section 15 says it should click the toolbox again first" % (kinds.count("toolbox"), kinds))
