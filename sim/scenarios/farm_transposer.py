"""A transposer under the farm's input bus (given in the config by the first 8 characters of its address): loading
waits for the bus to be empty before the robot starts the farm, and the farm still reaches Farm mode."""
import rigs

NAME = "farm with a transposer on its input bus"


def run():
    crops = [("cropsnh:carrot", "Carrot", "minecraft:carrot:0", "Carrot")]
    r = rigs.base_rig(farms=1, robots=1, tier=2, crops=crops, seeds=60, start_main=False, resources=(
        '["Carrot"] = { min = 100, stop = 400, priority = 50 },'))
    rig = r.rig
    f = r.farms[0]
    x, y, z = f.in_pos
    t = rig.transposer(r.main, (x, y - 1, z))            # the bus is on the transposer's top side
    old = 'maint = "M1",'
    assert old in r.cfg
    cfg = r.cfg.replace(old, 'maint = "M1", transposer = "%s", busSide = "up",' % t.address[:8], 1)
    r.main.hdd.put("/ifarm/config.lua", cfg)
    r.main.start()
    rig.run_until(lambda: f.mode == "farm" and f.seed_count > 0 or bool(rig.sim.errors), timeout=900,
                  what="farm F1 to be loaded and set to Farm mode\n" + rig.screen_text(r.main)[:900])
    rig.assert_no_crash()
    assert sum(s.size for s in f.in_bus.stacks() if s) == 0 if hasattr(f.in_bus, "stacks") else True, \
        "the input bus still holds items after the farm started"
    rig.run_until(lambda: rig.world.storage.count_key("minecraft:carrot:0") > 0, timeout=300,
                  what="first carrots in storage")
    rig.assert_no_crash()
