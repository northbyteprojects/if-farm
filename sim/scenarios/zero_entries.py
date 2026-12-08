"""Resources at min = 0, stop = 0 are placeholders: nothing is planted for them (not even to fill an idle farm) and no
"make more seeds" or sub-soil alert is raised. Raising one stop above 0 makes its crop eligible again."""
import rigs

NAME = "min 0 / stop 0 entries: nothing grown, no seed alerts"


def run():
    crops = [("cropsnh:carrot", "Carrot", "minecraft:carrot:0", "Carrot"),
             ("cropsnh:potato", "Potato", "minecraft:potato:0", "Potato")]
    zero = '["Carrot"] = { min = 0, stop = 0, priority = 50 }, ["Potato"] = { min = 0, stop = 0, priority = 90 },'
    r = rigs.base_rig(farms=1, robots=0, tier=2, crops=crops, seeds=60, resources=zero)
    rig, m, w = r.rig, r.main, r.rig.world
    pipe = list(w.pipes.values())[0]
    rig.run(240)
    rig.assert_no_crash()
    assert not pipe.requests, "something was loaded for stop = 0 entries: %s" % pipe.requests[:3]
    log = m.hdd.get_text("/ifarm/log.txt") or ""
    assert "more Carrot seeds" not in log and "more Potato seeds" not in log, [l for l in log.splitlines() if "seeds" in l]
    # a stop above 0: the crop is grown again (idle filling)
    m.stop("config edit")
    m.hdd.put("/ifarm/config.lua", r.cfg.replace('["Potato"] = { min = 0, stop = 0, priority = 90 }',
                                                 '["Potato"] = { min = 0, stop = 500, priority = 90 }'))
    m.start()
    rig.run_until(lambda: any("potato" in k for k, n in pipe.requests), timeout=300, what="potatoes once their stop is 500")
    rig.assert_no_crash()
