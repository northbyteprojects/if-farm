-- supplies: watches the supply chest through a transposer and warns when screwdrivers, soft mallets or duct tape run low.
-- Only when cfg.supplies.transposer is set (and cfg.supplies.side, the side of the transposer the chest is on).
-- Alerts "supplies:<item>" are raised below cfg.supplies.min[item] and cleared once the chest holds enough again.
local config = require("config")

local M = {}

local EVERY = 30        -- seconds between counts

-- config key, alert text (plural), label test
local ITEMS = {
  { key = "screwdriver", noun = "screwdrivers", test = function(l) return l:find("screwdriver", 1, true) end },
  { key = "softMallet", noun = "soft mallets", test = function(l) return l:find("soft mallet", 1, true) or l:find("soft hammer", 1, true) end },
  { key = "ductTape", noun = "duct tape", test = function(l) return l:find("duct tape", 1, true) end },
}

local cfg
local lastCounts

function M.init(c) cfg = c end

local function resolve(addr)
  if type(component) ~= "table" or not component.list then return nil end
  for a in component.list("transposer") do
    if a == addr or a:sub(1, #addr) == addr then return a end
  end
end

-- { screwdriver = n, softMallet = n, ductTape = n } | nil, err
local function count(addr, side)
  local ok, size = pcall(component.invoke, addr, "getInventorySize", side)
  if not ok then return nil, tostring(size) end
  if type(size) ~= "number" then return nil, "no inventory on side " .. tostring(side) end
  local n = { screwdriver = 0, softMallet = 0, ductTape = 0 }
  for slot = 1, size do
    local ok2, st = pcall(component.invoke, addr, "getStackInSlot", side, slot)
    if ok2 and type(st) == "table" then
      local label = tostring(st.label or st.name or ""):lower()
      for _, it in ipairs(ITEMS) do
        if it.test(label) then n[it.key] = n[it.key] + (st.size or 1) end
      end
    end
  end
  return n
end

-- one count and the alerts that follow; returns the counts or nil
function M.check()
  local c = config.get() or cfg
  local s = c and c.supplies
  if not (s and s.transposer) then return nil end
  if s.side == nil then
    log.alert("supplies:setup", "warn", "supplies.transposer is set but supplies.side is not (the side the chest is on)")
    return nil
  end
  local addr = resolve(s.transposer)
  if not addr then
    log.alert("supplies:setup", "warn", "No transposer " .. tostring(s.transposer) .. " found to watch the supply chest")
    return nil
  end
  local n, err = count(addr, s.side)
  if not n then
    log.alert("supplies:setup", "warn", "Cannot read the supply chest: " .. tostring(err))
    return nil
  end
  log.clear("supplies:setup")
  for _, it in ipairs(ITEMS) do
    local min = (s.min or {})[it.key] or 0
    local id = "supplies:" .. it.key
    if n[it.key] < min then
      log.alert(id, "warn", string.format("Supply chest: %d %s left (minimum %d)", n[it.key], it.noun, min))
    else
      log.clear(id)
    end
  end
  lastCounts = n
  return n
end

function M.counts() return lastCounts end

function M.task()
  while true do
    local ok, err = pcall(M.check)
    if not ok then log.error("supplies: %s", tostring(err)) end
    rt.sleep(EVERY)
  end
end

return M
