-- Delayed native replies allow touch, navigation or another resume to win the race.
return function(W)
    local state, show = W.state, W.show
    local Resume = dofile("examples/AppOpenOnResume.lua")
    local now, eligible, shows, results = 0, true, 0, 0
    local callbacks = {}
    local ready = {loaded=true, presentationReady=true}
    W.state = function(slot, cb)
        assert(slot == "return")
        callbacks[#callbacks + 1] = cb
    end
    W.show = function(slot, cb)
        assert(slot == "return")
        shows = shows + 1
        cb(nil, "window changed", "busy")
    end
    local resume = Resume.new("return", function() return now end, function() return eligible end,
        function(_, _, code) assert(code == "busy"); results = results + 1 end)

    local function start()
        resume:foreground()
        resume:update()
        resume:update()
        assert(#callbacks == 1)
        return table.remove(callbacks, 1)
    end

    start()({loaded=true, presentationReady=false, resumeRemainingMs=500})
    now = 499
    resume:update()
    assert(#callbacks == 0)
    now = 500
    resume:update()
    table.remove(callbacks, 1)({loaded=true, presentationReady=false, resumeRemainingMs=0})
    now = 550
    resume:update()
    table.remove(callbacks, 1)(ready)
    resume:update()
    assert(shows == 1 and results == 1 and #callbacks == 0)

    local afterTouch = start()
    resume:cancel()
    afterTouch(ready)
    local afterNavigation = start()
    eligible = false
    afterNavigation(ready)
    eligible = true
    local stale = start()
    local latest = start()
    stale(ready)
    now = now + 1200
    latest(ready)
    start()({loaded=true, presentationReady=false, orientationMismatch=true})
    start()({loaded=false})
    start()({loaded=true, managed=true})
    start()(nil, "slot was released", "unknown_slot")
    now = now + 100
    resume:update()
    assert(#callbacks == 0 and shows == 1)
    W.state, W.show = state, show
    print("PASS manual App Open example, focus retry, deadline and cancellation")
end
