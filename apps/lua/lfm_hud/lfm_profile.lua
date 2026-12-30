-- Optional public GET requests. No credentials or race history required.
local M = {}

function M.valid(id)
  return type(id) == 'string' and #id <= 9 and id:match('^[1-9]%d*$') ~= nil
end

-- Read a single setting as plain text. Never execute or log file contents.
function M.parseEnv(text)
  if type(text) ~= 'string' then return '', 'Missing .env' end
  local id
  text = text:gsub('^\239\187\191', '')
  for line in text:gmatch('[^\r\n]+') do
    local value = line:match('^%s*LFM_USER_ID%s*=%s*(.*)$')
    if value then
      if id ~= nil then return '', 'Duplicate LFM_USER_ID' end
      value = value:gsub('#.*$', ''):gsub('%s+$', '')
      id = value:match('^"(%d*)"$') or value:match("^'(%d*)'$") or value
      if id ~= '' and not M.valid(id) then return '', 'Invalid LFM_USER_ID' end
    end
  end
  if not id or id == '' then return '', 'No LFM_USER_ID set' end
  return id, 'ID loaded from .env'
end

function M.readEnv()
  local path = ac.getFolder(ac.FolderID.Root)..'/apps/lua/lfm_hud/.env'
  local ok, text = pcall(io.load, path)
  if not ok then return '', 'Cannot read .env' end
  return M.parseEnv(text)
end

local function get(path, done)
  local function receive(err, response)
    if (err and err ~= '') or not response then return done(nil, 'network_error') end
    if response.status ~= 200 then
      return done(nil, 'http_'..tostring(tonumber(response.status) or 'unknown'))
    end
    local ok, data = pcall(JSON.parse, response.body)
    if not ok or type(data) ~= 'table' then return done(nil, 'invalid_json') end
    done(data)
  end
  local ok = pcall(function()
    web.get('https://api3.lowfuelmotorsport.com/api/'..path, {Accept='application/json'}, receive)
  end)
  if not ok then done(nil, 'request_failed') end
end

function M.fetch(id, done)
  if not M.valid(id) then return done(nil) end
  get('users/getUserData/'..id..'?with_achievements=true', function(user, reason)
    if not user or tonumber(user.id) ~= tonumber(id) then return done(nil, reason or 'wrong_profile') end
    local sr = tonumber(user.safety_rating)
    if not sr or not (sr >= 1 and sr <= 9.99) then return done(nil, 'invalid_sr') end
    done(math.floor(sr*100+0.5)/100)
  end)
end

function M.fetchGrid(raceID, done)
  if not M.valid(raceID) then return done(nil) end
  get('raceMinified/'..raceID, done)
end

-- raceMinified returns numeric strings for some fields. Bind all three
-- settings to this race, independently of whether it awards Elo.
function M.raceSettings(data, raceID, split, profileID)
  if type(data) ~= 'table' or tonumber(data.race_id) ~= tonumber(raceID) then
    return nil, 'Race data unavailable'
  end
  local track, event = data.track, data.event
  if type(event) ~= 'table' or tonumber(event.sim_id) ~= 3
      or type(track) ~= 'table' or (track.sim_id ~= nil and tonumber(track.sim_id) ~= 3) then
    return nil, 'Missing or incompatible track'
  end
  local turns = tonumber(track.turns)
  local weight = tonumber(track.turn_factor)
  local threshold = tonumber(event.sr_threshold_factor)
  if not turns or turns < 1 or turns > 1000 or turns % 1 ~= 0 then return nil, 'Invalid turn count' end
  if not weight or not (weight > 0 and weight < math.huge) then return nil, 'Invalid track factor' end
  if not threshold or not (threshold > 0 and threshold < math.huge) then return nil, 'Invalid SR threshold' end
  local settings = {turns=turns, weight=weight, threshold=threshold}

  -- The grid includes the starting SR. Keep only the matching driver's
  -- value, so the estimate can survive an unavailable profile endpoint.
  local groups = type(data.splits) == 'table' and data.splits.participants
  for _, group in ipairs(type(groups) == 'table' and groups or {}) do
    local entries = type(group) == 'table' and group.entries
    for _, entry in ipairs(type(entries) == 'table' and entries or {}) do
      if type(entry) == 'table' and tonumber(entry.split) == split
          and tonumber(entry.user_id) == tonumber(profileID) then
        local sr = tonumber(entry.safety_rating)
        if sr and sr >= 1 and sr <= 9.99 then settings.sr = sr end
        return settings
      end
    end
  end
  return settings
end

return M
