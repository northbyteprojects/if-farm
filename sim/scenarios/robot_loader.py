"""eeprom/robot.lua says hello over the wireless card, the main computer sends src/robot/agent.lua in chunks, the agent
reports ready and the robot shows as up on the Jobs & robots page."""
import rigs

NAME = "robot loader delivers the agent"


def run():
    r = rigs.base_rig(farms=1, robots=1)
    rig = r.rig
    rig.need("eeprom/robot.lua", "src/robot/agent.lua", "src/mod/robots.lua")
    robot = r.robots[0]
    rig.run_until(lambda: any(b"ready" in (p[3][0] if p[3] else b"") for p in rig.sim.packets if p[1] == robot.name) or bool(rig.sim.errors),
                  timeout=120, what="the agent's ready message")
    rig.assert_no_crash()
    sent = [p for p in rig.sim.packets if p[1] == "main" and p[3] and b"prog" in p[3][0]]
    assert sent, "main never sent program chunks"
    assert all(len(p[3][0]) < 8192 for p in sent)
    rig.run(20)
    rig.press(r.main, ord("4"), 5)
    rig.run(3)
    text = rig.screen_text(r.main)
    assert "up" in text and robot.modem.address[:8] in text, "robot not shown as up:\n" + text[:900]
