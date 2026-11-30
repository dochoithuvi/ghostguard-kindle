local path=assert(arg[1])..'/'
local real_dofile=dofile
local allowed=true
local flags={}
local fakefile, failopen, failwrite, failflush
local files={}
local logs={}
local clock=100
local rotation=0
local ui={schedule={},stock=0}
function ui:scheduleIn(t,fn) self.schedule[fn]=t end
function ui:unschedule(fn) self.schedule[fn]=nil end
function ui:nextTick(fn) self:scheduleIn(0,fn) end
function ui:handleInputEvent(ev) self.stock=self.stock+1 end
function ui:sendEvent() end
function ui:getTopmostVisibleWidget() return self end
local stock=ui.handleInputEvent
local input={eventAdjustHook=function() end,cur_slot=0}
function input:registerEventAdjustHook(cb) local old=self.eventAdjustHook; self.eventAdjustHook=function(i,e) old(i,e); cb(i,e) end end
function input:clearTimeouts() end
local native={feedEvent=function() return {'native'} end,dropContacts=function() end}
input.gesture_detector=native
local dev={model='KindleBasic4',input=input,screen={getRotationMode=function() return rotation end,getWidth=function() return 1072 end,getHeight=function() return 1448 end}}
local license={check=function() return allowed,'mock' end}
local ffi={}
local idle=true
-- emulate ARM read-only Goodix query without touching actual devices
function ffi.cdef() end
function ffi.new(t,n) local a={}; for i=0,(n or 128)-1 do a[i]=0 end; return a end
function ffi.string() return 'goodix-ts' end
ffi.C={open=function() return 3 end,close=function() return 0 end,ioctl=function(_,req,a) local nr=req%256; if nr==0x6f then a[0]=0;a[1]=0;a[2]=1 elseif nr==10 then a[1]=idle and -1 or 42; a[2]=-1 end; return 0 end}
local modules={['ui/uimanager']=ui,device=dev,['ui/event']={},['ui/geometry']={},['ui/time']={now=function() clock=clock+1; return clock end,to_ms=function(n) return n*1000 end},['ui/bidi']={},['libs/libkoreader-lfs']={attributes=function(p) return flags[p] or (p=='/dev/input/event1' and true or nil) end,mkdir=function() end},logger={warn=function(...) logs[#logs+1]=table.concat({...},' ') end},ffi=ffi}
for k,v in pairs(modules) do package.loaded[k]=v end
_G.dofile=function(p) if p==path..'license_gate.lua' then return license end return real_dofile(p) end
local oldopen=io.open
io.open=function(p,mode) if p:find('/mnt/us/',1,true) then if failopen then return nil end; local f={write=function(_,s) if failwrite then return nil end; files[#files+1]=s; return true end,flush=function() if failflush then return nil end; return true end,close=function() return true end}; return f end; return oldopen(p,mode) end
local function fresh()
  allowed=true; flags={}; idle=true; rotation=0; failopen=false; failwrite=false; failflush=false; ui.handleInputEvent=stock; ui.schedule={}; ui.stock=0; input.eventAdjustHook=function() end; input.gesture_detector=native; native.feedEvent=function() return {'native'} end
  return real_dofile(path..'global_shield.lua')
end
local function start(s) assert(s:start(0,true)); assert(s.active and s:rawOwned()); assert(s.gate); return s end
local function tick(s) local f=assert(s.monitor); ui.schedule[f]=nil; f() end
local function retry(s) local f=assert(s.retry); ui.schedule[f]=nil; f() end
local function wake(s) local f=assert(s.wake); ui.schedule[f]=nil; f() end
local n=0
local function test(name,f) f(); n=n+1; print('PASS '..name) end
test('log open failure does not prevent protection',function() local s=fresh(); failopen=true; start(s); assert(s.log_failed); ui:handleInputEvent{handler='onGesture'}; assert(ui.stock==0); tick(s); assert(s.active); s:stop('manual_confirmed') end)
test('write failure does not stop protection',function() local s=start(fresh()); failwrite=true; s:log('test'); assert(s.log_failed and not s.file); tick(s); assert(s.active); s:stop('manual_confirmed') end)
test('flush failure does not stop protection',function() local s=start(fresh()); failflush=true; tick(s); assert(s.active and s.log_failed and not s.file); s:stop('manual_confirmed') end)
test('UI replacement bounded recovery and inert stale wrapper',function() local s=start(fresh()); local old=s.wrapper; s.pending={}; local replacement=function(m,e) return old(m,e) end; ui.handleInputEvent=replacement; tick(s); assert(s.active and s.hook_repairs==1 and s.pending==nil and ui.handleInputEvent==s.wrapper); ui:handleInputEvent{handler='onGesture'}; assert(ui.stock==0); ui:handleInputEvent{handler='onKeyPress'}; assert(ui.stock==1); s:stop('manual_confirmed'); assert(ui.handleInputEvent==replacement); ui:handleInputEvent{handler='onGesture'}; assert(ui.stock==2) end)
test('UI conflict stops after 3 repairs',function() local s=start(fresh()); for i=1,4 do ui.handleInputEvent=stock; tick(s) end; assert(not s.active and s.manual_off and s.last_reason=='ui_hook_conflict') end)
test('raw replacement no duplicate registration',function() local s=start(fresh()); local replacement=function() end; input.eventAdjustHook=replacement; tick(s); assert(not s.active and s.manual_off and s.last_reason=='raw_hook_changed'); s.manual_off=false; assert(not s:start(0,true)); assert(input.eventAdjustHook==replacement) end)
test('native replacement keeps UI filter',function() local s=start(fresh()); local replacement=function() return {} end; native.feedEvent=replacement; tick(s); assert(s.active and native.feedEvent==replacement); ui:handleInputEvent{handler='onGesture'}; assert(ui.stock==0); s:stop('manual_confirmed'); assert(native.feedEvent==replacement) end)
test('rotation recovery only after confirmed idle',function() local s=start(fresh()); rotation=1; tick(s); assert(not s.active and s.resume and s.retry and not s.manual_off); rotation=0; idle=false; retry(s); assert(not s.active and s.retry); idle=true; retry(s); assert(s.active and s.last_reason=='retry_restored' and not s.retry); s:stop('manual_confirmed') end)
test('retry bounded when touch active',function() local s=start(fresh()); rotation=1; tick(s); rotation=0; idle=false; for i=1,3 do retry(s) end; assert(not s.active and not s.resume and not s.retry and s.last_reason=='retry_exhausted') end)
test('manual stop cancels stale retry',function() local s=start(fresh()); rotation=1; tick(s); local stale=s.retry; s.manual_off=true; s:stop('manual_confirmed'); rotation=0; stale(); assert(not s.active and not s.retry and not s.resume) end)
test('USB rescue cancels retries',function() local s=start(fresh()); rotation=1; tick(s); flags['/mnt/us/DISABLE_INTENTGATE']=true; retry(s); assert(not s.active and not s.resume and s.manual_off and s.last_reason=='usb_disabled') end)
test('license invalid stops, no retry',function() local s=start(fresh()); allowed=false; tick(s); assert(not s.active and s.manual_off and not s.retry and s.last_reason=='license_invalid') end)
test('double suspend preserves wake intent',function() local s=start(fresh()); s:suspend(); s:onResume(); assert(s.wake); local stale=s.wake; s:suspend(); stale(); assert(not s.active and s.resume); s:onResume(); wake(s); assert(s.active); s:stop('manual_confirmed') end)
test('bounded trial does not turn into continuous session',function() local s=fresh(); assert(s:start(60,false)); rotation=1; tick(s); assert(not s.active and not s.resume and not s.retry) end)
print('PASS '..n..' persistence scenarios')
