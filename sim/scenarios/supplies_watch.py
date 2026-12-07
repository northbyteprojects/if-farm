"""A transposer next to the supply chest: the computer counts screwdrivers, soft mallets and duct tape and raises an
alert for what is below its minimum; stocking the chest clears it."""
import rigs
import world as W

NAME = "supply chest watch (transposer)"


def run():
    r = rigs.base_rig(farms=1, robots=0, tier=2, start_main=False)
    rig = r.rig
    rig.need("src/mod/supplies.lua")
    # the chest sits at (3, 64, 0): a transposer at (3, 64, -1) has it on its south side (3)
    t = rig.transposer(r.main, (3, 64, -1))
    old = 'supplies = { mode = "manual", min = { screwdriver = 2, softMallet = 1, ductTape = 4 } },'
    assert old in r.cfg
    new = ('supplies = { mode = "manual", transposer = "%s", side = 3, '
           'min = { screwdriver = 7, softMallet = 1, ductTape = 4 } },') % t.address
    r.main.hdd.put("/ifarm/config.lua", r.cfg.replace(old, new))
    r.main.start()
    # the chest holds 6 screwdrivers, 6 soft mallets and 16 tape: screwdrivers are below 7
    rig.run_until(lambda: rig.screen_has(r.main, "Supply chest: 6 screwdrivers left (minimum 7)") or bool(rig.sim.errors),
                  timeout=120, what="the screwdriver alert\n" + rig.screen_text(r.main)[:900])
    rig.assert_no_crash()
    assert not rig.screen_has(r.main, "soft mallets left"), "soft mallets are fine but an alert is shown"
    assert not rig.screen_has(r.main, "duct tape left"), "tape is fine but an alert is shown"
    r.supply.put(W.make_tool("screwdriver"), W.make_tool("screwdriver"))
    rig.run_until(lambda: not rig.screen_has(r.main, "screwdrivers left") or bool(rig.sim.errors), timeout=120,
                  what="the screwdriver alert to clear\n" + rig.screen_text(r.main)[:900])
    rig.assert_no_crash()
