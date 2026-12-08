"""Keys that work in Minecraft: numpad keys arrive with char 0 (only the key code), so they are given their
characters (pages switch, digits type in the editor and in a Resources edit); Esc never reaches the computer, so
an arrow key cancels a Resources edit (Delete only erases) and Backspace leaves drive mode; in drive mode the numpad drives (6 = east)."""
import importlib.util
import os
import rigs

_spec = importlib.util.spec_from_file_location("ui_setup", os.path.join(os.path.dirname(__file__), "ui_setup.py"))
ui_setup = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(ui_setup)

NAME = "numpad keys and no Esc: pages, editor digits, edit cancel, drive mode"


def key(m, code, char=0):
    kb = m.keyboard.address
    m.push_signal("key_down", kb, char, code, "tester")
    m.push_signal("key_up", kb, char, code, "tester")


def run():
    r = rigs.base_rig(farms=1, robots=1, tier=2, start_main=False)
    rig, m = r.rig, r.main
    m.start()
    rig.wait_text(m, "Overview", timeout=60)
    rig.run(20)
    key(m, 80)                                            # numpad 2 -> page 2
    rig.run(3)
    assert "Resource" in rig.screen_text(m) and "Stock" in rig.screen_text(m), rig.screen_text(m)[:600]
    key(m, 28, 13)                                        # Enter: edit the selected field
    rig.run(1)
    key(m, 79); key(m, 82); key(m, 82)                    # numpad 1 0 0
    rig.run(1)
    assert "100_" in rig.screen_text(m), "numpad digits did not type: " + rig.screen_text(m)[:800]
    key(m, 211)                                           # Delete erases a character, it does not cancel
    rig.run(1)
    assert "10_" in rig.screen_text(m) and "100_" not in rig.screen_text(m), "Delete did not erase: " + rig.screen_text(m)[:800]
    key(m, 200)                                           # an arrow key cancels the edit
    rig.run(1)
    assert "10_" not in rig.screen_text(m), "the arrow key did not cancel the edit"
    # editor: numpad digits type
    key(m, 8 + 0, ord("7"))                               # page 7 opens the editor
    rig.run(2)
    assert "Edit /ifarm/config.lua" in rig.screen_text(m)
    key(m, 75); key(m, 76)                                # numpad 4 5
    rig.run(1)
    first = [l for l in m.screen.lines() if l.startswith(" 1 ")]
    assert first and "45" in first[0], first
    m.push_signal("key_down", m.keyboard.address, 0, 29, "tester")       # Ctrl+Q, Ctrl+Q: discard and leave
    for _ in range(2): key(m, 16, 17)
    m.push_signal("key_up", m.keyboard.address, 0, 29, "tester")
    rig.run(2)
    assert "Edit /ifarm/config.lua" not in rig.screen_text(m), rig.screen_text(m)[:400]
    # drive mode: numpad 6 moves east, Backspace leaves
    key(m, 0, ord("6"))
    rig.run(2)
    ui_setup._goto(rig, m, "Drive robot 1")
    key(m, 28, 13)
    rig.run(2)
    body = r.robots[0].body
    x0 = body.pos[0]
    key(m, 77)                                            # numpad 6
    rig.run(8)
    assert body.pos[0] == x0 + 1, "numpad 6 did not drive east: %s -> %s" % (x0, body.pos)
    key(m, 14, 8)                                         # Backspace leaves drive mode
    rig.run(2)
    assert "Driving robot" not in rig.screen_text(m), rig.screen_text(m)[:400]
    rig.assert_no_crash()
