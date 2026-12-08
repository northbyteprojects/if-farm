-- farms: one state machine per Industrial Farm (PLAN.md section 5).
-- EMPTY -> LOADING -> STARTING -> FARMING -> UNLOADING -> RESETTING -> EMPTY, plus FAULT and DISABLED.
-- The mode (input/farm/output) is only changed on evidence: a click job that reported done. The machine cycles
-- input -> farm -> output -> input on every screwdriver click, so reaching a mode may take several clicks.
local config = require("config")
local crops = require("crops")
local stock = require("stock")
local store = require("store")
local jobs = require("jobs")
local seeds = require("seeds")
local util = require("util")

local M = {}

local TIMEOUT = { load = 60, confirm = 30, unload = 60, fluidEvery = 30, silent = 180 }
local NEXT = { input = "farm", farm = "output", output = "input" }
local BUSY = { LOADING = true, STARTING = true, UNLOADING = true, RESETTING = true }

local LOAD_POLL = 3           -- seconds between storage reads while a farm waits for its seeds
local LOAD_SETTLE = 8         -- seconds the input bus must stay empty once the seeds left storage (pipe travel time)
local S -- store.farms: { [name] = record }
local visitCounter = 0

local function now() return rt.now() end

local function touch() store.set("farms", S) end

local function cfgFarm(name)
  for _, fc in ipairs(config.get().farms or {}) do
    if fc.name == name then return fc end
  end
end

local function copy(v)
  if type(v) ~= "table" then return v end
  local t = {}
  for k, x in pairs(v) do t[k] = copy(x) end
  return t
end

local function setState(name, f, state, note)
  f.state = state
  f.since = now()
  f.note = note or ""
  touch()
  rt.emit("farm_changed", name)
end

local function priorityOf(f)
  local ok, planner = pcall(require, "planner")
  if ok and planner and planner.priority then
    local id = f.nextCrop or f.crop
    if id then return planner.priority(id) or 0 end
  end
  return 0
end

