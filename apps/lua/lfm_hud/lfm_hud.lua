local Log = require('lfm_log')
Log.event('startup', 'version=0.5.1')
local Core = require('lfm_core')
local RP = require('lfm_rp')
local Profile = require('lfm_profile')
local Elo = require('lfm_elo')

local track = ac.getTrackID()
local defaults = {spa=19, acu_sepang=15, zw_croft=16, zandvoort2023=13, adelaide2021=14,
  mugello=15, grobnik=16, vir=18, ks_nurburgring=17, fn_imola=19, rt_sonoma=12,
  monza=11, fn_barcelona=14, road_atlanta2018=11, vhe_hockenheim=14, ks_red_bull_ring=10}
local config = ac.storage({sr=0}, 'lfm_hud.settings.')
local profileID, profileSource = Profile.readEnv()
Log.event('config', profileSource)
local inputID, fetchedSR, requestedAt, serial = '', nil, nil, 0
local profileStatus = profileID == '' and 'Manual' or 'Ready for race start'

local function fetchProfile()
  local id = profileID
  serial = serial + 1
  local request = serial
  fetchedSR, requestedAt = nil, os.time()
  if id == '' then profileStatus = 'Manual' return end
  profileStatus = 'Fetching LFM profile...'
  Log.event('profile', 'status=requested')
  Profile.fetch(id, function(sr, reason)
    if serial ~= request then return Log.event('profile', 'status=stale') end
    Log.event('profile', 'status='..(reason or 'ok'))
    fetchedSR = sr
    profileStatus = sr and 'LFM Safety Rating updated' or 'Profile unavailable. Refresh or go offline.'
  end)
end

local layout = ac.storage({corners=defaults[track:lower()] or 0},
  'lfm_hud.track.'..ac.getTrackFullID('_')..'.')
local logDir = ac.getFolder(ac.FolderID.Root)..'/apps/python/RealPenalty/logs'
local loadedAt = os.time()
local base, tick, lastSecond = loadedAt, os.preciseClock(), loadedAt
local race, reader, sessionKey, lastPoll, rpOnline
local manualLaps = 0

local function automatic(sim)
  return profileID ~= '' and sim.isOnlineRace
end

local function activeSettings(sim)
  if automatic(sim) then return race.settings end
  if layout.corners > 0 then return {turns=layout.corners, weight=1, threshold=1.4} end
end

-- Align the fractional part of the CSP clock with the log timestamps.
local function clock()
  local second, precise = os.time(), os.preciseClock()
  if second ~= lastSecond then
    tick, base, lastSecond = precise, second, second
  end
  return base + math.min(0.999, precise - tick)
end

local function reset(now, key)
  race, lastPoll, rpOnline, sessionKey = Core.newRace(), -math.huge, false, key
  if key then Log.event('session', 'index/type='..key) end
  reader = RP.new(track, now - 20, function(t)
    if race.start and t >= race.start - 0.2 and t <= (race.finished or math.huge) then
      Core.add(race, t, 'cut')
      Log.event('cut', string.format('race_s=%.3f points=%d', t - race.start, race.points))
    end
  end)
end

local restart = false
ac.onSessionStart(function() restart = true end)
reset(loadedAt, nil)

local function isRace(sim)
  return sim.raceSessionType == ac.SessionType.Race
end

-- One race lookup supplies both the grid and the SR parameters.
-- Discard responses from previous profiles and sessions.
local function requestGrid(sim, now)
  local id = profileID
  if id == '' or not sim.isOnlineRace or race.gridRequest then return end
  if race.nextLookup and now < race.nextLookup then return end
  local raceID, split = Elo.server(ac.getServerName())
  if not raceID then
    if not race.nextLookup then Log.event('grid', 'status=unrecognized_server') end
    race.gridStatus, race.nextLookup = 'Unrecognized LFM server', now + 3
    return
  end
  local request = {}
  race.gridRequest, race.gridStatus = request, 'Fetching grid...'
  Log.event('grid', 'status=requested')
  Profile.fetchGrid(raceID, function(data, failure)
    if race.gridRequest ~= request or profileID ~= id then return Log.event('grid', 'status=stale') end
    if failure then Log.event('grid', 'status='..failure) end
    local valid, settings, reason = pcall(Profile.raceSettings, data, raceID, split, id)
    if valid then
      race.settings, race.settingsError = settings, reason
    else
      Log.failure('settings', settings)
      race.settingsError = 'Unexpected race format'
    end
    local ok, grid, status = pcall(Elo.build, data, raceID, split, id)
    if ok then
      race.grid, race.gridStatus = grid, status
    else
      Log.failure('grid', grid)
      race.gridStatus = 'Unexpected grid format'
    end
    local s = race.settings
    Log.event('metadata', s and string.format('turns=%d weight=%.2f threshold=%.2f grid_sr=%s',
      s.turns, s.weight, s.threshold, tostring(s.sr ~= nil)) or race.settingsError)
    Log.event('elo', race.grid and string.format('drivers=%d k=%g',race.grid.n,race.grid.k) or race.gridStatus)
  end)
