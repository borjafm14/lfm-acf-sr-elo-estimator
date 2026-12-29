-- Estimate Elo locally from the starting grid.
-- Keep only expected position, split size and weight.
local E = {}

function E.server(name)
  if type(name) ~= 'string' then return nil end
  local id, group = name:lower():match('^%s*lowfuelmotorsport%.com%s*|%s*(%d+)%s*|%s*(%d+)')
  if not id or #id > 9 or tonumber(id) == 0 or tonumber(group) < 1 then return nil end
  return id, tonumber(group)
end

-- This iRating-inspired model estimates how many drivers will finish
-- ahead by summing each opponent's probability of beating the driver.
local function strength(rating)
  return math.exp(rating * math.log(2) / 1600) - 1
end

function E.build(data, raceID, split, profile)
  if not data or tonumber(data.race_id) ~= tonumber(raceID) then return nil, 'Race data unavailable' end
  local event, splits = data.event, data.splits
  if type(event) ~= 'table' or tonumber(event.sim_id) ~= 3 then return nil, 'Unsupported event' end
  if tonumber(event.team_event) == 1 then return nil, 'Team event' end
  if type(splits) ~= 'table' or type(splits.participants) ~= 'table' then return nil, 'Grid unavailable' end

  local grid, total = nil, 0
  for _, group in ipairs(splits.participants) do
    local entries = group.entries
    if type(entries) ~= 'table' then return nil, 'Incomplete grid' end
    total = total + #entries
    if entries[1] and tonumber(entries[1].split) == split then
      if grid then return nil, 'Duplicate split' end
      grid = entries
    end
  end
  if not grid or (tonumber(splits.driver_count) and total ~= tonumber(splits.driver_count)) then
    return nil, 'Incomplete grid'
  end
  local seen, mine, class = {}, nil, grid[1].car_class
  for _, entry in ipairs(grid) do
    local id = tonumber(entry.user_id)
    if not id or seen[id] or tonumber(entry.split) ~= split then return nil, 'Inconsistent split' end
    seen[id] = true
    if entry.car_class ~= class and tonumber(event.elo_active) ~= 0 then
      return nil, 'Multiclass unsupported'
    end
    if id == tonumber(profile) then mine = entry end
  end
  if not mine then return nil, 'Profile missing from split' end
  local k = tonumber(event.k_factor)
  if tonumber(event.elo_active) == 0 or k == 0 or total < 6 then
    return {n=#grid, k=0}, 'Unranked race'
  end
  if tonumber(event.elo_active) ~= 1 or not k or k <= 0 then return nil, 'Unknown Elo weight' end
  if #grid < 6 then return nil, 'Split too small' end
  local function valid(rating)
    local x = tonumber(rating)
    return x and x > 0 and x < 100000
  end
  if not valid(mine.elo) then return nil, 'Driver Elo unavailable' end
  local own, expected = strength(tonumber(mine.elo)), 1
  for _, entry in ipairs(grid) do
    if not valid(entry.elo) then return nil, 'Missing opponent Elo' end
    if mine ~= entry then
      local rival = strength(tonumber(entry.elo))
      expected = expected + rival / (own + rival)
    end
  end
  return {n=#grid, expected=expected, k=k}, string.format('Split %d · %d drivers',split,#grid)
end

-- Tested on single-class AC grids with K = 1.
-- Use a minimum divisor of eight on smaller ranked grids.
function E.delta(grid, position)
  if not grid or not position or position < 1 or position > grid.n
      or position ~= math.floor(position) then return nil end
  if grid.k == 0 then return 0 end
  local adjustment = (position - grid.n / 2) / 100
  local raw = (grid.expected - position + adjustment) * 200 * grid.k / math.max(8, grid.n)
  return raw < 0 and math.ceil(raw - 0.5) or math.floor(raw + 0.5)
end

return E
