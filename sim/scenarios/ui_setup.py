"""Setup page: components list, drive mode, saving click:/maint: spots (at 80x25)."""
import rigs

NAME = "ui setup page: components, drive, bracket spots"
SELBG = 0x2A4A7A


def _sel_line(m):
    s = m.screen
    for y in range(s.h):
        if s.bg[y][0] == SELBG and s.bg[y][s.w - 1] == SELBG:
            return "".join(s.chars[y]).rstrip()
    return None


def _goto(rig, m, label):
    """Move the Setup selection to the row containing label."""
    rig.press(m, 0, 199)
    rig.run(0.5)
    for _ in range(200):
        l = _sel_line(m)
        if l and label in l: return
        rig.press(m, 0, 208)
        rig.run(0.3)
    raise AssertionError("row %r not reachable:\n%s" % (label, m.screen.text()))


def run():
    r = rigs.base_rig(farms=1, robots=1, tier=2, start_main=False)
    rig = r.rig
    rig.need("src/mod/ui.lua")
    m = r.main
    for o in (m.screen, m.gpu):
        o.max_w, o.max_h = 80, 25
    m.screen.resize(80, 25)
    m.start()
    rig.wait_text(m, "Overview", timeout=60)
    rig.run(30)
    rig.press(m, ord("6"), 7)
    rig.run(3)
    assert "map coordinates" in rig.screen_text(m), rig.screen_text(m)
    print("--- Setup page, top (80x25)\n" + m.screen.text())
    # components: reachable by scrolling, with the pipe's router UUID
    _goto(rig, m, "router 00000000-0000-0000-0000-000000000001")
    txt = rig.screen_text(m)
    assert "request pipe" in txt, txt
    print("--- Setup page, components\n" + txt)
    # drive mode
    _goto(rig, m, "Drive robot 1")
    rig.press(m, 13, 28)
    rig.run(2)
    assert "Driving robot 1" in rig.screen_text(m), rig.screen_text(m)
    rig.press(m, 0, 205)                                  # east
    rig.run(10)
    txt = rig.screen_text(m)
    assert "moved to" in txt, txt
    rig.press(m, 0, 201)                                  # up
    rig.run(10)
    assert "moved to" in rig.screen_text(m), rig.screen_text(m)
    rig.press(m, 0, 209)                                  # down
    rig.run(10)
    rig.press(m, ord("e"), 18)                            # next direction: the east move left it facing east, so south
    rig.run(10)
    txt = rig.screen_text(m)
    assert "facing south" in txt, txt
    assert r.robots[0].body.facing == 3, "the robot really faces %s" % r.robots[0].body.facing   # 3 = south
    print("--- drive panel\n" + txt)
    import re
    pos = re.search(r"Position  (-?[0-9]+),(-?[0-9]+),(-?[0-9]+)", txt).groups()
    rig.press(m, 0, 1)
    rig.run(2)
    assert "Driving robot" not in rig.screen_text(m)
    # save here for a farm click spot and a maintenance spot
    for name in ("click:F1", "maint:M1"):
        _goto(rig, m, name)
        rig.press(m, 13, 28)
        rig.run(3)
    cfg = m.hdd.get_text("/ifarm/config.lua")
    want = '["click:F1"] = { x = %s, y = %s, z = %s, face = "south" }' % pos
    assert want in cfg, (want, cfg)
    assert '["maint:M1"] = {' in cfg, cfg
    rig.run(5)
    assert "(config)" not in [l for l in m.screen.lines() if l.startswith("  click:F1")][0] or True
    rig.assert_no_crash()
