-- planner: which crop goes in which farm (PLAN.md section 6).
-- Pure decisions: reads stock and config, calls farms.assign / swap / release. Never touches a farm that is
-- mid-transition. Hysteresis state lives in store.plan = { needed, cropNeeded, lastSwap }.
local config = require("config")
local crops = require("crops")
local stock = require("stock")
local store = require("store")
local farms = require("farms")
local seeds = require("seeds")

local M = {}

local RUNNING = { LOADING = true, STARTING = true, FARMING = true }
local NEG = -math.huge
local IDLE_FULL = 0.9        -- idle filling stops a crop once any wanted product holds this share of its drawer slot

local why = {}      -- cropId -> one-line reason from the last pass
local prio = {}     -- cropId -> priority from the last pass (for farms: click job priority)
local dirty, busy = false, false

local function now() return rt.now() end

local function cfgResource(cfg, key)
  if cfg.resources and cfg.resources[key] then return config.resource(key) end
end

-- priority of a crop as of the last pass (clicks are queued by it)
function M.priority(cropId) return prio[cropId] or 0 end

local function guardSeconds(cfg, cropId)
  local c = crops.get(cropId)
  local g = cfg.guardMinutes or 0
  local over = c and cfg.crops and cfg.crops[c.name]
  if over and over.guardMinutes ~= nil then g = over.guardMinutes end
  return g * 60
end

local function guardOk(cfg, plan, f, name)
  local g = guardSeconds(cfg, f.crop)
  if g <= 0 then return true end
  local t = f.startedAt or f.since or 0
  local ls = plan.lastSwap[name]
  if ls and ls > t then t = ls end
  local n = now()
  if t > n then return true end -- stamp from before a reboot
  return n - t >= g
end

local function isDisabled(id) return config.crop(id).disabled end

local function fits(cfgFarmTier, c) return cfgFarmTier >= (c.minTier or -1) end

function M.pass()
  if busy then return end
  if store.get("paused") then return end                  -- P on the screen: no new crops, swaps or unloads
  if type(store.get("reset")) == "table" then return end   -- a reset waits for the user
  busy = true
  local ok, err = pcall(function()
    local acted = M.run()
    if acted then rt.emit("plan_changed") end
  end)
  busy = false
  if not ok then log.error("planner: %s", tostring(err)) end
  local ok2, err2 = pcall(seeds.refreshAlerts)
  if not ok2 then log.error("seeds: %s", tostring(err2)) end
end

