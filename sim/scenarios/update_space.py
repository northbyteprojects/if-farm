"""Updates on a small disk. A failed update's leftover /ifarm/new is removed at start (it filled a 1 MB disk so even the
config could not be saved). An update fetches only the files that changed (manifest.sums), and one that would not fit
stops before writing anything, with a message, and leaves no /ifarm/new behind."""
import importlib.util
import os
import rigs

_spec = importlib.util.spec_from_file_location("ui_setup", os.path.join(os.path.dirname(__file__), "ui_setup.py"))
ui_setup = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(ui_setup)

NAME = "update: leftovers cleared, only changed files fetched, space checked"
REPO = os.path.join(os.path.dirname(__file__), "..", "..")


def repo_text(rel):
    with open(os.path.join(REPO, rel), "rb") as f:
        return f.read().replace(b"\r\n", b"\n").decode("utf-8")


def install(rig, m):
    rig.press(m, ord("6"), 7)
    rig.run(2)
    ui_setup._goto(rig, m, "Install update")
    rig.press(m, 13, 28)
    rig.run(1)
    rig.press(m, 13, 28)


def run():
    r = rigs.base_rig(farms=1, robots=0, tier=2, start_main=False)
    rig, m = r.rig, r.main
    m.hdd.put("/ifarm/config.example.lua", repo_text("config.example.lua"))
    m.hdd.put("/ifarm/new/src/mod/ui.lua", "x" * 200000)            # a failed update's leftovers
    perf = "/ifarm/src/mod/perf.lua"
    m.hdd.put(perf, m.hdd.get_text(perf) + "\n-- an older copy\n")    # one installed file differs from GitHub's
    m.hdd.capacity = m.hdd.used() - 200000 + 300 * 1024              # room for one file, not for everything
    m.start()
    rig.wait_text(m, "Overview", timeout=60)
    assert m.hdd.get_text("/ifarm/new/src/mod/ui.lua") is None, "the leftover /ifarm/new was not removed"
    n0 = len(m.internet.requests)
    install(rig, m)
    rig.run_until(lambda: m.hdd.get_text(perf) == repo_text("src/mod/perf.lua"), timeout=300,
                  what="perf.lua to be updated\n" + "\n".join(m.internet.requests[n0:]))
    rig.run(30)
    got = sorted({u.split("/main/")[1].split("?")[0] for u in m.internet.requests[n0:] if "/main/" in u})
    assert got == ["manifest.sums", "manifest.txt", "src/mod/perf.lua"], got
    rig.wait_text(m, "Overview", timeout=120)                        # it restarted after installing
    rig.assert_no_crash()

    # an update that does not fit: refused before anything is written
    crops = "/ifarm/data/crops.lua"
    m.hdd.put(crops, m.hdd.get_text(crops) + "\n-- an older copy\n")
    m.hdd.capacity = m.hdd.used() + 60 * 1024                        # crops.lua alone is ~105 KB
    install(rig, m)
    rig.run_until(lambda: "not enough disk space" in rig.screen_text(m), timeout=300, what="the disk space message")
    assert m.hdd.get_text("/ifarm/new/data/crops.lua") is None, "a refused update left files in /ifarm/new"
    assert m.hdd.get_text(crops) != repo_text("data/crops.lua"), "the file was replaced although there was no room"
    rig.assert_no_crash()
