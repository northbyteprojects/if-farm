"""Editing a value on page 2 starts with an empty field; a min above the stop raises the stop (a stop below the
min lowers the min) instead of being refused (the old value is kept if you leave it with an arrow key or
press Enter without typing), and P pauses the planner: while the header shows PAUSED nothing is loaded even though a
product just went below its min; P again and the farm is loaded."""
import rigs

NAME = "page 2 edits start empty; P pauses and resumes planning"


def key(m, code, char=0):
    kb = m.keyboard.address
    m.push_signal("key_down", kb, char, code, "tester")
    m.push_signal("key_up", kb, char, code, "tester")


def typ(m, text):
    for ch in text: key(m, 0, ord(ch))


def run():
    r = rigs.base_rig(farms=1, robots=0, tier=2, seeds=120,
                      resources='["Carrot"] = { min = 0, stop = 0, priority = 50 },')
    rig, m, w = r.rig, r.main, r.rig.world
    pipe = list(w.pipes.values())[0]
    rig.wait_text(m, "Overview", timeout=60)
    key(m, 0, ord("p"))                                   # pause first
    rig.run(2)
    assert "PAUSED" in rig.screen_text(m).splitlines()[0], rig.screen_text(m).splitlines()[0]
    key(m, 0, ord("2"))
    rig.run(3)
    cfg0 = m.hdd.get_text("/ifarm/config.lua")
    key(m, 28, 13)                                        # edit min: the field starts empty
    rig.run(1)
    row = [l for l in m.screen.lines() if l.startswith("Carrot")][0]
    assert "_" in row and " 0_" not in row, "the field did not start empty: " + row
    key(m, 28, 13)                                        # Enter on an empty field: unchanged
    rig.run(1)
    key(m, 28, 13); typ(m, "55"); key(m, 208)             # typed, then an arrow key: unchanged
    rig.run(2)
    assert m.hdd.get_text("/ifarm/config.lua") == cfg0, "the config changed although nothing was saved"
    key(m, 28, 13); typ(m, "100"); key(m, 28, 13)         # min = 100, above the stop of 0: the stop follows
    rig.run(3)
    cfg = m.hdd.get_text("/ifarm/config.lua")
    assert "min = 100" in cfg and "stop = 100" in cfg, cfg[cfg.find("resources"):cfg.find("resources") + 200]
    key(m, 205)                                           # stop column
    key(m, 28, 13); typ(m, "40"); key(m, 28, 13)          # stop = 40, below the min: the min follows
    rig.run(3)
    cfg = m.hdd.get_text("/ifarm/config.lua")
    assert "min = 40" in cfg and "stop = 40" in cfg, cfg[cfg.find("resources"):cfg.find("resources") + 200]
    key(m, 28, 13); typ(m, "400"); key(m, 28, 13)         # stop = 400
    rig.run(3)
    key(m, 203)                                           # back to the min column
    key(m, 28, 13); typ(m, "100"); key(m, 28, 13)         # min = 100
    rig.run(3)
    cfg = m.hdd.get_text("/ifarm/config.lua")
    assert "min = 100" in cfg and "stop = 400" in cfg, cfg[cfg.find("resources"):cfg.find("resources") + 200]
    rig.run(120)                                          # paused: Carrot is below its min, but nothing loads
    assert not pipe.requests, "loaded while paused: %s" % pipe.requests[:2]
    key(m, 0, ord("p"))                                   # resume
    rig.run_until(lambda: len(pipe.requests) > 0, timeout=120, what="loading once planning is resumed")
    assert "PAUSED" not in rig.screen_text(m).splitlines()[0]
    rig.assert_no_crash()
