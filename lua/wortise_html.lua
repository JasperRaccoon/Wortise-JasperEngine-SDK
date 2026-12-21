-- Only geometry crosses the bridge. The creative and touch handling stay in
-- Wortise's own view. Screen coordinates have a top-left origin on both OSes.
---@class WortiseHtmlOptions : WortiseLoad
---@field format? "banner"|"native" Default banner, mediumRectangle
---@field autoSize? boolean Default true. Fit the placeholder to the ad. Native uses the CSS width.
---@field when? fun():boolean Optional visibility gate for menus in other layers.

---@class WortiseHtmlBinding
---@field slot string
---@field showing boolean Last acknowledged native visibility
---@field reason string
---@field destroyed boolean
local Binding = {}
Binding.__index = Binding
local serial = 0
local blocked = {}
local unsupportedMasks = {"clip-path", "mask-image"}

local function round(n) return math.floor(n + 0.5) end
local function clips(v) return v and v ~= "" and v ~= "visible" end
local function border(style, side)
    local prefix = "border-" .. side
    if style[prefix .. "-style"] == "none" then return 0 end
    return tonumber((style[prefix .. "-width"] or ""):match("[%d.]+")) or 0
end

-- Keep the entire creative inside every scrollport. A native view cannot be
-- clipped, faded or rotated by the engine's CSS compositor.
local function exposed(el, box)
    local node, clipped = el, false
    while node do
        local s = node.style
        if s.display == "none" or s.visibility == "hidden" or s.visibility == "collapse"
            or (tonumber(s.opacity) or 1) < 1 or s.pointerEvents == "none" then return false end
        local t = s.transform or ""
        if t ~= "" and t ~= "none" and t:gsub("translate[%a%d]*%b()", ""):find("%S") then return false end
        for _, name in ipairs(unsupportedMasks) do
            local v = s[name]
            if v and v ~= "" and v ~= "none" then return false end
        end
        if node ~= el then
            local x, y = clips(s.overflowX), clips(s.overflowY)
            if x or y then
                local r = node:getBoundingClientRect()
                local left, top = r.left + border(s, "left"), r.top + border(s, "top")
                if x and (box.left < left or box.right > left + node.clientWidth) then clipped = true end
                if y and (box.top < top or box.bottom > top + node.clientHeight) then clipped = true end
            end
        end
        node = node.parentElement
    end
    return true, clipped
end

local function inline(style, name)
    return (";" .. style.cssText):match(";%s*" .. name .. "%s*:%s*([^;]+)")
end

local function restore(self)
    local el = self.element
    if el and el:isValid() then
        for name, saved in pairs(self.styles) do
            if inline(el.style, name) == saved.written then el.style[name] = saved.original end
        end
    end
    self.element, self.styles, self.last, self.measured = nil, {}, nil, nil
end

local function fit(self, name, px, scale)
    if not px or px <= 0 then return end
    local value = math.ceil(px / scale - 0.00001) .. "px"
    local style = self.element.style
    local saved = self.styles[name]
    if not saved then
        saved = {original=inline(style, name)}
        self.styles[name] = saved
    end
    if saved.written ~= value then
        style[name] = value
        saved.written = value
    end
end

