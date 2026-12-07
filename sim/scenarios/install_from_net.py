"""An empty hard disk and an internet card: eeprom/main.lua downloads manifest.txt and every file in it from the
GitHub raw BASE (served from this working tree by the fake internet card), then boots them."""
from harness import Rig

NAME = "first boot installs from the fake GitHub"


def run():
    rig = Rig()
    rig.need("eeprom/main.lua", "manifest.txt", "src/boot.lua")
    m = rig.add_main(preinstall=False)
    wanted = []
    for line in rig.read("manifest.txt").decode().splitlines():
        parts = line.split()
        if len(parts) >= 2 and parts[0] != "version" and not line.startswith("#"): wanted.append((parts[0], int(parts[1])))
    assert wanted, "manifest.txt lists no files"
    rig.run_until(lambda: m.hdd.has("/ifarm/src/boot.lua") or bool(rig.sim.errors), timeout=600, what="the installer to write /ifarm/src/boot.lua")
    rig.assert_no_crash()
    rig.run(60)
    rig.assert_no_crash()
    missing = [p for p, n in wanted if not p.startswith("eeprom/") and m.hdd.get("/ifarm/" + p) is None and m.hdd.get(p) is None]
    assert not missing, "files in the manifest that were not installed: %s" % missing[:5]
    need = [p for p, n in wanted if not p.startswith("eeprom/")]
    assert len(m.internet.requests) >= len(need) + 1, "only %d requests for %d files and the manifest" % (len(m.internet.requests), len(need))
    assert m.eeprom.data, "the EEPROM data does not hold the boot filesystem address"
    rig.run_until(lambda: rig.screen_has(m, "Overview") or rig.screen_has(m, "Setup"), timeout=120, what="the status screen after install")
