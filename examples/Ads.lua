-- Low-level API reference. Prefer examples/Controller.lua for automatic inventory and consent recovery.
-- Copy to your game's Lua root. Create one session, keep it across scenes.
-- This example never fetches configuration. All values come from the game.
local W = require("wortise")
local Ads = {}
Ads.__index = Ads

function Ads.new(onEvent, onError)
    local self = setmetatable({pending={}, ready=false, report=onError}, Ads)
    self.listener = W.on(function(e)
        if e.type == "failed" then onError(e.code, e.slot, e.phase) end
        if (e.type == "failed" and e.phase == "show")
           or (e.type == "completed" and not e.reward.success) or e.type == "destroyed" then
            self.pending[e.slot] = nil
        end
        -- A closed ad can still complete. Keep its slot until the game retires it.
        if e.type == "rewarded" and self.pending[e.slot] then
            local grant = self.pending[e.slot]
            self.pending[e.slot] = nil
            grant(e.slot, e.reward) -- Persist the entitlement idempotently in your game.
        end
        onEvent(e)
    end)
    return self
end

function Ads:start(config, ready)
    self.config = config
    local function proceed()
        self.ready = true
        ready()
    end
    W.initialize({
        appKey=config.appKey, test=config.test ~= false, mock=config.mock,
        childDirected=config.childDirected, maxAdContentRating=config.maxAdContentRating,
    }, function(status, _, code)
        if code then return self.report(code) end
        W.requestConsent(function(consent, _, cmpError)
            if cmpError then return self.report(cmpError) end
            if not consent.canRequestAds then return self.report("consent_pending") end
            if status.platform == "ios" and config.att and not status.childDirected
                and consent.canRequestPersonalizedAds and consent.tracking == "notDetermined" then
                -- Call from an active screen. Handle busy by waiting for foreground.
                W.requestTracking(function(_, _, trackingError)
                    if trackingError then return self.report(trackingError) end
                    proceed()
                end)
            else
                proceed()
            end
        end)
    end)
end

-- Pass an ID for each production placement. When testing, leaving it out
-- selects the SDK's public unit for that format.
function Ads:load(slot, format, adUnitId, options)
    if not self.ready then return self.report("not_ready", slot) end
    local request = {}
    for k,v in pairs(options or {}) do request[k] = v end
    request.slot, request.format, request.adUnitId = slot, format, adUnitId
    return W.load(request, function(_, _, code)
        if code then self.report(code, slot, "load") end
    end)
end

function Ads:show(slot, grant)
    if self.pending[slot] then return self.report("busy", slot) end
    if grant then self.pending[slot] = grant end
    return W.show(slot, function(_, _, code)
        if code then
            self.pending[slot] = nil
            self.report(code, slot, "show")
        end
    end)
end

function Ads:retire(slot)
    return W.destroy(slot, function(ok, _, code)
        if ok then self.pending[slot] = nil else self.report(code, slot) end
    end)
end

function Ads:privacySettings(after)
    if next(self.pending) then return self.report("pending_reward") end
    self.ready = false
    return W.requestConsent({force=true}, function(consent, _, code)
        if code then return self.report(code) end
        if not consent.canRequestAds then return self.report("consent_pending") end
        self.ready = true
        after(consent) -- Reload only the placements needed on the current screen.
    end)
end

function Ads:close()
    if next(self.pending) then return self.report("pending_reward") end
    return W.destroyAll(function(ok, _, code)
        if not ok then return self.report(code) end
        self.ready = false
        W.off(self.listener)
    end)
end

--[[
local ads = require("Ads").new(handleAdEvent, handleError)
ads:start(config, function()
    local units = config.placements
    ads:load("resume", "appOpen", units.resume, {autoReload=true})
    ads:load("levelEnd", "interstitial", units.levelEnd)
    ads:load("revive-1", "rewarded", units.revive)
    ads:load("menu", "banner", units.menu, {position="bottom", size="adaptive"})
    ads:load("store", "native", units.store, {position="top"})
end)
-- React to loaded and user actions. Do not show all placements together.
-- ads:show("revive-1", grantRevive)
-- ads:show("menu")
-- W.hide("menu")
-- ads:retire("revive-1") when the late-reward window has closed.
-- ads:close() when the session is done, after the last fullscreen ad closes.
]]
return Ads
