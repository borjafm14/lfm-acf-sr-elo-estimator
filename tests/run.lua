-- Run lua tests/run.lua from the project root. All test inputs are synthetic.
package.path = 'apps/lua/lfm_hud/?.lua;'..package.path
local Core, RP = require('lfm_core'), require('lfm_rp')
local checks = 0
local function check(condition, name)
  assert(condition, name)
  checks = checks + 1
end

local r = Core.newRace()
Core.add(r, 20, 'hit')
Core.add(r, 11, 'cut')
check(r.points == 1 and r.hits == 1, 'out-of-order event delivery')
Core.add(r, 21, 'hit')
check(r.points == 5 and r.scored == 2, 'exactly ten seconds after the last incident')
Core.add(r, 25, 'cut')
check(r.points == 5 and r.cooldownUntil == 31, 'ignored events do not extend the cooldown')
Core.add(r, 11, 'hit')
check(r.points == 8, 'body damage wins an exact tie')

r = Core.newRace()
local function sample(a,b,t,enabled)
  Core.sampleDamage(r, {[0]=a,b,0,0}, t, enabled)
end
sample(4,2,1,true)
check(r.points == 0, 'pre-existing damage')
sample(7,4,2,true)
sample(8,4,2.1,true)
check(r.points == 4 and r.hits == 1, 'two zones over several samples')
sample(0,0,10,true)
sample(3,0,15,false)
sample(3,0,16,true)
check(r.hits == 1, 'repairs and pit box')
sample(3,1,17,true)
check(r.points == 8, 'new impact')

check(not Core.predict(0,0,200), 'missing SR')
check(not Core.predict(4,0,0), 'missing turn count')
check(Core.predict(4.99,0,200) > 5.25, 'bonus for crossing 5')
check(Core.predict(9.98,0,200) == 9.99, 'upper bound')
check(Core.predict(1.01,100,100) == 1, 'lower bound')
check(Core.predict(6,3,200) - Core.predict(6,4,200) >= 0.099, 'clean finish bonus')
check(Core.predict(6,6,240) > Core.predict(6,6,100), 'race distance')
check(Core.predict(7.50,5,200) == 7.67, 'synthetic baseline')
check(Core.predict(7.50,8,200) == 7.59, 'more incidents reduce the gain')
check(Core.predict(7.50,4,200,1.4) == 7.70, 'event threshold')
check(Core.predict(5.5,6,150,1) == 5.54, 'reference threshold')
check(Core.predict(5.5,6,150,1.3) == 5.61, 'intermediate threshold')
check(Core.predict(5.5,6,150,1.4) == 5.63, 'larger threshold lowers incident rate')
check(Core.predict(5.5,6,255,1.3) == 5.71, 'weighted turn count')
check(Core.predict(5.5,6,150,1.3,0.8) == 5.59, 'scale gains for a lapped driver')
check(Core.predict(5.5,12,150,1,0.8) == Core.predict(5.5,12,150,1), 'no discount on losses')
check(Core.predict(5,2,200,1.4) == 5.40, 'no second crossing boost at SR 5')
check(Core.predict(3.2,0,100,1,0.5) == 3.39, 'no clean bonus at half distance')
check(Core.predict(5.5,0,100,1,0.70) == 5.75, 'short race without a clean bonus')
check(Core.predict(5.5,0,100,1,0.75) == 5.86, 'estimated clean bonus boundary')
check(not Core.predict(5.5,6,150,0), 'zero denominator')
check(not Core.predict(nil,5,200), 'pending SR request')
for sr = 1,9 do
  local last = 10
  for p = 0,60 do
    local pred = Core.predict(sr,p,150)
    assert(pred <= last, 'additional points must not improve the projection')
    last = pred
  end
end

