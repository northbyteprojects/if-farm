"""The reserved seed: with exactly a farm's capacity in storage (225 for MV beds), the farm is loaded with one less and
one seed stays in storage, and the seed target counts that reserve, so "Make 1 more Carrot seeds" is shown (before,
the farm plus the reserve met the target and nothing was said)."""
import rigs

NAME = "reserved seed: one stays in storage, the target asks for it"


def run():
    r = rigs.base_rig(farms=1, robots=0, tier=2, seeds=225)
    rig, m, w = r.rig, r.main, r.rig.world
    pipe = list(w.pipes.values())[0]
    rig.run_until(lambda: sum(n for k, n in pipe.requests if "genericSeed" in k) > 0, timeout=300,
                  what="the seeds to be requested")
    rig.run(60)
    rig.assert_no_crash()
    sent = sum(n for k, n in pipe.requests if "genericSeed" in k)
    assert sent == 224, "sent %d seeds, expected 224 (225 minus the reserved one)" % sent
    log = m.hdd.get_text("/ifarm/log.txt") or ""
    assert "Make 1 more Carrot seeds" in log, [l for l in log.splitlines() if "seeds" in l]
