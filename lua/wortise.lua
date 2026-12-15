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
local W = { version = "1.1.2" }
local plugin, channel = "Wortise", "event"

W.testUnits = {
    appOpen = "test-app-open", banner = "test-banner", native = "test-native",
    interstitial = "test-interstitial", rewarded = "test-rewarded",
}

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
return W
