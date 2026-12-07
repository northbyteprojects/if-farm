"""A Logistics Pipes network with no power refuses every request ("NO_POWER"): that is one alert and the farm keeps
waiting (no FAULT), and loading goes on by itself once the network has power. Then a real fault (the request pipe's
farm side has nothing to deliver into) is cleared from the Overview page: Enter on the farm, then the controller's mode."""
import rigs

NAME = "LP without power: alert, no fault; clearing a FAULT on page 1"


def f1_state(rig, m):
    for l in rig.screen_text(m).splitlines():
        if l.startswith("F1 "): return l.split()[-4] if len(l.split()) >= 4 else l
    return ""


def page(rig, m, key):
    rig.press(m, ord(key), 0)
    rig.run(1)


def run():
    r = rigs.base_rig(farms=1, robots=0, tier=2, start_main=False)
    rig, m, w = r.rig, r.main, r.rig.world
    w.lp_powered = False
    m.start()
    rig.wait_text(m, "Overview", timeout=60)
    rig.run(90)
    rig.assert_no_crash()
    log = m.hdd.get_text("/ifarm/log.txt") or ""
    assert "Logistics Pipes network has no power" in log, log[-2000:]
    assert "LOADING" in rig.screen_text(m) and "FAULT" not in f1_state(rig, m), rig.screen_text(m)
    pipe = list(w.pipes.values())[0]
    assert not pipe.requests, pipe.requests
    w.lp_powered = True                                   # the power junction is connected
    rig.run_until(lambda: len(pipe.requests) > 0, timeout=120, what="a request once the network has power")
    rig.run(30)
    alerts = m.hdd.get_text("/ifarm/state.lua") or ""
    assert "lp:power" not in alerts, "the no-power alert was not cleared"

    # a farm in FAULT, cleared from page 1
    r2 = rigs.base_rig(farms=1, robots=0, tier=2, start_main=False)
    rig2, m2, w2 = r2.rig, r2.main, r2.rig.world
    pipe2 = list(w2.pipes.values())[0]
    inv = pipe2.inventory
    pipe2.inventory = None                                # requests are refused with NO_DESTINATION
    m2.start()
    rig2.wait_text(m2, "Overview", timeout=60)
    rig2.run_until(lambda: any(l.startswith("F1 ") and "FAULT" in l for l in rig2.screen_text(m2).splitlines()),
                   timeout=300, what="F1 in FAULT")
    pipe2.inventory = inv
    page(rig2, m2, "1")
    rig2.press(m2, 13, 28)                                # Enter on F1 (the first farm is picked)
    rig2.run(1)
    assert "which mode is the controller in now" in rig2.screen_text(m2), rig2.screen_text(m2)
    rig2.press(m2, ord("i"), 23)                          # it is in input mode
    rig2.run(2)
    txt = rig2.screen_text(m2)
    assert "fault cleared" in txt, txt
    rig2.run_until(lambda: len(pipe2.requests) > 0, timeout=120, what="F1 loading again after the fault was cleared")
    rig2.assert_no_crash()