local function frame(self)
    local doc = self.doc
    if not doc.exists then self:destroy(); return end
    if not self.ready or not self.enabled or not Engine.isVisible or not Engine.isFocused
        or not doc.activeInHierarchy or not doc.loaded or not doc.visible or not Engine.isSceneRunning(doc.scene)
        or (self.when and not self.when()) then return end
    local component = doc:getUIDocumentComponent()
    if not component.enabled or not component.interactive or component.renderMode ~= UIDocumentRenderMode.SCREEN
        or doc.scene.htmlUiRenderMode == UIRenderMode.CAMERA or doc:querySelector("dialog[open]") then return end
    -- Re-resolve after DOM edits, data-if, hot reload or a list recycling rows.
    local el
    if self.id then el = doc:getElementById(self.id)
    else el = doc:querySelector(self.selector) end
    if self.element and (not self.element:isValid() or self.element ~= el) then restore(self) end
    if not el or not el:isValid() then return end
    self.element = el
    local size, v = doc.scene:getCanvasScaler().canvasSize, Engine.viewRect
    local w, h = round(size.x), round(size.y)
    local sw, sh = System.getScreenWidth(), System.getScreenHeight()
    if w <= 0 or h <= 0 or sw <= 0 or sh <= 0 or v.width <= 0 or v.height <= 0 then return end
    local sx, sy = v.width / w, v.height / h
    local box = el:getBoundingClientRect()
    local visible, clipped = exposed(el, box)
    if box.width <= 0 or not visible then return end
    local x, y = round(v.x + box.left * sx), round(v.y + box.top * sy)
    -- Round position and size independently. Rounding both edges would make
    -- a fractional-width card alternate between two widths during scrolling.
    local right, bottom = x + round(box.width * sx), y + round(box.height * sy)
    local safe = Screen.safeAreaPixels
    -- At a new scale even a 300 CSS px placeholder can be wider than the
    -- phone. Ask for the intrinsic size with a zero-height box first. This
    -- cannot show the ad or generate an impression, even behind a scrollport.
    local measured = self.measured
    local width = math.min(sw, right - x)
    if width <= 0 then return end
    if self.autoSize and (not measured or measured.sx ~= sx or measured.sy ~= sy
        or measured.sw ~= sw or measured.sh ~= sh or (self.format == "native" and measured.width ~= width)) then
        return {visible=true, xPx=0, yPx=0, widthPx=width, heightPx=0,
                screenWidthPx=sw, screenHeightPx=sh}, sx, sy
    end
    if clipped or box.left < 0 or box.top < 0 or box.right > w or box.bottom > h
        or x < math.max(0, round(safe.x)) or y < math.max(0, round(safe.y))
        or right > math.min(sw, round(safe.x + safe.width)) or bottom > math.min(sh, round(safe.y + safe.height))
        or right <= x or bottom <= y then return end
    return {visible=true, xPx=x, yPx=y, widthPx=right-x, heightPx=bottom-y,
            screenWidthPx=sw, screenHeightPx=sh}, sx, sy
end

local function same(a, b)
    return a and a.visible == b.visible and a.xPx == b.xPx and a.yPx == b.yPx
        and a.widthPx == b.widthPx and a.heightPx == b.heightPx
        and a.screenWidthPx == b.screenWidthPx and a.screenHeightPx == b.screenHeightPx
end

local function close(self, release, reason)
    if self.destroyed then return end
    self.destroyed, self.showing, self.reason = true, false, reason
    blocked[self] = nil
    Engine.onDraw:remove(self.tag)
    self.api.off(self.listener)
    pcall(restore, self)
    self.doc, self.when = nil, nil
    if release then self.invoke("destroy", {slot=self.slot, htmlId=self.tag}) end
end

local function awaitBanner(self, reason)
    -- A refresh can fail while an older move is still in flight. Drop its
    -- acknowledgment and hide the stale rectangle until the next loaded event.
    local hide = self.showing or self.pending ~= nil
    self.pending, self.last, blocked[self] = nil, nil, nil
    self.ready, self.showing, self.reason = false, false, reason
    if hide then self.invoke("place", {slot=self.slot, htmlId=self.tag, visible=false}) end
end

