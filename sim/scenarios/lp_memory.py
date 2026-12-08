"""Out of memory while reading the Logistics Pipes list: the poll fails as a whole and the last counts stay, so no
seed type reads as none in storage (before, each entry that failed was skipped, the seeds it held counted as 0 and the
planner asked for 362 more of seeds the drawers held). Sends look their item up afresh (no identifier objects are
kept between polls), and the farm still loads."""
import rigs

NAME = "LP list runs out of memory: poll fails whole, counts kept; sends look items up afresh"


def run():
    r = rigs.base_rig(farms=1, robots=0, tier=2, seeds=400)
    rig, m, w = r.rig, r.main, r.rig.world
    pipe = list(w.pipes.values())[0]
    rig.run_until(lambda: sum(n for k, n in pipe.requests if "genericSeed" in k) > 0, timeout=300,
                  what="the seeds to be requested (looked up afresh)")
    rig.run(20)
    w.lp_oom_lists = 2
    rig.run(60)
    rig.assert_no_crash()
    log = m.hdd.get_text("/ifarm/log.txt") or ""
    assert "ran out of memory" in log, log[-1500:]
    bad = [l for l in log.splitlines() if "more Carrot seeds" in l]
    assert not bad, bad