end

local function selectProfile(id, source)
  Log.event('config', source)
  profileID, profileSource, inputID = id, source, ''
  race.settings, race.settingsError = nil, nil
  race.grid, race.gridRequest, race.gridStatus, race.nextLookup = nil, nil, nil, nil
  fetchProfile()
end

function script.update(dt)
  local sim, car = ac.getSim(), ac.getCar(0)
  if not car or sim.isReplayActive or sim.isReplayOnlyMode or sim.isPaused then return end
  local now = clock()
  local key = tostring(sim.currentSessionIndex)..'/'..tostring(sim.raceSessionType)
  if restart or key ~= sessionKey then
    if race.start then manualLaps = 0 end
    restart = false
    reset(now, key)
  end
  if not isRace(sim) then return end
  requestGrid(sim, now)
  if not race.requested then
    race.requested = true
    if profileID ~= '' and (not requestedAt or os.time() - requestedAt > 60) then
      fetchProfile()
    end
  end
  if not race.start and (not sim.isSessionStarted or sim.timeToSessionStart > 0) then
    race.sawGrid = true
  elseif not race.start and not car.isRaceFinished then
    race.start = now
    race.partial = not race.sawGrid and (car.lapCount > 0 or car.lapTimeMs > 15000)
    Log.event('start', 'partial='..tostring(race.partial)..' automatic='..tostring(automatic(sim))
      ..' timed='..tostring(sim.isTimedRace))
  end

  if not race.finished then
    local active = race.start ~= nil and car.isConnected and not car.isInPit
    local hits, laps, target = race.hits, race.laps, race.target
    Core.sampleDamage(race, car.damage, now, active)
    if hits ~= race.hits then
      Log.event('hit', string.format('race_s=%.3f points=%d', now - race.start, race.points))
    end
    if race.start then
      race.position = car.racePosition
      Core.observeLap(race, car.lapCount, car.previousLapTimeMs)
      if car.isRaceFinished then race.finished = now end
      race.target = Core.finishLaps(race, sim, car, ac.getSession(sim.currentSessionIndex),
        automatic(sim) and 0 or manualLaps)
      -- Completed leader laps are a lower bound until the finish.
      race.leaderLaps = math.max(0, sim.leaderLapCount or 0)
      if race.finished or laps ~= race.laps or target ~= race.target then
        Log.event(race.finished and 'finish' or 'distance', string.format(
          'laps=%d projected=%s leader=%d points=%d',race.laps,tostring(race.target),race.leaderLaps,race.points))
      end
    end
  end
  if race.start and now - lastPoll >= 0.5 and now <= (race.finished or math.huge) + 10 then
    lastPoll = now
    local ok, ready = pcall(RP.poll, reader, logDir, loadedAt, now)
    rpOnline = ok and ready or false
    local state = not ok and 'error' or rpOnline and 'ready' or
      (not reader.path and 'missing_file' or not reader.racing and 'waiting_for_race' or 'waiting_for_track')
    if race.rpState ~= state then
      race.rpState = state
      Log.event('rp', 'status='..state)
      if not ok then Log.failure('rp', ready) end
    end
  end
end

local ink = rgbm(0.045, 0.070, 0.105, 0.95)
local line = rgbm(0.175, 0.225, 0.285, 1)
local white = rgbm(0.96, 0.98, 1, 1)
local muted = rgbm(0.67, 0.75, 0.82, 1)
local mint = rgbm(0.29, 0.92, 0.73, 1)
local amber = rgbm(1, 0.74, 0.34, 1)
local coral = rgbm(1, 0.46, 0.39, 1)
local fmt = string.format

local function label(x, y, text, size, color)
  ui.dwriteDrawText(text, size, vec2(x,y), color or white)
end

local function button(x,y,w,caption)
  ui.setCursor(vec2(x,y))
  return ui.button(caption, vec2(w,22))
end

local function adjust(y, name, value, low, high, step, format)
  label(12, y+1, name, 13, muted)
  ui.setCursor(vec2(141,y))
  ui.setNextItemWidth(124)
  local v, changed = ui.slider('##'..name, math.max(low,value), low, high, format)
  if button(271,y,29,'-##'..name) then v, changed = v-step, true end
  if button(305,y,29,'+##'..name) then v, changed = v+step, true end
  if changed then
    return math.max(low, math.min(high, math.floor(v/step+0.5)*step))
  end
  return value
end

