-- main: wires the modules together, in the order ARCHITECTURE.md gives, and starts their tasks.
-- Every module is loaded with pcall: a missing or broken one is logged and raised as an alert, never fatal.
local cfgModule, cfg
local failed = {}

local function need(name)
  local ok, m = pcall(require, name)
  if ok then return m end
  failed[#failed + 1] = name
  log.error("module %s failed to load: %s", name, tostring(m))
  log.alert("module:" .. name, "error", "module " .. name .. " failed to load: " .. tostring(m):match("^[^\n]*"))
  return nil
end

-- call m.fn(...) if it exists; errors are logged, not raised
local function call(m, name, fn, ...)
  if not m or not m[fn] then return nil end
  local ok, res = pcall(m[fn], ...)
  if not ok then
    log.error("%s.%s failed: %s", name, fn, tostring(res))
    log.alert("module:" .. name, "error", name .. "." .. fn .. " failed: " .. tostring(res):match("^[^\n]*"))
    return nil
  end
  return res
end

-- a task that keeps going whatever its body does
local function loop(name, period, body)
  rt.spawn(name, function()
    while true do
      local ok, err = pcall(body)
      if not ok then log.error("%s: %s", name, tostring(err)) end
      local p = type(period) == "function" and period() or period
      rt.sleep(p)
    end
  end)
end

-- 1. log (global since boot), store
local store = need("store")
call(store, "store", "init")
if store then
  log.load(store.get("alerts"))
  log.onChange = function(list) store.set("alerts", list) end
  rt.every(2, function() store.autosave() end, "store")
end

-- perf: first after the store, so it sees everything (a missing perf module costs nothing but its numbers)
local perf = need("perf")
call(perf, "perf", "start")
local function timed(name, fn, ...)
  if perf and perf.time then return perf.time(name, fn, ...) end
  return fn(...)
end

-- 2. config; first boot copies the example
local fs = rt.fs
-- a failed update leaves its half-fetched copy in /ifarm/new: it only takes room (an update starts it afresh)
if fs:exists("/ifarm/new") then pcall(function() fs:remove("/ifarm/new") end) log.info("main: removed a failed update's /ifarm/new") end
if not fs:exists("/ifarm/config.lua") and fs:exists("/ifarm/config.example.lua") then
  local text = fs:read("/ifarm/config.example.lua")
  if text then fs:write("/ifarm/config.lua", text) log.info("main: copied config.example.lua to config.lua") end
end

local errs
cfgModule = need("config")
if cfgModule then
  local ok, res, e = pcall(cfgModule.load)
  if ok and res then cfg = res
  elseif ok then errs = e or { { msg = "config invalid" } }
  else errs = { { msg = tostring(res) } } end
else
  errs = { { msg = "the config module is missing or broken (see log)" } }
end

local ui = need("ui")

if not cfg then
  for _, e in ipairs(errs) do log.error("config: %s%s", e.line and ("line " .. e.line .. ": ") or "", tostring(e.msg)) end
  log.alert("config", "error", "config.lua is invalid; fix it in the editor")
  call(ui, "ui", "start", { configErrors = errs })
  return
end
log.clear("config")

-- 3. the rest, in contract order
local mods = {}
for _, name in ipairs({ "crops", "stock", "farms", "seeds", "nav", "robots", "jobs", "maint", "supplies", "planner" }) do
  mods[name] = need(name)
end

-- init(cfg) where the contract has one; crops, seeds, jobs, planner need none
for _, name in ipairs({ "stock", "farms", "nav", "robots", "maint", "supplies" }) do
  call(mods[name], name, "init", cfg)
end
call(mods.jobs, "jobs", "init", cfg)
call(mods.planner, "planner", "init", cfg)
call(mods.seeds, "seeds", "init", cfg)

local function pollSeconds() return cfg.pollSeconds or 10 end

-- the stock task: every pollSeconds, or at once when a send needs an item the last read did not keep
if mods.stock then
  rt.spawn("stock", function()
    while true do
      local ok, err = pcall(function() timed("stock.poll", mods.stock.poll) end)
      if not ok then log.error("stock: %s", tostring(err)) end
      rt.waitSignal("stock_poll_now", pollSeconds())
    end
  end)
end

if mods.farms then
  loop("farms", 2, function() timed("farms.tick", mods.farms.tick) end)
end

-- planner: after stock_updated, at most every 5 s
if mods.planner then
  local pending, last = false, -1e9
  rt.on("stock_updated", function() pending = true end)
  loop("planner", 1, function()
    if pending and rt.now() - last >= 5 then
      pending, last = false, rt.now()
      timed("planner.pass", mods.planner.pass)
    end
  end)
end

-- maint watches the bundled cable in its own task (scan every 5 s and on redstone_changed)
if mods.maint and mods.maint.task then
  rt.spawn("maint", function()
    while true do
      local ok, err = pcall(mods.maint.task)
      if not ok then log.error("maint.task: %s", tostring(err)) end
      rt.sleep(5)
    end
  end)
end

-- supplies counts the tools and tape in the supply chest through a transposer (does nothing without one)
if mods.supplies and mods.supplies.task then
  rt.spawn("supplies", function()
    while true do
      local ok, err = pcall(mods.supplies.task)
      if not ok then log.error("supplies.task: %s", tostring(err)) end
      rt.sleep(5)
    end
  end)
end

if mods.jobs and mods.jobs.task then
  rt.spawn("jobs", function()
    while true do
      local ok, err = pcall(mods.jobs.task)
      if not ok then log.error("jobs.task: %s", tostring(err)) end
      rt.sleep(5)
    end
  end)
end

-- the editor tells main nothing, so watch config.save: a valid save re-reads the config and tells the modules
local save = cfgModule.save
cfgModule.save = function(...)
  local a, b = save(...)
  if a then
    cfg = cfgModule.get() or cfg
    for name, m in pairs(mods) do
      if m.reload then call(m, name, "reload", cfg) end
    end
    rt.emit("config_reloaded")
  end
  return a, b
end

call(ui, "ui", "start", {})
log.info("main: started, %d modules failed", #failed)
