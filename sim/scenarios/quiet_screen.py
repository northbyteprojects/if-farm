"""An idle controller (no storage stock to act on, nothing to do) keeps the disk quiet and the screen steady:
state.lua is written only when it changes, frames go through video memory in one bitblt each, and the perf log
still gets its data lines (OpenComputers gives programs no collectgarbage). Then the same with a GPU that has no
video memory: frames draw straight to the screen and the pages still show."""
import rigs

NAME = "idle: quiet disk, frames through video memory, no-VRAM fallback"


def boot(vram):
    r = rigs.base_rig(farms=1, robots=0, tier=2, start_main=False,
                      resources='["Carrot"] = { min = "5%", stop = "50%", priority = 50 },')
    m = r.main
    m.gpu.vram = vram
    if not vram:
        for n in ("m_allocateBuffer", "m_freeBuffer", "m_setActiveBuffer", "m_getActiveBuffer", "m_bitblt",
                  "m_totalMemory", "m_freeMemory", "m_buffers"):
            setattr(m.gpu, n, None)
    writes, reads = [], []
    orig = m.hdd.m_open

    def counting(*a):
        p = a[0].decode() if isinstance(a[0], bytes) else str(a[0])
        mode = (a[1].decode() if isinstance(a[1], bytes) else str(a[1])) if len(a) > 1 and a[1] is not None else "r"
        if "state.lua" in p and mode[:1] in ("w", "a"): writes.append(r.rig.sim.clock)
        if p.endswith("/config.lua") and mode[:1] == "r": reads.append(r.rig.sim.clock)
        return orig(*a)
    m.hdd.m_open = counting
    m.start()
    r.reads = reads
    return r, writes


def run():
    r, writes = boot(True)
    rig, m = r.rig, r.main
    rig.wait_text(m, "Overview", timeout=60)
    rig.run(60)                                   # settle: the first plan and alerts
    before, blts = len(writes), m.gpu.bitblts
    rig.run(600)                                  # ten idle minutes
    rig.assert_no_crash()
    n = len(writes) - before
    assert n <= 3, "state.lua written %d times in 10 idle minutes" % n
    assert m.gpu.bitblts - blts >= 300, "only %d bitblts in 10 minutes (frames not going through video memory?)" % (m.gpu.bitblts - blts)
    assert m.gpu.active == 0, "a video memory page was left active"
    assert "Overview" in rig.screen_text(m), rig.screen_text(m)     # (the top line may be a click prompt: no robots)
    log = m.hdd.get_text("/ifarm/log.txt") or ""
    assert "collectgarbage" not in log and "perf:" not in log, [l for l in log.splitlines() if "perf" in l]
    perf = m.hdd.get_text("/ifarm/perf.log") or ""
    data = [l for l in perf.splitlines() if l and l[0].isdigit()]
    assert len(data) >= 8, "perf.log has %d data lines:\n%s" % (len(data), perf)
    assert "used_low_kb" in perf.splitlines()[0]
    # the Resources page (it shows "5%=409", which needs the config text) reads config.lua once, not every frame
    rig.press(m, ord("2"), 3)
    rig.run(3)
    nr = len(r.reads)
    for _ in range(10):
        rig.press(m, 0, 208)                      # down arrow: each key redraws
        rig.run(0.5)
    rig.run(60)
    assert "Resource" in rig.screen_text(m), rig.screen_text(m)
    assert len(r.reads) - nr <= 1, "config.lua read %d times in a minute on the Resources page" % (len(r.reads) - nr)
    rig.warn("state.lua writes in 10 idle minutes: %d; bitblts %d; config.lua reads on page 2: %d" % (
        n, m.gpu.bitblts - blts, len(r.reads) - nr))

    r2, _ = boot(False)
    rig2, m2 = r2.rig, r2.main
    rig2.wait_text(m2, "Overview", timeout=60)
    rig2.press(m2, ord("6"), 7)
    rig2.run(3)
    assert "map coordinates" in rig2.screen_text(m2), rig2.screen_text(m2)
    rig2.assert_no_crash()
