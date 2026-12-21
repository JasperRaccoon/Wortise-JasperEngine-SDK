-- Tiny deterministic frame queue for running the public module with standard Lua.
-- tests/engine.py also exercises the real Jasper bridge and Play loop.
package.path = "lua/?.lua;" .. package.path
local mock = dofile("plugins/native/Wortise/mocks/Wortise.lua")
local queue, listeners, nextId = {}, {}, 0
local function drain()
    while #queue > 0 do table.remove(queue, 1)() end
end
Native = {}
function Native.has(name, method) return name == "Wortise" and type(mock[method]) == "function" end
function Native.callAsync(name, method, args, callback, options)
    assert(Native.has(name, method) and #args == 1)
    assert(options.thread == "main" and options.timeout > 0)
    local call = {done=false}
    function call:isDone() return self.done end
    queue[#queue+1] = function()
        local result, message, code = mock[method](args[1], call)
        call.done = true
        callback(result, message, code)
    end
    return call
end
function Native.on(name, channel, handler)
    assert(name == "Wortise" and channel == "event")
    nextId = nextId + 1
    listeners[nextId] = handler
    return nextId
end
function Native.off(id) listeners[id] = nil end
function Native.emitMock(name, channel, payload)
    assert(name == "Wortise" and channel == "event")
    queue[#queue+1] = function() for _, fn in pairs(listeners) do fn(payload) end end
end

local W = require("wortise")
assert(W.available() and W.version == "1.2.0")
local rows = {}
local listener = W.on(function(e)
    assert(not e.appKey and not e.adUnitId and e.type)
    rows[#rows+1] = e
end)
local function run(method, arg, expectedError)
    local value, called
    local function cb(result, message, code)
        assert(not called and code == expectedError, method .. " " .. tostring(code))
        if expectedError then assert(result == nil and message) end
        value, called = result, true
    end
    local call
    if arg == nil then call = W[method](cb) else call = W[method](arg, cb) end
    assert(not called and not call:isDone())
    drain()
    assert(called and call:isDone())
    return value
end

assert(run("status").mock and not run("status").sdkReady)
run("initialize", {appKey="editor", mock=true, test=1}, "bad_args")
run("initialize", {appKey="editor", mock=true, maxAdContentRating="bad"}, "bad_args")
run("initialize", {appKey="editor"}, "mock_disabled")
run("initialize", {appKey="editor", mock=true, test=false}, "mock_disabled")
run("wait", nil, "not_initialized")
local config = {appKey="editor", mock=true, test=true}
assert(run("initialize", config).ready and not config.op)
assert(run("initialize", config).ready and run("wait").ready)
run("initialize", {appKey="changed", mock=true}, "already_initialized")
run("load", {slot="one", format="banner"}, "consent_required")
assert(not run("getConsent").finished)
assert(not run("requestConsent").shown)
assert(run("getConsent").finished)
run("getUserData", nil, "privacy_restricted")
run("setUserData", {}, "privacy_restricted")
assert(run("clearUserData"))
assert(run("requestTracking").status == "restricted")
assert(not run("requestLocation").fine)
run("load", {slot="one", format="bad"}, "bad_args")
run("load", {slot="one", format="banner", size="inline", collapsible=true}, "bad_args")
run("load", {slot="one", format="banner", size="custom", height=5}, "bad_args")
run("load", {slot="one", format="banner", adUnitId="test-rewarded"}, "bad_args")
run("load", {slot="one", format="interstitial", mockOutcome="lateReward"}, "bad_args")
run("load", {slot="one", format="interstitial", autoReload=true}, "bad_args")
run("load", {slot="one", format="banner", position="far"}, "bad_args")
run("requestConsent", {edit=true, force=true}, "bad_args")
run("show", "missing", "unknown_slot")
local total = 0
for format, unit in pairs(W.testUnits) do
    total = total + 1
    local q = {format=format, slot=format, adUnitId=unit, op="destroyAll"}
    assert(run("load", q).loaded and q.op == "destroyAll")
    assert(run("isLoaded", format))
    run("load", q, "busy")
    assert(run("show", format))
    if format == "banner" or format == "native" then
        assert(run("state", format).showing)
        if format == "native" then assert(run("assets", format).headline) end
        if format == "banner" then
            run("pause", format)
            assert(run("state", format).paused)
            run("resume", format)
            assert(not run("state", format).paused)
            W.setRefresh(format, 0)
            drain()
            assert(not run("state", format).autoRefreshEnabled)
        end
        assert(run("hide", format))
    else
        assert(not run("isLoaded", format))
        run("show", format, "not_loaded")
        if format == "appOpen" then
            assert(not run("tryToShow", format))
            assert(run("tryToShow", format))
        end
    end
    assert(run("destroy", format))
    assert(run("isDestroyed", format))
    assert(run("destroy", format))
end
assert(total == 5)
local rewards, initialized = 0, 0
for _, e in ipairs(rows) do
    if e.type == "rewarded" then
        assert(e.reward.success and e.slot == "rewarded")
        rewards = rewards + 1
    elseif e.type == "initialized" then initialized = initialized + 1 end
end
assert(rewards == 1 and initialized == 1)
run("load", {format="appOpen", slot="manager", managed=true})
run("load", {format="appOpen", slot="manual"}, "busy")
run("destroy", "manager")
run("load", {format="banner", slot="switch", position="top", margin=17})
assert(run("state", "switch").insetPx == 17)
run("load", {format="banner", slot="switch", position="bottom", margin=5})
assert(run("state", "switch").position == "bottom")
run("destroy", "switch")
run("load", {format="native", slot="empty", mockOutcome="noFill"})
assert(rows[#rows].code == "NO_FILL" and rows[#rows].phase == "load" and not run("isLoaded", "empty"))
run("load", {format="interstitial", slot="fail", mockOutcome="showFailed"})
run("show", "fail")
assert(rows[#rows].code == "RENDER_ERROR" and rows[#rows].phase == "show")
run("load", {format="rewarded", slot="decline", mockOutcome="dismissed"})
run("show", "decline")
assert(rows[#rows].type == "dismissed" and rows[#rows-1].type == "completed" and not rows[#rows-1].reward.success)
run("load", {format="banner", slot="a"})
run("load", {format="banner", slot="b"})
run("show", "a")
run("show", "b", "busy")
assert(run("requestConsent", {force=true}).shown)
assert(not run("isLoaded", "a") and not run("isLoaded", "b"))
W.off(listener)
local n = #rows
run("load", {slot="test", format="appOpen", autoReload=true})
run("show", "test")
assert(run("isLoaded", "test"))
assert(run("destroyAll") and #rows == n)
print("PASS Lua module, mock, five formats and privacy state")

package.path = "examples/?.lua;" .. package.path
local errors, grants, started = {}, 0, false
local ads = require("Ads").new(function() end, function(code) errors[#errors+1] = code end)
ads:start(config, function() started = true end)
drain()
assert(started)
ads:load("example", "rewarded")
drain()
ads:show("example", function(id, reward)
    assert(id == "example" and reward.success)
    grants = grants + 1
end)
drain()
assert(grants == 1 and #errors == 0)
ads:load("late", "rewarded", nil, {mockOutcome="lateReward"})
drain()
ads:show("late", function() grants = grants + 1 end)
drain()
assert(grants == 2 and not next(ads.pending))
ads:load("skipped", "rewarded", nil, {mockOutcome="dismissed"})
drain()
ads:show("skipped", function() error("Unexpected grant") end)
drain()
assert(grants == 2 and not next(ads.pending))
ads:retire("example")
drain()
ads:privacySettings(function(c) assert(c.shown) end)
drain()
ads:close()
drain()
assert(not ads.ready and #errors == 0 and not next(listeners))
print("PASS example lifecycle")

dofile("tests/lua/app_open.lua")(W)
dofile("tests/lua/html.lua")(W, run, drain, listeners)
dofile("tests/lua/controller.lua")

local received = {}
local session = require("Controller").new(config, {}, function(id) received[#received+1]=id end)
local frame = {entitlementsKnown=false,noAds=false,menuSafe=true,purchasing=false,
    privacySafe=true,presentationSafe=true,stripWidthPx=400,stripHeightPx=100,showNews=false}
local function step()
    Engine.systemTime = (Engine.systemTime or 0) + 0.1
    session:update(frame)
    drain()
end
for i=1,6 do step() end
assert(session.ads:ready("coins") and not session.ads:ready("launch"))
frame.entitlementsKnown=true
for i=1,5 do step() end
assert(session.ads:status("menu").showing and session.ads:ready("level"))
assert(session:watch("transaction") and not session:watch("duplicate"))
for i=1,5 do step() end
assert(#received==1 and received[1]=="transaction" and session.ads:ready("coins"))
frame.noAds=true
step()
assert(not session.ads:status("menu").slot and not session.ads:ready("level"))
assert(session.ads:stop() and not next(listeners))
drain()
print("PASS shared session example, entitlement filter, banner and reward")

-- First launch with no usable consent and no network. Use the actual Lua adapter
-- and sample HUD. The fallback stays local and vanishes on the next CMP attempt.
local original = Native.callAsync
local impressions = 0
local function offline(name, method, args, callback, options)
    local op = args[1].op
    if op=="requestConsent" or op=="getConsent" then
        queue[#queue+1]=function()
            if op=="requestConsent" then callback(nil,"offline","sdk_error")
            else callback({finished=true,canRequestAds=false,consentStatus="required"}) end
        end
        return {}
    end
    assert(op~="load" and op~="show" and op~="place")
    return original(name,method,args,callback,options)
end
Native.callAsync=offline
local house={style={}}
local doc={exists=true,getElementById=function(_,id) if id=="house-ad" then return house end end}
session=require("Controller").new(config,{},function() error("No local rewards") end,
    function(e) if e.type=="impression" or e.type=="revenue" then impressions=impressions+1 end end)
session:bindMenu(doc,"Publicidad · Promoción propia")
frame.noAds=false
for i=1,6 do step() end
assert(house.style.display=="block" and house.textContent=="Publicidad · Promoción propia")
assert(session:privacySettings())
step()
assert(house.style.display=="none" and house.textContent=="" and impressions==0)
assert(session.ads:stop())
Native.callAsync=original
drain()
assert(not next(listeners))
print("PASS offline first launch with local promotion, no ad requests or simulated revenue")
