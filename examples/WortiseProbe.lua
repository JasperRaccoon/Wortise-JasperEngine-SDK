-- Attach to an empty object for a smoke test. Never initialize or request mobile ads.
---@class WortiseProbe : ScriptInstance
local Probe = { properties = {} }
function Probe:init()
    local W = require("wortise")
    local function fail(code) wortiseProbeResult = code or "FAIL" end
    local granted, closed = 0, false
    self.listener = W.on(function(e)
        if e.slot ~= "probe" then return end
        if e.type == "loaded" then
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
            if status.ready then return fail("expected_clean_start") end
            W.isLoaded("probe", function(loaded, _, stateError)
                if stateError or loaded ~= false then return fail(stateError) end
                W.load({slot="probe", format="banner"}, function(_, _, gateError)
                    if gateError ~= "not_initialized" then return fail(gateError) end
                    wortiseProbeResult = "PASS"
                    Log.print("WortiseProbe PASS " .. status.platform)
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
