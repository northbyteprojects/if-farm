-- transposer.lua: tests 15.7 and 15.12. What does a transposer see on each of its six sides: inventories (a farm's
-- input bus, the supply chest) and tanks (a farm's input hatches)?
--
-- Setup: a transposer connected to this computer by OC cable, touching the things to read.
-- Put a few items in the bus or chest and some fluid in the hatch first.
--
-- Usage:  transposer             read every transposer found
--         transposer <address>   read one (first few characters of the address are enough)

local t = dofile(require("shell").resolve("tlib.lua"))
local component = require("component")
local sides = require("sides")
local want = ({...})[1]

t.open("transposer")
local list = t.find("^transposer$")
if #list == 0 then t.log("No transposer found.") t.close() return end

for _, c in ipairs(list) do
  if not want or c.address:sub(1, #want) == want then
    t.log("Transposer " .. c.address)
    local tp = component.proxy(c.address)
    for side = 0, 5 do
      local name = t.call(tp, "getInventoryName", side)
      local size = t.call(tp, "getInventorySize", side)
      local tanks = t.call(tp, "getTankCount", side)
      if name or size or (tanks and tanks > 0) then
        if size then t.log(string.format("  %-6s inventory: %s, %s slots", sides[side], tostring(name), tostring(size)))
        else t.log(string.format("  %-6s (no inventory)", sides[side])) end
        if size and size > 0 then
          local shown = 0
          for slot = 1, size do
            local s = t.call(tp, "getStackInSlot", side, slot)
            if type(s) == "table" then
              shown = shown + 1
              if shown <= 20 then
                t.log(string.format("         slot %3d: %d x %s [%s:%s]", slot, s.size or 0, tostring(s.label), tostring(s.name), tostring(s.damage)))
              end
            end
          end
          t.log(string.format("         %d slots in use%s", shown, shown > 20 and " (first 20 listed)" or ""))
        end
        if tanks and tanks > 0 then
          for i = 1, tanks do
            local f = t.call(tp, "getFluidInTank", side, i)
            if type(f) == "table" then
              local one = f.amount and f or f[1] or f
              t.log(string.format("         tank %d: %s %s / %s mB", i, tostring(one.label or one.name),
                tostring(one.amount), tostring(one.capacity)))
            else
              t.log("         tank " .. i .. ": " .. tostring(f))
            end
          end
        end
      end
    end
  end
end
t.close()
