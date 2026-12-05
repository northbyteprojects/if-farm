-- robot_inv.lua: tests 15.4 and 15.6. What can a robot read about the items it carries: wear, IC2 charge, and the
-- NBT inside a toolbox (which tools are in it, and their charge)?
--
-- Setup: the test robot with an inventory upgrade and an inventory controller upgrade. Put in its inventory:
-- a GregTech toolbox with all its tools, a soldering iron that is partly drained, a charged battery in the toolbox's
-- battery slot, some solder; plus a loose battery and a duct tape roll if you have them.
--
-- Usage:  robot_inv              list every slot, with the full NBT of anything that has some
--         robot_inv watch 120    every 15 s for 120 s, show every "charge" value found (15.4: does the iron recharge?)

local t = dofile(require("shell").resolve("tlib.lua"))
local component = require("component")
local robot = require("robot")
local args = {...}

t.open(args[1] == "watch" and "robot_inv_watch" or "robot_inv")
if not component.isAvailable("inventory_controller") then t.log("No inventory controller upgrade found.") t.close() return end
local ic = component.inventory_controller

local function tagOf(stack)
  if not stack.tag then return nil, "no tag field (NBT reading off, or item has no NBT)" end
  local ok, raw = pcall(t.gunzip, stack.tag)
  if not ok then return nil, "gunzip failed: " .. tostring(raw) end
  local ok2, v = pcall(t.nbt, raw)
  if not ok2 then return nil, "NBT parse failed: " .. tostring(v) end
  return v
end

-- every key called "charge" (any case) anywhere in a tree, with its path
local function charges(v, path, out)
  out = out or {}
  if type(v) == "table" then
    for k, x in pairs(v) do
      local p = path .. "/" .. tostring(k)
      if type(x) ~= "table" and tostring(k):lower():find("charge") then out[#out + 1] = p .. " = " .. tostring(x) end
      charges(x, p, out)
    end
  end
  return out
end

local d, why = robot.durability()
t.log("Tool slot: " .. (d and string.format("durability %.2f%%", d * 100) or tostring(why)))

local function scan(full)
  for slot = 1, robot.inventorySize() do
    local s = ic.getStackInInternalSlot(slot)
    if s then
      local line = string.format("slot %2d: %d x %s [%s:%s]", slot, s.size or 0, tostring(s.label), tostring(s.name), tostring(s.damage))
      if s.maxDamage and s.maxDamage > 0 then line = line .. string.format(" wear %d/%d", s.damage or 0, s.maxDamage) end
      if s.charge then line = line .. string.format(" charge %s/%s", tostring(s.charge), tostring(s.maxCharge)) end
      if s.tag then line = line .. " +NBT" end
      t.log(line)
      if s.tag then
        local v, err = tagOf(s)
        if not v then t.log("    " .. err)
        elseif full then t.dump(v, 7, "    ")
        else for _, c in ipairs(charges(v, "")) do t.log("    " .. c) end end
      end
    end
  end
end

if args[1] == "watch" then
  local total = tonumber(args[2] or "120")
  for i = 0, total, 15 do
    t.log("-- after " .. i .. " s")
    scan(false)
    if i + 15 <= total then os.sleep(15) end
  end
else
  scan(true)
end
t.close()
