"""Minimum hardware: run the full-size base (and a normal one) at each memory size and report what it needs.

    python sim/hardware.py                    all runs, 3 virtual hours each, results in sim/hardware_report.md
    python sim/hardware.py --hours 1 --jobs 8 quicker
    python sim/hardware.py --only full        only the rig "full" (or "base"); --robots-only for the robot table

Memory model (OpenComputers 1.12.71 GTNH; read from the OC jar): the Lua state may use kernel + ceil(stickBytes *
1.8) real bytes, where "kernel" is what machine.lua occupies after it boots (here: our bootstrap, measured). So the
program gets the full stickBytes * 1.8. computer.totalMemory() = stickBytes, computer.freeMemory() = real free / 1.8.
Run with plain `python` (lupa lives in the user site-packages).
"""
import argparse
import concurrent.futures as cf
import multiprocessing
import os
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

KB = 1024
STICKS = [("1xT1", 192), ("1xT1.5", 256), ("2xT1 / 1xT2", 384), ("1xT2.5", 512), ("2xT2 / 1xT3", 768),
          ("2xT2.5 / 1xT3.5", 1024), ("2xT3", 1536), ("2xT3.5", 2048)]
ROBOT_STICKS = [("1xT1", 192), ("1xT1.5", 256), ("1xT2", 384), ("1xT2.5", 512)]
SCAN = {"full": range(800, 1025, 32), "base": range(416, 768, 32)}      # finer main sizes (apparent KB), --scan
ROBOT_SCAN = range(64, 192, 16)
LABELS = {s_: l for l, s_ in STICKS + ROBOT_STICKS}
PAGE_MARK = {1: "-- Farms", 2: "Resource", 3: "Seeds have/target", 4: "-- Queue", 5: "-- Log", 6: ("Performance", "Robots (Left/Right"),
             7: "config.lua"}
SCREENS = [("T1 50x16", (50, 16)), ("T2 80x25", (80, 25)), ("T3 160x50", (160, 50))]

PROFILE_TAIL = """
if not __timed then
  local excl = setmetatable({}, { __mode = "k" })
  local oy = rt.yield
  rt.yield = function(...)
    local co = coroutine.running()
    local a = __cpu()
    local r = table.pack(oy(...))
    excl[co] = (excl[co] or 0) + (__cpu() - a)
    return table.unpack(r, 1, r.n)
  end
  function __timed(tag, t, k)
    local f = t[k]
    t[k] = function(...)
      local co = coroutine.running()
      local t0, e0 = __cpu(), excl[co] or 0
      local r = table.pack(f(...))
      __prof(tag, __cpu() - t0 - ((excl[co] or 0) - e0))
      return table.unpack(r, 1, r.n)
    end
  end
end
__timed("%(tag)s", %(var)s, "%(fn)s")
"""


def instrument(main):
    """Wrap stock.poll, planner.pass and nav.route with a timer (Lua CPU of that task alone: the time other tasks
    run while it has yielded is taken out). Works on the in-memory copy of the files only."""
    for mod, var, fn, tag in (("stock", "stock", "poll", "stock poll"), ("planner", "M", "pass", "planner pass"),
                              ("nav", "nav", "route", "route")):
        path = "/ifarm/src/mod/%s.lua" % mod
        text = main.hdd.get_text(path)
        i = text.rstrip().rfind("\nreturn ")
        assert i >= 0, path
        main.hdd.put(path, text[:i] + "\n" + PROFILE_TAIL % {"tag": tag, "var": var, "fn": fn} + text[i:])


def _fs_bytes(fs, prefix):
    prefix = prefix.lstrip("/")
    return sum(len(v) for p, v in fs.files.items() if p.startswith(prefix))


def _file(fs, path):
    v = fs.files.get(path.lstrip("/"))
    return len(v) if v is not None else 0


def _find(fs, suffix):
    for p, v in fs.files.items():
        if p.endswith(suffix): return len(v)
    return 0


