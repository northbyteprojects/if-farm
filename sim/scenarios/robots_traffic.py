"""Three robots on the full-size base that block each other the way OpenComputers robots do (a robot is a block: a
move into one fails as "solid"), with ONE charge cell and a park cell each. They must take turns at the Charger, the
supply chest and the toolbox charger, never mark another robot's cell as a wall, and keep the farms and the
maintenance going. Before the fix they jammed at the base and reported "no route"."""
import rigs

NAME = "three colliding robots, one charge cell"
CHARGE_CELLS = 1


def check(r, rig):
    rig.assert_no_crash()
    log = (r.main.hdd.get_text("/ifarm/log.txt") or "") + (r.main.hdd.get_text("/ifarm/log.old.txt") or "")
    for bad in ("found no way", "no route", "waited too long"):
        assert bad not in log, "log says %r:\n%s" % (bad, "\n".join(l for l in log.splitlines() if bad in l)[:1500])
    # no spot cell and no cell a robot ever stood on may end up in the learned wall map
    state = r.main.hdd.get_text("/ifarm/state.lua") or ""
    walls = set()
    import re
    m = re.search(r'blocked\s*=\s*\{(.*?)\}', state, re.S)
    if m:
        for x, y, z in re.findall(r'\["(-?\d+),(-?\d+),(-?\d+)"\]', m.group(1)): walls.add((int(x), int(y), int(z)))
    stood = set()
    for rb in r.robots: stood |= set(rb.body.moves) | {rb.body.pos}
    assert not (walls & stood), "cells robots stood on are marked as walls: %s" % sorted(walls & stood)[:10]


def run(charge_cells=CHARGE_CELLS):
    r = rigs.big_rig(robots=3, robot_collide=True, start_main=False, problem_mean_s=0,
                     charge_cells=charge_cells, park_cells=3)
    rig = r.rig
    rig.need("src/mod/jobs.lua", "src/mod/nav.lua", "src/robot/agent.lua")
    sim = rig.sim
    for k in range(1, 7):                                  # maintenance on two groups at once, now and then
        sim.after_s(400 * k, lambda: [f.add_problem() for f in sim.rng.sample(r.farms, 4)])
    r.main.start()
    for m in r.robots: m.start()
    ran = set()
    for _ in range(10):                                    # 50 virtual minutes
        rig.run(300)
        ran |= {f.name for f in r.farms if f.cycles_done > 0}
        if sim.errors: break
    check(r, rig)
    assert len(ran) >= 8, "only %d farms ran" % len(ran)
    assert sum(len(h.clicks) for h in r.hatches) >= 4, "too few maintenance clicks"
    worked = [rb for rb in r.robots if len(rb.body.clicks) > 0]
    assert len(worked) >= 2, "only %d robot(s) did any clicking" % len(worked)
    lows = [rb.body.energy / rb.body.max_energy for rb in r.robots]
    assert min(lows) > 0.05, "a robot ran flat: %s" % lows
    rig.warn("clicks per robot %s, energy %s" % ([len(rb.body.clicks) for rb in r.robots],
                                                 ["%.0f%%" % (100 * e) for e in lows]))
