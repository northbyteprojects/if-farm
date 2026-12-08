"""Forget the learned map from the Setup page (page 6): the row shows how many walls are known; one warning, then
the walls and flown cells are wiped (saved in state.lua) and the log says how many went."""
import importlib.util
import os
import rigs

_spec = importlib.util.spec_from_file_location("ui_setup", os.path.join(os.path.dirname(__file__), "ui_setup.py"))
ui_setup = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(ui_setup)

NAME = "forget the learned map: one confirmation, walls wiped and saved"


def run():
    r = rigs.base_rig(farms=1, robots=0, tier=2, start_main=False)
    rig, m = r.rig, r.main
    m.hdd.put("/ifarm/state.lua", '{nav={blocked={["5,64,5"]=true,["6,64,5"]=true,["7,64,5"]=true},'
              'flown={["1,64,1"]=true},nflown=1,},}')
    m.start()
    rig.wait_text(m, "Overview", timeout=60)
    rig.press(m, ord("6"), 7)
    rig.run(2)
    assert "3 walls, 1 cells flown" in rig.screen_text(m), rig.screen_text(m)
    ui_setup._goto(rig, m, "Forget the learned map")
    rig.press(m, 13, 28)
    rig.run(1)
    assert "Enter 1 of 2" in rig.screen_text(m), rig.screen_text(m)
    rig.press(m, 13, 28)
    rig.run(4)
    t = rig.screen_text(m)
    assert "map forgotten (3 walls)" in t, t
    assert "0 walls, 0 cells flown" in t, t
    state = m.hdd.get_text("/ifarm/state.lua") or ""
    assert "5,64,5" not in state and "blocked={}" in state, state[:600]
    log = m.hdd.get_text("/ifarm/log.txt") or ""
    assert "learned map forgotten (3 walls, 1 flown cells)" in log, log[-800:]
    rig.assert_no_crash()