def build(spec):
    import harness
    import rigs
    harness.DEFAULTS["trace"] = False
    harness.DEFAULTS["trace_calls"] = False
    kb = spec.get("main_kb")
    ram = kb * KB if kb else None
    rkb = spec.get("robot_kb")
    rram = rkb * KB if rkb else None
    prof = spec.get("profile", False)
    if spec["rig"] == "full":
        scr = spec.get("screen") or (160, 50)
        r = rigs.big_rig(main_ram=ram, robot_ram=rram, screen=scr, profile=prof, start_main=False, problem_mean_s=0)
    else:
        rig = harness.Rig(seed=3)
        rig.world.robot_collide = False
        crops = [("cropsnh:carrot", "Carrot", "minecraft:carrot:0", "Carrot"),
                 ("cropsnh:potato", "Potato", "minecraft:potato:0", "Potato"),
                 ("cropsnh:allium", "Allium", "minecraft:red_flower:2", "Allium"),
                 ("cropsnh:azureBluet", "Azure Bluet", "minecraft:red_flower:3", "Azure Bluet")]
        res = ",".join('["%s"] = { min = 100, stop = 400, priority = 50 }' % c[3] for c in crops)
        r = rigs.base_rig(farms=3, robots=2, tier=2, crops=crops, resources=res, rig=rig, start_main=False)
        r.main.ram, r.main.profile = ram, prof
        for m in r.robots: m.ram, m.profile = rram, prof
        scr = spec.get("screen")
        if scr:
            for o in (r.main.screen, r.main.gpu): o.max_w, o.max_h = scr
            r.main.screen.resize(*scr)
    if prof: instrument(r.main)
    return r


def drive(r, hours, on_chunk=None):
    """Run `hours` of virtual time: stock churn (already scheduled by big_rig), scripted maintenance problems every
    10 minutes except in the last 30 minutes, a pressed page now and then. Stops early when a machine crashed."""
    rig, w = r.rig, r.rig.world
    sim = rig.sim
    total = hours * 3600
    rng = sim.rng
    t = 600
    while t < total - 1800:
        def prob(ff=None):
            for f in rng.sample(r.farms, min(2, len(r.farms))): f.add_problem()
        sim.after_s(t, prob)
        t += 600
    r.main.start()
    for m in r.robots: m.start()
    done = 0
    step = 300
    while done < total and not sim.errors:
        rig.run(step)
        done += step
        if on_chunk: on_chunk(done)
    return done


def ui_check(r):
    """Press every page; returns {page: bool} (the page's marker text is on the screen)."""
    rig, m = r.rig, r.main
    out = {}
    for n in range(1, 8):
        rig.press(m, ord(str(n)), n + 1)
        rig.run(3)
        marks = PAGE_MARK[n]
        out[n] = any(rig.screen_has(m, x) for x in ((marks,) if isinstance(marks, str) else marks))
    rig.press(m, ord("1"), 2)
    rig.run(3)
    return out


