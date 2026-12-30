-- Event log for debugging. Pass only local labels, flags and counters.
-- Never pass raw HTTP data, server names, RP lines or exception messages.
local Log = {}
local started = os.preciseClock()
local path, size, disabled
local limit = 512 * 1024

local function append(line)
  if not path then
    path = ac.getFolder(ac.FolderID.Logs)..'/lfm_hud.log'
    size = math.max(0, io.fileSize(path) or 0)
  end
  local reset = size + #line > limit
  local file = io.open and io.open(path, reset and 'wb' or 'ab')
  if not file then
    -- Some CSP builds only expose the whole-file API.
    local previous = not reset and size > 0 and io.load(path) or ''
    assert(io.save(path, previous..line))
    size = #previous + #line
    return
  end
  local written = file:write(line)
  local closed = file:close()
  assert(written and closed)
  size = (reset and 0 or size) + #line
end

function Log.event(name, details)
  local line = string.format('+%.3f %s %s\n', os.preciseClock() - started, name, details or '')
  if not disabled then
    if pcall(append, line) then return end
    disabled = true
    pcall(ac.log, 'LFM HUD file logging unavailable')
  end
  pcall(ac.log, 'LFM HUD '..line)
end

-- Report a source location and error category without exposing arguments.
function Log.failure(stage, err)
  local msg = type(err) == 'string' and err or ''
  local source = msg:match('(lfm_%a+%.lua:%d+):') or 'unknown'
  local kind = msg:match('attempt to (%a+)') or 'exception'
  Log.event('error', 'stage='..stage..' at='..source..' kind='..kind)
end

return Log
