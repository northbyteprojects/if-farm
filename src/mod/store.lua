-- store: all state that must survive a reboot, one table saved to /ifarm/state.lua.
local util = require("util")

local store = {}

local PATH = "/ifarm/state.lua"
local state = {}
local dirty = false
-- the text last written (or read): an unchanged state is not written again, so the disk stays quiet (every write
-- plays the hard-disk sound). Only kept up to this size; a bigger state is written whenever it is marked changed.
local KEEP_TEXT = 64 * 1024
local lastText

local function try(path)
  local text = rt.fs:read(path)
  if not text then return nil end
  local v = util.unserialize(text)
  if type(v) == "table" then
    if path == PATH and #text <= KEEP_TEXT then lastText = text end
    return v
  end
end

function store.init()
  -- a crash between writing the .tmp and renaming it leaves the newest state in the .tmp
  local v = try(PATH) or try(PATH .. ".tmp")
  if not v and rt.fs:exists(PATH) then
    pcall(function() rt.fs:rename(PATH, PATH .. ".bad") end)
    log.warn("store: state file unreadable, moved to state.lua.bad")
  end
  state = v or {}
  dirty = false
  return state
end

function store.get(key) return state[key] end

function store.set(key, value)
  state[key] = value
  dirty = true
end

function store.update(key, fn)
  state[key] = fn(state[key])
  dirty = true
end

-- for code that changed a table it got from store.get in place
function store.touch() dirty = true end

local frozen = false
-- after this nothing is written any more (reset.hard writes the new state file itself, then restarts)
function store.freeze() frozen = true end

function store.flush()
  if frozen then return true end
  local ok, text = pcall(util.serialize, state)
  if not ok then
    log.error("store: cannot serialise state: %s", tostring(text))
    return nil, text
  end
  if text == lastText then dirty = false return true end
  local done, err = rt.fs:writeAtomic(PATH, text)
  if not done then
    log.error("store: cannot save state: %s", tostring(err))
    return nil, err
  end
  lastText = #text <= KEEP_TEXT and text or nil
  dirty = false
  return true
end

-- main runs this every 2 s
function store.autosave()
  if dirty then store.flush() end
end

return store
