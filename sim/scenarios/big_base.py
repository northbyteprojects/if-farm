"""The full-size base (10 farms in 5 wallshared pairs, 3 robots, 400 stored items, 60 resources, the real crop data, a
transposer on every input bus) on the smallest memory sim/hardware.py found to work plus a margin: 1024 KB of sticks
(2 x tier 2.5 or 1 x tier 3.5) for the main computer, 192 KB (1 x tier 1) for each robot. A memory regression shows
up here as 'not enough memory' in the log or a crash. Takes about 20 s."""
import rigs

NAME = "full-size base on 1024 KB main / 192 KB robots"
MAIN_KB, ROBOT_KB = 1024, 192


def run():
    r = rigs.big_rig(main_ram=MAIN_KB * 1024, robot_ram=ROBOT_KB * 1024, start_main=False, problem_mean_s=0)
    rig = r.rig
    rig.need("src/mod/ui.lua", "src/mod/jobs.lua", "src/robot/agent.lua", "data/crops.lua")
    sim = rig.sim
    for k in range(1, 5):                                  # maintenance events while the planner swaps farms
        sim.after_s(900 * k, lambda: [f.add_problem() for f in sim.rng.sample(r.farms, 2)])
    r.main.start()
    for m in r.robots: m.start()
    ran = set()
    for _ in range(8):                                     # 40 virtual minutes
        rig.run(300)
        ran |= {f.name for f in r.farms if f.cycles_done > 0}
        if sim.errors: break
    rig.assert_no_crash()
    log = (r.main.hdd.get_text("/ifarm/log.txt") or "") + (r.main.hdd.get_text("/ifarm/log.old.txt") or "")
    assert "not enough memory" not in log.lower(), "out of memory in the log"
    assert len(ran) >= 8, "only %d farms ran" % len(ran)
    assert sum(len(h.clicks) for h in r.hatches) > 0, "no maintenance click"
    assert "Overview" in rig.screen_text(r.main)
    limit = r.main.limit_real
    assert r.main.peak_live < 0.85 * limit, "main memory live peak %d KB of %d KB" % (r.main.peak_live // 1024, limit // 1024)
    for rb in r.robots:
        assert rb.state not in ("crashed",), rb.error
        assert rb.peak_live < 0.85 * rb.limit_real, "robot live peak %d KB" % (rb.peak_live // 1024)
    rig.warn("main live peak %d KB real of %d KB; robot %d KB of %d KB" % (
        r.main.peak_live // 1024, limit // 1024, max(m.peak_live for m in r.robots) // 1024, r.robots[0].limit_real // 1024))
