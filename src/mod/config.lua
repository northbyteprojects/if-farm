-- Load and save /ifarm/config.lua (the user's file) and answer questions about the config in use. See
-- ARCHITECTURE.md "Config". Checking the text is config_check's job, loaded only while a config is read or saved.
local crops = require("crops")

local config = {}

local PATH = "/ifarm/config.lua"
local LAST_GOOD = "/ifarm/config.last-good.lua"

local current   -- the last cfg that passed validation

local DEFAULTS = { drawerStacksPerSlot = 8 * 16, guardMinutes = 1 }   -- the same values as config_check's DEFAULTS

-- config_check.parse, then config_check is dropped again (rt.unload) so its code can be collected
local function parse(text)
  local ok, check = pcall(require, "config_check")
  if not ok then return nil, { { msg = "config checker missing or broken: " .. tostring(check) } } end
  local cfg, errs = check.parse(text)
  if rt.unload then rt.unload("config_check") end
  return cfg, errs
end


function config.read()
  local text, e = rt.fs:read(PATH)
  if not text then return nil, e end
  return text
end

function config.lastGood()
  return rt.fs:read(LAST_GOOD)
end

function config.load(text)
  local fromFile = text == nil
  if fromFile then
    local e
    text, e = config.read()
    if not text then
      return nil, { { msg = "cannot read " .. PATH .. ": " .. tostring(e) } }
    end
  end
  local cfg, errs = parse(text)
  if not cfg then return nil, errs end
  current = cfg
  if fromFile and rt.fs:read(LAST_GOOD) ~= text then
    local ok, e = rt.fs:writeAtomic(LAST_GOOD, text)
    if ok == nil and e then log.warn("config: could not write last-good copy: %s", tostring(e)) end
  end
  return cfg
end

function config.get() return current end

function config.save(text)
  if type(text) ~= "string" then return nil, { { msg = "config text must be a string" } } end
  local cfg, errs = parse(text)
  if not cfg then return nil, errs end
  local ok, e = rt.fs:writeAtomic(PATH, text)
  if ok == nil and e then return nil, { { msg = "could not write " .. PATH .. ": " .. tostring(e) } } end
  local ok2, e2 = rt.fs:writeAtomic(LAST_GOOD, text)
  if ok2 == nil and e2 then log.warn("config: could not write last-good copy: %s", tostring(e2)) end
  current = cfg
  return true
end

-- An item with no entry in resources has stop = 0: nothing is wanted of it. configured says which case it is.
function config.resource(itemKey)
  local r = current and current.resources[itemKey]
  if r then return { min = r.min, stop = r.stop, priority = r.priority, configured = true } end
  return { min = 0, stop = 0, priority = 0, configured = false }
end

function config.capacity(itemKey)
  local it = crops.item(itemKey)
  local drawer = (current and current.drawerStacksPerSlot) or DEFAULTS.drawerStacksPerSlot
  return drawer * ((it and it.stack) or 64)
end

-- Per crop settings with the global guard filled in: { guardMinutes = n, disabled = bool }
function config.crop(id)
  local o = current and current.cropOverrides[id] or {}
  local g = o.guardMinutes
  if g == nil then g = current and current.guardMinutes or DEFAULTS.guardMinutes end
  return { guardMinutes = g, disabled = o.disabled == true }
end

return config
