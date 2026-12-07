# if-farm

An OpenComputers controller for GregTech: New Horizons Industrial Farms (CropsNH 2.0.142, GTNH 2.9.1).

It keeps every crop product between a minimum and a stop level, by priority, by swapping seeds and sub-soil blocks
between Industrial Farms. Robots click the farm controllers to change mode, fix maintenance with a shared toolbox,
restart farms that switched themselves off, and fetch tools and charge as needed. Storage is Logistics Pipes or AE2.
No OpenOS: the main computer runs its own boot code and the robots load their program over wireless.

Status: first version, tested in a PC-side simulator only; next is the in-game test.

- `INSTALL.md`: building, flashing and configuring it, and the test plan (Logistics Pipes, then AE2).
- `PLAN.md`: the design and every game mechanic it relies on, with the in-game test results.
- `ARCHITECTURE.md`: how the code is cut up (module contracts).
- `src/`, `eeprom/`, `data/`, `config.example.lua`: the program. `manifest.txt` lists what the installer downloads.
- `sim/`: the simulator (Python 3 + lupa): `python sim/run.py`.
- `tools/`: crop data generator, EEPROM minifier, manifest generator.
- `tests/`: the in-game test scripts (OpenOS) used to check the mechanics.

Before pushing a change to `src/`, `data/` or `eeprom/`: run `python tools/minify.py eeprom/main.lua eeprom/main.min.lua`,
the same for `robot`, then `python tools/manifest.py` and `python sim/run.py`.
