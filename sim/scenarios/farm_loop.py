"""One farm, one robot: a product below its minimum makes the planner load a crop, a robot clicks the farm into Farm
mode and products accrue. Then a higher priority product runs short: the farm is unloaded (seeds come home) and
reloaded with the other crop, with the robot doing the three clicks of the swap."""
import rigs
import world as W

NAME = "one farm loads, farms, and swaps"


def run():
    crops = [("cropsnh:carrot", "Carrot", "minecraft:carrot:0", "Carrot"),
             ("cropsnh:potato", "Potato", "minecraft:potato:0", "Potato")]
    r = rigs.base_rig(farms=1, robots=1, tier=2, crops=crops, seeds=60, resources=(
        '["Carrot"] = { min = 100, stop = 400, priority = 50 }, ["Potato"] = { min = 100, stop = 300, priority = 90 },'))
    rig = r.rig
    rig.need("src/mod/planner.lua", "src/mod/jobs.lua", "src/robot/agent.lua")
    f = r.farms[0]
    w = rig.world
    w.storage.add(W.Item("minecraft:potato", 0, "Potato"), 500)            # potatoes are fine for now
    n_carrot_seeds = w.storage.count_key("cropsnh:genericSeed:0#cropsnh:carrot")
    rig.run_until(lambda: f.mode == "farm" and f.seed_count > 0 or bool(rig.sim.errors), timeout=900,
                  what="farm F1 to be loaded and set to Farm mode\n" + rig.screen_text(r.main)[:900])
    rig.assert_no_crash()
    assert f.crop.id == "cropsnh:carrot", "farm grows %s, expected carrots" % f.crop.id
    assert f.seed_count >= n_carrot_seeds - 2, "loaded %d of %d seeds" % (f.seed_count, n_carrot_seeds)
    rig.run_until(lambda: w.storage.count_key("minecraft:carrot:0") > 0, timeout=300, what="first carrots in storage")
    # the potato stock vanishes (somebody used it): potatoes are needed with priority 90 > 50
    for idn, tm, c in list(w.storage.listing()):
        if tm.key() == "minecraft:potato:0": w.storage.take(idn, c)
    rig.run_until(lambda: f.crop is not None and f.crop.id == "cropsnh:potato" and f.mode == "farm" and f.seed_count > 0,
                  timeout=1800, what="the farm to swap to potatoes\n" + "\n".join(map(str, f.log[-8:])) + "\n" + rig.screen_text(r.main)[:900])
    assert w.storage.count_key("cropsnh:genericSeed:0#cropsnh:carrot") >= n_carrot_seeds - 1, "carrot seeds did not come home"
    rig.run_until(lambda: w.storage.count_key("minecraft:potato:0") > 0, timeout=300, what="potatoes in storage")
    rig.assert_no_crash()
