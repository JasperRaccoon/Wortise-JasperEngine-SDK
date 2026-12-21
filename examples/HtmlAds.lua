-- Attach to the GameObject with HtmlAds.html. Call :open() after initialization
-- and consent. The slot is local to this instance. Pass a unique name per list.
---@class HtmlAds : ScriptInstance
local HtmlAds = { properties = {} }
local W = require("wortise")

function HtmlAds:open(slot, format, adUnitId, preview)
    self:close()
    local doc = UIDocument(self.scene, self.entity)
    local box = assert(doc:getElementById("ad"), "Expected #ad")
    box.classList:toggle("card", format == "native")
    box.classList:toggle("preview", preview == true)
    box.textContent = preview and "Publicidad · Vista previa" or ""
    box.style.display = "block"
    local ad
    self.listener = W.on(function(e)
        if self.ad == ad and e.slot == slot and e.htmlId == ad.tag and e.type == "failed"
            and not (format == "banner" and e.phase == "load") and box:isValid() then
            box.style.display = "none"
        end
    end, self)
    ad = W.bindHtml(doc, "#ad", {
        slot = slot, format = format, adUnitId = adUnitId,
        when = function() return self.isActiveAndEnabled and not self.menuOpen end,
    }, function(_, _, code)
        if code and self.ad == ad and box:isValid() then box.style.display = "none" end
    end)
    self.ad = ad
    return ad
end

-- Call before opening a custom overlay in another document.
function HtmlAds:setMenuOpen(open)
    self.menuOpen = open
    if self.ad then self.ad:sync() end
end

function HtmlAds:close()
    if self.listener then W.off(self.listener); self.listener = nil end
    if self.ad then self.ad:destroy(); self.ad = nil end
end

function HtmlAds:onDisable() self:close() end
function HtmlAds:onDestroy() self:close() end
return HtmlAds
