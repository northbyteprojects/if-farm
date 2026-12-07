"""EEPROM + src/boot.lua: a main computer with a finished install boots to the runtime and draws the status screen."""
from harness import Rig

NAME = "boot to the status screen"


def run():
    rig = Rig()
    rig.need("eeprom/main.lua", "src/boot.lua", "src/main.lua", "config.example.lua")
    m = rig.add_main(preinstall=True)
    rig.wait_text(m, "Overview", timeout=60)
    rig.assert_no_crash()
    assert m.state in ("sleeping", "sleeping_call"), "main computer is %s (%s)" % (m.state, m.error)
    # a page key (2 = Resources) redraws the screen
    rig.press(m, ord("2"), 3)
    rig.run(3)
    assert "Resources" in rig.screen_text(m), "page 2 did not show:\n" + rig.screen_text(m)[:800]
    # a reboot (computer.shutdown(true)) brings it back with the same disk
    boots = m.boots
    m.push_signal("key_down", m.keyboard.address, 0, 0, "tester")
    rig.run(10)
    assert m.boots == boots and not rig.sim.errors