r = Core.newRace()
local sim = {isTimedRace=true, sessionTimeLeft=225000}
local car = {splinePosition=0.1}
check(not Core.finishLaps(r,sim,car,nil,0), 'no lap time available')
Core.observeLap(r,1,90000)
check(Core.finishLaps(r,sim,car,nil,0) == 4, 'timed race')
check(Core.finishLaps(r,sim,car,{hasAdditionalLap=true},0) == 5, 'additional lap')
sim.sessionTimeLeft = -200
check(Core.finishLaps(r,sim,car,nil,0) == 5, 'timer expired with laps pending')
sim.isTimedRace = false
check(Core.finishLaps(r,sim,car,{laps=9},0) == 9, 'fixed distance')
check(Core.finishLaps(r,sim,car,nil,12) == 12, 'manual distance')
r.finished = 100
check(Core.finishLaps(r,sim,car,nil,12) == 1, 'finish')

local function line(s,msg)
  return ('Real Penalty - 2026-03-16 12:00:%02d.120000 - %s\r\n'):format(s,msg)
end
local epoch = os.time({year=2026,month=3,day=16,hour=12,min=0,sec=0})
local header = line(1,'RP_Main - New session: Race')..line(1,'RP_Main - Track: spa')
local cut = 'Cutting - _ac_update - Cutting warning 1/5 - Norm.pos: 0.42'
local data = line(0,'RP_Main - New session: Qualify')..line(0,cut)..header
  ..line(3,'RP_Main - Cutting warning - car_id: 0 - driver name: X')
  ..line(4,'RP_Main - Cutting warning - car_id: 12 - driver name: X')
  ..line(5,cut)..line(20,'Cutting - _ac_update - 20 sec. penalty for cutting - Lap: 6')
