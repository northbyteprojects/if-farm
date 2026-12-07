-- robot_maint.lua: test 15.5. Can a robot fix a maintenance hatch by right-clicking its front face with a toolbox,
-- and with duct tape?
--
-- Setup: the test robot (inventory upgrade + inventory controller) facing the FRONT face of a maintenance hatch,
-- with a full GregTech toolbox and a duct tape roll in its inventory. A freshly placed maintenance hatch starts with
-- all 6 problems, so break and replace the hatch to get problems to fix. Open the hatch GUI (or look at the
-- controller with a scanner) before and after each run.
--
-- Usage:  robot_maint toolbox    click once with the toolbox (on the hatch face that looks at the robot)
--         robot_maint tape       click once with duct tape
-- The robot puts its screwdriver back in its hand afterwards.

local t = dofile(require("shell").resolve("tlib.lua"))
local component = require("component")
local robot = require("robot")
local sides = require("sides")
local what = (({...})[1] or ""):lower()

t.open("robot_maint_" .. (what ~= "" and what or "none"))
if not component.isAvailable("inventory_controller") then t.log("No inventory controller upgrade found.") t.close() return end
local ic = component.inventory_controller

local match = ({toolbox = {"toolbox", "tool box"}, tape = {"duct tape"}})[what]
if not match then t.log("Say what to click with: robot_maint toolbox  or  robot_maint tape") t.close() return end

local slot
for i = 1, robot.inventorySize() do
  local s = ic.getStackInInternalSlot(i)
  if s then
    local label = tostring(s.label):lower()
    for _, m in ipairs(match) do if label:find(m, 1, true) then slot = i break end end
  end
  if slot then break end
end
if not slot then t.log("No " .. what .. " found in the robot's inventory.") t.close() return end

local _, front = robot.detect()
t.log("In front: " .. tostring(front))
local before = ic.getStackInInternalSlot(slot)
t.log("Using slot " .. slot .. ": " .. tostring(before.size) .. " x " .. tostring(before.label))

robot.select(slot)
local ok, err = ic.equip()              -- swap: the toolbox/tape goes to the hand, the screwdriver to this slot
if not ok then t.log("equip failed: " .. tostring(err)) t.close() return end
-- Click the face of the hatch that looks at the robot (sides.back, relative to the robot). Without that second
-- argument OpenComputers reports the click on the block's far face or its sides, never the near one, and the hatch
-- only accepts clicks on its front.
local used, how = component.robot.use(sides.front, sides.back)
t.log("Click: " .. tostring(used) .. " (" .. tostring(how) .. ")")
ic.equip()                              -- swap back
local after = ic.getStackInInternalSlot(slot)
t.log("Slot " .. slot .. " now: " .. (after and (tostring(after.size) .. " x " .. tostring(after.label)) or "empty"))
t.log("The hatch shows nothing; check the controller (after switching it on, if it was off).")
t.close()
