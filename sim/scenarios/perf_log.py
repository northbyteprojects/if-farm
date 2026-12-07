"""Performance log: /ifarm/perf.log gets a header, a hardware line and one data line a minute; the Setup page shows memory."""
import rigs

NAME = "perf log: file, columns, setup page, robot memory"


def run():
    r = rigs.base_rig(farms=1, robots=1, tier=2, start_main=False)
    rig = r.rig
    rig.need("src/mod/perf.lua")
    m = r.main
    for o in (m.screen, m.gpu):
        o.max_w, o.max_h = 80, 25
    m.screen.resize(80, 25)
    m.start()
    rig.wait_text(m, "Overview", timeout=60)
    rig.run(240)
    text = m.hdd.get_text("/ifarm/perf.log")
    assert text, "no /ifarm/perf.log"
    print("--- perf.log\n" + text)
    lines = text.splitlines()
    assert lines[0].startswith("uptime_s,free_kb,min_free_kb,total_kb"), lines[0]
    cols = lines[0].split(",")
    data = [l for l in lines if l and l[0].isdigit()]
    assert len(data) >= 3, data
    for l in data:
        f = l.split(",")
        assert len(f) == len(cols), (len(f), len(cols), l)
        assert int(f[1]) > 0 and int(f[3]) >= int(f[1]) and int(f[2]) <= int(f[1]) + 1024, l
    assert any(l.startswith("# hardware:") and "screen=80x25" in l for l in lines), lines
    # the robot reports its memory
    rob = [l.split(",")[-1] for l in data][-1]
    assert rob != "-" and "=" in rob, rob
    rig.press(m, ord("6"), 7)
    rig.run(3)
    txt = rig.screen_text(m)
    assert "Memory free" in txt and "Components" in txt and "Worst task" in txt, txt
    assert "mem " in txt and "KB free" in txt, txt
    print("--- Setup page\n" + txt)
    rig.assert_no_crash()
