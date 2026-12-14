-- Attach to an empty object for a smoke test. Never initialize or request mobile ads.
---@class WortiseProbe : ScriptInstance
local Probe = { properties = {} }
function Probe:init()
    local W = require("wortise")
    wortiseProbeResult = nil
    local function fail(code)
        wortiseProbeResult = code or "FAIL"
        Log.print("WortiseProbe FAIL")
    end
    if not W.available() then return fail("unavailable") end
    local platform, rejected, notified = nil, false, false
    local function checkBridge()
        -- Responses and events travel through separate queues. Accept either order.
        if platform and rejected and notified and not wortiseProbeResult then
            wortiseProbeResult = "PASS"
            Log.print("WortiseProbe PASS " .. platform)
        end
    end
    local granted, closed = 0, false
    self.listener = W.on(function(e)
        if e.slot ~= "probe" then return end
        if e.type == "error" then
            if e.op ~= "load" or e.code ~= "not_initialized" then return fail(e.code) end
            notified = true
            checkBridge()
        elseif e.type == "loaded" then
            W.show(e.slot, function(_, _, code) if code then fail(code) end end)
        elseif e.type == "rewarded" and e.reward.success then
            granted = granted + 1
        elseif e.type == "dismissed" then closed = true
        end
        if closed and granted > 0 and (e.type == "dismissed" or e.type == "rewarded") then
            W.destroy(e.slot, function(ok)
                wortiseProbeResult = ok and granted == 1 and "PASS" or "FAIL"
            end)
        end
    end, self)
    W.status(function(status, _, code)
        if code or not status then return fail(code) end
        if not status.mock then
            if status.ready ~= false or status.sdkReady ~= false then return fail("expected_clean_start") end
            platform = status.platform
            W.isLoaded("probe", function(loaded, _, stateError)
                if stateError or loaded ~= false then return fail(stateError) end
                W.load({slot="probe", format="banner"}, function(_, _, gateError)
                    if gateError ~= "not_initialized" then return fail(gateError) end
                    rejected = true
                    checkBridge()
                end)
            end)
            return
        end
        W.initialize({mock=true, test=true, appKey="editor"}, function(_, _, initError)
            if initError then return fail(initError) end
            W.requestConsent(function(_, _, cmpError)
                if cmpError then return fail(cmpError) end
                W.load({slot="probe", format="rewarded", mockOutcome="lateReward"}, function(_, _, loadError)
                    if loadError then fail(loadError) end
                end)
            end)
        end)
    end)
end
return Probe
