-- Shared, deterministic policy for the Lua and C++ front ends. No platform calls,
-- wall clock, IDs from devices, user data or network code. See docs/CONTROLLER.md.
local Controller = {}
Controller.__index = Controller

local formats = {banner=true, native=true, rewarded=true, interstitial=true, appOpen=true}
local function copy(t)
    local result = {}
    for key, value in pairs(t) do result[key] = value end
    return result
end
local function text(s) return type(s) == "string" and s:find("%S") ~= nil end
local function delay(failures, cooldown)
    return math.max(30000 * (2 ^ math.min(failures, 3)), tonumber(cooldown) or 0)
end

local function new(config, prefix)
    assert(type(config) == "table" and type(config.init) == "table" and text(config.init.appKey), "Expected init.appKey")
    assert(config.att == nil or type(config.att) == "boolean", "Expected boolean att")
    local self = setmetatable({
        init=copy(config.init), prefix=prefix, att=config.att ~= false, phase="initialize",
        now=0, serial=0, retryAt=0, attempts=0, recoverable=false,
        commands={}, pending={}, events={}, first=1, names={}, placements={}, slots={},
        used={}, cooldowns={}, privacyInfo={}, lateMs=config.lateRewardMs or 120000,
    }, Controller)
    assert(self.lateMs >= 30000 and self.lateMs <= 600000, "lateRewardMs must be 30000..600000")
    for name, cfg in pairs(config.placements) do
        assert(text(name) and formats[cfg.format], "Invalid placement or format")
        assert(not cfg.slot and not cfg.managed and not cfg.autoReload and not cfg.htmlId, "Controller owns manual slots")
        assert(cfg.enabled == nil or type(cfg.enabled) == "boolean", "Expected boolean enabled")
        assert(self.init.test ~= false or text(cfg.adUnitId), "Production placements require adUnitId")
        local view = cfg.format == "native" or cfg.format == "banner"
        assert(not cfg.manualLayout or (cfg.manualLayout == true and view and not cfg.position
            and not cfg.margin and not cfg.collapsible), "Manual layout requires an unanchored view")
        local ttl = cfg.ttlMs or 3000000
        assert(ttl >= 30000 and ttl <= 3300000, "ttlMs must be 30000..3300000")
        assert(not cfg.localAsset or (text(cfg.localAsset) and cfg.format ~= "rewarded"
            and not cfg.localAsset:find("://", 1, true)), "Use a bundled, non-rewarded local asset")
        local q = copy(cfg)
        q.enabled, q.ttlMs, q.localAsset, q.manualLayout = nil, nil, nil, nil
        local p = {name=name, format=q.format, view=view, unit=q.adUnitId or q.format,
            manual=cfg.manualLayout,
            enabled=cfg.enabled ~= false, ttl=ttl, load=q, localAsset=cfg.localAsset,
            visible=false, failures=0, retryAt=0}
        self.placements[name], self.names[#self.names+1] = p, name
    end
    table.sort(self.names)
    return self
end

-- Commands only acknowledge dispatch. Provider events are authoritative and can
-- arrive before or after their corresponding command acknowledgment.
function Controller:send(op, args, slot, timeout)
    self.serial = self.serial + 1
    local q = copy(args or {})
    q.op = op
    if slot then q.slot = slot.id end
    if slot and slot.p.manual and (op == "load" or op == "place" or op == "destroy") then
        q.htmlId = slot.id
    end
    local cmd = {id=self.serial, request=q, timeout=timeout or 15, name=slot and slot.p.name}
    self.commands[#self.commands+1] = cmd
    if op ~= "destroy" then self.pending[cmd.id] = {op=op, slot=slot} end
    return cmd.id
end

function Controller:drain()
    if #self.commands == 0 then return end
    local out = self.commands
    self.commands = {}
    return out
end

function Controller:notify(e, slot)
    local value = copy(e)
    if slot then
        value.name, value.slot, value.format = slot.p.name, slot.id, slot.p.format
        value.attemptId = slot.attempt
    end
    self.events[#self.events+1] = value
end

function Controller:poll()
    local e = self.events[self.first]
    if e then
        self.events[self.first] = false
        self.first = self.first + 1
        if self.first > #self.events then self.events, self.first = {}, 1 end
    end
    return e
end

function Controller:release(s, alreadyGone)
    if self.slots[s.id] ~= s then return end
    self.slots[s.id] = nil
    if self.active == s then self.active = nil end
    if s.p.slot == s then s.p.slot = nil end
    if not alreadyGone then self:send("destroy", nil, s) end
end

function Controller:resetInventory()
    for _, name in ipairs(self.names) do
        local s = self.placements[name].slot
        if s and s ~= self.active then self:release(s) end
    end
end

local function different(a, b)
    return a.canRequestAds ~= b.canRequestAds or a.canRequestPersonalizedAds ~= b.canRequestPersonalizedAds
        or a.tracking ~= b.tracking or a.consentStatus ~= b.consentStatus or a.canCollectData ~= b.canCollectData
end

function Controller:deferPrivacy(phase, code)
    self.phase, self.recoverable = phase, true
    self.retryAt = self.now + delay(self.attempts)
    self.attempts = self.attempts + 1
    self:notify({type="privacyPending", code=code, retryAtMs=self.retryAt})
end

function Controller:acceptConsent(info)
    if different(self.privacyInfo, info) then self:resetInventory() end
    self.privacyInfo = copy(info)
    if type(info.canRequestAds) ~= "boolean" then
        -- A script-only update over a pre-1.2 native build cannot answer this
        -- question. Avoid repeatedly asking the player to fill the same form.
        self.phase, self.recoverable = "incompatible", true
        self:notify({type="error", op="getConsent", code="update_native_plugin"})
        return
    end
    self:notify({type="consent", finished=info.finished, canRequestAds=info.canRequestAds,
        canRequestPersonalizedAds=info.canRequestPersonalizedAds, privacyOptionsRequired=info.privacyOptionsRequired,
        consentStatus=info.consentStatus, tracking=info.tracking, shown=info.shown})
    if info.finished ~= true or info.canRequestAds ~= true then
        self:deferPrivacy("consent", "consent_pending")
        return
    end
    self.attempts, self.retryAt, self.recoverable = 0, 0, false
    -- A denied personalization choice must still permit eligible ad requests.
    -- Do not ask for tracking after the CMP has disallowed it.
    if self.platform == "ios" and self.att and not self.child and not self.attDone
        and info.tracking == "notDetermined" and info.canRequestPersonalizedAds == true then
        self.phase = "tracking"
    else
        self.phase = "ready"
    end
end

function Controller:privacyReply(op, value, code)
    self.prompt = nil
    if code then self:notify({type="error", op=op, code=code}) end
    if (code == "busy" or code == "not_ready") and op == "requestConsent" and not self.manual
        and not self.promptRetried then
        -- During startup the controller can be focused just before its presenter
        -- reaches the window. An unstarted form is not a network failure.
        self.promptRetried, self.retryAt = true, self.now + 500
        return
    end
    self.promptRetried, self.manual = false, false
    if op == "initialize" then
        if code or not value or not value.ready then
            self:deferPrivacy("initialize", code or "not_ready")
        else
            self.platform, self.child = value.platform, value.childDirected or self.init.childDirected
            self.phase, self.attempts, self.retryAt = "consent", 0, 0
            self:notify({type="initialized", platform=self.platform})
        end
    elseif op == "requestTracking" then
        if (code == "busy" or (value and value.status == "notDetermined")) and not self.trackingRetried then
            self.trackingRetried, self.retryAt = true, self.now + 500
            return
        end
        self.attDone = true
        local status = value and value.status or self.privacyInfo.tracking
        self.privacyInfo.tracking = status
        self:notify({type="tracking", status=status, code=code})
        -- Denial, restrictions and a missing description never grant tracking.
        -- Re-read both permissions before the first load.
        self.phase, self.retryAt = "check", 0
    elseif op == "requestConsent" and code then
        -- A failed form may have a usable previous decision. Only UMP can say.
        self.phase, self.retryAt = "check", 0
    elseif code or type(value) ~= "table" then
        self:resetInventory()
        self:deferPrivacy("check", code or "missing_consent")
    else
        self:acceptConsent(value)
    end
end

function Controller:advancePrivacy()
    if self.prompt or self.active or not self.focus or self.now < self.retryAt then return end
    if self.phase == "initialize" then
        self.prompt = self:send("initialize", self.init, nil, 90)
    elseif self.phase == "check" then
        self.prompt = self:send("getConsent")
    elseif self.canPrompt and self.phase == "consent" then
        self.prompt = self:send("requestConsent", {keepDismissedRewards=true}, nil, 300)
    elseif self.canPrompt and self.phase == "tracking" then
        self.prompt = self:send("requestTracking", nil, nil, 300)
    end
end

function Controller:privacy()
    if self.stopped or self.phase == "incompatible" or not self.platform or not self.focus
        or not self.canPrompt or self.prompt or self.active then
        return false
    end
    self:resetInventory()
    self.phase, self.retryAt, self.recoverable = "consent", 0, false
    -- If the previous update failed, refresh it first. Privacy options are
    -- available only after the CMP decides which messages apply.
    local options = {}
    if self.privacyInfo.finished and self.privacyInfo.canRequestAds then
        if self.privacyInfo.privacyOptionsRequired then options.edit = true
        else options.force = true end
    end
    options.keepDismissedRewards = true
    self.manual = true
    self.prompt = self:send("requestConsent", options, nil, 300)
    return true
end

function Controller:start(p)
    local s = {id=self.prefix .. (self.serial + 1), p=p, since=self.now, state="loading", showing=false}
    p.slot, self.slots[s.id] = s, s
    s.loading = self:send("load", p.load, s)
end

local function presentation(s, value, now)
    if s.p.format ~= "appOpen" or value.presentationReady == nil then return end
    s.presentable = value.presentationReady and not value.orientationMismatch
    s.windowAt = now + (value.resumeRemainingMs or 0)
    if not s.presentable then s.probeAt = math.max(now + 100, s.windowAt) end
end

function Controller:failure(s, e, rejected)
    local p, code = s.p, e.code
    if e.phase == "load" and p.format == "banner" and not rejected then
        -- A failed load/refresh belongs to the provider's retry loop. In particular
        -- a refresh failure is not permission to replace a still-visible banner.
        s.state = "providerRetry"
        self:notify(e, s)
        return
    end
    if code == "consent_pending" or code == "consent_required" then
        self.phase, self.retryAt = "check", 0
    elseif code == "busy" and rejected and e.phase == "show" then
        -- In particular, keep the full-screen ad during the Android resume guard.
        -- Never enqueue a show after this opportunity has passed.
        if self.active == s then self.active = nil end
        self:notify(e, s)
        if s.attempt then self.used[s.attempt] = nil end
        s.state, s.attempt, s.viewRetry, s.requested = "ready", nil, self.now + 500, false
        if s.presentable ~= nil then s.presentable, s.probeAt = false, self.now + 100 end
        return
    elseif code == "busy" or code == "not_ready" or code == "not_loaded" or code == "unknown_slot" then
        p.retryAt = self.now + 1000
    else
        local wait = delay(p.failures, e.cooldownRemainingMs)
        p.retryAt, p.failures = self.now + wait, p.failures + 1
        self.cooldowns[p.unit] = math.max(self.cooldowns[p.unit] or 0, self.now + (e.cooldownRemainingMs or 0))
    end
    local message = copy(e)
    message.retryAtMs = p.retryAt
    self:notify(message, s)
    self:release(s)
    if self.phase == "check" then self:resetInventory() end
end

function Controller:commandResult(r)
    local cmd = self.pending[r.id]
    if not cmd then return end
    self.pending[r.id] = nil
    local op, s, code, result = cmd.op, cmd.slot, r.code, r.value
    if not s then
        if self.prompt == r.id then self:privacyReply(op, result, code) end
        return
    end
    if self.slots[s.id] ~= s or s.expires then return end
    if op == "load" then
        s.loading = nil
        if s.state ~= "loading" and not s.gone then return end
        if s.gone then code = code or "unknown_slot" end
    end
    if op == "state" then
        if s.probing ~= r.id then return end
        s.probing = nil
        if s.state ~= "ready" then return end
        if code == "unknown_slot" or (not code and result and
            (result.destroyed or result.orientationMismatch or not result.loaded)) then
            if not code and (result.cooldownRemainingMs or 0) > 0 then
                self.cooldowns[s.p.unit] = self.now + result.cooldownRemainingMs
            end
            self:notify({type="expired", code=code or "unavailable"}, s)
            self:release(s)
        elseif not code and result then
            presentation(s, result, self.now)
        elseif s.presentable == false then
            s.probeAt = self.now + 1000
        end
        return
    end
    if op == "place" then
        if s.placing ~= r.id then return end -- an urgent hide superseded the move
        s.placing = nil
        if code == "busy" or code == "not_ready" then
            s.requested, s.showing, s.placement = false, false, code
            self:notify({type="layout", showing=false, placement=code}, s)
            return
        elseif not code then
            s.showing, s.placement = result.showing, result.placement
            s.width, s.height = result.widthPx or s.width, result.heightPx or s.height
            self:notify({type="layout", showing=s.showing, placement=s.placement,
                widthPx=s.width, heightPx=s.height}, s)
            return
        end
    end
    if code then
        if op == "show" and s.state == "showing" then return end
        self:failure(s, {type="failed", phase=op, code=code, cooldownRemainingMs=s.cooldown}, true)
    end
end

function Controller:onEvent(e)
    if e.type == "consentChanged" or e.type == "consent" then
        if self.phase ~= "incompatible" and self.recoverable and not self.prompt and e.finished and e.canRequestAds then
            self.phase, self.retryAt = "check", 0
        elseif self.phase == "ready" and (not e.finished or different(self.privacyInfo, e)) then
            self:resetInventory()
            self.phase, self.retryAt = "check", 0
        end
        return
    end
    local s = self.slots[e.slot]
    if not s then return end
    local p, kind = s.p, e.type
    if kind == "rewarded" then
        if p.format ~= "rewarded" or not s.attempt or s.paid or s.unsuccessful
            or not e.reward or e.reward.success ~= true then return end
        s.paid = true
        self:notify(e, s)
        if s.expires then self:release(s) end
        return
    end
    if kind == "completed" then
        if not s.attempt or s.completed then return end
        s.completed = true
        s.unsuccessful = e.reward and e.reward.success == false
        self:notify(e, s)
        if s.expires and s.unsuccessful then self:release(s) end
        return
    end
    if kind == "destroyed" then
        if s.loading and s.state == "loading" then s.gone = true; return end
        if self.active == s then self:notify({type="failed", phase="show", code="destroyed"}, s) end
        self:release(s, true)
        return
    end
    if s.expires then return end
    if kind == "error" then
        -- Rejections also arrive as command results. Keep only the dynamic delay.
        if e.cooldownRemainingMs then s.cooldown = e.cooldownRemainingMs end
        return
    elseif kind == "loaded" then
        if not p.view and s.state ~= "loading" then return end
        s.state, s.probeAt = "ready", self.now + 30000
        presentation(s, e, self.now)
        p.failures, p.retryAt = 0, 0
    elseif kind == "shown" then
        if not p.view then
            if self.active ~= s or s.state == "showing" then return end
            s.state = "showing"
        end
        s.showing = true
    elseif kind == "hidden" then
        s.showing = false
        if p.manual then s.bounds, s.placement = nil, e.placement end
    elseif kind == "failed" then
        self:failure(s, e, false)
        return
    elseif kind == "dismissed" then
        if self.active ~= s then return end
        self.active, p.slot = nil, nil
        s.state, s.showing = "dismissed", false
        self:notify(e, s)
        if p.format == "rewarded" and not s.paid and not s.unsuccessful then
            -- Do not let a new load replace the delegate awaiting this transaction.
            s.expires = self.now + self.lateMs
        else
            self:release(s)
        end
        return
    end
    if e.widthPx then s.width = e.widthPx end
    if e.heightPx then s.height = e.heightPx end
    self:notify(e, s)
end

function Controller:canPresent()
    return self.phase == "ready" and self.focus and self.canShow and not self.active and not self.stopped
end

function Controller:ready(name)
    local p = assert(self.placements[name], "Unknown placement")
    local s = p.slot
    return not not (p.enabled and s and s.state == "ready" and s.presentable ~= false and self:canPresent()
        and (p.format == "banner" or self.now < s.since + p.ttl))
end

function Controller:syncView(p)
    local s = p.slot
    if not p.view or not s then return end
    local preserve = not p.manual and s.state == "providerRetry" and s.showing and self:canPresent()
    local want = p.visible and (self:ready(p.name) or preserve)
    if p.manual then
        if not want and s.requested then
            s.requested, s.bounds = false, nil
            s.placing = self:send("place", {visible=false}, s)
        end
        return
    end
    if want == s.requested or (not want and not s.requested) then return end
    if want and self.now < (s.viewRetry or 0) then return end
    s.requested = want
    self:send(want and "show" or "hide", nil, s)
end

function Controller:visible(name, visible)
    local p = assert(self.placements[name], "Unknown placement")
    assert(p.view and type(visible) == "boolean", "Expected a banner or native and boolean")
    assert(not p.manual or not visible, "Use place for a measured rectangle")
    p.visible = visible
    self:syncView(p)
end

local dimensions = {"xPx", "yPx", "widthPx", "heightPx", "screenWidthPx", "screenHeightPx"}
-- A C++ HUD can supply its measured, completely exposed rectangle instead of
-- giving the Lua adapter a UIDocument. Never re-show stale bounds after a pause.
function Controller:place(name, rect)
    local p = assert(self.placements[name], "Unknown placement")
    assert(p.manual, "Enable manualLayout for a measured view")
    local s = p.slot
    if not self:ready(name) then return false end
    local q, same = {visible=true}, s.showing and s.bounds ~= nil
    for _, key in ipairs(dimensions) do
        local n = rect[key]
        assert(type(n) == "number" and n % 1 == 0, "Expected integer pixel bounds")
        q[key] = n
        same = same and s.bounds[key] == n
    end
    if q.xPx < 0 or q.yPx < 0 or q.widthPx <= 0 or q.heightPx <= 0
        or q.xPx + q.widthPx > q.screenWidthPx or q.yPx + q.heightPx > q.screenHeightPx then
        self:visible(name, false)
        return false
    end
    if s.placing then return false end
    if same then return true end
    p.visible, s.requested, s.bounds = true, true, q
    s.placing = self:send("place", q, s)
    return true
end

function Controller:enable(name, enabled)
    local p = assert(self.placements[name], "Unknown placement")
    assert(type(enabled) == "boolean", "Expected boolean enabled")
    p.enabled = enabled
    if not enabled then
        p.visible = false
        if p.slot and p.slot ~= self.active then self:release(p.slot) end
    end
end

function Controller:show(name, attemptId)
    local p = assert(self.placements[name], "Unknown placement")
    if p.view or not self:ready(name) then return false end
    if p.format == "rewarded" and not text(attemptId) then return false end
    if attemptId and (not text(attemptId) or self.used[attemptId]) then return false end
    if attemptId then self.used[attemptId] = true end
    local s = p.slot
    self.active, s.state, s.attempt = s, "presenting", attemptId
    for _, key in ipairs(self.names) do self:syncView(self.placements[key]) end
    self:send("show", nil, s)
    return true
end

function Controller:status(name)
    if name then
        local p = assert(self.placements[name], "Unknown placement")
        local s = p.slot
        return {enabled=p.enabled, ready=self:ready(name), loaded=s ~= nil and s.state == "ready",
            state=s and s.state or "idle", slot=s and s.id,
            placing=s ~= nil and s.placing ~= nil, placement=s and s.placement,
            presentationReady=s and s.presentable,
            resumeRemainingMs=s and s.windowAt and math.max(0, s.windowAt - self.now),
            widthPx=s and s.width, heightPx=s and s.height, showing=s and s.showing or false,
            retryAtMs=math.max(p.retryAt, self.cooldowns[p.unit] or 0),
            localAsset=(self.recoverable and p.enabled and self.focus and self.canShow
                and not self.prompt and not self.active and not self.stopped) and p.localAsset or nil}
    end
    local prompt = self.phase == "consent" or self.phase == "tracking"
    return {phase=self.phase, platform=self.platform, prompting=prompt and self.prompt ~= nil, retryAtMs=self.retryAt,
        canRequestAds=self.phase == "ready",
        active=self.active and self.active.p.name, consent=copy(self.privacyInfo)}
end

function Controller:tick(frame, updates)
    if self.stopped then return end
    assert(type(frame.nowMs) == "number" and frame.nowMs >= self.now, "Expected monotonic nowMs")
    local resumed = frame.resumed or (self.background and frame.foreground)
    self.now, self.background = frame.nowMs, not frame.foreground
    self.focus = frame.foreground == true and frame.focused == true
    self.canPrompt, self.canShow = frame.canPrompt == true, frame.canShow == true
    -- Drain callbacks from paused frames before expiring old delegates.
    for _, row in ipairs(updates or {}) do
        -- The native error event carries the precise cooldown. A rejection
        -- itself carries only a string code and can be delivered first.
        local e = row.event
        if e and e.type == "error" and e.cooldownRemainingMs and self.slots[e.slot] then
            self.slots[e.slot].cooldown = e.cooldownRemainingMs
        end
    end
    for _, row in ipairs(updates or {}) do
        if row.event then self:onEvent(row.event) else self:commandResult(row) end
    end
    for _, s in pairs(self.slots) do
        if s.expires and self.now >= s.expires then
            self:notify({type="rewardExpired"}, s)
            self:release(s)
        end
    end
    if resumed and self.phase == "ready" then self.phase, self.retryAt = "check", 0 end
    self:advancePrivacy()
    local available = self.phase == "ready" and self.focus and not self.active
    local preload = available and frame.canLoad ~= false
    for _, name in ipairs(self.names) do
        local p = self.placements[name]
        local s = p.slot
        if resumed and s and p.format == "appOpen" and self.platform == "android" and s.state == "ready" then
            s.presentable, s.probeAt, s.probing = false, self.now, nil
        end
        if s and s ~= self.active and p.format ~= "banner" and self.now >= s.since + p.ttl then
            self:notify({type="expired", code="age"}, s)
            self:release(s)
        elseif s and available and not p.view and s.state == "ready" and not s.probing
            and self.now >= s.probeAt then
            s.probing = self:send("state", nil, s)
            s.probeAt = self.now + 30000
        end
        if preload and p.enabled and not p.slot and self.now >= math.max(p.retryAt, self.cooldowns[p.unit] or 0) then
            self:start(p)
        end
        self:syncView(p)
    end
end

function Controller:stop()
    if self.active then return false end
    for _, s in pairs(self.slots) do
        if s.expires then return false end
    end
    self:resetInventory()
    self.stopped, self.phase, self.pending, self.prompt = true, "stopped", {}, nil
    return true
end

return new