local function update(self)
    local q, sx, sy = frame(self)
    if self.destroyed or not self.ready then return end
    q = q or {visible=false}
    if self.retry > 0 and q.visible then self.retry = self.retry - 1; return end
    -- Do not enqueue a backlog while scrolling. An urgent hide always wins
    -- over an earlier pending move. Its callback invalidates the older one.
    if same(self.last, q) and self.sx == sx and self.sy == sy then return end
    if self.pending and q.visible then return end
    self.last, self.pending, self.sx, self.sy = q, q, sx, sy
    q.slot, q.htmlId = self.slot, self.tag
    local el = self.element
    self.invoke("place", q, function(result, _, code)
        if self.destroyed or self.pending ~= q then return end
        self.pending = nil
        if code then
            if self.format == "banner" and code == "not_loaded" then return awaitBanner(self, code) end
            if code == "busy" or code == "not_ready" then
                self.retry = 12
                self.last, self.showing, self.reason = nil, false, code
                return
            end
            return close(self, code ~= "unknown_slot", code)
        end
        self.showing, self.reason = result.showing, result.placement
        blocked[self] = self.reason == "overlap" or nil
        if self.showing then
            -- A sibling may now fit without either ad having been reloaded.
            for other in pairs(blocked) do other.last = nil end
        end
        if self.autoSize and q.visible and el:isValid() and el == self.element then
            if self.reason == "viewport" then return end
            self.measured = {sx=sx, sy=sy, sw=q.screenWidthPx, sh=q.screenHeightPx, width=q.widthPx}
            if self.format == "banner" then fit(self, "width", result.widthPx, sx) end
            fit(self, "height", result.heightPx, sy)
        end
    end)
end

function Binding:sync()
    if self.destroyed then return end
    local ok = pcall(update, self)
    if not ok then close(self, true, "document_error") end
end

---@param visible boolean
function Binding:setVisible(visible)
    assert(type(visible) == "boolean", "Expected boolean visibility")
    self.enabled = visible
    self:sync()
end

function Binding:destroy() close(self, true, "destroyed") end

return function(W, invoke, doc, selector, config, cb)
    assert(doc and type(selector) == "string" and selector:find("%S"), "Expected a UIDocument and selector")
    assert(type(config) == "table" and type(config.slot) == "string" and config.slot:find("%S"), "Expected slot")
    assert(config.when == nil or type(config.when) == "function", "Expected when()")
    assert(config.autoSize == nil or type(config.autoSize) == "boolean", "Expected boolean autoSize")
    local q = {}
    for k, v in pairs(config) do if k ~= "when" and k ~= "autoSize" then q[k] = v end end
    q.format = q.format or "banner"
    if q.format == "banner" and q.size == nil then q.size = "mediumRectangle" end
    serial = serial + 1
    q.htmlId = "Wortise.html." .. serial
    local self = setmetatable({api=W, invoke=invoke, doc=doc, selector=selector, slot=q.slot,
        tag=q.htmlId, id=selector:match("^#([%a_][%w_%-]*)$"), format=q.format,
        autoSize=config.autoSize ~= false, when=config.when,
        enabled=true, ready=false, destroyed=false, showing=false, reason="loading", styles={}, retry=0}, Binding)
    self.listener = W.on(function(e)
        if self.destroyed then return end
        if e.htmlId ~= self.tag then
            -- A previously obstructing ad may have moved or gone away.
            if self.reason == "overlap" and (e.type == "hidden" or e.type == "destroyed" or e.type == "layout") then
                self.last = nil
            end
            return
        end
        if e.type == "destroyed" then close(self, false, "destroyed")
        elseif e.type == "failed" then
            if self.format == "banner" and e.phase == "load" then
                -- A refresh or a first fill can fail. The same provider view
                -- owns its retry timer and may emit loaded again.
                awaitBanner(self, e.code)
            else close(self, true, e.code) end
        -- A same-size refresh can stay on screen. The next placement returns
        -- the new intrinsic size if the provider did change it.
        elseif e.type == "loaded" then self.ready, self.last = true, nil
        elseif e.type == "layout" or e.type == "hidden" then
            self.showing = e.showing
            if e.type == "layout" or e.placement == "invalidated" then self.last = nil end
        end
    end)
    Engine.onDraw:add(self.tag, function() self:sync() end)
    local sent, err = pcall(W.load, q, function(result, message, code)
        if code then close(self, false, code) end
        if cb then cb(result, message, code) end
    end)
    if not sent then
        close(self, false, "bad_args")
        error(err, 2)
    end
    return self
end
