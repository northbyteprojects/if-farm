-- lp_request.lua: test 15.2. Can the computer ask a Logistics Pipes request pipe it is NOT cabled to (a farm's input
-- bus pipe) to deliver items, by reaching it through the one pipe it is cabled to?
--
-- The pipe the computer is cabled to needs a "CC Remote Control Upgrade" in it (Logistics Pipes refuses getPipeForUUID
-- without one): /give @p LogisticsPipes:item.itemUpgrade 1 40, then right-click the pipe holding it.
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

local uuid, text, amount = args[1], args[2], tonumber(args[3] or "1")

-- the pipe the computer is cabled to (not the target itself, if both happen to be cabled)
local near
for _, p in ipairs(pipes) do
  if p.pipe and p.pipe.getPipeForUUID and t.call(p.pipe, "getRouterUUID") ~= uuid then near = p.pipe break end
end
if not near then t.log("No cabled pipe other than " .. uuid .. " found. Remove the temporary cable only after step 1.") t.close() return end
t.log("Cabled pipe: " .. tostring(t.call(near, "getRouterUUID")))

local far, err = t.call(near, "getPipeForUUID", uuid)
if not far then
  t.log("getPipeForUUID gave nothing: " .. tostring(err))
  t.log("A permission error means the cabled pipe has no CC Remote Control Upgrade in it.")
  t.log("Nothing with no error means that UUID is not a pipe on the same network.")
  t.close() return
end
t.log("Reached the pipe " .. uuid .. " (" .. type(far) .. "), methods: " .. table.concat(t.methods(far), ", "))
local lp = t.call(near, "getLP")
if lp then t.log("  it is: " .. tostring(t.call(lp, "identify", far))) end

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
