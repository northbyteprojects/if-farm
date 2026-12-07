-- lp_request.lua: test 15.2. Can the computer make the request pipe at a farm's input bus deliver chosen items into
-- that bus? The farm's pipe is cabled to the computer with OC cable (Logistics Pipes pipes don't carry the OC network).
--
-- Step 1:  lp_request id                      lists every cabled pipe with its router UUID; note the farm pipe's
-- Step 2:  lp_request <uuid> <item text> <n>  e.g.  lp_request 1234abcd-... "Oak Bonsai Seeds" 8
-- The items should arrive in the farm's input bus (put the farm in Output mode first if you don't want it to load them).
--
-- If the target pipe is not cabled, the script tries to reach it through another cabled pipe (getPipeForUUID). Logistics
-- Pipes only allows that with a CC Remote Control Upgrade in the cabled pipe, which has no recipe in GTNH.

local t = dofile(require("shell").resolve("tlib.lua"))
local args = {...}

t.open("lp_request")

local pipes = t.lppipes()
if #pipes == 0 then t.log("No Logistics Pipes component found. Check the OC cable touches a request pipe.") t.close() return end

if args[1] == "id" or not args[1] then
  for _, p in ipairs(pipes) do
    t.log("logisticspipe component " .. p.address)
    if p.pipe then
      t.log("  router UUID: " .. tostring(t.call(p.pipe, "getRouterUUID")))
      t.log("  request pipe: " .. tostring(p.pipe.makeRequest ~= nil))
    else
      t.log("  getPipe failed: " .. tostring(p.err))
    end
  end
  t.close() return
end

-- a float: Lua 5.3 passes whole numbers to Java as Long, and makeRequest only accepts Double
local uuid, text, amount = args[1], args[2], (tonumber(args[3] or "1") or 1) * 1.0

-- If the target pipe is itself cabled to the computer (the plan: one cabled request pipe per farm), use it directly.
-- Otherwise reach it through another cabled pipe, which needs the CC Remote Control Upgrade (no recipe in GTNH).
local near, far
for _, p in ipairs(pipes) do
  if p.pipe then
    if t.call(p.pipe, "getRouterUUID") == uuid then far = p.pipe elseif not near then near = p.pipe end
  end
end
if far then
  t.log("Target pipe " .. uuid .. " is cabled to the computer: requesting through it directly.")
  near = near or far
else
  if not near then t.log("No usable pipe found.") t.close() return end
  t.log("Target not cabled; reaching it through " .. tostring(t.call(near, "getRouterUUID")))
  local err
  far, err = t.call(near, "getPipeForUUID", uuid)
  if not far then
    t.log("getPipeForUUID gave nothing: " .. tostring(err))
    t.log("A permission error means the cabled pipe has no CC Remote Control Upgrade in it.")
    t.log("Nothing with no error means that UUID is not a pipe on the same network.")
    t.close() return
  end
  t.log("Reached the pipe " .. uuid .. ", methods: " .. table.concat(t.methods(far), ", "))
end

if not text then t.log("Give an item name text and an amount to request something.") t.close() return end

-- find the item identifier on the network
local list, lerr = t.call(near, "getAvailableItems")
if not list then t.log("getAvailableItems failed: " .. tostring(lerr)) t.close() return end
local item, have
for _, pair in pairs(list) do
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
