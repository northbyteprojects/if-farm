-- reset: start the farms over (soft) or put everything back to its defaults (hard). Both leave a flag in the state
-- (store.reset = { kind, at }) that pauses the farms and the planner until the user has emptied every farm by hand,
-- put every controller in input mode and pressed "Reset done" on the Setup page (reset.done).
--   soft: the farms' contents and modes are forgotten (every farm EMPTY, input mode), waiting farm clicks are
--         cancelled (a robot doing one stops). Config, robots, spots, the navigation map and maintenance jobs stay.
--   hard: config.lua becomes a copy of config.example.lua (the old one is kept as config.before-reset.lua), the whole
--         state is wiped (farms, jobs, navigation map, alerts, robot records), the robots restart (and come back
--         unregistered), then this computer restarts. Logs (log.txt, perf.log) are kept.
local store = require("store")
local util = require("util")

local reset = {}

local CONFIG, EXAMPLE = "/ifarm/config.lua", "/ifarm/config.example.lua"
local BEFORE, LASTGOOD = "/ifarm/config.before-reset.lua", "/ifarm/config.last-good.lua"
local STATE = "/ifarm/state.lua"

-- { kind = "soft" | "hard", at = uptime } while a reset waits for the user, else nil
function reset.pending()
  local r = store.get("reset")
  return type(r) == "table" and r or nil
end

function reset.soft()
  local farms = require("farms")
  local jobs = require("jobs")
  store.set("reset", { kind = "soft", at = rt.now() })
  farms.softReset()
  jobs.cancelKinds({ click = true, restart = true })
  local plan = store.get("plan")
  if type(plan) == "table" then plan.lastSwap = {} store.set("plan", plan) end
  log.warn("reset: soft reset; the farms wait until they are emptied and the reset is confirmed")
  store.flush()
  return true
end

function reset.hard()
  local fs = rt.fs
  local example = fs:read(EXAMPLE)
  if not example then return nil, "cannot read " .. EXAMPLE end
  local old = fs:read(CONFIG)
  if old then fs:writeAtomic(BEFORE, old) end
  local ok, err = fs:writeAtomic(CONFIG, example)
  if not ok then return nil, "cannot write " .. CONFIG .. ": " .. tostring(err) end
  fs:writeAtomic(LASTGOOD, example)
  -- the robots restart now, while they are still registered; after the restart they are new robots to register
  pcall(function() require("robots").rebootAll() end)
  log.warn("reset: hard reset; config back to the example (old one in config.before-reset.lua), state wiped")
  -- nothing in memory may write the old state back: freeze the store, write the new state, restart
  store.freeze()
  fs:writeAtomic(STATE, util.serialize({ reset = { kind = "hard", at = 0 } }))
  pcall(function() fs:remove(STATE .. ".tmp") end)
  rt.after(1.5, function() computer.shutdown(true) end)
  return true
end

-- the user emptied every farm and set every controller to input mode
function reset.done()
  local r = reset.pending()
  if not r then return false end
  require("farms").allInput()
  store.set("reset", nil)
  log.info("reset: confirmed (%s); the farms start over", r.kind)
  store.flush()
  return true
end

return reset
