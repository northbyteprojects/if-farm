"""Run the simulator's scenarios and self tests.

    python sim/run.py                 every scenario in sim/scenarios/*.py (a scenario that needs repo files that
                                      are not there yet is SKIPped, not failed)
    python sim/run.py name ...        only scenarios whose file name contains one of the names
    python sim/run.py --selftest      the fake-component self tests (sim/selftest/*.lua) instead
    python sim/run.py --trace         print every signal, boot, crash and (with --calls) component call as it happens
Exit code is non-zero if anything FAILed. Run it with plain `python` (not -I): lupa lives in the user site-packages.
"""
import importlib.util
import os
import sys
import time
import traceback

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(HERE, "selftest"))

from oc import Skip   # noqa: E402


def discover(names):
    d = os.path.join(HERE, "scenarios")
    out = []
    for f in sorted(os.listdir(d)):
        if not f.endswith(".py") or f.startswith("_"): continue
        if names and not any(n in f for n in names): continue
        out.append(os.path.join(d, f))
    return out


def run_scenarios(names, trace, calls):
    import harness
    bad = ran = skipped = 0
    for path in discover(names):
        name = os.path.splitext(os.path.basename(path))[0]
        spec = importlib.util.spec_from_file_location("scenario_" + name, path)
        mod = importlib.util.module_from_spec(spec)
        t0 = time.time()
        del harness.WARNINGS[:]
        try:
            spec.loader.exec_module(mod)
            harness.DEFAULTS["trace"] = "print" if trace else False
            harness.DEFAULTS["trace_calls"] = calls
            mod.run()
        except Skip as e:
            skipped += 1
            print("SKIP  %-22s %s" % (name, e))
            continue
        except AssertionError as e:
            bad += 1
            print("FAIL  %-22s %s" % (name, str(e).strip().replace("\n", "\n        ")))
            continue
        except Exception:
            bad += 1
            tb = traceback.format_exc().strip().splitlines()
            print("FAIL  %-22s exception\n        %s" % (name, "\n        ".join(tb[-8:])))
            continue
        ran += 1
        print("PASS  %-22s (%.1fs)" % (name, time.time() - t0))
        while harness.WARNINGS:
            note = harness.WARNINGS.pop(0)
            print("      NOTE: " + note.replace(chr(10), chr(10) + "            "))
    print("%d passed, %d failed, %d skipped" % (ran, bad, skipped))
    return bad


def main(argv):
    trace = "--trace" in argv
    calls = "--calls" in argv
    names = [a for a in argv if not a.startswith("--")]
    if "--selftest" in argv:
        import runner
        return 1 if runner.run_all(names or None, trace=trace) else 0
    return 1 if run_scenarios(names, trace, calls) else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