def run_case(spec):
    t0 = time.time()
    r = build(spec)
    m = r.main
    hours = spec.get("hours", 3)
    seen_farm = set()

    def chunk(_):
        for f in r.farms:
            if f.cycles_done > 0: seen_farm.add(f.name)
    done = drive(r, hours, chunk)
    chunk(0)
    rig = r.rig
    res = {"spec": spec, "wall_s": 0, "virtual_s": done}
    errs = list(rig.sim.errors)
    crashed = [e for e in errs]
    log = (m.hdd.get_text("/ifarm/log.txt") or "") + (m.hdd.get_text("/ifarm/log.old.txt") or "") if m.hdd else ""
    oom_lines = [l for l in log.splitlines() if "not enough memory" in l.lower() or "out of memory" in l.lower()]
    err_lines = [l for l in log.splitlines() if " ERROR " in l]
    reasons = []
    if crashed: reasons.append("crash: %s" % crashed[0][1].replace("\n", " ")[:90])
    if oom_lines: reasons.append("%d 'not enough memory' log lines" % len(oom_lines))
    ui = {}
    if not crashed:
        ui = ui_check(r)
        if not ui.get(1): reasons.append("overview page not drawn")
    if spec["rig"] == "full" and len(seen_farm) < 8 and not crashed:
        reasons.append("only %d of %d farms ran" % (len(seen_farm), len(r.farms)))
    for rb in r.robots:
        if rb.state in ("crashed",): pass
    hatch_clicks = sum(len(h.clicks) for h in r.hatches) if hasattr(r, "hatches") else len(r.hatch.clicks)
    hours_ = max(done, 1) / 3600.0
    if not crashed and hatch_clicks == 0: reasons.append("no maintenance click happened")
    left = sum(len(f.problems) for f in r.farms)
    limit = m.limit_real
    comps = {}
    for c in m.components.values(): comps[c.type] = comps.get(c.type, 0) + 1
    minutes = max(done, 1) / 60.0
    polls = m.calls.get("logisticspipe.getPipe", 0)
    avail = m.objcalls.get("getAvailableItems", 0)
    res.update(
        ok=not reasons, reasons=reasons, open_problems=left, errors=len(err_lines), oom=len(oom_lines),
        peak_used=m.peak_used, peak_live=m.peak_live, limit=limit, ui=ui,
        farms_ran=len(seen_farm), hatch_clicks=hatch_clicks, crashed=bool(crashed),
        components=sum(comps.values()), comp_types=comps,
        calls_total=m.calls_total, calls_min=m.calls_total / minutes, component_calls=sum(m.calls.values()),
        gpu_calls=sum(v for k, v in m.calls.items() if k.startswith("gpu.")), objcalls=sum(m.objcalls.values()),
        avail=avail, indirect=m.indirect_calls, indirect_ticks=m.indirect_ticks,
        calls_per_poll=(sum(m.objcalls.values()) / avail) if avail else 0,
        top_calls=m.calls.most_common(5),
        lua_time=m.lua_time, lua_per_min=m.lua_time / minutes,
        prof={k: (v[0], v[1] / v[0] * 1000 if v[0] else 0, v[2] * 1000) for k, v in m.prof.items()},
        hdd=dict(src=_fs_bytes(m.hdd, "/ifarm/src") + _fs_bytes(m.hdd, "/ifarm/data") if m.hdd else 0,
                 total=m.hdd.used() if m.hdd else 0, state=_file(m.hdd, "/ifarm/state.lua"),
                 log=_file(m.hdd, "/ifarm/log.txt") + _file(m.hdd, "/ifarm/log.old.txt"),
                 perf=_find(m.hdd, "perf.log") + _find(m.hdd, "perf.old.log")) if m.hdd else {},
        robots=[dict(name=rb.name, state=rb.state, peak=rb.peak_used, live=rb.peak_live, limit=rb.limit_real,
                     calls_min=rb.calls_total / minutes, lua_per_min=rb.lua_time / minutes,
                     moves=len(rb.body.moves)) for rb in r.robots],
        robot_up=sum(1 for rb in r.robots if rb.state not in ("crashed", "off", "halted")),
    )
    res["wall_s"] = time.time() - t0
    return res


def run_ui(spec):
    """The UI at one screen size: every page drawn, widths fit."""
    r = build(spec)
    r.rig.sim.errors.clear()
    drive(r, 0.2)
    ui = ui_check(r)
    lines = r.main.screen.lines()
    return {"spec": spec, "ui": ui, "crashed": bool(r.rig.sim.errors), "wide": max((len(l) for l in lines), default=0),
            "free": r.main.free_memory()}


# ---------------------------------------------------------------- report

def kb(n): return "%d" % round(n / KB) if n is not None else "-"


def table(rows, head):
    out = ["| " + " | ".join(head) + " |", "|" + "|".join("---" for _ in head) + "|"]
    for r_ in rows: out.append("| " + " | ".join(str(x) for x in r_) + " |")
    return "\n".join(out)


