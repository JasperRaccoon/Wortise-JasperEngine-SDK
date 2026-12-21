-- Local editor simulation. It will never simulate a purchase of ad inventory.
-- Opt in with initialize({mock=true, test=true, appKey="editor"}).
local M = {}
local slots, ready, consent = {}, false, false
local key, child, rating, level = nil, false, "", ""
local formats = {appOpen=true, banner=true, native=true, rewarded=true, interstitial=true}
local positions = {topLeft=true, top=true, topRight=true, center=true, bottomLeft=true, bottom=true, bottomRight=true}
local sizes = {adaptive=true, inline=true, banner=true, largeBanner=true, mediumRectangle=true,
               leaderboard=true, height50=true, height90=true, height250=true, height280=true,
               custom=true, matchView=true}
local outcomes = {noFill=true, showFailed=true, dismissed=true, lateReward=true}

local function emit(kind, payload)
    local event = {type=kind}
    for k,v in pairs(payload or {}) do event[k] = v end
    Native.emitMock("Wortise", "event", event)
end

local function status()
    return {platform="editor", version="mock", mock=true, initialized=ready, ready=ready, sdkReady=ready,
            test=true, childDirected=child, maxAdContentRating=rating, consentFinished=consent}
end

local function privacy()
    return {finished=consent, exists=false, canCollectData=false, canRequestPersonalizedAds=false,
        canRequestAds=consent, consentStatus=consent and "notRequired" or "unknown", privacyOptionsRequired=false}
end

local function state(s)
    return {slot=s.slot, format=s.format, loaded=s.loaded, showing=s.showing, loading=false, destroyed=false,
            autoReload=s.autoReload, managed=s.managed, cooldownRemainingMs=0, inCooldown=false,
            refreshSeconds=s.refreshSeconds, autoRefreshEnabled=s.refreshSeconds and s.refreshSeconds > 0,
            width=s.width, widthPx=s.width, height=s.height, heightPx=s.height, insetPx=s.margin,
            htmlId=s.htmlId, placement=s.placement, xPx=s.x, yPx=s.y,
            paused=s.paused, collapsible=s.collapsible, position=s.position}
end

local function failed(s, phase, code)
    s.loaded = false
    local event = state(s)
    event.phase, event.code, event.message = phase, code, "Editor simulation"
    emit("failed", event)
end

local function reward(s, success)
    local event = state(s)
    event.reward = {success=success, amount=success and 1 or 0, label="mock"}
    emit("completed", event)
    if success then emit("rewarded", event) end
end

local function destroy(s)
    if not s then return end
    slots[s.slot] = nil
    emit("destroyed", {slot=s.slot, format=s.format, htmlId=s.htmlId})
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

local function same(a, b)
    for k,v in pairs(a) do if b[k] ~= v then return false end end
    for k,v in pairs(b) do if a[k] ~= v then return false end end
    return true
end

local function validateLoad(q)
    if q.htmlId ~= nil and (not text(q.htmlId) or (q.format ~= "native" and q.format ~= "banner")
        or q.collapsible or q.position ~= nil or q.margin ~= nil) then return "Invalid HTML binding" end
    local unit = "test-" .. (q.format == "appOpen" and "app-open" or q.format)
    if q.adUnitId ~= nil and (not text(q.adUnitId) or
        (q.adUnitId:match("^test%-") and q.adUnitId ~= unit)) then return "Mismatched test unit" end
    if q.position ~= nil and not positions[q.position] then return "Invalid position" end
    if q.size ~= nil and not sizes[q.size] then return "Invalid banner size" end
    if q.agent ~= nil and not text(q.agent) then return "Invalid agent" end
    if (q.managed or q.autoReload) and q.format ~= "appOpen" then return "App Open option" end
    if q.refreshSeconds ~= nil and not validRefresh(q.refreshSeconds) then return "Invalid refresh interval" end
    if q.collapsible and (q.format ~= "banner" or (q.size or "adaptive") ~= "adaptive" or q.position == "center") then
        return "Collapsible requires anchored adaptive banner"
    end
    for _, field in ipairs({"width", "height", "margin"}) do
        local n = q[field]
        if n ~= nil and (type(n) ~= "number" or n % 1 ~= 0 or n < (field == "margin" and 0 or 1) or n > 4096) then
            return "Invalid " .. field
        end
    end
    if (q.size == "custom" or q.size == "matchView") and (not q.width or not q.height) then return "Provide width and height" end
    if q.mockOutcome ~= nil and not outcomes[q.mockOutcome] then return "Invalid mock outcome" end
    if (q.mockOutcome == "lateReward" or q.mockOutcome == "dismissed") and q.format ~= "rewarded" then
        return "Rewarded only"
    end
