"""A held key in the config editor (page 7) and on the Resources page: key repeats that arrive faster than the screen
redraws are all handled first and drawn once (rt.idle), so nothing keeps scrolling after the key is let go. The
editor draws through video memory like the other pages."""
import rigs

NAME = "held keys: input before redraws, editor through video memory"


def burst(m, n, code, char=0):
    kb = m.keyboard.address
    for _ in range(n): m.push_signal("key_down", kb, char, code, "tester")
    m.push_signal("key_up", kb, char, code, "tester")


def run():
    r = rigs.base_rig(farms=1, robots=0, tier=2, start_main=False)
    rig, m = r.rig, r.main
    m.start()
    rig.wait_text(m, "Overview", timeout=60)
    rig.press(m, ord("7"), 8)                             # page 7 opens the editor
    rig.run(2)
    assert "Edit /ifarm/config.lua" in rig.screen_text(m), rig.screen_text(m)
    def drawn(): return sum(v for k, v in m.calls.items() if k.startswith("gpu."))
    g0 = drawn()
    rig.press(m, 0, 208)                                  # one key: the cost of one redraw
    rig.run(2)
    one = drawn() - g0
    b0, g0 = m.gpu.bitblts, drawn()
    burst(m, 19, 208)                                     # 19 more down-arrow repeats queued at once
    rig.run(2)
    frames = m.gpu.bitblts - b0
    many = drawn() - g0
    assert frames >= 1, "the editor did not draw through video memory"
    assert many <= 3 * one, "19 queued keys cost %d GPU calls, one key %d (a redraw per key)" % (many, one)
    txt = rig.screen_text(m)
    assert "Ln 21/" in txt, txt.splitlines()[0]
    assert "[modified]" not in txt.splitlines()[0], txt.splitlines()[0]
    assert frames <= 3, "%d redraws for 20 queued keys (input waits behind redraws)" % frames
    # Backspace held: 5 deletes at the start of line 21 join lines, each handled before the redraw
    burst(m, 5, 14, 8)
    rig.run(2)
    assert "[modified]" in rig.screen_text(m).splitlines()[0]
    assert m.gpu.active == 0
    # leave without saving (Esc, then Ctrl+Q confirms the discard)
    rig.press(m, 0, 1)
    rig.run(1)
    m.push_signal("key_down", m.keyboard.address, 0, 29, "tester")
    m.push_signal("key_down", m.keyboard.address, 17, 16, "tester")
    m.push_signal("key_up", m.keyboard.address, 17, 16, "tester")
    m.push_signal("key_up", m.keyboard.address, 0, 29, "tester")
    rig.run(2)
    assert "Edit /ifarm/config.lua" not in rig.screen_text(m), rig.screen_text(m)
    # the Resources page: a burst of arrow keys, drawn once
    rig.press(m, ord("2"), 3)
    rig.run(2)
    b1 = m.gpu.bitblts
    burst(m, 30, 208)
    rig.run(0.5)
    assert m.gpu.bitblts - b1 <= 3, "%d redraws for 30 queued keys on page 2" % (m.gpu.bitblts - b1)
    rig.assert_no_crash()
    rig.warn("editor: %d redraw(s) for 20 queued keys" % frames)