-- the pass itself; returns true if it started anything
function M.run()
  local cfg = config.get()
  local plan = store.get("plan")
  if type(plan) ~= "table" then plan = {} end
  plan.needed = plan.needed or {}
  plan.cropNeeded = plan.cropNeeded or {}
  plan.lastSwap = plan.lastSwap or {}
  local acted = false
  why = {}

  -- 1. need flags per resource (min/stop hysteresis)
  local needed = plan.needed
  for key in pairs(cfg.resources or {}) do
    local r = config.resource(key)
    local c = seeds.productCount(key) or 0      -- without the blocks kept back as sub-soil
    if (r.min or 0) > 0 then
      if c < r.min then needed[key] = true
      elseif c >= r.stop then needed[key] = nil end
    else
      needed[key] = nil
    end
  end

  -- crop need: sticky until every resource with min > 0 reaches stop
  local cropNeeded, needPrio, idlePrio = plan.cropNeeded, {}, {}
  for id, c in pairs(crops.all()) do
    local any, allStop, fallback, nprio, iprio = false, true, nil, nil, nil
    local hasMin = false
    local reason
    for _, key in ipairs(crops.dropsOf(id)) do
      local r = cfgResource(cfg, key)
      if r then
        -- idle filling only for products wanted at all: stop = 0 means "never grow" (a placeholder entry)
        if (r.stop or 0) > 0 and (not iprio or r.priority > iprio) then iprio = r.priority end
        if (r.min or 0) > 0 then
          hasMin = true
          local n = seeds.productCount(key) or 0
          if not fallback or r.priority > fallback then fallback = r.priority end
          if n < r.stop then allStop = false end
          if needed[key] then
            any = true
            if not nprio or r.priority > nprio then nprio = r.priority end
            reason = reason or string.format("%s %d/%d", (crops.item(key) or {}).name or key, n, r.min)
          end
        end
      end
    end
    if any then cropNeeded[id] = true
    elseif cropNeeded[id] and (not hasMin or allStop) then cropNeeded[id] = nil end
    if cropNeeded[id] then
      needPrio[id] = nprio or fallback or 0
      prio[id] = needPrio[id]
      why[id] = "needed" .. (reason and (" (" .. reason .. ")") or "")
    else
      prio[id] = iprio or 0
    end
    idlePrio[id] = iprio
  end

  -- 2. farm view
  local names = farms.list()
  local fs, tier, cap = {}, {}, {}
  for _, fc in ipairs(cfg.farms or {}) do tier[fc.name] = fc.tier or 0 end
  for _, name in ipairs(names) do
    fs[name] = farms.get(name)
    cap[name] = farms.capacity(name)
  end
  local running, touched, free = {}, {}, {}
  for _, name in ipairs(names) do
    local f = fs[name]
    if f.nextCrop then running[f.nextCrop] = name end
    if f.crop and RUNNING[f.state] then running[f.crop] = name end
    if f.state == "EMPTY" and not f.nextCrop then free[#free + 1] = name end
    if f.state ~= "FARMING" and f.state ~= "EMPTY" then touched[name] = true end
  end

  -- sub-soil options owned by a running (or just started) crop: option -> crop id. One set of each block.
  local soilTaken = {}
  local function takeSoil(id)
    local c = crops.get(id)
    if c and c.soil then
      for _, o in ipairs(c.soil) do soilTaken[o] = id end
    end
  end
  local function soilTakenByOther(id)
    local c = crops.get(id)
    if not c or not c.soil then return false end
    for _, o in ipairs(c.soil) do
      if soilTaken[o] and soilTaken[o] ~= id then return true end
    end
    return false
  end
  for id in pairs(running) do takeSoil(id) end

  -- a crop the user disabled is released at once (no guard: it is an explicit choice), also from STARTING (loaded,
  -- waiting for its Input -> Farm click), which the "mid-transition" rule above would otherwise skip
  for _, name in ipairs(names) do
    local f = fs[name]
    if f.crop and (f.state == "FARMING" or f.state == "STARTING") and isDisabled(f.crop) then
      local old = f.crop
      if farms.release(name) then
        running[old] = nil
        plan.lastSwap[name] = now()
        touched[name] = true
        acted = true
        log.info("planner: %s unloads %s (disabled)", name, old)
      end
    end
  end

  local function effective(name)
    local r = fs[name].crop
    if cropNeeded[r] then return needPrio[r] or 0 end
    return NEG
  end

  local function mark(name, cropId, newState)
    plan.lastSwap[name] = now()
    touched[name] = true
    acted = true
    running[cropId] = name
    takeSoil(cropId)
    local f = fs[name]
    if newState then f.state = newState end
  end

  -- smallest free farm that holds avail seeds, else the largest
  local function pickFree(id, avail)
    local c = crops.get(id)
    local bestFit, bestFitCap, big, bigCap
    for i, name in ipairs(free) do
      if fits(tier[name], c) then
        local k = cap[name]
        if k >= avail and (not bestFit or k < bestFitCap) then bestFit, bestFitCap = i, k end
        if not big or k > bigCap then big, bigCap = i, k end
      end
    end
    local pick = bestFit or big
    if pick then return table.remove(free, pick) end
  end

  local function canSeedFirst(id)
    local c = crops.get(id)
    return (stock.count(c.seed) or 0) - 1 > 0
  end

  -- free the farm of a lower-priority running crop for crop id (swap, or release when it can't hold id)
  local function preemptFarm(name, id)
    local f = fs[name]
    local c = crops.get(id)
    local old = f.crop
    local ok2
    if fits(tier[name], c) then
      ok2 = farms.swap(name, id)
    else
      ok2 = farms.release(name)
    end
    if ok2 then
      running[old] = nil
      mark(name, id)
      if not fits(tier[name], c) then running[id] = nil end
      log.info("planner: %s leaves %s for %s", name, old, id)
    end
    return ok2
  end

  local function tryPreempt(id, p, avail)
    local c = crops.get(id)
    local best, bestEff, bestCap
    for _, name in ipairs(names) do
      local f = fs[name]
      if f.state == "FARMING" and not touched[name] and fits(tier[name], c) then
        local eff = effective(name)
        if eff < p then
          local better = false
          if not best or eff < bestEff then better = true
          elseif eff == bestEff then
            local a, b = cap[name], bestCap
            if (a >= avail) ~= (b >= avail) then better = a >= avail
            elseif a >= avail then better = a < b
            else better = a > b end
          end
          if better then best, bestEff, bestCap = name, eff, cap[name] end
        end
      end
    end
    if not best then
      why[id] = (why[id] or "needed") .. ", waiting: no free farm and nothing of lower priority"
      return false
    end
    if not guardOk(cfg, plan, fs[best], best) then
      why[id] = (why[id] or "needed") .. ", waiting: guard time on " .. best
      return false
    end
    return preemptFarm(best, id)
  end

  -- sub-soil holders of crop id other than the crop's own farm; list of farm names
  local function soilBlockers(id)
    local out = {}
    for _, name in ipairs(seeds.soilHolders(id)) do
      if fs[name] and fs[name].crop ~= id then out[#out + 1] = name end
    end
    return out
  end

  local function soilFreeAvailable(id)
    local c = crops.get(id)
    if not c.soil then return true end
    local _, n = seeds.bestSoil(id)
    return n > 0
  end

  -- 3. needed crops, highest priority first
  local list = {}
  for id in pairs(cropNeeded) do list[#list + 1] = id end
  table.sort(list, function(a, b)
    if needPrio[a] ~= needPrio[b] then return needPrio[a] > needPrio[b] end
    return a < b
  end)

  for _, id in ipairs(list) do
    local c = crops.get(id)
    if c and isDisabled(id) then
      why[id] = "disabled in the config"
    elseif c and not running[id] then
      local p = needPrio[id]
      local avail = seeds.loadable(id)
      local seedsOk = canSeedFirst(id)
      if not seedsOk then
        why[id] = (why[id] or "needed") .. ", waiting: no seeds"
      elseif soilTakenByOther(id) and #soilBlockers(id) == 0 then
        why[id] = (why[id] or "needed") .. ", waiting: sub-soil in use"
      elseif not soilFreeAvailable(id) then
        local blockers = soilBlockers(id)
        if #blockers == 0 then
          why[id] = (why[id] or "needed") .. ", waiting: no sub-soil blocks"
        else
          -- soil clash: swap out a lower-priority crop that holds the block
          local done = false
          for _, name in ipairs(blockers) do
            local f = fs[name]
            if f.state == "FARMING" and not touched[name] then
              if effective(name) < p and guardOk(cfg, plan, f, name) then
                done = preemptFarm(name, id) or done
              else
                why[id] = (why[id] or "needed") .. ", waiting: sub-soil held by " .. name
              end
            else
              why[id] = (why[id] or "needed") .. ", waiting: sub-soil held by " .. name
            end
          end
        end
      else
        local checkTier = false
        for _, name in ipairs(names) do
          if fits(tier[name], c) then checkTier = true break end
        end
        if not checkTier then
          why[id] = (why[id] or "needed") .. ", waiting: no farm of a high enough tier"
        else
          local name = pickFree(id, avail)
          if name then
            local okA, e = farms.assign(name, id)
            if okA then
              mark(name, id, "LOADING")
              fs[name].crop = id
              log.info("planner: %s -> %s", name, id)
            else
              free[#free + 1] = name
              why[id] = (why[id] or "needed") .. ", waiting: " .. tostring(e)
            end
          else
            tryPreempt(id, p, avail)
          end
        end
      end
    end
  end

  -- 4. idle filling: free farms grow the highest-priority crops whose drops aren't full
  -- A crop is full for idle filling as soon as ANY wanted product reaches IDLE_FULL of its drawer slot: waiting for
  -- every product to fill would overfill the fast ones (a full slot backs items up into the farm's output bus, which
  -- then stops the farm), and the headroom takes what the farm makes before it is switched over.
  local function cropFull(id)
    local counted = false
    for _, key in ipairs(crops.dropsOf(id)) do
      if cfg.resources and cfg.resources[key] and (config.resource(key).stop or 0) > 0 then
        counted = true
        if (seeds.productCount(key) or 0) >= IDLE_FULL * config.capacity(key) then return true end
      end
    end
    return not counted -- nothing configured (or only stop = 0 entries) counts as nothing to grow
  end

  local cands = {}
  for id, c in pairs(crops.all()) do
    if not running[id] and not isDisabled(id) and idlePrio[id] and not cropFull(id) and seeds.loadable(id) > 0
       and canSeedFirst(id) and soilFreeAvailable(id) and not soilTakenByOther(id) then
      cands[#cands + 1] = id
    end
  end
  table.sort(cands, function(a, b)
    if idlePrio[a] ~= idlePrio[b] then return idlePrio[a] > idlePrio[b] end
    return a < b
  end)

  local function takeCandidate(tierOfFarm)
    for i, id in ipairs(cands) do
      if not running[id] and fits(tierOfFarm, crops.get(id)) then
                if not soilTakenByOther(id) then return table.remove(cands, i) end
      end
    end
  end

  -- free farms in order of size, largest first, each takes the best candidate it can hold
  table.sort(free, function(a, b)
    if cap[a] ~= cap[b] then return cap[a] > cap[b] end
    return a < b
  end)
  local stillFree = {}
  for _, name in ipairs(free) do
    local id = takeCandidate(tier[name])
    if id and farms.assign(name, id) then
      mark(name, id, "LOADING")
      fs[name].crop = id
      why[id] = "idle filling on " .. name
      log.info("planner: %s -> %s (idle)", name, id)
    else
      stillFree[#stillFree + 1] = name
    end
  end

  -- running crops nobody needs: keep while their drops aren't full, swap or unload when full
  for _, name in ipairs(names) do
    local f = fs[name]
    if f.state == "FARMING" and not touched[name] and not cropNeeded[f.crop] and cropFull(f.crop) then
      if guardOk(cfg, plan, f, name) then
        local id = takeCandidate(tier[name])
        if id then
          local old = f.crop
          if farms.swap(name, id) then
            running[old] = nil
            mark(name, id)
            why[id] = "idle filling on " .. name
            log.info("planner: %s swaps %s -> %s (full)", name, old, id)
          end
        else
          local old = f.crop
          if farms.release(name) then
            running[old] = nil
            plan.lastSwap[name] = now()
            touched[name] = true
            acted = true
            log.info("planner: %s unloads %s (nothing to grow)", name, old)
          end
        end
      end
    end
  end

  for id in pairs(running) do
    if not why[id] then why[id] = "running on " .. running[id] end
  end
  for _, name in ipairs(names) do
    local f = fs[name]
    if f.crop and RUNNING[f.state] and cropNeeded[f.crop] then why[f.crop] = "running on " .. name end
  end

  store.set("plan", plan)
  return acted
end

-- one line: why a crop is or isn't running
function M.explain(cropId)
  local c = crops.get(cropId)
  if not c then return "unknown crop" end
  for _, name in ipairs(farms.list()) do
    local f = farms.get(name)
    if f and f.crop == cropId and f.state ~= "EMPTY" then
      return string.format("%s on %s", string.lower(f.state), name)
    end
  end
  if store.get("paused") then return "planning paused (P on the screen resumes)" end
  if why[cropId] then return why[cropId] end
  local plan = store.get("plan") or {}
  if plan.cropNeeded and plan.cropNeeded[cropId] then return "needed" end
  return "not needed (every resource is above its minimum)"
end

function M.init() end

-- the planner task (main.lua runs M.pass from its own loop instead): after a stock update, at most every 5 s
function M.task()
  rt.on("stock_updated", function() dirty = true end)
  while true do
    if dirty then
      dirty = false
      M.pass()
      rt.sleep(5)
    else
      rt.waitSignal("stock_updated", 5)
    end
  end
end

return M