end

-- In Play a display pixel stands in for one dp/point. There is no ad network.
local fixed = {mediumRectangle={300,250}, banner={320,50}, largeBanner={320,100}, leaderboard={728,90}}
local function place(s, q, fail)
    if not text(q.htmlId) or s.htmlId ~= q.htmlId then return fail("unknown_slot", "Binding has ended") end
    local reason = "hidden"
    if q.visible then
        if not s.loaded then return fail("not_loaded", "Wait for loaded before placement") end
        for _, name in ipairs({"screenWidthPx","screenHeightPx","xPx","yPx","widthPx","heightPx"}) do
            local n = q[name]
            if type(n) ~= "number" or n % 1 ~= 0 or n < 0 or n > 65535 then return fail("bad_args", name) end
        end
        if q.widthPx == 0 or q.screenHeightPx == 0 or q.xPx + q.widthPx > q.screenWidthPx
            or q.yPx + q.heightPx > q.screenHeightPx then return fail("bad_args", "Box outside surface") end
        if s.options.mockOutcome == "showFailed" then
            failed(s, "show", "RENDER_ERROR")
            return nil, "Editor simulation", "render_error"
        end
        if s.format == "native" then s.width = q.widthPx end
        s.x = q.xPx + math.floor((q.widthPx - s.width) / 2)
        s.y = q.yPx + math.floor((q.heightPx - s.height) / 2)
        if q.widthPx < s.width or q.heightPx < s.height or (s.format == "native" and s.width < 136) then
            reason = "too_small"
        else
            reason = "visible"
            for _, other in pairs(slots) do
                if other ~= s and other.showing and other.htmlId and other.x < s.x + s.width
                    and s.x < other.x + other.width and other.y < s.y + s.height and s.y < other.y + other.height then
                    reason = "overlap"
                end
            end
        end
    end
    s.placement = reason
    local visible = reason == "visible"
    if visible ~= s.showing then
        s.showing = visible
        emit(visible and "shown" or "hidden", state(s))
        if visible and not s.impressed then s.impressed = true; emit("impression", state(s)) end
    end
    return state(s)
end

