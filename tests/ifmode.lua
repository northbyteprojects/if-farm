-- ifmode.lua: test whether an OpenComputers robot can change an Industrial Farm's mode.
--
-- The robot holds a GregTech screwdriver in its tool slot and faces the farm controller.
-- Each robot.use() is a right-click with that screwdriver. GregTech's BaseMetaTileEntity.onRightclick
-- passes a screwdriver click to MTEIndustrialFarm.onScrewdriverRightClick, which moves the mode on:
-- Input -> Farm -> Output -> Input (cropsnh 2.0.142).
--
-- Usage:  ifmode            one click
--         ifmode 3          three clicks, 2 s apart (one full lap: you end on the mode you started on)
--         ifmode 1 sneak    one click while sneaking (only for comparison; a plain click is what we want)

local robot = require("robot")
local component = require("component")
local sides = require("sides")

local args = {...}
local clicks = tonumber(args[1]) or 1
local sneak = args[2] == "sneak"

local function status(label)
  local solid, what = robot.detect()
  local d, why = robot.durability()
  print(label)
  print("  in front: " .. tostring(what))
  -- GregTech tools keep their wear in NBT, so OC may report "tool cannot be damaged": that is fine.
  if d then
    print(string.format("  tool durability: %.3f%%", d * 100))
  else
    print("  tool: " .. tostring(why))
  end
  return d, why
end

local d0, why0 = status("Before:")
if d0 == nil and tostring(why0):find("no tool") then
  print("The tool slot is empty: put a GregTech Screwdriver there first.")
  return
end

for i = 1, clicks do
  -- sides.back = the face of the controller that looks at the robot (OpenComputers never picks it by itself)
  local ok, why = component.robot.use(sides.front, sides.back, sneak)
  print(string.format("Click %d: %s (%s)", i, tostring(ok), tostring(why)))
  if i < clicks then os.sleep(2) end
end

local d1 = status("After:")
if d0 and d1 and d1 < d0 then
  print("Durability went down, so GregTech took the screwdriver click.")
end
print("Now open the farm's GUI and check the mode button (Input / Farm / Output).")
