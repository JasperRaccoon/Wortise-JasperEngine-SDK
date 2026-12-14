-- Local editor simulation. It will never simulate a purchase of ad inventory.
-- Opt in with initialize({mock=true, test=true, appKey="editor"}).
local M = {}
local slots, ready, consent, key, child, rating = {}, false, false
local formats = {appOpen=true, banner=true, native=true, rewarded=true, interstitial=true}

local function emit(kind, payload)
    local event = {type=kind}
    for k,v in pairs(payload or {}) do event[k] = v end
    Native.emitMock("Wortise", "event", event)
end

local function status()
    return {platform="editor", version="mock", mock=true, initialized=ready, ready=ready,
            test=true, childDirected=child, maxAdContentRating=rating, consentFinished=consent}
end

local function privacy()
    return {finished=consent, exists=false, canCollectData=false, canRequestPersonalizedAds=false}
end

local function state(s)
    return {slot=s.slot, format=s.format, loaded=s.loaded, showing=s.showing, loading=false,
            autoReload=s.autoReload, managed=s.managed, cooldownRemainingMs=0, inCooldown=false,
            refreshSeconds=s.refreshSeconds, autoRefreshEnabled=s.refreshSeconds and s.refreshSeconds > 0,
            height=s.height, heightPx=s.height, insetPx=0, position=s.position}
end

local function destroy(s)
    if not s then return end
    slots[s.slot] = nil
    emit("destroyed", {slot=s.slot, format=s.format})
end

local function clear()
    for _, s in pairs(slots) do destroy(s) end
end

local function text(v) return type(v) == "string" and v:find("%S") ~= nil end
local function validRefresh(n)
    return type(n) == "number" and n % 1 == 0 and (n == 0 or (n >= 30 and n <= 120))
end
local function edge(position)
    return position:match("^top") or position:match("^bottom") or "center"
end

function M.invoke(q)
    local op, id = q.op, q.slot
    local function fail(code, message)
        emit("error", {code=code, message=message, op=op, slot=id})
        return nil, message, code
    end
    if q.invalid then return fail("bad_args", "Expected options") end
    if op == "status" then return status() end
    if op == "initialize" then
        if q.mock ~= true or q.test == false then
            return fail("mock_disabled", "Editor requires explicit mock=true and test mode")
        end
        if not text(q.appKey) then return fail("bad_args", "Expected appKey") end
        local nextChild = q.childDirected or false
        local nextRating = q.maxAdContentRating or (nextChild and "G" or "")
        if ready and (key ~= q.appKey or nextChild ~= child or nextRating ~= rating) then
            return fail("already_initialized", "Restart Play to change configuration")
        end
        if not ready then
            key, child, rating, ready = q.appKey, nextChild, nextRating, true
            emit("initialized", status())
        end
        return status()
    end
    if op == "destroyAll" then clear(); return true end
    if op == "getConsent" then return privacy() end
    if op == "clearUserData" then return true end
    if op == "setUserData" or op == "getUserData" or op == "addEmail" then
        return fail("privacy_restricted", "Editor keeps no user data")
    end
    if op == "destroy" then destroy(slots[id]); return true end
    if op == "isLoaded" then return slots[id] ~= nil and slots[id].loaded end
    if op == "isDestroyed" then return slots[id] == nil end
    if not ready then return fail("not_initialized", "Initialize first") end
    if op == "wait" then return status() end
    if op == "requestConsent" then
        clear()
        consent = true
        local value = privacy()
        value.shown = q.force == true
        emit("consent", value)
        return value
    end
    if not consent then return fail("consent_required", "Finish requestConsent first") end
    if op == "requestTracking" then
        local value = {status="restricted"}
        emit("tracking", value)
        return value
    end
    if op == "requestLocation" then
        local value = {fine=false, coarse=false}
        emit("location", value)
        return value
    end
    if not text(id) then return fail("bad_args", "Expected slot") end
    local s = slots[id]
    if op == "load" then
        if not formats[q.format] then return fail("bad_args", "Unknown format") end
        if q.refreshSeconds ~= nil and not validRefresh(q.refreshSeconds) then
            return fail("bad_args", "Refresh must be 0 or 30 to 120 seconds")
        end
        if q.collapsible and (q.format ~= "banner" or (q.size or "adaptive") ~= "adaptive" or q.position == "center") then
            return fail("bad_args", "Collapsible requires anchored adaptive banner")
        end
        if s and s.loaded and s.format == q.format and s.unit == q.adUnitId then
            return fail("busy", "Slot already loaded")
        end
        destroy(s)
        s = {slot=id, format=q.format, unit=q.adUnitId, showing=false, loaded=true,
             refreshSeconds=q.format == "banner" and (q.refreshSeconds or 60) or nil,
             height=q.format == "banner" and (q.height or 50) or (q.format == "native" and 280 or nil),
             position=q.position or "bottom", managed=q.managed or false,
             autoReload=q.autoReload == true or (q.managed == true and q.autoReload ~= false)}
        slots[id] = s
        emit("loaded", state(s))
        return state(s)
    end
    if not s then return fail("unknown_slot", "Load this slot first") end
    local view = s.format == "native" or s.format == "banner"
    if op == "state" then return state(s) end
    if op == "setRefresh" and s.format == "banner" then
        if not validRefresh(q.refreshSeconds) then return fail("bad_args", "Invalid refresh interval") end
        s.refreshSeconds = q.refreshSeconds
        return true
    end
    if op == "assets" and s.format == "native" then
        return {headline="Local demo", hasMedia=false, hasIcon=false, imageCount=0}
    end
    if op == "show" or op == "tryToShow" then
        if op == "tryToShow" and (s.format ~= "appOpen" or s.managed) then
            return fail("unsupported", "Manual App Open only")
        end
        if not s.loaded then
            if op == "tryToShow" then s.loaded = true; emit("loaded", state(s)); return false end
            return fail("not_loaded", "Wait for loaded before show")
        end
        if s.showing then return true end
        if view then
            for _, current in pairs(slots) do
                if current.showing and edge(current.position) == edge(s.position) then
                    return fail("busy", "Hide the existing overlay at this edge")
                end
            end
        end
        s.loaded, s.showing = view, true
        emit("shown", state(s))
        emit("impression", state(s))
        if view then return true end
        if s.format == "rewarded" then
            local e = state(s)
            e.reward = {success=true, amount=1, label="mock"}
            emit("completed", e)
            emit("rewarded", e)
        end
        s.showing = false
        emit("dismissed", state(s))
        if s.autoReload then s.loaded = true; emit("loaded", state(s)) end
        return true
    end
    if op == "hide" and view then
        if s.showing then s.showing = false; emit("hidden", state(s)) end
        return true
    end
    if (op == "pause" or op == "resume") and s.format == "banner" then return true end
    return fail("unsupported", "Unsupported operation for this format")
end
return M
