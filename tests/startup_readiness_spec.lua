-- Actual server script; deterministic scheduler/exports/DB boundaries.
dofile('config.lua');dofile('shared/results.lua')
local routes,threads,exported={},{},{}
local queries,initializations=0,0
GetCurrentResourceName=function() return 'bcc-stashes' end
GetResourceMetadata=function() return 'test' end
CreateThread=function(fn) threads[#threads+1]=fn end
AddEventHandler=function() end
RegisterCommand=function() end
DB={
 awaitReady=function() initializations=initializations+1;return true end,
 exec=function() end,
 query=function()
  queries=queries+1
  return {{id='test',chest_key=next(Config.Chests),x=1,y=2,z=3,heading=4}}
 end}
local inventory={
 Inventory={RegisterForeignKey=function() return {ok=true} end},
 Items={RegisterUsableItem=function() return {ok=true} end}}
exports=setmetatable({
 ['feather-core']={
  RegisterRpc=function(_,name,fn,options)
   assert(not routes[name],'duplicate route registration')
   routes[name]={fn=fn,options=options};return {ok=true}
  end,
  AwaitReady=function() return {ok=true} end},
 ['feather-inventory']={initiate=function() return inventory end}
},{__call=function(_,name,fn) exported[name]=fn end})
dofile('server/main.lua')
local list=assert(routes['stashes.list.v1'],'list route must exist before startup coroutine runs')
assert(#threads==1 and initializations==0 and queries==0)
local pending=list.fn()
assert(not pending.ok and pending.code=='not_ready' and queries==0,'no DB reads or false empty success before setup')
assert(list.options.requireCharacter and list.options.maxCalls==2 and list.options.windowMs==3000)
assert(list.options.validatePayload({}) and not list.options.validatePayload({unexpected=true}))
assert(not exported.GetCapabilities().value.ready)
threads[1]()
assert(initializations==1 and exported.GetCapabilities().value.ready)
local snapshot=list.fn()
assert(snapshot.ok and #snapshot.value==1 and snapshot.value[1].x==1 and queries==1)
local file=assert(io.open('client/main.lua'));local client=file:read('*a');file:close()
assert(client:find('Wait(1600)',1,true) and client:find('GetGameTimer() + 30000',1,true))
print('PASS early route, no pre-ready SQL, initialized snapshot, strict payload/session and bounded rate-safe retry')