def minimum(results):
    """Smallest size from which every larger tested size passes (apparent KB), or None."""
    best = None
    for size in sorted(results, reverse=True):
        if not results[size]["ok"]: break
        best = size
    return best


def mem_rows(results):
    rows = []
    for size in sorted(results):
        label = LABELS.get(size, "scan")
        x = results[size]
        lim = size * 1.8
        peak = x["peak_used"] / KB
        free = max(0, lim - x["peak_live"] / KB)
        rows.append([label, size, "%.0f" % lim, "PASS" if x["ok"] else "FAIL", "%.0f" % peak, "%.0f" % (x["peak_live"] / KB),
                     "%.0f" % free, "%.0f" % (free / 1.8),
                     "; ".join(x["reasons"]) or "-"])
    return rows


MEMHEAD = ["sticks", "apparent KB", "real limit KB", "result", "peak used KB (real, incl. garbage)",
           "peak live KB (real, after full GC)", "free at live peak KB (real)", "free at live peak KB (apparent)", "why it failed"]


def main(argv):
    ap = argparse.ArgumentParser()
    ap.add_argument("--hours", type=float, default=3)
    ap.add_argument("--jobs", type=int, default=min(12, os.cpu_count() or 4))
    ap.add_argument("--only", choices=["full", "base"])
    ap.add_argument("--robots-only", action="store_true")
    ap.add_argument("--scan", action="store_true", help="also try finer sizes around the pass/fail edge")
    ap.add_argument("--out", default=os.path.join(HERE, "hardware_report.md"))
    a = ap.parse_args(argv)
    tasks = []
    H = a.hours
    for rg in ("full", "base"):
        if a.only and a.only != rg: continue
        if not a.robots_only:
            tasks.append(("unl", rg, dict(rig=rg, hours=H, profile=True)))
            for size in sorted({s_ for _, s_ in STICKS} | (set(SCAN[rg]) if a.scan else set())):
                tasks.append(("main", rg, dict(rig=rg, hours=H, main_kb=size)))
        for size in sorted({s_ for _, s_ in ROBOT_STICKS} | (set(ROBOT_SCAN) if a.scan else set())):
            tasks.append(("robot", rg, dict(rig=rg, hours=H, robot_kb=size)))
        tasks.append(("unlr", rg, dict(rig=rg, hours=H, robot_kb=None, profile=True)))
    uitasks = [] if a.robots_only else [("ui", "full", dict(rig="full", screen=s)) for _, s in SCREENS]
    t0 = time.time()
    results = {}
    ctx = multiprocessing.get_context("spawn")
    with cf.ProcessPoolExecutor(max_workers=a.jobs, mp_context=ctx) as ex:
        futs = {}
        for kind, rg, spec in tasks: futs[ex.submit(run_case, spec)] = (kind, rg, spec)
        for kind, rg, spec in uitasks: futs[ex.submit(run_ui, spec)] = (kind, rg, spec)
        for f in cf.as_completed(futs):
            kind, rg, spec = futs[f]
            try:
                res = f.result()
            except Exception as e:      # a harness bug, not a hardware result
                import traceback
                traceback.print_exc()
                res = {"spec": spec, "ok": False, "reasons": ["harness error: %r" % (e,)], "peak_used": 0,
                       "peak_live": 0, "ui": {}, "robots": []}
            key = (kind, rg, spec.get("main_kb") or spec.get("robot_kb") or str(spec.get("screen")))
            results[key] = res
            print("done %-6s %-5s %-12s %s" % (kind, rg, key[2], "ok" if res.get("ok", True) else "FAIL " + "; ".join(res.get("reasons", []))[:80]),
                  flush=True)
    report(a, results, time.time() - t0)


