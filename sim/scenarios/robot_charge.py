"""A robot low on energy goes to the Charger on its own (a charge job) and comes back to full."""
import rigs

NAME = "low robot goes to the charger"


def run():
    r = rigs.base_rig(farms=1, robots=1, tier=2, robot_energy=3000.0)
    rig = r.rig
    rig.need("src/mod/jobs.lua", "src/robot/agent.lua")
    body = r.robots[0].body
    rig.run_until(lambda: body.energy > 0.9 * body.max_energy or bool(rig.sim.errors), timeout=1800,
                  what="the robot to recharge (energy %.0f of %.0f at %s)" % (body.energy, body.max_energy, body.pos))
    rig.assert_no_crash()
    assert r.robots[0].state != "off", "robot ran out of energy"
