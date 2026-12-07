"""The same three colliding robots with a charge cell each (charger, charger2, charger3 around one Charger)."""
import importlib.util
import os

NAME = "three colliding robots, a charge cell each"

_spec = importlib.util.spec_from_file_location("robots_traffic", os.path.join(os.path.dirname(__file__), "robots_traffic.py"))
_mod = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(_mod)


def run():
    _mod.run(charge_cells=3)
