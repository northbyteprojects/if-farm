"""The main computer restarts (an update, a power cut) while a loaded farm waits for its manual Input -> Farm click:
it comes back knowing the farm is loaded (no seeds sent twice) and asks for the same click again."""
import rigs

NAME = "restart while a loaded farm waits for its click"


def prompt(rig, m):
    lines = [l for l in m.screen.lines() if l.strip()]
    return lines[0] if lines else ""


def run():
    r = rigs.base_rig(farms=1, robots=0, tier=2, seeds=120)
    rig, m, w = r.rig, r.main, r.rig.world
    pipe = list(w.pipes.values())[0]
    rig.run_until(lambda: "F1: switch the farm from input to farm" in prompt(rig, m), timeout=400, what="the manual click prompt\n" + rig.screen_text(m))
    sent = list(pipe.requests)
    m.stop("restart")
    rig.run(2)
    m.start()
    rig.run_until(lambda: "F1: switch the farm from input to farm" in prompt(rig, m), timeout=120, what="the click prompt after the restart")
    rig.run(60)
    rig.assert_no_crash()
    assert pipe.requests == sent, "items sent again after the restart: %s then %s" % (sent, pipe.requests)
    rows = [l for l in m.screen.lines() if l.startswith("F1 ")]
    assert rows and ("STARTING" in rows[0] or "LOADING" in rows[0]) and "119" in rows[0], "\n".join(m.screen.lines())
    rig.warn("prompt after restart: %s" % prompt(rig, m).strip()[:90])
