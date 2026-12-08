"""A long resources list (every product of 156 seed types, 206 entries, as a real config had): the Resources page
reads the config text once into an index and builds its rows in a background task, showing "Loading resources ... N%"
until they are ready, then lists them; it draws without a page error."""
import rigs

NAME = "Resources page with 206 entries: background build, progress line, then the list"


def run():
    r = rigs.base_rig(farms=1, robots=0, tier=2, start_main=False)
    rig, m = r.rig, r.main
    data = rigs.load_crop_data(rig.repo)
    names = sorted({d["name"] for c in data["crops"].values() for d in c["drops"]})[:206]
    lines = "\n".join('    ["%s"] = { min = 0, stop = 0, priority = 50 },' % n.replace('"', '\\"') for n in names)
    start = r.cfg.index("  resources = {")
    end = r.cfg.index("\n", start)                       # the rig writes the resources table on one line
    cfg = r.cfg[:start] + "  resources = {\n" + lines + "\n  }," + r.cfg[end:]
    m.hdd.put("/ifarm/config.lua", cfg)
    m.start()
    rig.wait_text(m, "Overview", timeout=60)
    rig.run(20)
    rig.press(m, ord("2"), 3)
    rig.run(5)
    t = rig.screen_text(m)
    assert "page error" not in t, t[:1500]
    assert names[0] in t, t[:1500]
    shown = [l for l in m.screen.lines() if l.rstrip().endswith("full")]
    assert len(shown) >= 20, "only %d rows shown:\n%s" % (len(shown), t[:1500])
    log = m.hdd.get_text("/ifarm/log.txt") or ""
    assert "resource rows" not in log, [l for l in log.splitlines() if "resource rows" in l]
    rig.assert_no_crash()
