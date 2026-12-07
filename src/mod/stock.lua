-- stock: storage facade. Picks the Logistics Pipes or AE2 backend from cfg.storage and keeps the last counts, so the
-- rest of the program never cares which one is in use (ARCHITECTURE.md, "Stock").
--
-- A backend is a table with init(cfg), poll() -> counts | nil, err, send(itemKey, n, farmName) -> ok, err, moved?,
-- dests() -> { [farmName] = true } and check() -> list of problem strings.

local stock = {}

local backend, lastCounts = nil, {}

function stock.init(cfg)
  local kind = cfg.storage or "lp"
  local modname = ({ lp = "stock_lp", ae2 = "stock_ae2" })[kind]
  if not modname then
    log.error("stock: unknown storage '%s' (use \"lp\" or \"ae2\")", tostring(kind))
    backend = nil
    return false
  end
  backend = require(modname)
  backend.init(cfg)
  return true
end

-- main calls this after a valid config save: the backends keep the cfg they were given
function stock.reload(cfg)
  stock.init(cfg)
end

-- Runs inside a task. A failed read keeps the last counts, so one bad poll doesn't empty the planner's view.
function stock.poll()
  if not backend then return lastCounts end
  local counts, err = backend.poll()
  if counts then
    lastCounts = counts
    rt.emit("stock_updated", counts)
  else
    log.warn("stock: poll failed: %s", tostring(err))
  end
  return lastCounts
end

function stock.counts() return lastCounts end

function stock.count(itemKey) return lastCounts[itemKey] or 0 end

-- Third result (AE2 with speed cards): how many items actually went, which can be fewer than n.
function stock.send(itemKey, n, farmName)
  if not backend then return nil, "no storage backend" end
  return backend.send(itemKey, n, farmName)
end

function stock.dests()
  if not backend then return {} end
  return backend.dests()
end

function stock.check()
  if not backend then return { "no storage backend (check cfg.storage)" } end
  return backend.check()
end

return stock
