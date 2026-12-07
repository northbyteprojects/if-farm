"""Three idle robots, all low, one charge cell: they get the Charger first come, first served, and each one leaves it
for a park cell as soon as it is charged (so the next one can charge). Charging is slowed down here so the queue
is visible."""
import rigs

NAME = "charger queue: first come first served, charged robots park"
CELL = (0, 64, 1)
PARKS = {(0, 64, 3), (1, 64, 3), (2, 64, 3)}


def run():
    r = rigs.base_rig(farms=1, robots=3, tier=2, resources="", robot_energy=8000.0, charge_cells=1, park_cells=3)
    rig = r.rig
    rig.need("src/mod/jobs.lua", "src/robot/agent.lua")
    bodies = [m.body for m in r.robots]
    for b in bodies: b.CHARGE_PER_TICK = 30.0               # 600 a second (real: 2000): about 25 s for a robot
    addr = {id(b): m.modem.address[:8] for m, b in zip(r.robots, bodies)}
    arrivals, on_full, charged = [], {}, set()

    def sample():
        for b in bodies:
            a = addr[id(b)]
            if b.pos == CELL:
                if not arrivals or arrivals[-1] != a: arrivals.append(a)
                if b.energy >= 0.97 * b.max_energy:
                    on_full[a] = on_full.get(a, 0) + 1
                    assert on_full[a] <= 40, "robot %s stayed on the Charger fully charged for 40 s" % a
                else:
                    on_full[a] = 0
            if b.energy >= 0.95 * b.max_energy: charged.add(a)
        rig.sim.after_s(1, sample)
    rig.sim.after_s(1, sample)
    rig.run_until(lambda: len(charged) == 3 or bool(rig.sim.errors), timeout=1500,
                  what="all three robots charged (arrivals %s)" % arrivals)
    rig.run(60)
    rig.assert_no_crash()
    assert len(set(arrivals)) == 3, "not every robot charged: %s" % arrivals
    first3 = []
    for a in arrivals:
        if a not in first3: first3.append(a)
    log = r.main.hdd.get_text("/ifarm/log.txt") or ""
    waits = []
    for line in log.splitlines():
        if ("waits its turn for the Charger" in line or "waits for charger" in line):
            a = line.split("robot ")[1][:8]
            if a not in waits: waits.append(a)
    assert waits == first3[1:], "Charger not first come, first served: waited in order %s, charged in order %s" % (waits, first3)
    assert "is charged and leaves the Charger" in log, "no robot left the Charger after charging"
    for b in bodies:
        assert b.pos != CELL, "robot %s still on the Charger at %.0f%%" % (addr[id(b)], 100 * b.energy / b.max_energy)
        assert b.pos in PARKS, "robot %s ended at %s, not on a park cell" % (addr[id(b)], b.pos)
    rig.warn("charged in order %s" % first3)
