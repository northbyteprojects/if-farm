# if-farm

An OpenComputers controller for GregTech: New Horizons Industrial Farms (CropsNH 2.0.142, GTNH 2.9.1).

Planned: keep every crop's products between a minimum and a stop level, by priority, by swapping seeds and
sub-soil blocks between Industrial Farms. Robots click the farm controllers with a screwdriver to change
mode, fix maintenance, and fetch tools and charge as needed. No OpenOS: own boot code on the main computer,
network-booted robots.

Work in progress. So far:

- `tests/ifmode.lua`: checks that a robot holding a GregTech screwdriver can cycle an Industrial Farm's
  mode (Input, Farm, Output). Runs under OpenOS on a robot facing the controller.
