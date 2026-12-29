-- Read-only log parser for Real Penalty 4.09.02.
local RP = {}

-- The Python log uses local time with microsecond precision.
local function parse(line)
  local y, m, d, h, min, s, frac, msg = line:match(
    '^Real Penalty %- (%d%d%d%d)%-(%d%d)%-(%d%d) (%d%d):(%d%d):(%d%d)%.(%d+) %- (.+)$')
  if not y then return end
  local session = msg:match('^RP_Main %- New session: (%S+)')
  local track = msg:match('^RP_Main %- Track: (%S+)')
  local cut = msg:match('^Cutting %- _ac_update %- Cutting warning %d+/%d+')
    or msg:match('^Cutting %- _ac_update %- .-penalty for cutting')
  if not (session or track or cut) then return end
  local t = os.time({year=tonumber(y), month=tonumber(m), day=tonumber(d),
    hour=tonumber(h), min=tonumber(min), sec=tonumber(s)})
  return t + tonumber('0.'..frac), session, track, cut
end

function RP.new(track, earliest, onCut)
  return {track = track:lower(), earliest = earliest, onCut = onCut,
    offset = 0, ready = false, racing = false, seen = {}}
end

-- Ignore chat echoes (including car 0) and warnings for other drivers.
-- Wait for a complete line before parsing it.
function RP.read(state, data)
  if #data < state.offset then
    state.offset, state.ready, state.racing = 0, false, false
  end
  while true do
    local endLine = data:find('\n', state.offset + 1, true)
    if not endLine then break end
    local line = data:sub(state.offset + 1, endLine - 1)
    state.offset = endLine
    local t, session, track, cut = parse(line)
    if session then
      state.racing = session == 'Race' and t >= state.earliest
      state.ready = false
    elseif track then
      state.ready = state.racing and track:lower() == state.track
    elseif cut and state.ready and not state.seen[t] then
      state.seen[t] = true
      state.onCut(t)
    end
  end
end

-- Log names follow session_YYYYMMDD_HHMMSS.log. Qualifying and the race
-- can share a file. Ignore files from earlier game sessions.
function RP.poll(state, folder, loadedAt, now)
  if not state.nextScan or now >= state.nextScan then
    state.nextScan = now + 3
    local latest
    for _, name in ipairs(io.scanDir(folder, 'session_*.log') or {}) do
      if name:match('^session_%d%d%d%d%d%d%d%d_%d%d%d%d%d%d%.log$')
          and (not latest or name > latest) then latest = name end
    end
    local path = latest and (folder..'/'..latest)
    if path and path ~= state.path and io.creationTime(path) >= loadedAt - 60 then
      state.path, state.size, state.offset = path, nil, 0
      state.racing, state.ready = false, false
    end
  end
  if not state.path then return false end
  local size = io.fileSize(state.path)
  if not size or size < 1 or size > 8 * 1024 * 1024 then return false end
  if size ~= state.size then
    local data = io.load(state.path)
    if not data then return false end
    RP.read(state, data)
    state.size = size
  end
  return state.ready
end

return RP
