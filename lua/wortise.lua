-- Wortise for JasperEngine. All commands are asynchronous on the platform UI thread.
-- Events describe outcomes. A successful load/show call only acknowledges dispatch.
---@alias WortiseFormat "appOpen"|"interstitial"|"rewarded"|"banner"|"native"
---@alias WortisePosition "topLeft"|"top"|"topRight"|"center"|"bottomLeft"|"bottom"|"bottomRight"
---@alias WortiseSize "adaptive"|"inline"|"banner"|"largeBanner"|"mediumRectangle"|"leaderboard"|"height50"|"height90"|"height250"|"height280"|"custom"|"matchView"
---@alias WortiseCallback fun(result:table|boolean|nil, message:string|nil, code:string|nil)

---@class WortiseInit
---@field appKey string
---@field test? boolean Defaults to true
---@field mock? boolean Requires editor Play
---@field childDirected? boolean
---@field maxAdContentRating? "G"|"PG"|"T"|"MA"
---@field logLevel? "debug"|"info"|"warn"|"error"
---@field allowUserData? boolean Android general only

---@class WortiseLoad
---@field slot string
---@field format WortiseFormat
---@field adUnitId? string Required in production
---@field position? WortisePosition
---@field size? WortiseSize
---@field width? integer
---@field height? integer
---@field margin? integer
---@field refreshSeconds? integer 0 or 30 to 120
---@field collapsible? boolean
---@field managed? boolean App Open only
---@field autoReload? boolean App Open only
---@field agent? string
---@field mockOutcome? "noFill"|"showFailed"|"dismissed"|"lateReward" Editor only

---@class WortiseEvent
---@field type "initialized"|"consent"|"consentChanged"|"tracking"|"location"|"loaded"|"failed"|"shown"|"dismissed"|"layout"|"hidden"|"clicked"|"impression"|"completed"|"rewarded"|"revenue"|"destroyed"|"error"
---@field slot? string
---@field format? WortiseFormat
---@field phase? "load"|"show"
---@field code? string
---@field message? string
---@field loaded? boolean
---@field loading? boolean
---@field showing? boolean
---@field destroyed? boolean
---@field cooldownRemainingMs? integer
---@field presentationReady? boolean Manual App Open on Android. Rechecked at show time
---@field resumeRemainingMs? integer Remaining time in the Android App Open resume guard
---@field orientationMismatch? boolean Reload manual App Open for the current Android orientation
---@field widthPx? integer
---@field heightPx? integer
---@field insetPx? integer
---@field htmlId? string Identifies a specific HTML binding, including its final destroyed event
---@field xPx? integer
---@field yPx? integer
---@field placement? string
---@field reward? {success:boolean, amount:integer, label:string?}
---@field revenue? {value:number, currency:string?, precision:string?, source:string?}

---@class Wortise
local W = { version = "1.2.1" }
local plugin, channel = "Wortise", "event"

W.testUnits = {
    appOpen = "test-app-open", banner = "test-banner", native = "test-native",
    interstitial = "test-interstitial", rewarded = "test-rewarded",
}

---@class WortiseConsent
---@field finished boolean
---@field canRequestAds boolean
---@field canRequestPersonalizedAds boolean
---@field canCollectData boolean
---@field consentStatus "unknown"|"required"|"notRequired"|"obtained"
---@field privacyOptionsRequired boolean
---@field tracking? "authorized"|"denied"|"restricted"|"notDetermined"|"unknown"

function W.available()
    return Native ~= nil and Native.has(plugin, "invoke")
end

-- Pass an optional Jasper script owner to bind the listener to its lifetime.
---@param handler fun(event:WortiseEvent)
---@param owner? ScriptInstance
---@return integer
function W.on(handler, owner)
    assert(type(handler) == "function", "Wortise.on expects a function")
    if owner ~= nil then return Native.on(plugin, channel, handler, owner) end
    return Native.on(plugin, channel, handler)
end

function W.off(id) Native.off(id) end

local function invoke(op, fields, cb, timeout)
    local args = {op = op}
    if type(fields) == "table" then
        for key, value in pairs(fields) do
            if key ~= "op" then args[key] = value end
        end
    else
        args.invalid = true
    end
    return Native.callAsync(plugin, "invoke", {args}, cb or function() end,
        {thread = "main", timeout = timeout or 15})
end

---@param config WortiseInit
---@param cb? WortiseCallback
---@return NativeCall
function W.initialize(config, cb) return invoke("initialize", config, cb, 90) end
function W.wait(cb) return invoke("wait", {}, cb, 90) end
function W.status(cb) return invoke("status", {}, cb) end
---@param options? {force:boolean?,edit:boolean?}|WortiseCallback
---@param cb? WortiseCallback
---@return NativeCall
function W.requestConsent(options, cb)
    if type(options) == "function" then cb, options = options, {} end
    return invoke("requestConsent", options or {}, cb, 300)
end
function W.getConsent(cb) return invoke("getConsent", {}, cb) end
function W.requestTracking(cb) return invoke("requestTracking", {}, cb, 300) end
function W.requestLocation(cb) return invoke("requestLocation", {}, cb, 300) end
function W.setUserData(fields, cb) return invoke("setUserData", fields, cb) end
function W.getUserData(cb) return invoke("getUserData", {}, cb) end
function W.addEmail(email, cb) return invoke("addEmail", {email=email}, cb) end
function W.clearUserData(cb) return invoke("clearUserData", {}, cb) end
---@param config WortiseLoad
---@param cb? WortiseCallback
---@return NativeCall
function W.load(config, cb) return invoke("load", config, cb) end
-- An HTML binding owns its slot from load through destruction. Ordinary games
-- do not need the HTML module or a UIDocument to use any other format.
---@param document UIDocument
---@param selector string
---@param config WortiseHtmlOptions
---@param cb? WortiseCallback Load acknowledgment. Network results still arrive through W.on.
---@return WortiseHtmlBinding
function W.bindHtml(document, selector, config, cb)
    return require("wortise_html")(W, invoke, document, selector, config, cb)
