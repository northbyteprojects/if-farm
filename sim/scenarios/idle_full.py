"""Idle filling stops a crop as soon as ANY wanted product holds 90% of its drawer slot (before: only once every
product was at 100%, so the fast products overfilled and backed up into the farm's output bus). Allium makes Allium
and Magenta Dye; slots are one stack (64): with 60 Magenta Dye stored the crop counts as full and no free farm takes
it, with 40 it is grown."""
import rigs
import world as W

NAME = "idle filling stops at 90% of the first product to fill"
RES = '["Allium"] = { min = 0, stop = 10, priority = 1 }, ["Magenta Dye"] = { min = 0, stop = 10, priority = 1 },'


def build(dye):
    r = rigs.base_rig(farms=1, robots=0, tier=2, seeds=0, crops=[], resources=RES, start_main=False,
                      extra_config="  drawerStacksPerSlot = 1,\n")
    w = r.rig.world
    w.add_crop("cropsnh:allium", "Allium", [(W.Item("minecraft:red_flower", 2, "Allium"), 0.05),
                                             (W.Item("minecraft:dye", 13, "Magenta Dye"), 0.15)])
    w.storage.add(w.seed("cropsnh:allium", 120))
    w.storage.add(W.Item("minecraft:dye", 13, "Magenta Dye", dye, 64))
    r.main.start()
    r.rig.run(90)
    r.rig.assert_no_crash()
    return r.main.hdd.get_text("/ifarm/log.txt") or ""


def run():
    log = build(60)
    assert "-> cropsnh:allium" not in log, "Allium was grown with Magenta Dye at 60/64:\n" + log[-1200:]
    log = build(40)
    assert "-> cropsnh:allium (idle)" in log, "Allium was not grown with Magenta Dye at 40/64:\n" + log[-1200:]