-- clicks from one mode to another, in cycle order
local function path(from, to)
  local steps, m = {}, from
  if m == "unknown" then m = "input" end
  while m ~= to and #steps < 3 do
    steps[#steps + 1] = { from = m, to = NEXT[m] }
    m = NEXT[m]
  end
  return steps
end

local function cancelPending(f)
  -- detach first: jobs.cancel ends the job through onClickDone, which would count this as a failed click
  local old = f.pending or {}
  f.pending = {}
  f.pendingClick = nil
  for _, p in ipairs(old) do pcall(jobs.cancel, p.id) end
end

-- The Industrial Farm does not check its recipe after a screwdriver mode change (MTEIndustrialFarm.setMachineMode
-- skips GregTech's scheduleRecipeCheckImmediate) and has no periodic check, so a farm that is idle when it is switched
-- stays idle until something wakes it: a change in a hatch, switching it off and on (soft mallet twice), or its GUI.
-- A farm switched while it runs is fine (it checks at the end of its cycle). So the last click of a change to farm
-- mode (always from idle: loaded in input mode) or to output mode from a farm that never started gets a "kick".
local function requestClicks(name, f, to)
  if #f.pending > 0 then return end
  local steps = path(f.mode, to)
  local prio = priorityOf(f)
  local kick = to == "farm" or (to == "output" and f.unload ~= nil and f.unload.idle == true)
  for i, s in ipairs(steps) do
    local id = jobs.request{ kind = "click", farm = name, from = s.from, to = s.to, priority = prio, visit = f.visit,
                             kick = (kick and i == #steps) or nil }
    if id then
      f.pending[#f.pending + 1] = { id = id, from = s.from, to = s.to }
      f.pendingClick = id
    else
      log.warn("farms: %s: click %s -> %s was not queued", name, s.from, s.to)
      break
    end
  end
  touch()
end

local function newVisit(name)
  visitCounter = visitCounter + 1
  return string.format("%s#%d", name, visitCounter)
end

local function fault(name, f, msg)
  cancelPending(f)
  setState(name, f, "FAULT", msg)
  log.alert("farm:" .. name, "error", name .. ": " .. msg .. " (check the farm, then clear the fault)")
end

local function snapshotDrops(f)
  local snap = {}
  local c = f.crop and crops.get(f.crop)
  if c then
    for _, d in ipairs(c.drops or {}) do snap[d.key] = stock.count(d.key) or 0 end
  end
  return snap
end

local function rising(snap)
  for key, base in pairs(snap or {}) do
    if (stock.count(key) or 0) > base then return true end
  end
  return false
end

local function slack(n) return math.max(1, math.ceil(n * 0.1)) end

-- transposer helpers (optional hardware)
local function haveCompo() return type(component) == "table" and component.invoke end

local function busEmpty(fc)
  if not (fc.transposer and fc.busSide and haveCompo()) then return true end
  local tp = util.resolveAddress(fc.transposer, "transposer")
  if not tp then return true end
  local ok, size = pcall(component.invoke, tp, "getInventorySize", fc.busSide)
  if not ok or type(size) ~= "number" then return true end
  for slot = 1, size do
    local ok2, st = pcall(component.invoke, tp, "getStackInSlot", fc.busSide, slot)
    if ok2 and type(st) == "table" and (st.size or 0) > 0 then return false end
  end
  return true
end

local function checkFluids(name, f, fc)
  if not (fc.transposer and fc.hatchSides and haveCompo()) then return end
  if f.fluidAt and now() - f.fluidAt < TIMEOUT.fluidEvery then return end
  f.fluidAt = now()
  local tp = util.resolveAddress(fc.transposer, "transposer")
  if not tp then return end
  for i, side in ipairs(fc.hatchSides) do
    local ok, t = pcall(component.invoke, tp, "getFluidInTank", side)
    local tank = ok and type(t) == "table" and t[1] or nil
    if tank and (tank.capacity or 0) > 0 then
      local pct = (tank.amount or 0) / tank.capacity
      local id = string.format("fluid:%s:%d", name, i)
      if pct < 0.2 then
        log.alert(id, "warn", string.format("%s: %s low (%d%%)", name, tank.name or tank.label or "fluid", math.floor(pct * 100)))
      else
        log.clear(id)
      end
    end
  end
end

-- public ---------------------------------------------------------------------------------------------

-- true while a farm is loading or about to start: a click (to farm mode, with the kick) will be asked for soon, so
-- idle robots stay where they are instead of parking (jobs.runnerLoop)
function M.clickSoon()
  for _, f in pairs(S or {}) do
    if f.state == "LOADING" or (f.state == "STARTING" and f.mode ~= "farm") then return true end
  end
  return false
end

function M.capacity(name)
  local fc = cfgFarm(name)
  local n = 2 * (3 + 2 * ((fc and fc.tier) or 1)) + 1
  return n * n
end

function M.list()
  local out = {}
  for _, fc in ipairs(config.get().farms or {}) do out[#out + 1] = fc.name end
  return out
end

function M.get(name)
  local f = S and S[name]
  if not f then return nil end
  return copy(f)
end

function M.init(cfg)
  S = store.get("farms")
  if type(S) ~= "table" then S = {} end
  for _, fc in ipairs((cfg or config.get()).farms or {}) do
    local f = S[fc.name]
    if not f then
      f = { mode = "unknown", state = "EMPTY", seeds = 0, soilCount = 0, since = now(), note = "" }
      S[fc.name] = f
    end
    f.pending = f.pending or {}
    if fc.disabled and f.state == "EMPTY" then f.state = "DISABLED" end
    if not fc.disabled and f.state == "DISABLED" then f.state = "EMPTY" end
  end
  touch()
end

-- planner: EMPTY farm -> LOADING with this crop
function M.assign(name, cropId, visit)
  local f = S[name]
  if not f then return false, "no such farm" end
  if f.state ~= "EMPTY" then return false, "farm is " .. f.state end
  local c = crops.get(cropId)
  if not c then return false, "unknown crop" end
  local fc = cfgFarm(name)
  if (c.minTier or -1) > (fc and fc.tier or 0) then return false, "tier too low" end
  f.crop, f.seeds, f.soil, f.soilCount = cropId, 0, nil, 0
  f.load, f.unload, f.tries, f.fails, f.confirmed = nil, nil, 0, 0, false
  f.sending = nil
  f.farmAt, f.dropBase, f.startedAt = nil, nil, nil
  if visit then f.visit = visit end
  setState(name, f, "LOADING", "")
  log.info("farms: %s loads %s", name, c.name)
  return true
end

-- planner: FARMING/STARTING farm -> UNLOADING (then RESETTING -> EMPTY). nextCrop: swap target, kept for the visit.
function M.release(name, nextCrop)
  local f = S[name]
  if not f then return false, "no such farm" end
  if f.state ~= "FARMING" and f.state ~= "STARTING" then return false, "farm is " .. f.state end
  cancelPending(f)
  f.nextCrop = nextCrop
  f.visit = newVisit(name)
  -- idle: never started (STARTING), so switching it to output wakes nothing (see requestClicks)
  f.unload = { base = stock.count((crops.get(f.crop) or {}).seed or "") or 0, loaded = f.seeds or 0,
               idle = f.state == "STARTING" }
  setState(name, f, "UNLOADING", nextCrop and "swap" or "")
  log.info("farms: %s unloads %s", name, f.crop or "?")
  requestClicks(name, f, "output")
  return true
end

function M.swap(name, cropId)
  local f = S[name]
  if not f then return false, "no such farm" end
  if f.state == "EMPTY" then return M.assign(name, cropId) end
  if f.state ~= "FARMING" and f.state ~= "STARTING" then return false, "farm is " .. f.state end
  return M.release(name, cropId)
end

-- FAULT -> EMPTY after the user checked the farm. mode: what it is really in (default unknown)
function M.clearFault(name, mode)
  local f = S[name]
  if not f or f.state ~= "FAULT" then return false end
  cancelPending(f)
  f.mode = mode or "unknown"
  f.crop, f.nextCrop, f.seeds, f.soil, f.soilCount, f.load, f.unload, f.visit = nil, nil, 0, nil, 0, nil, nil, nil
  f.sending = nil
  f.fails, f.tries = 0, 0
  log.clear("farm:" .. name)
  setState(name, f, "EMPTY", "")
  return true
end

-- reset.soft: forget every farm's contents and mode (the user empties the farms by hand)
function M.softReset()
  for name, f in pairs(S or {}) do
    cancelPending(f)
    f.crop, f.nextCrop, f.seeds, f.soil, f.soilCount, f.load, f.unload, f.visit = nil, nil, 0, nil, 0, nil, nil, nil
    f.sending, f.fails, f.tries, f.confirmed, f.startedAt = nil, 0, 0, nil, nil
    f.mode = "input"
    f.pending = {}
    log.clear("farm:" .. name)
    setState(name, f, "EMPTY", "reset")
  end
  touch()
end

-- reset.done: the user put every controller in input mode
function M.allInput()
  for _, f in pairs(S or {}) do
    if f.state == "EMPTY" or f.state == "DISABLED" then f.mode = "input" end
  end
  touch()
end

function M.setDisabled(name, off)
  local f = S[name]
  if not f then return false end
  if off and f.state == "EMPTY" then setState(name, f, "DISABLED", "")
  elseif not off and f.state == "DISABLED" then setState(name, f, "EMPTY", "") end
  return true
end

function M.busy(name)
  local f = S[name]
  return f ~= nil and BUSY[f.state] == true
end

function M.onClickDone(name, jobId, ok)
  local f = S[name]
  if not f then return end
  local idx
  for i, p in ipairs(f.pending or {}) do
    if p.id == jobId then idx = i break end
  end
  if not idx then return end
  local p = table.remove(f.pending, idx)
  f.pendingClick = f.pending[#f.pending] and f.pending[#f.pending].id or nil
  if ok then
    f.mode = p.to
    f.modeAt = now()
    f.fails = 0
    touch()
    rt.emit("farm_changed", name)
  else
    f.fails = (f.fails or 0) + 1
    cancelPending(f)
    log.warn("farms: %s: click %s -> %s failed (%d)", name, p.from, p.to, f.fails)
    if f.fails >= 2 then
      fault(name, f, "click failed twice")
    else
      touch() -- the state's own rule asks again on the next tick
    end
  end
end

-- seeds did not come back after the click to Output: the farm was probably in another mode.
-- Products rising since the click means it runs (Farm mode); otherwise it most likely sat in Input.
local function unloadMismatch(name, f)
  f.tries = (f.tries or 0) + 1
  if f.tries >= 2 then
    fault(name, f, "seeds did not come back after two tries")
    return
  end
  local real = rising(f.unload.dropBase) and "farm" or "input"
  log.warn("farms: %s: seeds did not come back, assuming the mode was %s", name, real)
  f.mode = real
  f.unload.outAt = nil
  f.unload.dropBase = nil
  touch()
end

local function tickFarm(name)
  local f = S[name]
  local fc = cfgFarm(name)
  if not f or not fc then return end
  f.pending = f.pending or {}
  local st = f.state

  if st == "EMPTY" then
    if fc.disabled then setState(name, f, "DISABLED", "") end

  elseif st == "DISABLED" then
    if not fc.disabled then setState(name, f, "EMPTY", "") end

  elseif st == "LOADING" then
    if #f.pending > 0 then return end
    if f.mode ~= "input" and f.mode ~= "unknown" then
      requestClicks(name, f, "input")
      return
    end
    local c = crops.get(f.crop)
    if not c then setState(name, f, "EMPTY", "unknown crop") return end
    if not f.load then
      local P = f.sending
      if not P then
        local n = math.min(seeds.loadable(f.crop), M.capacity(name))
        local soilKey, soilN
        if c.soil then
          soilKey, soilN = seeds.bestSoil(f.crop, name)
          n = math.min(n, soilN or 0)
        end
        if n <= 0 then
          f.crop = nil
          setState(name, f, "EMPTY", "nothing to load")
          return
        end
        -- what is still to send is kept in f.sending, so a partial send (AE2: "moved x of y") is only topped up, never repeated
        P = { n = n, soil = soilKey, soilLeft = soilKey and n or 0, seedLeft = n, base = stock.count(c.seed) or 0 }
        f.sending = P
      end
      local progressed, failed, err = false, false, nil
      local function push(key, left)
        local ok, e, moved = stock.send(key, left, name)
        if ok then return 0 end
        moved = math.min(left, math.max(0, tonumber(moved) or 0))
        if moved > 0 then progressed = true end
        failed, err = true, e
        return left - moved
      end
      if P.soilLeft > 0 then P.soilLeft = push(P.soil, P.soilLeft) end
      if P.soilLeft <= 0 and P.seedLeft > 0 then P.seedLeft = push(c.seed, P.seedLeft) end
      touch()
      -- Logistics Pipes refuses every request while its network has no power: say so once and keep trying (the farm
      -- did nothing wrong, so this never makes it a FAULT)
      local nopower = failed and tostring(err):find("NO_POWER", 1, true) ~= nil
      if nopower then
        log.alert("lp:power", "error", "The Logistics Pipes network has no power, so nothing can be sent: connect a powered "
          .. "Logistics Power Junction (or a Power Provider) to it")
      elseif not failed or progressed then
        log.clear("lp:power")
      end
      local waiting = failed and not progressed and tostring(err):find("^WAITING") ~= nil
      if failed and (nopower or waiting) then
        return                          -- wait for power, or for the next stock read; f.sending keeps what is left
      elseif failed then
        if not progressed then f.tries = (f.tries or 0) + 1 end
        log.warn("farms: %s: send failed: %s", name, tostring(err))
        if f.tries >= 3 then f.sending = nil; fault(name, f, "could not send items: " .. tostring(err)) end
        return
      end
      f.sending = nil
      local load = { n = P.n, base = P.base, sentAt = now(), soil = P.soil }
      f.load = load
      f.seeds, f.soil, f.soilCount = P.n, P.soil, P.soil and P.n or 0
      touch()
      return
    end
    local L = f.load
    -- the seeds are on their way: read storage every few seconds instead of every pollSeconds, so the start clicks
    -- follow soon after they arrive (an idle robot waits for them rather than going home, jobs.runnerLoop)
    if now() - (M.lastLoadPoll or -1e9) >= LOAD_POLL then M.lastLoadPoll = now() rt.emit("stock_poll_now") end
    local dropped = L.base - (stock.count(c.seed) or 0)
    local enough = dropped >= L.n - slack(L.n)
    local timedOut = now() - L.sentAt >= TIMEOUT.load
    -- Seeds leave storage when Logistics Pipes picks them up, and the input bus is just as empty while they are still
    -- in the pipes as once the controller has taken them in. So the bus must stay empty for LOAD_SETTLE seconds after
    -- they left (they take about 5 s on a small network); any stack seen in the bus starts the wait again.
    local settled = false
    if enough then
      if busEmpty(fc) then
        L.emptySince = L.emptySince or now()
        settled = now() - L.emptySince >= LOAD_SETTLE
      else
        L.emptySince = nil
      end
    end
    if settled or timedOut then
      if timedOut and dropped < 1 then
        -- nothing left storage: send again, give up after two more tries
        f.tries = (f.tries or 0) + 1
        f.load = nil
        f.seeds, f.soil, f.soilCount = 0, nil, 0
        if f.tries >= 3 then fault(name, f, "seeds never left storage") end
        touch()
        return
      end
      if timedOut and not enough then log.warn("farms: %s: loading timed out, going on", name) end
      f.tries = 0
      setState(name, f, "STARTING", "")
      requestClicks(name, f, "farm")
    end

  elseif st == "STARTING" then
    if #f.pending > 0 then return end
    if f.mode ~= "farm" then
      requestClicks(name, f, "farm")
      return
    end
    if not f.farmAt then
      f.farmAt = f.modeAt or now()
      f.dropBase = snapshotDrops(f)
      touch()
    end
    local seen = rising(f.dropBase)
    if seen or now() - f.farmAt >= TIMEOUT.confirm then
      f.confirmed = seen
      f.startedAt = now()
      f.visit = nil
      setState(name, f, "FARMING", seen and "" or "output not seen yet")
    end

  elseif st == "FARMING" then
    if not f.confirmed then
      if rising(f.dropBase) then
        f.confirmed = true
        f.note = ""
        log.clear("farm:" .. name .. ":silent")
        touch()
      elseif now() - (f.farmAt or f.startedAt or now()) >= TIMEOUT.silent then
        log.alert("farm:" .. name .. ":silent", "warn", name .. ": no output seen yet (power, water, fertiliser?)")
      end
    end
    checkFluids(name, f, fc)

  elseif st == "UNLOADING" then
    if #f.pending > 0 then return end
    if f.mode ~= "output" then
      requestClicks(name, f, "output")
      return
    end
    local U = f.unload or { base = 0, loaded = 0 }
    f.unload = U
    if not U.outAt then
      U.outAt = f.modeAt or now()
      U.dropBase = snapshotDrops(f)
      touch()
    end
    local c = crops.get(f.crop)
    local back = (c and stock.count(c.seed) or 0) - U.base
    if back >= (U.loaded or 0) - slack(U.loaded or 0) then
      f.tries = 0
      setState(name, f, "RESETTING", "")
      requestClicks(name, f, "input")
    elseif now() - U.outAt >= TIMEOUT.unload then
      unloadMismatch(name, f)
    end

  elseif st == "RESETTING" then
    if #f.pending > 0 then return end
    if f.mode ~= "input" then
      requestClicks(name, f, "input")
      return
    end
    local nxt = f.nextCrop
    f.crop, f.nextCrop, f.seeds, f.soil, f.soilCount = nil, nil, 0, nil, 0
    f.load, f.unload, f.dropBase, f.farmAt, f.confirmed = nil, nil, nil, nil, false
    f.sending = nil
    if not nxt then f.visit = nil end
    setState(name, f, "EMPTY", "")
    if nxt then
      local ok, err = M.assign(name, nxt)
      if not ok then
        log.warn("farms: %s: could not load %s: %s", name, nxt, tostring(err))
        f.visit = nil
      end
    end
  end
  -- FAULT waits for M.clearFault
end

local ticking = false

function M.tick()
  if ticking then return end
  local r = store.get("reset")
  if type(r) == "table" then return end     -- a reset waits for the user: nothing moves
  ticking = true
  for _, name in ipairs(M.list()) do
    local ok, err = pcall(tickFarm, name)
    if not ok then log.error("farms: %s: %s", name, tostring(err)) end
  end
  ticking = false
end

function M.task()
  while true do
    M.tick()
    rt.sleep(2)
  end
end

return M
