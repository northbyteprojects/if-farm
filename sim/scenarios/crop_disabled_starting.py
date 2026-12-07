"""A farm that is loaded and waits for its manual Input -> Farm click (STARTING) is unloaded when its crop is disabled:
the waiting click goes away and the screen asks for the two clicks to Output instead, saying which step each is (before, the planner skipped
STARTING farms and nothing happened)."""
import rigs

NAME = "disabling the crop of a farm waiting for its start click unloads it"


def top(m):
    lines = [l for l in m.screen.lines() if l.strip()]
    return lines[0] if lines else ""


def run():
    r = rigs.base_rig(farms=1, robots=0, tier=2, seeds=120)
    rig, m = r.rig, r.main
    rig.run_until(lambda: "F1: switch the farm from input to farm" in top(m), timeout=400, what="the start click prompt")
    m.stop("config edit")
    m.hdd.put("/ifarm/config.lua", r.cfg.replace("  ui = {", '  crops = { ["Carrot"] = { disabled = true } },\n  ui = {'))
    m.start()
    rig.run_until(lambda: "on the way to output mode" in top(m), timeout=120,
                  what="the unload prompt after disabling Carrot")
    rig.assert_no_crash()
    assert "step 1 of 2" in top(m), top(m)
    rows = [l for l in m.screen.lines() if l.startswith("F1 ")]
    assert rows and "UNLOADING" in rows[0], "\n".join(m.screen.lines())
