-- Pure Lua 5.1. No game, clock or filesystem dependencies.
local M = {}

local function clamp(n, low, high)
  return math.max(low, math.min(n, high))
end

function M.newRace()
  return {events = {}, points = 0, cuts = 0, hits = 0, scored = 0,
    cooldownUntil = -math.huge, damage = {}, laps = 0, pace = nil}
end

-- A delayed log entry can predate a hit that CSP has already reported.
-- Sort by event time before applying the shared cooldown.
function M.add(race, t, kind)
  local list = race.events
  list[#list + 1] = {time = t, kind = kind}
  table.sort(list, function(a, b)
    if a.time == b.time then return a.kind == 'hit' and b.kind ~= 'hit' end
    return a.time < b.time
  end)
  race.cuts, race.hits, race.points, race.scored = 0, 0, 0, 0
  race.cooldownUntil = -math.huge
  for _, e in ipairs(list) do
    local hit = e.kind == 'hit'
    if hit then race.hits = race.hits + 1 else race.cuts = race.cuts + 1 end
    e.points = 0
    if e.time >= race.cooldownUntil then
      e.points = hit and 4 or 1
      race.points = race.points + e.points
      race.scored = race.scored + 1
      race.cooldownUntil = e.time + 10
    end
  end
end

-- CSP reports body damage in four zones indexed from 0 to 3.
-- Repairs lower the baseline. Count one hit across all affected panels
-- and group successive increases from the same impact.
function M.sampleDamage(race, values, t, enabled)
  local increase = false
  for zone = 0, 3 do
    local prev, value = race.damage[zone], values[zone]
    if prev and value > prev + 0.001 then increase = true end
    race.damage[zone] = value
  end
  if enabled and increase then
    if not race.lastIncrease or t - race.lastIncrease > 0.5 then
      M.add(race, t, 'hit')
    end
    race.lastIncrease = t
  end
end

function M.observeLap(race, count, previousMs)
  if count > race.laps and previousMs > 10000 and previousMs < 3600000 then
    if not race.pace then
      race.pace = previousMs
    elseif previousMs < 1.25 * race.pace then
      race.pace = 0.6 * race.pace + 0.4 * previousMs
    end
  end
  race.laps = math.max(0, count)
end

function M.finishLaps(race, sim, car, session, override)
  if race.finished then return race.laps end
  local minimum = race.laps + 1
  if override > 0 then return math.max(minimum, override) end
  if not sim.isTimedRace and session and not session.isTimedRace
      and session.laps > 0 and session.laps < 1000 then
    return math.max(minimum, session.laps)
  end
  if sim.timeRaceLastLap then return minimum end
  if not race.pace then return nil end
  if sim.sessionTimeLeft <= 0 then
    return math.max(minimum, race.projectedLaps or minimum)
  end
  local extra = (sim.timeRaceAdditionalLap or (session and session.hasAdditionalLap)) and 1 or 0
  local progress = clamp(car.splinePosition, 0, 1)
  local remaining = math.ceil(progress + sim.sessionTimeLeft / race.pace)
  race.projectedLaps = race.laps + math.max(1, remaining) + extra
  return race.projectedLaps
end

-- Empirical break-even rate in points per 100 weighted turns. Higher
-- event thresholds allow more incidents at the same starting SR.
local function breakEven(sr)
  if sr <= 3.50 then return 6 end
  if sr <= 5.00 then return 5 end
  if sr <= 6.50 then return 4.5 end
  if sr <= 8.00 then return 4 end
  return 3.5
end

-- Pass the actual LFM threshold, not a preset or its reciprocal.
-- 1.40 is the offline reference. Online settings are validated separately.
function M.predict(sr, points, turns, threshold, completion)
  if not sr or not turns or turns <= 0 then return nil end
  local cents = math.floor(sr * 100 + 0.5)
  if cents < 100 or cents > 999 then return nil end
  sr = cents / 100
  threshold = threshold or 1.40
  if threshold <= 0 then return nil end
  completion = clamp(completion or 1, 0, 1)
  local ratio = 100 * math.max(0, points) / (turns * threshold * breakEven(sr))
  local adjustment = (math.floor(sr) - 5) * 0.05
  local change
  if ratio < 1 then
    change = (1 - ratio) * 0.35 * (1 - adjustment) * completion
  else
    change = math.max(-1, 1 - ratio) * 0.50 * (1 + adjustment)
  end
  -- The observed clean bonus cutoff lies between 69% and 77% of
  -- the leader's distance, approximately. Its exact value is unknown.
  if points <= 3 and completion >= 0.75 then change = change + 0.10 end
  local magnitude = math.floor(math.abs(change) * 100 + 0.5 + 1e-8)
  local result = cents + (change < 0 and -magnitude or magnitude)
  if cents < 500 and result > 500 then result = result + 25 end
  return clamp(result, 100, 999) / 100
end

-- Apply hypothetical points only to the prediction. Keep the event history intact.
function M.project(sr, race, settings, extraPoints)
  if not settings or not race.target or race.target <= 0 then return nil end
  local turns = race.target * settings.turns * settings.weight
  local distance = math.max(race.target, race.leaderLaps or 0)
  return M.predict(sr, race.points + (extraPoints or 0), turns, settings.threshold, race.target / distance)
end

return M
