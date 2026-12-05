-- robot_nav.lua: test 15.3. Does the navigation upgrade report the robot's position, and do moves fail cleanly
-- against blocks?
--
-- Setup: the test robot with a navigation upgrade (crafted with a map of this area) and OpenOS.
--
-- Usage:  robot_nav           position and facing only
--         robot_nav f 5       up to 5 moves forward, then back to the start
--         robot_nav u 3       up to 3 moves up, then back down (shows where the flight height limit stops it)
--         robot_nav d 3       up to 3 moves down, then back up

local t = dofile(require("shell").resolve("tlib.lua"))
local component = require("component")
local robot = require("robot")
local sides = require("sides")
local args = {...}

t.open("robot_nav")
if not component.isAvailable("robot") then t.log("Run this on a robot.") t.close() return end
if not component.isAvailable("navigation") then t.log("No navigation upgrade found.") t.close() return end
local nav = component.navigation

local COMPASS = {[2] = "north", [3] = "south", [4] = "west", [5] = "east"}
local function where(label)
  local x, y, z = nav.getPosition()
  local f = nav.getFacing()
  if x then
    t.log(string.format("%-10s x=%s y=%s z=%s facing=%s", label, tostring(x), tostring(y), tostring(z), tostring(COMPASS[f] or f)))
  else
    t.log(string.format("%-10s position unavailable: %s (facing=%s)", label, tostring(y), tostring(COMPASS[f] or f)))
  end
end

t.log("Navigation range: " .. tostring(nav.getRange()))
where("start")

local dir, n = args[1], tonumber(args[2] or "0")
local go = ({f = robot.forward, u = robot.up, d = robot.down})[dir]
local back = ({f = robot.back, u = robot.down, d = robot.up})[dir]
if go and n > 0 then
  local moved = 0
  for i = 1, n do
    local ok, why = go()
    if ok then moved = moved + 1 where("move " .. i) else t.log("move " .. i .. " refused: " .. tostring(why)) break end
  end
  for i = 1, moved do
    local ok, why = back()
    if not ok then t.log("return step " .. i .. " refused: " .. tostring(why)) break end
  end
  where("end")
end
t.close()