def report(a, results, wall):
    L = []
    P = L.append
    P("# Minimum hardware (generated by sim/hardware.py; do not edit)\n")
    P("Run: %.1f virtual hours per case, %.0f s wall. All figures come from the simulator running the real code; "
      "see 'How sure' at the end.\n" % (a.hours, wall))
    P("Memory model: the Lua state gets kernel + ceil(stickBytes x 1.8) real bytes (OC jar: NativeLuaArchitecture); "
      "the kernel (machine.lua) is not charged to the sticks, so the program has the full stickBytes x 1.8. The "
      "game shows apparent figures: total = stickBytes, free = real free / 1.8.\n")
    for rg, title in (("full", "Full-size base (10 farms in 5 shared-hatch pairs, 3 robots, 400 stored items, 60 resources, "
                               "29 components, 160x50 screen)"),
                      ("base", "Normal base (3 farms on one hatch, 2 robots, 4 crops, 1 transposer-less pipe set)")):
        mm = {k[2]: v for k, v in results.items() if k[0] == "main" and k[1] == rg}
        unl = results.get(("unl", rg, None)) or next((v for k, v in results.items() if k[0] == "unl" and k[1] == rg), None)
        if not mm and not unl: continue
        P("## Main computer: %s\n" % title)
        if mm:
            P(table(mem_rows(mm), MEMHEAD) + "\n")
            mn = minimum(mm)
            P("**Smallest memory that passes (every larger tested size passes too): %s apparent KB (%s).**\n" % (
                mn, LABELS.get(mn, "between stick sizes") if mn else "none"))
        if unl:
            P("Unlimited-memory run (profiled): peak used %.0f KB real (garbage included), live peak %.0f KB real = "
              "%.0f KB apparent.\n" % (unl["peak_used"] / KB, unl["peak_live"] / KB, unl["peak_live"] / KB / 1.8))
            P("Components on the main computer: %d (%s). CPU tier needed: %s.\n" % (
                unl["components"], ", ".join("%s %d" % kv for kv in sorted(unl["comp_types"].items())),
                cpu_tier(unl["components"])))
            h = unl["hdd"]
            P("Disk: installed code+data %.0f KB, state.lua %.1f KB, log (+old) %.1f KB, perf log %.1f KB; whole disk "
              "%.0f KB -> %s.\n" % (h["src"] / KB, h["state"] / KB, h["log"] / KB, h["perf"] / KB, h["total"] / KB,
                                    hdd_tier(h["total"])))
            P("Component calls: %.0f per virtual minute (%d total; gpu %d%%), %d stock polls (getAvailableItems), "
              "%.0f calls on the returned Logistics Pipes objects per poll, %d indirect (tick-costing) calls = %d ticks.\n"
              % (unl["calls_min"], unl["calls_total"], 100 * unl["gpu_calls"] // max(1, unl["calls_total"]), unl["avail"],
                 unl["calls_per_poll"], unl["indirect"], unl["indirect_ticks"]))
            P("Top component calls: " + ", ".join("%s %d" % kv for kv in unl["top_calls"]) + "\n")
            P("Lua CPU on this PC (relative only): %.2f s per virtual minute (%.1f%% of one thread at 20 ticks/s of game "
              "time is NOT implied)." % (unl["lua_per_min"], 100 * unl["lua_per_min"] / 60))
            P("")
            if unl["prof"]:
                P(table([[k, v[0], "%.1f" % v[1], "%.1f" % v[2]] for k, v in sorted(unl["prof"].items())],
                        ["task", "runs", "mean ms (Lua CPU, this PC)", "max ms"]) + "\n")
        rm = {k[2]: v for k, v in results.items() if k[0] == "robot" and k[1] == rg}
        ur = next((v for k, v in results.items() if k[0] == "unlr" and k[1] == rg), None)
        if ur:
            P("Robots with unlimited memory: peak used %.0f KB real (garbage included), live peak %.0f KB real = %.0f KB "
              "apparent; component calls %.0f per minute, Lua CPU %.4f s per minute.\n" % (
                  max(q["peak"] for q in ur["robots"]) / KB, max(q["live"] for q in ur["robots"]) / KB,
                  max(q["live"] for q in ur["robots"]) / KB / 1.8, max(q["calls_min"] for q in ur["robots"]),
                  max(q["lua_per_min"] for q in ur["robots"])))
        if rm:
            P("### Robots, %s\n" % rg)
            rows = []
            for size in sorted(rm):
                x = rm[size]
                lim = size * 1.8
                rb = x["robots"][0] if x["robots"] else {}
                rows.append([LABELS.get(size, "scan"), size, "%.0f" % lim, "PASS" if x["ok"] else "FAIL",
                             "%.0f" % (max([q["peak"] for q in x["robots"]] or [0]) / KB),
                             "%.0f" % (max([q["live"] for q in x["robots"]] or [0]) / KB),
                             "%.0f" % (rb.get("calls_min", 0)), "; ".join(x["reasons"]) or "-"])
            P(table(rows, ["sticks", "apparent KB", "real limit KB", "result", "peak used KB (real)",
                           "peak live KB (real)", "component calls/min (robot 1)", "why it failed"]) + "\n")
            mn = minimum(rm)
            P("**Smallest robot memory that passes: %s apparent KB (%s).**\n" % (
                mn, LABELS.get(mn, "between stick sizes") if mn else "none"))
    uis = [(k, v) for k, v in results.items() if k[0] == "ui"]
    if uis:
        P("## Screen sizes (full rig, every page pressed)\n")
        rows = []
        for name, scr in SCREENS:
            v = results.get(("ui", "full", str(scr)))
            if not v: continue
            rows.append([name, "%dx%d" % scr, "yes" if not v["crashed"] else "CRASH",
                         " ".join("%d:%s" % (p, "ok" if ok else "NO") for p, ok in sorted(v["ui"].items()))])
        P(table(rows, ["screen", "size", "no crash", "pages drawn (marker text found)"]) + "\n")
    P("## How sure\n")
    P("- Memory rule (kernel + 1.8 x sticks, kernel not charged to the sticks) was read from the OC jar by the main "
      "session. A few KB for the kernel's own later growth (wrapped userdata, signal queue) is not modelled.")
    P("- The limit is checked every 1000 Lua instructions, so one huge single allocation can overshoot a little. "
      "Pass/fail at an edge size is within one scan step (32 KB apparent) and depends on GC timing: keep 15-20% margin.")
    P("- Program memory is real Lua 5.3 bytes (lupa, 64-bit), the unit OC's 64-bit state uses. Logistics Pipes values "
      "are small proxy tables here, not OC's exact userdata cost.")
    P("- Component counts and calls come from the simulated rig; GPU calls follow the 1 s UI refresh. Whether calls "
      "on Logistics Pipes objects (getValue1, getIdName ...) cost a game tick each in OC is unknown: if they do, a "
      "400-item poll takes minutes.")
    P("- Lua CPU times are this PC's and only useful relative to each other. Robots pass through each other in the "
      "full rig (with collisions the three robots deadlock on the shared spots).")
    P("- Disk sizes are file bytes, not blocks; tier sizes are T1 1024 KB, T2 2048, T3 4096.\n")
    open(a.out, "w", newline="\n", encoding="utf-8").write("\n".join(L) + "\n")
    print("\n".join(L))


def cpu_tier(n):
    for t, cap in ((1, 8), (2, 12), (3, 16)):
        if n <= cap: return "T%d CPU (%d components)" % (t, cap)
    extra = n - 16
    return "more than a T3 CPU's 16: needs component buses (+16 each with T3 in a server rack), at least %d extra slots" % extra


def hdd_tier(n):
    for t, cap in ((1, 1024), (2, 2048), (3, 4096)):
        if n <= cap * KB: return "fits a T%d hard disk (%d KB)" % (t, cap)
    return "too big for a T3 disk"


if __name__ == "__main__":
    multiprocessing.freeze_support()
    main(sys.argv[1:])
