"""Config checks for the plain-side signals and the click/maint spots: colour with side, two signals on one side and a
spot for an unknown farm are reported (all of them, with the field path)."""
import rigs

NAME = "config: signal sides and spot names are checked"

BAD = '''return {
  spots = { ["click:F9"] = { x = 1, y = 64, z = 1, face = "north" }, ["maint:M1"] = { x = 1, y = 64, z = 1 } },
  farms = {
    { name = "F1", tier = 2, offSide = "left", offColour = "orange" },
    { name = "F2", tier = 2, offSide = "left" },
    { name = "F3", tier = 2 },
  },
  maintGroups = {
    M1 = { farms = { "F1", "F2" }, colour = "white", side = "back" },
    M2 = { farms = { "F3" }, side = "left" },
  },
}
'''


def run():
    rig = rigs.Rig()
    m = rig.add_main(preinstall=True, config=BAD)
    rig.need("src/mod/config.lua")
    rig.run(20)
    rig.assert_no_crash()
    text = rig.screen_text(m)
    for needle in ("offColour and offSide", "colour and side", "side 5 is used by both", 'spots["click:F9"]', 'spots["maint:M1"].face'):
        assert needle in text, "missing %r in the error list:\n%s" % (needle, text[:2500])