local times = {}
local reader = RP.new('spa',epoch,function(t) times[#times+1]=t end)
RP.read(reader, data:sub(1,-2))
check(#times == 1 and math.abs(times[1]-epoch-5.12)<0.001, 'driver, session and incomplete line')
RP.read(reader,data)
RP.read(reader,data)
check(#times == 2, 'no duplicate penalties')
RP.read(reader,header)
RP.read(reader,data)
check(#times == 2, 'truncated log')
local wrong = RP.new('acu_sepang',epoch,error)
RP.read(wrong,data)
check(not wrong.ready, 'wrong track')
local old = RP.new('spa',epoch+60,error)
RP.read(old,data)
check(not old.ready, 'stale session')

-- Run the app with simulated CSP and Real Penalty data.
local seconds, draw, click, slots, srSlots = 0, {}, nil, {}, {}
local origTime = os.time
os.time = function(d) if d then return origTime(d) end return epoch + seconds end
os.preciseClock = function() return seconds end
local log = header
local diagnostics, fallback, denied = '', {}, false
io.open = function(path, mode)
  assert(path == 'test/logs/lfm_hud.log')
  if denied then return nil, 'access denied' end
  assert(mode == 'ab' or mode == 'wb')
  if mode == 'wb' then diagnostics = '' end
  return {
    write=function(file,line) diagnostics = diagnostics..line return file end,
    close=function() return true end
  }
end
io.scanDir = function() return {'session_20260316_120000.log','session_20260101_121212.log'} end
io.creationTime = function(path) assert(path:match('20260316')) return epoch end
local env
io.load = function(path)
  if path == 'test/apps/lua/lfm_hud/.env' then return env end
  assert(path:match('%.log$'), 'unexpected file access')
  return log
end
io.fileSize = function(path) return path == 'test/logs/lfm_hud.log' and #diagnostics or #log end
local function nop() end
local function vector(...) return {...} end
rgbm,vec2 = vector,vector
ui = {drawRectFilled=nop, setCursor=nop, drawLine=nop, setNextItemWidth=nop,
  Alignment={Center=0},
  dwriteDrawTextClipped=function(t,size,a,b,h,v,color)
    assert(a[1]>=0 and b[1]<=496 and a[2]>=0 and b[2]<=120 and h==0 and v==0)
    draw[t]=true
    if a[1]==0 then return end
    local row=a[2]<60 and srSlots or slots
    local slot=row[a[1]] or {}
    row[a[1]]=slot
    if a[2]==5 or a[2]==61 then slot.title=t else slot.value,slot.size=t,size end
  end,
  inputText=function(_,value) return value end,
  button=function(caption) return click == caption end,
  slider=function(_,v) return v,false end,
  dwriteDrawText=function(t) draw[t]=true end}
sim = {currentSessionIndex=1,raceSessionType=2,isSessionStarted=true,timeToSessionStart=0}
car = {damage={[0]=0,0,0,0},isConnected=true,lapCount=0,lapTimeMs=0,previousLapTimeMs=0}
local start
ac = {SessionType={Race=3},FolderID={Root=1,Logs=7},
  log=function(msg) fallback[#fallback+1]=msg end,
  getTrackID=function() return 'spa' end, getTrackFullID=function() return 'spa/GP' end,
  getFolder=function(id) return id==7 and 'test/logs' or 'test' end, getCar=function() return car end,
  getSim=function() return sim end, getSession=function() return {laps=8} end,
  storage=function(t) if t.sr then t.sr=6 end return t end,
  onSessionStart=function(fn) start=fn end}
script = {}
require('lfm_hud')
local function frame(t,button)
  seconds, draw, click, slots, srSlots = t, {}, button, {}, {}
  script.update(0.016)
  script.windowMain()
  local n = 0
  for _ in pairs(draw) do n=n+1 end
  assert(n <= 22 and draw['INC PTS'] and srSlots[88].title=='Δ SR EST.', 'HUD fields')
  assert(slots[88].title:find('Δ ELO EST.',1,true) and slots[88].size==32 and srSlots[88].size==32,
    'emphasize both current estimates')
  if srSlots[88].value=='--' then assert(not srSlots[204] and not srSlots[420]) end
  if slots[88].value=='--' then assert(not slots[204] and not slots[420]) end
end
frame(0)
check(draw['--'],'qualifying')
script.windowSettings()
check(draw['Manual SR'],'separate settings window')
sim.currentSessionIndex,sim.raceSessionType = 2,3
start()
sim.timeToSessionStart = 1000
frame(2)
check(draw['--'],'starting grid')
sim.timeToSessionStart=0
frame(3)
check(draw['0'] and draw['+0.43'] and not draw['6.43'],'race start')
for i,expected in ipairs({'+0.40','+0.36','+0.33','+0.19'}) do
  local slot=srSlots[204+(i-1)*72]
  check(slot.value==expected and slot.size==20 and slot.title=='+'..i..(i==1 and ' PT' or ' PTS'),
    'full SR projection including the clean bonus cutoff')
end
log = log..line(5,cut)
frame(6)
check(draw['1'] and draw['INC PTS'],'local track limit warning')
check(srSlots[88].value=='+0.40' and srSlots[420].value=='+0.16','move SR scenarios with actual points')
car.damage[0]=10
frame(9)
check(draw['1'] and not draw['5'],'cooldown across incident types')
car.damage[1]=7
frame(16)
check(draw['5'] and draw['+0.16'],'collision after cooldown')
check(srSlots[88].value=='+0.16','actual contact matches the previous four-point scenario')
sim.isReplayActive=true
car.damage[0]=40
frame(28)
check(draw['--'] and not draw['5'],'replay')
sim.isReplayActive=false
car.damage[0]=10
car.isRaceFinished,car.lapCount=true,8
frame(30)
log = log..line(27,cut)..line(32,cut)
car.damage[0]=25
frame(33)
check(draw['6'] and draw['+0.12'],'finish and late log write')
start()
car.lapCount,car.isRaceFinished=0,false
frame(50)
check(draw['0*'] and draw['--'],'restarted race without a new log')
-- Profile lookup with a stubbed HTTP client.
local Profile = require('lfm_profile')
local calls, reply, fetched = 0, nil, nil
web = {get=function(url,headers,cb)
  calls=calls+1
  assert(url=='https://api3.lowfuelmotorsport.com/api/users/getUserData/123?with_achievements=true')
  cb(nil,reply)
end}
JSON = {parse=function(body)
  if body == 'bad' then error('malformed JSON') end
  return body
end}
local function read(id,body,code)
  reply={body=body,status=code or 200}
  Profile.fetch(id,function(v) fetched=v end)
  return fetched
end
check(not read('../') and calls==0,'reject a nonnumeric ID')
check(not read('123','bad'),'invalid JSON response')
check(not read('123',{id=999,safety_rating=5.1}),'wrong profile')
check(not read('123',{id=123,safety_rating=10}),'out-of-range value')
check(not read('123',{id=123,safety_rating=4},429),'no retries after rate limiting')
check(read('123',{id=123,safety_rating='7.25'})==7.25,'valid response')
check(Profile.readEnv()=='','missing file selects offline mode')
check(Profile.parseEnv('LFM_USER_ID=')=='','empty ID')
check(Profile.parseEnv('# LFM_USER_ID=123\nANOTHER_KEY=456')=='','ignore comments and other keys')
check(Profile.parseEnv('LFM_USER_ID=0')=='','zero is invalid')
check(Profile.parseEnv('LFM_USER_ID=../123')=='','invalid characters')
check(Profile.parseEnv('LFM_USER_ID=123\nLFM_USER_ID=456')=='','ambiguous configuration')
check(Profile.parseEnv('LFM_USER_ID="123"  # comment')=='123','double quotes')
check(Profile.parseEnv("LFM_USER_ID='123'")=='123','single quotes')
env='\239\187\191# Driver\r\n LFM_USER_ID = 123  \r\n'
check(Profile.readEnv()=='123','UTF-8 BOM, whitespace and Windows newlines')
local oldStorage=ac.storage
ac.storage=function(t)
  assert(t.profileID == nil, 'never persist the ID in CSP storage')
  return oldStorage(t)
end
package.loaded.lfm_hud=nil
require('lfm_hud')
log=line(51,'RP_Main - New session: Race')..line(51,'RP_Main - Track: spa')
calls=0
frame(51)
frame(52)
check(draw['+0.42'] and calls==1,'one lookup per race using the fetched SR')
ac.storage=oldStorage
script.windowSettings()
check(draw['ID loaded from .env'] and not draw['123'], 'hide profile ID in settings')
click='Go offline'
script.windowSettings()
frame(53)
script.windowSettings()
check(calls==1 and draw['Manual SR'], 'manual override cancels automatic mode')
click='Reload .env'
script.windowSettings()
frame(54)
check(calls==2 and draw['+0.42'], 'reload local file and refresh')
env='LFM_USER_ID=bad'
click='Reload .env'
script.windowSettings()
frame(55)
check(calls==2, 'invalid ID does not trigger a request')
env='LFM_USER_ID=123'
click='Reload .env'
script.windowSettings()
frame(56)
check(calls==3, 'restore a valid ID')

local Elo = require('lfm_elo')
local rid,split = Elo.server('lowfuelmotorsport.com | 123456|2')
check(rid=='123456' and split==2,'race and split detection')
check(not Elo.server('example.invalid | 123456|2') and not Elo.server(nil),'unrelated server')
local entries={}
for i=1,8 do entries[i]={user_id=i==1 and 123 or i,elo=1500,split=2,car_class='GT4'} end
local event={sim_id=3,elo_active=1,k_factor='1.00'}
local payload={race_id=123456,event=event,splits={driver_count=9,
  participants={{entries={{user_id=50,elo=7000,split=1}}},{entries=entries}}}}
local function settings() return Profile.raceSettings(payload,rid,split,'123') end
check(not settings(),'missing track data')
payload.track={turns='15', turn_factor='1.70',sim_id=3}
check(not settings(),'missing threshold')
event.sr_threshold_factor='1.30'
entries[1].safety_rating='5.50'
local auto=settings()
check(auto.turns==15 and auto.weight==1.7 and auto.threshold==1.3,'numeric strings from LFM')
check(auto.sr==5.5 and Profile.raceSettings(payload,rid,1,'123').sr==nil,'SR comes from the right split')
check(Core.project(auto.sr,{target=10,points=6},auto)==5.71,'apply each factor exactly once')
local scenario={target=10,points=3}
for i,expected in ipairs({5.63,5.57,5.52,5.44}) do
  check(Core.project(5.5,scenario,{turns=10,weight=1,threshold=1.4},i)==expected,
    'scenarios across the break-even point')
end
check(scenario.points==3,'hypothetical points never change the race')
check(Core.project(5.5,{target=10,leaderLaps=12,points=6},auto)==5.67,'observed leader distance')
check(not Profile.raceSettings(payload,'999',split,'123'),'discard settings for another race')
payload.track.turns=0
check(not settings(),'zero turns')
payload.track.turns=15
payload.track.turn_factor='invalid'
check(not settings(),'invalid track weight')
payload.track.turn_factor=1.7
event.sr_threshold_factor=0
check(not settings(),'invalid SR threshold')
event.sr_threshold_factor=1.3
event.sim_id=1
check(not settings(),'ignore a different simulator')
event.sim_id=3
local function grid() return Elo.build(payload,rid,split,'123') end
local equal=grid()
check(equal and equal.n==8 and equal.expected==4.5,'select the second split')
check(Elo.delta(equal,1)==87 and Elo.delta(equal,8)==-87,'first and last with equal ratings')
check(not Elo.delta(equal,0) and not Elo.delta(equal,9),'position out of range')
check(not Elo.build(payload,rid,1,'123'),'profile in a different split')
check(not Elo.build(payload,'999',split,'123'),'response for a different race')
entries[3].elo=nil
check(not grid(),'missing rating disables projection')
entries[3].elo=1500
entries[3].car_class='GT3'
check(not grid(),'avoid mixing car classes')
entries[3].car_class='GT4'
event.elo_active=0
check(Elo.delta(grid(),2)==0,'unranked event')
check(settings().threshold==1.3,'SR metadata is independent of Elo eligibility')
event.elo_active=1
payload.splits.driver_count=10
check(not grid(),'incomplete grid')
payload.splits.driver_count=9
local short={race_id=42,event=event,splits={participants={{entries={}}}}}
for i=1,5 do short.splits.participants[1].entries[i]=entries[i] end
check(Elo.delta(Elo.build(short,'42',2,'123'),1)==0,'five entries')
short.splits.participants[1].entries[6]=entries[6]
check(Elo.delta(Elo.build(short,'42',2,'123'),1)==62,'reduced weight for six entries')
local previous=math.huge
for i=1,8 do
  local change=Elo.delta(equal,i)
  assert(change<previous,'improving position must increase Elo')
  previous=change
end

-- Exercise deferred callbacks without a network connection.
local pending={}
ac.getServerName=function() return 'lowfuelmotorsport.com | 123456|2' end
web.get=function(url,headers,cb)
  if url:find('/raceMinified/',1,true) then
    assert(url=='https://api3.lowfuelmotorsport.com/api/raceMinified/123456')
    pending[#pending+1]=cb
  else cb(nil,reply) end
end
sim.isOnlineRace=true
log=''
car.racePosition=1
start()
frame(60)
check(#pending==1 and not draw['+87'],'waiting for grid data')
start()
frame(61)
pending[1](nil,{status=200,body=payload})
frame(62)
check(not draw['+87'] and #pending==2,'discard a stale response')
pending[2](nil,{status=200,body=payload})
frame(63)
check(draw['+87'] and draw['0*'],'Elo works independently of RP')
local values={'+87','+62','+37','+13','-12','-37','-62','-87'}
for position=1,8 do
  car.racePosition=position
  frame(63)
  for i,x in ipairs({204,276,88,348,420}) do
    local p=position+i-3
    local slot=slots[x]
    if values[p] then
      local title='P'..p..(i==3 and ' · Δ ELO EST.' or '')
      check(slot and slot.title==title and slot.value==values[p] and slot.size==(i==3 and 32 or 20),
        'correct finish position and total Elo change')
    else
      check(not slot,'leave invalid positions blank')
    end
  end
end
car.racePosition=0
frame(63)
check(slots[88].value=='--' and not slots[276] and not slots[348],'invalid position hides alternatives')
car.racePosition=8
frame(64)
check(draw['-87'] and #pending==2,'position change requires no new request')
car.isRaceFinished=true
frame(65)
car.racePosition=1
frame(66)
check(draw['-87'] and slots[88].value=='-87' and slots[204].value=='-37' and not slots[348],
  'freeze the range at the finish')
sim.isReplayActive=true
frame(67)
check(not draw['-87'],'hide Elo in replays')
sim.isReplayActive,car.isRaceFinished,car.lapCount=false,false,0
start()
log=line(58,'RP_Main - New session: Race')..line(58,'RP_Main - Track: spa')
frame(70)
check(draw['--'] and not draw['+0.42'],'wait for race data instead of applying offline settings')
pending[3](nil,{status=200,body=payload})
frame(71)
check(draw['+0.45'] and draw['+87'],'use starting grid SR without manual configuration')
check(srSlots[420].value=='+0.23' and slots[420].value=='+37','independent online SR and Elo scenarios')
script.windowSettings()
check(draw['Automatic settings from LFM'] and not draw['Turns per lap'],'online settings are read-only')
check(draw['Turns per lap   15     Track factor   1.70'] and draw['SR threshold factor   1.30'],
  'online data takes priority over local layout defaults')
start()
frame(72)
payload.track=nil
pending[4](nil,{status=200,body=payload})
frame(73)
check(draw['+87'] and draw['--'] and not draw['+0.45'],'no settings carried over between races')
check(diagnostics:find('startup version=0.7.0',1,true) and #fallback==0,'file logging enabled')
check(diagnostics:find('rp status=ready') and diagnostics:find('rp status=waiting_for_race'),'RP transitions')
check(diagnostics:find('hit race_s=') and diagnostics:find('cut race_s=') and diagnostics:find('finish laps=8'),
  'incident and finish diagnostics')
check(diagnostics:find('grid status=stale') and diagnostics:find('metadata turns=15')
  and diagnostics:find('hud live=true sr=true elo=true'),'grid and HUD transitions')
local steady = #diagnostics
for i=1,100 do frame(74) end
check(steady==#diagnostics, 'no messages for unchanged frames')
start()
frame(75)
pending[5](nil,{status=429,body='private payload'})
check(diagnostics:find('grid status=http_429'),'rate limit diagnosis')
start()
frame(76)
pending[6]('https://private.example/123456',nil)
check(diagnostics:find('grid status=network_error'),'connection error diagnosis')
event.elo_active=0
car.racePosition=4
start()
frame(77)
pending[7](nil,{status=200,body=payload})
frame(78)
check(slots[204].value=='0' and slots[88].value=='0' and slots[420].value=='0',
  'unranked projections remain zero')
local Logger=require('lfm_log')
Logger.failure('rp','C:/Users/private/lfm_rp.lua:88: attempt to index private')
check(diagnostics:find('stage=rp at=lfm_rp.lua:88 kind=index',1,true),'sanitized error location')
for _,secret in ipairs({'private','123456','123','7.25','5.50','1500','http://','https://','Real Penalty -'}) do
  check(not diagnostics:find(secret,1,true),'sensitive content in diagnostics')
end
diagnostics=string.rep('x',512*1024)
package.loaded.lfm_log=nil
Logger=require('lfm_log')
Logger.event('rollover')
check(#diagnostics<100 and diagnostics:find('rollover'),'bounded log size')
denied=true
Logger.event('denied')
Logger.event('still_running')
check(#fallback==3 and fallback[3]:find('still_running'),'CSP log fallback after file error')
package.loaded.lfm_log=nil
Logger=require('lfm_log')
io.open=nil
io.load=function(path) assert(path=='test/logs/lfm_hud.log') return diagnostics end
io.save=function(path,data) assert(path=='test/logs/lfm_hud.log') diagnostics=data return true end
Logger.event('save_only')
check(diagnostics:find('rollover') and diagnostics:find('save_only'),'CSP whole-file API')
local oldCar=ac.getCar
ac.getCar=function() error('lfm_hud.lua:21: attempt to index private',0) end
check(not pcall(script.update,0.016) and diagnostics:find('error stage=update at=lfm_hud.lua:21',1,true)
  and not diagnostics:find('private'),'record a callback failure and propagate it to CSP')
ac.getCar=oldCar
print('OK - '..checks..' checks and 549 SR monotonicity cases')