function script.windowSettings()
  local sim = ac.getSim()
  local status = not race.start and 'Waiting for race start' or
    (race.partial and 'Late start · partial data' or
    (rpOnline and 'Real Penalty connected' or 'Real Penalty log unavailable'))
  label(12, 8, status, 14, rpOnline and mint or amber)
  if profileID == '' then
    local sr = adjust(37, 'Manual SR', config.sr, 1, 9.99, 0.01, '%.2f')
    if sr ~= config.sr then config.sr = sr end
  elseif race.settings and race.settings.sr then
    label(12, 38, 'Starting SR from the LFM grid', 13, mint)
  else
    label(12, 38, profileStatus, 13, fetchedSR and mint or amber)
  end
  if automatic(sim) then
    local s = race.settings
    if s then
      label(12,65,fmt('Turns per lap   %d     Track factor   %.2f',s.turns,s.weight),14,white)
      label(12,93,fmt('SR threshold factor   %.2f',s.threshold),14,white)
      label(12,121,race.target and fmt('Projected laps   %d',race.target) or 'Waiting for race distance',14,muted)
      label(12,151,'Automatic settings from LFM',13,mint)
    else
      label(12,70,race.settingsError or 'Waiting for LFM race data',14,amber)
      label(12,99,'SR projection needs verified race settings.',13,muted)
    end
  else
    local corners = adjust(65, 'Turns per lap', layout.corners, 0, 200, 1, '%.0f')
    if corners ~= layout.corners then layout.corners = corners end
    manualLaps = adjust(93, 'Total laps', manualLaps, 0, 300, 1, '%.0f')
    label(12,122,'Offline settings · 0 laps selects automatic distance',12,muted)
    local help = 'Enter your LFM ID for automatic race settings.'
    if profileID ~= '' then help = 'Race settings load when you join LFM.'
    elseif config.sr < 1 then help = 'Enter your SR or load your LFM profile.'
    elseif layout.corners < 1 then help = 'Set the number of turns for this layout.' end
    label(12, 153, help, 12, amber)
  end
  if button(12,180,102,'Reload .env') then selectProfile(Profile.readEnv()) end
  if button(121,180,103,'Refresh') and profileID ~= '' then
    selectProfile(profileID, profileSource)
  end
  if button(231,180,103,'Go offline') then selectProfile('', 'Offline this session') end
  label(12,209,'LFM ID',13,muted)
  ui.setCursor(vec2(102,208))
  ui.setNextItemWidth(116)
  inputID = ui.inputText('##profile',inputID)
  if button(231,208,103,'Use ID') then
    if Profile.valid(inputID) then
      selectProfile(inputID,'Temporary LFM ID')
    else
      inputID = ''
      profileSource = 'Invalid ID. No changes made.'
    end
  end
  label(12,237,profileSource,13,muted)
  local gridInfo = profileID == '' and 'LFM ID required'
    or race.gridStatus or 'Waiting for an LFM race'
  label(12,260,'Elo   '..gridInfo,13,race.grid and mint or muted)
end

local function deltaColor(value)
  if value == nil then return muted end
  if value == 0 then return white end
  return value > 0 and mint or coral
end

function script.windowMain()
  local sim = ac.getSim()
  local live = isRace(sim) and race.start and not sim.isReplayActive and not sim.isReplayOnlyMode
  local partial = live and (not rpOnline or race.partial)
  local delta
  if live and not partial and race.target then
    local s = activeSettings(sim)
    local initial = profileID == '' and config.sr or (s and s.sr) or fetchedSR
    local sr = Core.project(initial, race, s)
    if sr then delta = math.floor((sr - initial) * 100 + 0.5) / 100 end
  end

  local elo = live and Elo.delta(race.grid, race.position) or nil
  local srReady, eloReady = delta ~= nil, elo ~= nil
  if race.srReady ~= srReady or race.eloReady ~= eloReady or race.live ~= live then
    Log.event('hud', 'live='..tostring(live)..' sr='..tostring(srReady)..' elo='..tostring(eloReady))
    race.srReady, race.eloReady, race.live = srReady, eloReady, live
  end
  ui.drawRectFilled(vec2(0,0), vec2(322,66), ink, 7)
  ui.drawLine(vec2(96,10),vec2(96,56),line,1)
  ui.drawLine(vec2(211,10),vec2(211,56),line,1)
  label(13,5,'INC PTS',12,muted)
  label(110,5,'Δ SR EST.',12,muted)
  label(225,5,'Δ ELO EST.',12,muted)
  local points = live and (tostring(race.points)..(partial and '*' or '')) or '--'
  label(12,19,points,31,partial and amber or white)
  label(109,19,delta and fmt('%+.2f',delta) or '--',31,deltaColor(delta))
  local eloText = elo == nil and '--' or (elo == 0 and '0' or fmt('%+d',elo))
  label(224,19,eloText,31,deltaColor(elo))
end

-- Preserve CSP's normal error handling and record a shareable location.
local function traced(stage, callback)
  return function(...)
    local ok, err = pcall(callback, ...)
    if not ok then
      Log.failure(stage, err)
      error(err, 0)
    end
  end
end

script.update = traced('update', script.update)
script.windowMain = traced('hud', script.windowMain)
script.windowSettings = traced('settings', script.windowSettings)
