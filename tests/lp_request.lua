-- lp_request.lua: test 15.2. Can the computer ask a Logistics Pipes request pipe it is NOT cabled to (a farm's input
-- bus pipe) to deliver items, by reaching it through the one pipe it is cabled to?
--
-- Step 1, find the farm pipe's UUID: run a temporary OC cable to the request pipe touching the farm's input bus, run
--   lp_request id
-- and note the UUID it prints (it is also saved in the log). Remove that temporary cable again.
--
-- Step 2, with only the usual cable (to some other request pipe on the same network):
--   lp_request <uuid> <item name text> <amount>
--   e.g.  lp_request 1234abcd-... "Oak Bonsai Seeds" 8
-- The items should arrive in the farm's input bus (put the farm in Output mode first if you don't want it to load them).

local t = dofile(require("shell").resolve("tlib.lua"))
local component = require("component")
local args = {...}

t.open("lp_request")

local near
for _, c in ipairs(t.find("logistic")) do
  if component.methods(c.address).getPipeForUUID then near = component.proxy(c.address) break end
end
if not near then t.log("No Logistics Pipes component with getPipeForUUID found.") t.close() return end

if args[1] == "id" or not args[1] then
  for _, c in ipairs(t.find("logistic")) do
    t.log(c.type .. "  component " .. c.address)
    t.log("  router UUID: " .. tostring(t.call(component.proxy(c.address), "getRouterUUID")))
  end
  t.close() return
end

local uuid, text, amount = args[1], args[2], tonumber(args[3] or "1")
local far, err = t.call(near, "getPipeForUUID", uuid)
if not far then t.log("getPipeForUUID failed: " .. tostring(err)) t.close() return end
t.log("Reached the pipe " .. uuid .. " (" .. type(far) .. ")")
local lp = t.call(near, "getLP")
if lp then t.log("  it is: " .. tostring(t.call(lp, "identify", far))) end

if not text then t.log("Give an item name text and an amount to request something.") t.close() return end

-- find the item identifier on the network
local list = t.call(near, "getAvailableItems")
local item, have
for _, pair in pairs(list or {}) do
  local it = t.call(pair, "getValue1")
  local name = it and t.call(it, "getName")
  if name and tostring(name):lower():find(text:lower(), 1, true) then item, have = it, t.call(pair, "getValue2") break end
end
if not item then t.log("Nothing on the network matches '" .. text .. "'.") t.close() return end
t.log("Requesting " .. amount .. " x " .. tostring(t.call(item, "getName")) .. " (network has " .. tostring(have) .. ")")

local res = table.pack(t.call(far, "makeRequest", item, amount))
t.log("makeRequest returned " .. res.n .. " value(s):")
for i = 1, res.n do
  local v = res[i]
  if type(v) == "table" then t.dump(v, 3, "  ", i) else t.log("  " .. i .. " = " .. tostring(v)) end
end
t.log("Now check the farm's input bus.")
t.close()