function M.invoke(q)
    local op, id = q.op, q.slot
    local function fail(code, message)
        emit("error", {code=code, message=message, op=op, slot=id})
        return nil, message, code
    end
    if q.invalid then return fail("bad_args", "Expected options") end
    for _, name in ipairs({"test", "childDirected", "force", "edit", "managed", "autoReload", "collapsible", "visible"}) do
        if q[name] ~= nil and type(q[name]) ~= "boolean" then return fail("bad_args", "Expected boolean " .. name) end
    end
    if op == "status" then return status() end
    if op == "initialize" then
        if q.mock ~= true or q.test == false then
            return fail("mock_disabled", "Editor requires explicit mock=true and test mode")
        end
        if not text(q.appKey) then return fail("bad_args", "Expected appKey") end
        local nextChild = q.childDirected or false
        local nextRating = q.maxAdContentRating or (nextChild and "G" or "")
        if q.maxAdContentRating ~= nil and not ({G=true,PG=true,T=true,MA=true})[q.maxAdContentRating] then
            return fail("bad_args", "Invalid rating")
        end
        if q.logLevel ~= nil and not ({debug=true,info=true,warn=true,error=true})[q.logLevel] then
            return fail("bad_args", "Invalid logLevel")
        end
        if ready and (key ~= q.appKey or nextChild ~= child or nextRating ~= rating or level ~= (q.logLevel or "")) then
            return fail("already_initialized", "Restart Play to change configuration")
        end
        if not ready then
            key, child, rating, ready = q.appKey, nextChild, nextRating, true
            level = q.logLevel or ""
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
    if (op == "destroy" or op == "isLoaded" or op == "isDestroyed") and not text(id) then
        return fail("bad_args", "Expected slot")
    end
    if op == "destroy" then
        if not q.htmlId or (slots[id] and slots[id].htmlId == q.htmlId) then destroy(slots[id]) end
        return true
    end
    if op == "isLoaded" then return slots[id] ~= nil and slots[id].loaded end
    if op == "isDestroyed" then return slots[id] == nil end
    if not ready then return fail("not_initialized", "Initialize first") end
    if op == "wait" then return status() end
    if op == "requestConsent" then
        if q.force and q.edit then return fail("bad_args", "Choose either edit or force") end
        clear()
        consent = true
        local value = privacy()
        value.shown = q.force == true or q.edit == true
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
        local invalid = validateLoad(q)
        if invalid then return fail("bad_args", invalid) end
        if s and q.htmlId then return fail("busy", "Release the previous slot before binding") end
        if s and s.loaded and same(s.options, q) then
            return fail("busy", "Slot already loaded")
        end
        if q.format == "appOpen" then
            for _, current in pairs(slots) do
                if current ~= s and current.format == "appOpen" and (q.managed or current.managed) then
                    return fail("busy", "Use managed or manual App Open")
                end
            end
        end
        destroy(s)
        s = {slot=id, format=q.format, options=q, showing=false, loaded=true,
             refreshSeconds=q.format == "banner" and (q.refreshSeconds or 60) or nil,
             width=q.width or ((q.format == "banner" or q.format == "native") and 320 or nil),
             margin=q.position ~= "center" and (q.margin or 0) or 0, collapsible=q.collapsible or false,
             height=q.format == "banner" and (q.height or 50) or (q.format == "native" and 280 or nil),
             position=q.position or "bottom", managed=q.managed or false,
             autoReload=q.autoReload == true or (q.managed == true and q.autoReload ~= false)}
        if q.htmlId then
            s.htmlId, s.position, s.placement = q.htmlId, "html", "hidden"
            local size = fixed[q.size]
            if q.format == "banner" then
                if size then s.width, s.height = size[1], size[2]
                else s.height = tonumber((q.size or ""):match("^height(%d+)$")) or s.height end
            end
        end
        slots[id] = s
        if q.mockOutcome == "noFill" then failed(s, "load", "NO_FILL"); return state(s) end
        emit("loaded", state(s))
        return state(s)
    end
    if not s then return fail("unknown_slot", "Load this slot first") end
    local view = s.format == "native" or s.format == "banner"
    if op == "place" then return place(s, q, fail) end
    if s.htmlId and (op == "show" or op == "hide") then
        return fail("unsupported", "Use the HTML binding's setVisible")
    end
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
        if s.options.mockOutcome == "showFailed" then failed(s, "show", "RENDER_ERROR"); return true end
        if view then
            for _, current in pairs(slots) do
                if current.showing and not current.htmlId and edge(current.position) == edge(s.position) then
                    return fail("busy", "Hide the existing overlay at this edge")
                end
            end
        end
        s.loaded, s.showing = view, true
        emit("shown", state(s))
        emit("impression", state(s))
        if view then return true end
        if s.format == "rewarded" and s.options.mockOutcome ~= "lateReward" then
            reward(s, s.options.mockOutcome ~= "dismissed")
        end
        s.showing = false
        emit("dismissed", state(s))
        if s.options.mockOutcome == "lateReward" then reward(s, true) end
        if s.autoReload then s.loaded = true; emit("loaded", state(s)) end
        return true
    end
    if op == "hide" and view then
        if s.showing then s.showing = false; emit("hidden", state(s)) end
        return true
    end
    if (op == "pause" or op == "resume") and s.format == "banner" then
        s.paused = op == "pause"
        return true
    end
    return fail("unsupported", "Unsupported operation for this format")
end
return M
