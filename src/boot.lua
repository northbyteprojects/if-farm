-- boot: called by the EEPROM as boot(fsAddress). Loads fs and rt by hand, sets the globals, starts main, runs the loop.
-- Anything that escapes is shown, written to /ifarm/crash.txt, and the machine restarts after a key press.
local address = ...
local ROOT = "/ifarm/"

local function slurp(path)
  local h = component.invoke(address, "open", path, "rb")
  if not h then error("cannot open " .. path, 0) end
  local parts = {}
  while true do
    local d = component.invoke(address, "read", h, math.huge)
    if not d then break end
    parts[#parts + 1] = d
  end
  component.invoke(address, "close", h)
  return table.concat(parts)
end

local function bootLoad(rel)
  local path = ROOT .. rel
  local fn, err = load(slurp(path), "=" .. path, "t", _ENV)
  if not fn then error(err, 0) end
  return fn()
end

local function fatal(err)
  local text = "if-farm crashed:\n" .. tostring(err)
  if debug and debug.traceback then text = debug.traceback(text, 2) end
  return text
end

local function start()
  local fsmod = bootLoad("src/lib/fs.lua")
  local rtmod = bootLoad("src/lib/rt.lua")
  local fsObject = fsmod.new(address)
  rtmod.install(fsObject, fsmod, ROOT)
  rt = rtmod
  require = rtmod.require
  log = require("log")
  log.info("boot: runtime up, uptime %.1f s, %d KB free", computer.uptime(), computer.freeMemory() // 1024)
  require("main")
  rt.run()
end

local ok, err = xpcall(start, fatal)
if not ok then
  local text = tostring(err)
  if rt and rt.print then
    rt.noConsole = false
    rt.print(text .. "\n\nPress a key to restart.")
  else
    -- runtime never came up: write plainly to the first screen
    local gpu, scr = component.list("gpu")(), component.list("screen")()
    if gpu and scr then
      pcall(component.invoke, gpu, "bind", scr)
      local y = 1
      for line in (text .. "\n"):gmatch("(.-)\n") do
        pcall(component.invoke, gpu, "set", 1, y, line:sub(1, 80))
        y = y + 1
      end
    end
  end
  pcall(function()
    component.invoke(address, "makeDirectory", ROOT)
    local h = component.invoke(address, "open", ROOT .. "crash.txt", "wb")
    component.invoke(address, "write", h, text)
    component.invoke(address, "close", h)
  end)
  while true do
    local name = computer.pullSignal()
    if name == "key_down" then break end
  end
  computer.shutdown(true)
end