end
function W.destroyAll(cb) return invoke("destroyAll", {}, cb) end
function W.setRefresh(slot, seconds, cb)
    return invoke("setRefresh", {slot=slot, refreshSeconds=seconds}, cb)
end

-- Explicit names keep every command visible to editor completion and source tools.
function W.show(slot, cb) return invoke("show", {slot=slot}, cb) end
function W.hide(slot, cb) return invoke("hide", {slot=slot}, cb) end
function W.pause(slot, cb) return invoke("pause", {slot=slot}, cb) end
function W.resume(slot, cb) return invoke("resume", {slot=slot}, cb) end
function W.isLoaded(slot, cb) return invoke("isLoaded", {slot=slot}, cb) end
function W.isDestroyed(slot, cb) return invoke("isDestroyed", {slot=slot}, cb) end
function W.state(slot, cb) return invoke("state", {slot=slot}, cb) end
function W.tryToShow(slot, cb) return invoke("tryToShow", {slot=slot}, cb) end
function W.assets(slot, cb) return invoke("assets", {slot=slot}, cb) end
function W.destroy(slot, cb) return invoke("destroy", {slot=slot}, cb) end

local serial = 0
---@class WortisePlacement
---@field format WortiseFormat
---@field adUnitId? string
---@field enabled? boolean
---@field size? WortiseSize
---@field position? WortisePosition
---@field refreshSeconds? integer
---@field ttlMs? integer
---@field manualLayout? boolean
---@field localAsset? string Non-rewarded, offline resource in the host game

---@class WortiseControllerConfig
---@field init WortiseInit
---@field placements table<string,WortisePlacement>
---@field att? boolean Defaults to true for eligible users
---@field lateRewardMs? integer Defaults to 120000

---@class WortiseFrame
---@field nowMs number Monotonic time, including background time
---@field foreground boolean
---@field focused boolean
---@field canPrompt boolean
---@field canShow boolean
---@field canLoad? boolean
---@field resumed? boolean First frame after resume if background ticks were suspended

-- One app-scoped controller. Deliver bridge messages on the next tick, using
-- that frame's clock and focus, even if the native event preceded its reply.
---@param config WortiseControllerConfig
---@param owner? ScriptInstance
---@return WortiseController
function W.controller(config, owner)
    serial = serial + 1
    local core = require("wortise_controller")(config, "w.lua." .. serial .. ".")
    local inbox, html, bindings = {}, {}, {}
    local listener = W.on(function(e)
        if e.type == "destroyed" then bindings[e.slot] = nil end
        inbox[#inbox+1] = {event=e}
    end, owner)

    local function dispatch(cmd)
        local q = cmd.request
        local function reply(value, message, code)
            if listener and q.op ~= "destroy" then
                inbox[#inbox+1] = {id=cmd.id, value=value, code=code or (message and "bridge_error")}
            end
        end
        local target, binding = html[cmd.name], bindings[q.slot]
        if target and q.op == "load" then
            q.when, q.autoSize = target.when, target.autoSize
            local view = W.bindHtml(target.doc, target.selector, q, reply)
            bindings[q.slot] = view
            view:setVisible(false)
        elseif binding and q.op == "destroy" then
            bindings[q.slot] = nil
            binding:destroy()
        elseif binding and (q.op == "show" or q.op == "hide") then
            binding:setVisible(q.op == "show")
            reply(true)
        else
            invoke(q.op, q, reply, cmd.timeout)
        end
    end
    local function flush()
        local commands = core:drain()
        if commands then for _, cmd in ipairs(commands) do dispatch(cmd) end end
    end
    ---@class WortiseController
    local ads = {}
    ---@param frame WortiseFrame
    function ads:tick(frame)
        -- A removed scene must not trigger a load/destroy loop on a dead document.
        for name, target in pairs(html) do
            if not target.doc.exists then
                core:enable(name, false)
                html[name] = nil
            end
        end
        local updates = inbox
        inbox = {}
        core:tick(frame, updates)
        flush()
    end
    function ads:bindHtml(name, document, selector, options)
        local p = assert(core.placements[name], "Unknown placement")
        assert(p.view and not p.manual and not p.slot and document and type(selector) == "string", "Bind an idle view before loading")
        html[name] = {doc=document, selector=selector, when=options and options.when, autoSize=options and options.autoSize}
    end
    function ads:unbindHtml(name)
        if not html[name] then return end
        core:enable(name, false)
        html[name] = nil
        flush()
    end
    function ads:enable(name, enabled) core:enable(name, enabled); flush() end
    function ads:visible(name, visible) core:visible(name, visible); flush() end
    function ads:place(name, rect)
        local sent = core:place(name, rect)
        flush()
        return sent
    end
    function ads:ready(name) return core:ready(name) end
    function ads:status(name) return core:status(name) end
    function ads:poll() return core:poll() end
    ---@param name string
    ---@param attemptId? string Required for rewarded
    ---@return boolean sent
    function ads:show(name, attemptId)
        local sent = core:show(name, attemptId)
        flush()
        return sent
    end
    function ads:privacy()
        local sent = core:privacy()
        flush()
        return sent
    end
    function ads:stop()
        if not core:stop() then return false end
        flush()
        if listener then W.off(listener); listener = nil end
        inbox, html, bindings = {}, {}, {}
        return true
    end
    return ads
end
return W
