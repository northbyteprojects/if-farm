-- redstone_watch.lua: test 15.11. Does a farm's Wireless Maintenance Detector, through an Advanced Redstone Receiver
-- on the same frequency, reach the computer as a redstone (or bundled colour) signal?
--
-- Setup: Wireless Maintenance Detector on a controller face other than the front; Advanced Redstone Receiver
-- (External) on the same frequency, on a GregTech block (e.g. a machine hull) next to this computer's Redstone I/O
-- block or redstone card side, either directly or through ProjectRed wire into a bundled cable.
-- Then make maintenance problems appear: break and replace the farm's maintenance hatch (a new one has all 6).
--
-- Usage:  redstone_watch          watch for 120 s and print every change
--         redstone_watch 300      watch for 300 s

local t = dofile(require("shell").resolve("tlib.lua"))
local component = require("component")
local computer = require("computer")
local sides = require("sides")
local colors = require("colors")
local seconds = tonumber(({...})[1] or "120")

t.open("redstone_watch")
local list = t.find("^redstone$")
if #list == 0 then t.log("No redstone card or Redstone I/O block found.") t.close() return end

local function read(rs)
  local state = {}
  for side = 0, 5 do
    state[sides[side]] = rs.getInput(side)
    local ok, b = pcall(rs.getBundledInput, side)
    if ok and type(b) == "table" then
      for c = 0, 15 do state[sides[side] .. "/" .. colors[c]] = b[c] end
    elseif rs.getBundledInput then
      for c = 0, 15 do
        local ok2, v = pcall(rs.getBundledInput, side, c)
        if ok2 and type(v) == "number" then state[sides[side] .. "/" .. colors[c]] = v end
      end
    end
  end
  return state
end

local devices, last = {}, {}
for i, c in ipairs(list) do
  devices[i] = component.proxy(c.address)
  last[i] = read(devices[i])
  t.log("Redstone component " .. c.address .. " now:")
  local on = {}
  for k, v in pairs(last[i]) do if v and v > 0 then on[#on + 1] = k .. "=" .. v end end
  table.sort(on)
  t.log("  signals on: " .. (#on > 0 and table.concat(on, ", ") or "none"))
end

t.log("Watching for " .. seconds .. " s ...")
local stop = computer.uptime() + seconds
while computer.uptime() < stop do
  os.sleep(0.5)
  for i, rs in ipairs(devices) do
    local now = read(rs)
    for k, v in pairs(now) do
      if v ~= last[i][k] then
        t.log(string.format("%7.1f s  %s  %s: %s -> %s", seconds - (stop - computer.uptime()), list[i].address:sub(1, 8), k, tostring(last[i][k]), tostring(v)))
      end
    end
    last[i] = now
  end
end
t.log("Done.")
t.close()
