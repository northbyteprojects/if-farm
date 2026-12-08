"""An idle robot does not fly home while a farm is loading (seeds 5 s in the pipes, storage read every 30 s): the robot switches the farm from output to input mode,
the seeds are sent, and it waits where it is until the farm-mode click and the kick (before, it parked 10 s after the
input click and flew back for the next one). Farm mode only comes once the seeds are in the farm: the input bus
must stay empty 8 s after they left storage (before, an empty bus while they were still in the pipes counted). The robot starts with a mallet and a screwdriver, so no fetch trip
gets in the way. The kick's two mallet clicks are one command, a quarter second apart
(before: an inventory read and a round trip each, about 5 s)."""
import rigs
import world as W

POLL = "pollSeconds = 30,"   # storage read rarely, so loading takes longer than an idle robot's 10 s

NAME = "robot waits while a farm loads; the mallet kick is one quick command"


def run():
    r = rigs.base_rig(farms=1, robots=1, tier=2, seeds=120, start_main=False)
    r.main.hdd.put("/ifarm/config.lua", (r.main.hdd.get_text("/ifarm/config.lua") or "").replace("pollSeconds = 10,", POLL))
    rig, m, w = r.rig, r.main, r.rig.world
    f = r.farms[0]
    f.mode = "output"
    w.lp_delay = 5 * 20                          # the seeds take 5 s through the pipes, as in the test world
    m.hdd.put("/ifarm/state.lua", '{farms={F1={mode="output",pending={},seeds=0,since=0,soilCount=0,state="EMPTY",},},}')
    m.start()
    for rb in r.robots:
        if rb.state == "off": rb.start()
    body = r.robots[0].body
    body.slots[0] = W.make_tool("softMallet")    # it carries one already, as the robots do once stocked
    body.slots[1] = W.make_tool("screwdriver")
    base = (0, 64, 3)
    seen = []                                    # (seconds, pos) once a second
    def sample():
        seen.append((rig.sim.seconds, tuple(body.pos)))
        rig.sim.after_s(1, sample)
    rig.sim.after_s(1, sample)
    rig.run_until(lambda: f.mode == "input", timeout=600, what="the click to input mode")
    t_input = rig.sim.seconds
    rig.run_until(lambda: f.mode == "farm", timeout=600, what="the click to farm mode")
    t_farm = rig.sim.seconds
    in_farm = len(getattr(f, "seeds", []) or [])
    bus = [st for st in (f.in_bus.slots if hasattr(f.in_bus, "slots") else []) if st]
    rig.run(30)
    rig.assert_no_crash()
    assert in_farm > 0 and not bus, "farm mode before the seeds were in (farm %d, bus %s)" % (in_farm, bus)
    between = [p for t, p in seen if t_input + 2 < t < t_farm - 2]
    assert between, "no samples between the two clicks"
    anchor = between[0]
    far = max(sum(abs(a - b) for a, b in zip(p, anchor)) for p in between)
    assert far <= 2 and base not in between,         "the robot left the farm while it loaded (%s, %.0f s to %.0f s)" % (sorted(set(between)), t_input, t_farm)
    mallet = [c for c in body.clicks if c[3] == "softMallet" and c[4]]
    assert len(mallet) >= 2, body.clicks[-6:]
    gap = (mallet[-1][0] - mallet[-2][0]) * 0.05
    assert gap < 1.0, "the two kick clicks were %.2f s apart" % gap
    assert f.enabled and f.mode == "farm"
    rig.warn("input -> farm took %.0f s; kick clicks %.2f s apart" % (t_farm - t_input, gap))
