"""A crop with disabled = true in the config is never planted, and one that is running when the config changes
is released at once (no guard time)."""
import rigs

NAME = "disabled crops are not planted and are released"


def run():
    crops = [("cropsnh:carrot", "Carrot", "minecraft:carrot:0", "Carrot"),
             ("cropsnh:potato", "Potato", "minecraft:potato:0", "Potato")]
    res = '["Carrot"] = { min = 100000, stop = 200000, priority = 50 }, ["Potato"] = { min = 100, stop = 400, priority = 10 },'
    r = rigs.base_rig(farms=1, robots=1, tier=2, crops=crops, resources=res)
    rig = r.rig
    rig.need("src/mod/planner.lua", "src/mod/jobs.lua", "src/robot/agent.lua")
    f = r.farms[0]
    rig.run_until(lambda: f.mode == "farm" and f.seed_count > 0 or bool(rig.sim.errors), timeout=900,
                  what="the farm to run\n" + rig.screen_text(r.main)[:900])
    assert f.crop.id == "cropsnh:carrot"
    rig.run(30)
    # the user disables carrots and restarts the computer with the new file
    r.main.stop()
    r.main.hdd.put("/ifarm/config.lua", r.cfg.replace("  ui = {", '  crops = { ["Carrot"] = { disabled = true } },\n  ui = {'))
    r.main.start()
    rig.run_until(lambda: f.seed_count == 0 or bool(rig.sim.errors), timeout=900,
                  what="the carrots to be released\n" + rig.screen_text(r.main)[:900])
    rig.assert_no_crash()
    # potatoes take over; carrots stay away although they are still below their minimum
    rig.run_until(lambda: f.crop is not None and f.crop.id == "cropsnh:potato" and f.seed_count > 0 or bool(rig.sim.errors),
                  timeout=900, what="the farm to take potatoes\n" + rig.screen_text(r.main)[:900])
    rig.run(900)
    rig.assert_no_crash()
    assert f.crop is None or f.crop.id == "cropsnh:potato", "farm grows %s again" % f.crop.id
