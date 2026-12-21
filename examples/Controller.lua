-- App-scoped sample. Pass game policy and entitlements each frame. Supply your
-- own localized text and a reserved, non-interactive element for the local ad.
local W = require("wortise")
local Session = {}
Session.__index = Session

function Session.new(init, units, grantOnce, onEvent)
    local self = setmetatable({grantOnce=grantOnce, onEvent=onEvent}, Session)
    self.ads = W.controller({
        init=init, att=true,
        placements={
            coins={format="rewarded", adUnitId=units.coins},
            level={format="interstitial", adUnitId=units.level, enabled=false},
            launch={format="appOpen", adUnitId=units.launch, enabled=false},
            menu={format="banner", adUnitId=units.menu, enabled=false, size="adaptive",
                  position="bottom", refreshSeconds=60, localAsset="house"},
            news={format="native", adUnitId=units.news, enabled=false},
        },
    })
    return self
end

function Session:bindMenu(doc, promotion)
    self.doc, self.promotion = doc, promotion
    self.ads:enable("news", false)
    self.ads:bindHtml("news", doc, "#native-ad")
end

function Session:update(frame)
    local ads = self.ads
    -- Wait for the purchase state before enabling automatic ad inventory.
    local automatic = frame.entitlementsKnown and not frame.noAds
    local menu = automatic and frame.menuSafe and not frame.purchasing
    ads:enable("level", automatic)
    ads:enable("launch", automatic)
    ads:enable("menu", automatic)
    ads:enable("news", automatic and self.doc ~= nil and self.doc.exists)
    ads:tick({
        nowMs=math.floor(Engine.systemTime*1000), resumed=frame.resumed,
        foreground=Engine.isVisible, focused=Engine.isFocused,
        canPrompt=frame.privacySafe and not frame.purchasing,
        canShow=frame.presentationSafe and not frame.purchasing,
    })
    -- Verify the physical banner fits the reserved strip before exposing it.
    local banner = ads:status("menu")
    local fits = (banner.widthPx or 0) > 0 and (banner.heightPx or 0) > 0
        and banner.widthPx <= frame.stripWidthPx and banner.heightPx <= frame.stripHeightPx
    ads:visible("menu", menu and fits and not frame.showNews)
    ads:visible("news", menu and frame.showNews)
    if self.doc and self.doc.exists then
        local localAd = self.doc:getElementById("house-ad")
        if localAd then
            local useHouse = menu and not frame.showNews and banner.localAsset == "house" and self.promotion
            localAd.textContent = useHouse or ""
            localAd.style.display = useHouse and "block" or "none"
        end
    end
    while true do
        local e = ads:poll()
        if not e then break end
        if e.type == "rewarded" and e.name == "coins" then
            -- Atomically record attemptId with the game's actual grant.
            self.grantOnce(e.attemptId)
        end
        if self.onEvent then self.onEvent(e) end
    end
end

function Session:watch(transactionId)
    return self.ads:show("coins", transactionId) -- user gesture only
end
function Session:levelEnded(allowed)
    return allowed and self.ads:show("level")
end
function Session:resumeOpportunity(stillWaiting)
    return stillWaiting and self.ads:show("launch")
end
function Session:privacySettings() return self.ads:privacy() end
return Session
