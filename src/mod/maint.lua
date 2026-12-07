-- maint: "needs maintenance" and "switched off" signals from the bundled redstone cable, and the jobs they ask for.
-- Group colour (or plain side) on = the group's hatch needs maintenance; farm offColour (or offSide) on = the
-- controller switched itself off. A plain side is on when getInput(side) > 0.
local config = require("config")
local jobs = require("jobs")
local util = require("util")

local M = {}

local SCAN = 5          -- seconds between reads (also on redstone_changed)
local RESTART_EVERY = 30
local RESTART_TRIES = 3
local OFF_FOR = 5       -- seconds a farm must stay switched off before a restart is asked for: a robot's wake-up kick
                        -- (soft mallet off, then on, jobs.lua) switches it off for about a second, and that is no reason

local groups, off = {}, {}          -- id -> bool, farm -> bool
local prevGroups, prevOff = {}, {}
local lastRestart, restartTries, offSince = {}, {}, {}
local proxyAddr
local perColour = nil               -- nil unknown, true if getBundledInput(side) is not a table here

local function now() return rt.now() end

local function findAddress(cfg)
  if cfg.redstone and cfg.redstone.address then
    return require("util").resolveAddress(cfg.redstone.address, "redstone") or cfg.redstone.address
  end
  if type(component) == "table" and component.list then
    for addr in component.list("redstone") do return addr end
  end
end

-- colours on any side: { [colour 0..15] = true }
local function readColours(addr)
  local on = {}
  for side = 0, 5 do
    local ok, b = pcall(component.invoke, addr, "getBundledInput", side)
    if ok and type(b) == "table" and perColour ~= true then
      perColour = false
      for c = 0, 15 do
        local v = b[c]
        if v == nil then v = 0 end
        if type(v) == "number" and v > 0 then on[c] = true end
      end
    elseif ok then
      -- not a table: ask per colour
      perColour = true
      for c = 0, 15 do
        local ok2, v = pcall(component.invoke, addr, "getBundledInput", side, c)
        if ok2 and type(v) == "number" and v > 0 then on[c] = true end
      end
    end
  end
  return on
end

-- plain signals on any side: { [side 0..5] = true }
local function readSides(addr)
  local on = {}
  for side = 0, 5 do
    local ok, v = pcall(component.invoke, addr, "getInput", side)
    if ok and type(v) == "number" and v > 0 then on[side] = true end
  end
  return on
end

local function colourIndex(c)
  if type(c) == "number" then return c end
  return util.colours[c]
end

local function jobQueued(kind, field, value)
  for _, j in ipairs(jobs.list() or {}) do
    local st = j.status or j.state   -- jobs keeps the job status in .status (.state holds step data)
    local dead = st == "done" or st == "failed" or st == "cancelled"
    if j.kind == kind and j[field] == value and not dead then return true end
  end
  return false
end

function M.state()
  local g, o = {}, {}
  for k, v in pairs(groups) do g[k] = v end
  for k, v in pairs(off) do o[k] = v end
  return { groups = g, off = o }
end

-- one read and all the decisions that follow
function M.scan()
  local cfg = config.get()
  proxyAddr = proxyAddr or findAddress(cfg)
  if not proxyAddr then return end
  local on = readColours(proxyAddr)
  local sideOn = readSides(proxyAddr)
  local farms = require("farms")

  local newGroups, newOff = {}, {}
  for id, g in pairs(cfg.maintGroups or {}) do
    local ci = g.colour ~= nil and colourIndex(g.colour)
    if g.side ~= nil then newGroups[id] = sideOn[g.side] == true
    else newGroups[id] = ci ~= nil and ci ~= false and on[ci] == true end
  end
  for _, fc in ipairs(cfg.farms or {}) do
    local ci = fc.offColour and colourIndex(fc.offColour)
    if fc.offSide ~= nil then newOff[fc.name] = sideOn[fc.offSide] == true
    else newOff[fc.name] = ci ~= nil and ci ~= false and on[ci] == true end
  end
  prevGroups, prevOff = groups, off
  groups, off = newGroups, newOff

  -- rising edge of a group: one maint job unless one is already queued
  for id, v in pairs(groups) do
    if v and not prevGroups[id] and not jobQueued("maint", "group", id) then
      jobs.request{ kind = "maint", group = id, priority = math.huge }
      log.info("maint: group %s needs maintenance", id)
    end
  end

  for _, fc in ipairs(cfg.farms or {}) do
    local name = fc.name
    local needs = fc.maint ~= nil and groups[fc.maint] == true
    local isOff = off[name] == true
    local before = prevOff[name] == true
    local beforeNeeds = fc.maint ~= nil and prevGroups[fc.maint] == true
    if needs ~= beforeNeeds or isOff ~= before then rt.emit("maint_changed", name, needs, isOff) end

    if not isOff then
      restartTries[name] = nil
      offSince[name] = nil
      log.clear("off:" .. name)
    elseif not offSince[name] or now() - offSince[name] < OFF_FOR then
      offSince[name] = offSince[name] or now()     -- looked at again on the next scan (at most SCAN seconds away)
    else
      local f = farms.get(name)
      local running = f and (f.state == "STARTING" or f.state == "FARMING")
      local groupBusy = fc.maint ~= nil and (groups[fc.maint] == true or jobQueued("maint", "group", fc.maint))
      if running and not groupBusy and not jobQueued("restart", "farm", name) then
        local t = lastRestart[name]
        if not t or t > now() or now() - t >= RESTART_EVERY then
          if (restartTries[name] or 0) >= RESTART_TRIES then
            log.alert("off:" .. name, "error", name .. ": switched off and a restart did not help")
          else
            restartTries[name] = (restartTries[name] or 0) + 1
            lastRestart[name] = now()
            jobs.request{ kind = "restart", farm = name, priority = math.huge }
            log.info("maint: %s is switched off, restart requested", name)
          end
        end
      end
    end
  end
end

function M.task()
  -- the task restarts after an error; waitSignal below already wakes on redstone_changed, so nothing to register
  while true do
    local ok, err = pcall(M.scan)
    if not ok then log.error("maint: %s", tostring(err)) end
    rt.waitSignal("redstone_changed", SCAN)
  end
end

return M
