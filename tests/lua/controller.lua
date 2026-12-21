-- Simulate delivery on real game frames. Use the same policy the C++ export embeds.
local create = require("wortise_controller")
local function result(cmd, value, code) return {id=cmd.id, value=value, code=code} end
local function event(cmd, kind, extra)
    local e = extra or {}
    e.type, e.slot, e.format = kind, cmd.request.slot, cmd.request.format
    return {event=e}
end
local function frame(ads, ms, messages, fields)
    local f = {nowMs=ms,foreground=true,focused=true,canPrompt=true,canShow=true}
    for k,v in pairs(fields or {}) do f[k] = v end
    ads:tick(f, messages)
    return ads:drain() or {}
end
local function find(commands, op, name)
    for _, c in ipairs(commands) do
        if c.request.op == op and (not name or c.name == name) then return c end
    end
end
local function one(commands, op)
    assert(#commands == 1 and commands[1].request.op == op, "Expected only "..op)
    return commands[1]
end
local function events(c, kind)
    local n, seen = 0
    while true do
        local e = c:poll()
        if not e then return n, seen end
        assert(not e.adUnitId and not e.appKey)
        if e.type == kind then n, seen = n+1, e end
    end
end
local function start(placements, platform, child, att)
    local ads = create({init={appKey="editor",childDirected=child}, placements=placements,att=att}, "qa.")
    assert(#frame(ads,0,nil,{focused=false}) == 0)
    local init = one(frame(ads,0), "initialize")
    assert(#frame(ads,0,{result(init, {ready=true,platform=platform or "android"})},{canPrompt=false}) == 0)
    assert(not ads:privacy())
    local cmp = one(frame(ads,0), "requestConsent")
    assert(not cmp.request.force and not cmp.request.edit and not ads:privacy())
    return ads, cmp
end
local nonpersonal = {finished=true,canRequestAds=true,canRequestPersonalizedAds=false,consentStatus="obtained"}
local function ready(placements)
    local ads, consent = start(placements)
    local loads = frame(ads,0,{result(consent,nonpersonal)})
    local replies = {}
    for _,load in ipairs(loads) do
        assert(load.request.op == "load")
        replies[#replies+1] = event(load,"loaded")
        replies[#replies+1] = result(load,{loaded=true})
    end
    assert(#frame(ads,1,replies) == 0)
    return ads, loads
end

-- Failed update with and without a previous UMP decision. Never infer consent
-- from finished, personalization, location, a closed dialog or presence of data.
for _, cached in ipairs({true,false}) do
    local ads, consent = start({pause={format="interstitial", localAsset="menu-card"}})
    local read = one(frame(ads,1,{result(consent,nil,"sdk_error")}),"getConsent")
    local commands = frame(ads,2,{result(read,cached and nonpersonal or
        {finished=true,canRequestAds=false,canRequestPersonalizedAds=true,consentStatus="required",exists=true})})
    if cached then
        one(commands, "load")
        assert(not ads:status("pause").localAsset)
    else
        assert(#commands==0 and ads:status("pause").localAsset=="menu-card")
        assert(not ads:ready("pause") and not ads:show("pause"))
        assert(#frame(ads,30001)==0 and #frame(ads,30002,nil,{canPrompt=false})==0)
        local retry = one(frame(ads,30003),"requestConsent")
        assert(not ads:status("pause").localAsset)
        local load = one(frame(ads,30004,{result(retry,nonpersonal)}),"load")
        assert(not ads:status("pause").localAsset)
        assert(#frame(ads,30005,{result(load,{loading=true})})==0 and not ads:ready("pause"))
    end
end
for _,status in ipairs({"authorized","restricted","denied","notDetermined","missing_usage_description"}) do
    local ads,consent = start({coins={format="rewarded"}},"ios")
    local info = {finished=true,canRequestAds=true,canRequestPersonalizedAds=true,tracking="notDetermined"}
    assert(#frame(ads,1,{result(consent,info)},{focused=false})==0)
    local prompt = one(frame(ads,2),"requestTracking")
    local reply
    if status == "missing_usage_description" then reply=result(prompt,nil,status)
    else reply=result(prompt,{status=status}) end
    local commands = frame(ads,3,{reply})
    if status=="notDetermined" then
        assert(#commands==0 and #frame(ads,502)==0)
        prompt=one(frame(ads,503),"requestTracking")
        commands=frame(ads,504,{result(prompt,{status=status})})
    end
    local check = one(commands,"getConsent")
    info.tracking=status
    one(frame(ads,505,{result(check,info)}),"load")
    assert(ads:status().phase=="ready")
end
for _,case in ipairs({"child","denied","restricted","authorized","optOut","noPersonalization"}) do
    local ads,consent = start({play={format="rewarded"}},"ios",case=="child",case~="optOut")
    local status = (case=="denied" or case=="restricted" or case=="authorized") and case or "notDetermined"
    one(frame(ads,1,{result(consent,{finished=true,canRequestAds=true,
        canRequestPersonalizedAds=case~="noPersonalization",tracking=status})}),"load")
end
-- Consent changes on resume invalidate previously prepared inventory, including
-- loaded banners. A stale event is not allowed to resurrect the previous slot.
do
    local ads,loads=ready({banner={format="banner"},play={format="rewarded"}})
    assert(ads:ready("play"))
    assert(#frame(ads,5,nil,{foreground=false})==0 and not ads:ready("play"))
    local check=one(frame(ads,6),"getConsent")
    assert(not ads:ready("play"))
    local cmds=frame(ads,7,{result(check,{finished=true,canRequestAds=false})})
    assert(#cmds==2 and find(cmds,"destroy","banner") and find(cmds,"destroy","play"))
    assert(#frame(ads,8,{event(loads[1],"loaded")})==0 and not ads:ready("play"))
    assert(ads:privacy())
    local manual=one(ads:drain(),"requestConsent")
    assert(not manual.request.edit and not manual.request.force and manual.request.keepDismissedRewards)
    assert(#frame(ads,9,{result(manual,nonpersonal)})==2)
end
for _, platform in ipairs({"ios","android"}) do
    local ads, consent=start({},platform)
    frame(ads,1,{result(consent,{finished=true,canRequestAds=true,privacyOptionsRequired=true})})
    assert(ads:status().canRequestAds and ads:privacy())
    local privacy=one(ads:drain(),"requestConsent")
    assert(privacy.request.edit and not privacy.request.force)
    assert(ads:status().prompting and not ads:status().canRequestAds)
end
do
    local ads, consent=start({coins={format="rewarded"}})
    assert(#frame(ads,0,{result(consent,{finished=true,canRequestPersonalizedAds=true})})==0)
    local _,err=events(ads,"error")
    assert(err.code=="update_native_plugin" and ads:status().phase=="incompatible")
    assert(#frame(ads,1000000)==0 and not ads:privacy())
end
print("PASS privacy, previous permission, local-only fallback, ATT and revocation")

-- Provider owns banner retries, both on first fill and refresh. Other formats
-- respect a cooldown even when it exceeds the maximum local backoff.
do
    local ads, consent=start({bar={format="banner"},coins={format="rewarded"}})
    local loads=frame(ads,1,{result(consent,nonpersonal)})
    local bar,video=find(loads,"load","bar"),find(loads,"load","coins")
    local cmds=frame(ads,2,{
        event(bar,"failed",{phase="load",code="NO_FILL"}), result(bar,{loaded=false}),
        result(video,{loading=true}),event(video,"failed",{phase="load",code="NO_FILL",cooldownRemainingMs=300500})})
    one(cmds,"destroy")
    assert(ads:status("bar").state=="providerRetry" and ads:status("coins").retryAtMs==300502)
    assert(#frame(ads,180000)==0)
    ads:visible("bar",true)
    local show=one(frame(ads,185000,{event(bar,"loaded",{widthPx=123,heightPx=45})}),"show")
    assert(ads:status("bar").slot==bar.request.slot)
    assert(#frame(ads,185001,{result(show,true),event(bar,"shown")})==0)
    assert(#frame(ads,190000,{event(bar,"failed",{phase="load",code="NO_FILL"})})==0)
    ads:visible("bar",false)
    one(ads:drain(),"hide")
    assert(#frame(ads,195000,{event(bar,"hidden"),event(bar,"loaded")})==0)
    assert(ads:status("bar").widthPx==123 and ads:status("bar").heightPx==45)
    assert(#frame(ads,300501)==0)
    local nextVideo=one(frame(ads,300502),"load")
    assert(nextVideo.name=="coins" and nextVideo.request.slot~=video.request.slot)
    one(frame(ads,300503,{event(nextVideo,"failed",{phase="load",code="NO_FILL"})}),"destroy")
    assert(ads:status("coins").retryAtMs==360503)
    local retry=one(frame(ads,360503),"load")
    one(frame(ads,360504,{result(retry,nil,"cooldown"),
        event(retry,"error",{op="load",code="cooldown",cooldownRemainingMs=400000})}),"destroy")
    assert(ads:status("coins").retryAtMs==760504)
end

-- Don't reuse stale or rotated inventory. Probes must not consume the active
-- ad if the game requested presentation while the probe was in flight.
do
    local ads,loads=ready({launch={format="appOpen"}})
    assert(ads:show("launch"))
    local show=one(ads:drain(),"show")
    assert(#frame(ads,2,{result(show,nil,"busy")})==0 and ads:ready("launch"))
    local probe=one(frame(ads,30001),"state")
    local cmd=frame(ads,30002,{result(probe,{loaded=true,orientationMismatch=true})})
    local new=find(cmd,"load")
    assert(find(cmd,"destroy") and new and new.request.slot~=loads[1].request.slot)
    assert(#frame(ads,30003,{event(new,"loaded")})==0)
    probe=one(frame(ads,60003),"state")
    assert(ads:show("launch"))
    show=one(ads:drain(),"show")
    assert(#frame(ads,60004,{result(probe,{loaded=false}),event(new,"shown"),result(show,true)})==0)
    assert(#frame(ads,4000000)==0 and not ads:ready("launch"))
    cmd=frame(ads,4000001,{event(new,"dismissed")})
    assert(find(cmd,"load") and find(cmd,"destroy"))
end
do
    local ads=ready({bar={format="banner"},card={format="native"},video={format="rewarded"},pause={format="interstitial"}})
    local cmds=frame(ads,3000000,nil,{canLoad=false})
    assert(#cmds==3 and not find(cmds,"destroy","bar") and not ads:ready("pause"))
    assert(#frame(ads,3000001)==3 and ads:ready("bar"))
    ads:enable("pause",false)
    one(ads:drain(),"destroy")
    assert(#frame(ads,3000002)==0 and not ads:ready("pause"))
end
do
    local ads, consent=start({coins={format="rewarded"}})
    assert(#frame(ads,0,{result(consent,nil,"busy")})==0)
    assert(#frame(ads,499)==0)
    assert(#frame(ads,500,nil,{canPrompt=false})==0)
    local cmp=one(frame(ads,505),"requestConsent")
    local load=one(frame(ads,506,{result(cmp,nonpersonal)}),"load")
    local replacement=one(frame(ads,507,{event(load,"loaded"),event(load,"destroyed"),result(load,true)}),"load")
    assert(replacement.request.slot~=load.request.slot)
end
print("PASS dynamic cooldowns, banner self-retry, TTL, orientation, probes and toggles")

-- Reward and dismissal can cross in either order. Include duplicates, abandoned
-- attempts, a privacy change, a delayed callback after a long engine pause and
-- two concurrent post-dismissal callbacks for the same placement.
do
    local ads,loads=ready({coins={format="rewarded"}})
    local a=loads[1]
    assert(not ads:show("coins") and ads:show("coins","tx1"))
    local show=one(ads:drain(),"show")
    local b=one(frame(ads,2,{result(show,true),event(a,"dismissed"),event(a,"dismissed")}),"load")
    assert(not ads:stop() and events(ads,"dismissed")==1)
    frame(ads,3,{event(b,"loaded")})
    assert(not ads:show("coins","tx1") and ads:show("coins","tx2"))
    one(ads:drain(),"show")
    local c=one(frame(ads,4,{event(b,"dismissed")}),"load")
    assert(c.request.slot~=a.request.slot and c.request.slot~=b.request.slot)
    assert(ads:privacy())
    local privacy=find(ads:drain(),"requestConsent")
    assert(privacy.request.keepDismissedRewards)
    local d=one(frame(ads,5,{result(privacy,nonpersonal)}),"load")
    local function paid(cmd)
        return event(cmd,"rewarded",{reward={success=true,amount=1}})
    end
    local cmds=frame(ads,48000,{event(d,"loaded"),paid(b),paid(b),paid(c)})
    one(cmds,"destroy")
    local n,r=events(ads,"rewarded")
    assert(n==1 and r.attemptId=="tx2" and ads:ready("coins"))
    cmds=frame(ads,121000,{paid(a),paid(a)})
    assert(find(cmds,"destroy").request.slot==a.request.slot and find(cmds,"state").request.slot==d.request.slot)
    n,r=events(ads,"rewarded")
    assert(n==1 and r.attemptId=="tx1")
    assert(ads:show("coins","tx3"))
    one(ads:drain(),"show")
    local ending=frame(ads,121001,{event(d,"completed",{reward={success=false}}),paid(d),event(d,"dismissed")})
    assert(#ending==2 and events(ads,"rewarded")==0)
    local e=find(ending,"load")
    frame(ads,121002,{event(e,"loaded")})
    assert(ads:show("coins","tx4"))
    one(ads:drain(),"show")
    one(frame(ads,121003,{event(e,"dismissed")}),"load")
    ads:enable("coins",false)
    one(ads:drain(),"destroy")
    one(frame(ads,241003),"destroy")
    assert(events(ads,"rewardExpired")==1)
    frame(ads,241004,{paid(e)})
    assert(events(ads,"rewarded")==0 and ads:stop())
end
do
    local ads,loads=ready({coins={format="rewarded"}})
    local video=loads[1]
    assert(ads:show("coins","txn"))
    one(ads:drain(),"show")
    local cmds=frame(ads,2,{event(video,"completed",{reward={success=true}}),
        event(video,"rewarded",{reward={success=true}}),event(video,"dismissed")})
    assert(#cmds==2 and events(ads,"rewarded")==1)
end
print("PASS late, duplicate, skipped, expired, concurrent and pre-dismissal rewards")

do
    local ads=ready({launch={format="appOpen"}})
    local read=one(frame(ads,100,{}, {resumed=true}),"getConsent")
    local state=one(frame(ads,110,{result(read,nonpersonal)}),"state")
    assert(not ads:ready("launch") and not ads:show("launch"))
    assert(#frame(ads,120,{result(state,{loaded=true,presentationReady=false,resumeRemainingMs=480})})==0)
    assert(ads:status("launch").resumeRemainingMs==480 and not ads:show("launch"))
    assert(#frame(ads,599)==0)
    state=one(frame(ads,600),"state")
    assert(#frame(ads,610,{result(state,{loaded=true,presentationReady=true,resumeRemainingMs=0})})==0)
    assert(ads:ready("launch") and not ads:drain()) -- no delayed presentation
end
do
    local ads,loads=ready({card={format="native",manualLayout=true}})
    local id = loads[1].request.slot
    assert(id==loads[1].request.htmlId)
    local rect={xPx=20,yPx=57,widthPx=601,heightPx=409,screenWidthPx=1326,screenHeightPx=612}
    assert(ads:place("card",rect))
    local show=one(ads:drain(),"place")
    assert(show.request.htmlId==id and show.request.visible)
    rect.yPx=-1
    assert(not ads:place("card",rect))
    local hide=one(ads:drain(),"place")
    assert(not hide.request.visible)
    assert(#frame(ads,2,{result(hide,{showing=false,placement="hidden"}),
        result(show,{showing=true,placement="visible"})})==0)
    assert(not ads:status("card").showing)
    rect.yPx=20
    assert(ads:place("card",rect))
    show=one(ads:drain(),"place")
    frame(ads,3,{result(show,{showing=true,placement="visible"})})
    assert(ads:place("card",rect) and not ads:drain())
    one(frame(ads,4,{},{focused=false}),"place")
    assert(#frame(ads,5)==0) -- wait for fresh bounds
end
print("PASS Android resume readiness, no queued shows, measured native view and urgent hide")
