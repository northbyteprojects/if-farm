"""Routes climb first: among routes of the same length the robot takes its upward steps at once and its downward steps
last, and never climbs only to come down again. Here the park spot is 3 up, 2 east and 2 south of the robot: the trip
starts with the three climbs and still takes 7 steps (before: across first, then up)."""
import rigs
import world as W

NAME = "routes climb first and descend last, never adding steps"


def run():
    r = rigs.base_rig(farms=1, robots=1, tier=2, seeds=0, start_main=False)
    rig, m = r.rig, r.main
    cfg = (m.hdd.get_text("/ifarm/config.lua") or "").replace("base = { x = 0, y = 64, z = 3 },",
                                                               "base = { x = 2, y = 67, z = 5 },")
    m.hdd.put("/ifarm/config.lua", cfg)
    m.start()
    rb = r.robots[0]
    if rb.state == "off": rb.start()
    body = rb.body
    body.slots[0] = W.make_tool("softMallet")      # it carries its tools already: no trip to the supply chest first
    body.slots[1] = W.make_tool("screwdriver")
    start = tuple(body.pos)
    rig.run_until(lambda: tuple(body.pos) == (2, 67, 5), timeout=300, what="the park trip\n" + rig.screen_text(m)[:600])
    rig.assert_no_crash()
    moves = [tuple(p) for p in body.moves]
    assert len(moves) == 7, "the trip took %d steps, not 7: %s" % (len(moves), moves)
    ups = moves[:3]
    assert [p[1] for p in ups] == [65, 66, 67] and all(p[0] == start[0] and p[2] == start[2] for p in ups), \
        "it did not climb first: %s" % moves
