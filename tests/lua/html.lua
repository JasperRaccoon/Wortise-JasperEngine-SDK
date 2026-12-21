-- Run from tests/lua/test.lua after the normal consent flow.
return function(W, run, drain, listeners)
    local calls, history, hooks = Native.callAsync, {}, {}
    Native.callAsync = function(name, method, args, ...)
        local q = args[1]
        history[#history+1] = q
        assert(q.when == nil and q.autoSize == nil and q.document == nil and q.selector == nil)
        return calls(name,method,args,...)
    end
    local function count(op)
        local n = 0
        for _,q in ipairs(history) do if q.op == op then n = n + 1 end end
        return n
    end
    local function draw()
        for _,fn in pairs(hooks) do fn() end
    end
    local function tick() draw(); drain() end
    local function rect(x,y,w,h)
        return {x=x, y=y, left=x, top=y, width=w, height=h, right=x+w, bottom=y+h}
    end
    -- A letterboxed surface with non-uniform scaling. The document's Canvas
    -- Scaler differs from the game canvas and notches constrain the result.
    Engine = {canvasWidth=1920, canvasHeight=1080, isVisible=true, isFocused=true,
        viewRect=rect(50,60,1000,1200), isSceneRunning=function() return true end,
        onDraw={add=function(_,k,fn) hooks[k]=fn end, remove=function(_,k) hooks[k]=nil end}}
    System = {getScreenWidth=function() return 1100 end, getScreenHeight=function() return 1320 end}
    Screen = {safeAreaPixels=rect(0,80,1100,1200)}
    UIRenderMode, UIDocumentRenderMode = {CAMERA=1,OVERLAY=0}, {SCREEN=0,TEXTURE=1}
    local component = {enabled=true,interactive=true,renderMode=0}
    local scene = {htmlUiRenderMode=0,
        getCanvasScaler=function() return {canvasSize={x=500.2,y=400.1}} end}
    local doc = {exists=true, activeInHierarchy=true, visible=true, loaded=true, scene=scene,
        getUIDocumentComponent=function() return component end}
    local function node(x,y,w,h,parent)
        return {parentElement=parent, valid=true, style={cssText=""}, rect=rect(x,y,w,h), clientWidth=w, clientHeight=h,
            isValid=function(self) return self.valid end,
            getBoundingClientRect=function(self) return self.rect end}
    end
    local feed = node(10,20,470,330)
    feed.style.overflowY, feed.style.overflowX = "auto", "hidden"
    local box = node(50,35,180,100,feed)
    function doc:querySelector(selector)
        if selector == "dialog[open]" then return self.dialog end
        assert(selector == "#ad")
        return box
    end
    function doc:getElementById(id) assert(id == "ad"); return box end
    local allowed, accepted = true, false
    local config = {slot="html", autoSize=false, when=function() return allowed end}
    local b = W.bindHtml(doc, "#ad", config, function(_,_,code) assert(not code); accepted=true end)
    assert(not accepted and not b.showing and not config.htmlId)
    drain(); tick()
    assert(accepted and b.showing and b.reason=="visible")
    local state = run("state","html")
    assert(state.position=="html" and state.widthPx==300 and state.heightPx==250)
    assert(state.xPx==180 and state.yPx==190 and state.htmlId==b.tag)
    for _=1,60 do tick() end
    assert(count("place")==1 and count("load")==1, "static geometry sent again")
    run("show","html","unsupported")
    run("hide","html","unsupported")
    box.rect = rect(50,29,180,100)
    tick()
    assert(run("state","html").yPx==172 and count("load")==1)
    box.rect = rect(50,18,180,100)
    tick(); tick()
    assert(not b.showing and count("place")==3, "partial clip at scrollport top")
    box.rect = rect(50,30,180,100)
    feed.style["border-top-style"], feed.style["border-top-width"]="solid","12px"
    tick(); assert(not b.showing)
    feed.style["border-top-style"]="none"
    tick(); assert(b.showing)
    local function hidden(object, key, value)
        local original = object[key]
        object[key] = value
        tick(); assert(not b.showing and not b.destroyed, key)
        object[key] = original
        tick(); assert(b.showing, "restore "..key)
    end
    hidden(box.style,"visibility","hidden")
    hidden(feed.style,"display","none")
    hidden(feed.style,"transform","rotate(30deg)")
    hidden(feed.style,"opacity","0.5")
    hidden(feed.style,"pointerEvents","none")
    hidden(feed.style,"clip-path","inset(5px)")
    hidden(box,"rect",rect(40,0,180,100))
    hidden(box,"rect",rect(-5,50,180,100))
    hidden(box,"rect",rect(50,310,180,100))
    hidden(box,"rect",rect(350,50,180,100))
    hidden(doc,"loaded",false)
    hidden(doc,"visible",false)
    hidden(doc,"activeInHierarchy",false)
    hidden(doc,"dialog",{})
    hidden(scene,"htmlUiRenderMode",1)
    hidden(component,"renderMode",1)
    hidden(component,"interactive",false)
    hidden(Engine,"isFocused",false)
    hidden(Screen,"safeAreaPixels",rect(0,160,1100,1120))
    allowed=false; tick(); assert(not b.showing)
    allowed=true; tick(); assert(b.showing)
    local old = box
    box.valid=false; box=nil; tick(); assert(not b.showing)
    box=node(50,40,180,100,feed)
    tick(); assert(b.showing and b.element~=old)
    -- An immediate hide while the move is still queued supersedes its ack.
    box.rect=rect(50,45,180,100)
    draw(); b:setVisible(false); drain()
    assert(not b.showing and not run("state","html").showing)
    b:setVisible(true); drain(); assert(b.showing)
    local duplicate = W.bindHtml(doc,"#ad",{slot="html"})
    drain()
    assert(duplicate.destroyed and duplicate.reason=="busy" and run("state","html").showing)
    local other = W.bindHtml(doc,"#ad",{slot="second",autoSize=false})
    drain(); tick()
    assert(other.reason=="overlap" and not other.showing)
    b:destroy(); b:destroy(); drain(); tick()
    assert(other.showing and not hooks[b.tag] and run("isDestroyed","html"))
    other:destroy(); drain()

    -- Bootstrap sizing even after a rotation leaves the old box too large.
    box=node(50,40,520,530,feed)
    local fit=W.bindHtml(doc,"#ad",{slot="fit"})
    drain(); tick()
    assert(not fit.showing and box.style.width=="150px" and box.style.height=="84px")
    box.rect=rect(50,40,150,84)
    tick(); assert(fit.showing)
    Native.emitMock("Wortise","event",{slot="fit",htmlId=fit.tag,type="loaded"})
    drain(); tick(); assert(fit.showing, "same-size refresh must not flicker")
    Engine.viewRect=rect(-100,-100,1300,1500)
    tick()
    assert(not fit.showing and box.style.width=="116px" and box.style.height=="67px")
    box.rect=rect(60,60,116,67)
    tick(); assert(fit.showing)
    fit:destroy(); drain()
    Engine.viewRect=rect(50,60,1000,1200)

    box=node(50,40,200,50,feed)
    local n=W.bindHtml(doc,"#ad",{slot="card",format="native",autoSize=true})
    drain(); tick()
    assert(n.reason=="too_small" and not n.showing and box.style.height=="94px" and not box.style.width)
    box.rect=rect(50,40,200,94)
    tick(); assert(n.showing and run("state","card").widthPx==400)
    for i=1,16 do
        box.rect=rect(50+i*0.33,40,200.16,94)
        tick(); assert(n.showing, "fractional scroll triggered a size change")
    end
    run("requestConsent",{force=true})
    assert(n.destroyed and not hooks[n.tag])
    local noFill=W.bindHtml(doc,"#ad",{slot="no",format="native",mockOutcome="noFill"})
    drain(); tick()
    assert(noFill.destroyed and noFill.reason=="NO_FILL" and run("isDestroyed","no"))
    local failed=W.bindHtml(doc,"#ad",{slot="unable",format="native",mockOutcome="showFailed"})
    drain(); tick()
    assert(failed.destroyed and not failed.showing and run("isDestroyed","unable"))
    local bad=W.bindHtml(doc,"#ad",{slot="bad",format="rewarded"})
    local bad2=W.bindHtml(doc,"#ad",{slot="bad2",collapsible=true})
    local bad3=W.bindHtml(doc,"#ad",{slot="bad3",position="top"})
    drain()
    assert(bad.reason=="bad_args" and bad2.reason=="bad_args" and bad3.reason=="bad_args")
    local first=W.bindHtml(doc,"#ad",{slot="reuse"})
    first:destroy()
    local nextAd=W.bindHtml(doc,"#ad",{slot="reuse",autoSize=false})
    drain(); tick()
    assert(nextAd.showing and not nextAd.destroyed)
    run("load",{slot="reuse",format="banner",size="largeBanner"})
    assert(nextAd.destroyed and run("state","reuse").position=="bottom")
    run("destroy","reuse")
    local retry = W.bindHtml(doc,"#ad",{slot="mrec-no-fill",mockOutcome="noFill"})
    drain(); tick()
    assert(not retry.destroyed and retry.reason=="NO_FILL" and not run("isDestroyed","mrec-no-fill"))
    local before = count("load")
    for i=1,130 do tick() end
    assert(count("load")==before and not retry.destroyed)
    retry:destroy(); drain()

    -- Same wrapper and geometry used by a preloaded menu placement.
    local sdk = W.controller({init={appKey="editor",mock=true},placements={
        menu={format="banner"},watch={format="rewarded",mockOutcome="lateReward"}}})
    sdk:bindHtml("menu",doc,"#ad",{autoSize=false})
    local function step(ms)
        sdk:tick({nowMs=ms,foreground=true,focused=true,canPrompt=true,canShow=true})
        drain(); tick()
    end
    for i=1,6 do step(i) end
    assert(sdk:ready("menu") and sdk:ready("watch"))
    local id=sdk:status("menu").slot
    assert(run("state",id).htmlId and not run("state",id).showing)
    sdk:visible("menu",true)
    step(7); step(8)
    assert(run("state",id).showing)
    local signal = {type="failed",slot=id,format="banner",phase="load",code="NO_FILL",htmlId=run("state",id).htmlId}
    Native.emitMock("Wortise","event",signal)
    drain(); step(9)
    assert(sdk:status("menu").slot==id and not run("isDestroyed",id))
    local moves=count("place")
    box.rect=rect(60,40,200,94)
    step(9)
    assert(count("place")==moves and not run("state",id).showing, "failed banner must not chase stale bounds")
    Native.emitMock("Wortise","event",{type="loaded",slot=id,format="banner",htmlId=signal.htmlId})
    drain(); step(10)
    assert(run("state",id).showing and sdk:ready("menu") and sdk:show("watch","watch-1"))
    assert(not sdk:show("watch","watch-2") and not sdk:stop())
    for i=11,15 do step(i) end
    local grants=0
    while true do
        local e=sdk:poll()
        if not e then break end
        if e.type=="rewarded" then
            assert(e.attemptId=="watch-1" and e.name=="watch" and e.reward.success)
            grants=grants+1
        end
    end
    assert(grants==1 and sdk:ready("watch") and sdk:status("menu").slot==id)
    sdk:visible("menu",false)
    step(16)
    assert(not run("state",id).showing)
    doc.exists=false
    local loads=count("load")
    for i=17,27 do step(i) end
    assert(count("load")==loads and not sdk:status("menu").enabled and run("isDestroyed",id))
    sdk:unbindHtml("menu")
    doc.exists=true
    assert(sdk:stop())
    drain()
    assert(not next(hooks) and not next(listeners))
    local last=W.bindHtml(doc,"#ad",{slot="last"})
    drain(); tick(); doc.exists=false; tick()
    assert(last.destroyed and run("isDestroyed","last") and not next(hooks) and not next(listeners))
    Native.callAsync=calls
    print("PASS HTML binding, scaling, clipping, safety, lifecycle, replacement and deferred responses")
end
