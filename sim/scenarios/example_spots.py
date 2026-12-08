"""The example config sets no spots (made-up coordinates would send a robot off into the distance): with it, a newly
registered robot stays where it is, and "save here" on the Setup page writes each spot into the empty spots table."""
import importlib.util
import os
import rigs

_spec = importlib.util.spec_from_file_location("ui_setup", os.path.join(os.path.dirname(__file__), "ui_setup.py"))
ui_setup = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(ui_setup)

NAME = "example config: no spots, robot stays put, save here fills the table"


def run():
    r = rigs.base_rig(farms=1, robots=1, tier=2, start_main=False)
    rig, m = r.rig, r.main
    with open(os.path.join(os.path.dirname(__file__), "..", "..", "config.example.lua"), encoding="utf-8") as fh:
        example = fh.read()
    addr = r.robots[0].modem.address
    assert "  robots = {}," in example
    m.hdd.put("/ifarm/config.lua", example.replace("  robots = {},", '  robots = { "%s" },' % addr, 1))
    m.start()
    rig.wait_text(m, "Overview", timeout=60)
    body = r.robots[0].body
    start = body.pos
    rig.run(120)
    rig.assert_no_crash()
    assert body.pos == start, "the robot went off to %s with no spots set" % (body.pos,)
    rig.press(m, ord("6"), 7)
    rig.run(2)
    ui_setup._goto(rig, m, "charger  ")
    rig.press(m, 13, 28)
    rig.run(3)
    cfg = m.hdd.get_text("/ifarm/config.lua")
    x, y, z = start
    want = "charger = { x = %d, y = %d, z = %d" % (x, y, z)
    assert want in cfg, (want, cfg[cfg.find("spots = {"):cfg.find("spots = {") + 900])
    rig.assert_no_crash()
