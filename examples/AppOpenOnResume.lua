-- Android, manual App Open, SDK 1.1.2+. Preload the slot after consent.
-- nowMs must be monotonic and independent of game timeScale.
-- eligible checks the current return screen, frequency limits and user activity.
local W = require("wortise")
local Resume = {}
Resume.__index = Resume

function Resume.new(slot, nowMs, eligible, onShow)
    return setmetatable({
        slot = slot, nowMs = nowMs, eligible = eligible, onShow = onShow
    }, Resume)
end

-- Call on pause, user input, navigation, purchase, or leaving the return screen.
function Resume:cancel()
    self.attempt = nil
end

function Resume:foreground()
    self:cancel()
    if not self.eligible() then return end
    local now = self.nowMs()
    self.attempt = { nextCheck = now, deadline = now + 1200 }
end

-- Call each frame after processing input. At most one state request is in flight.
function Resume:update()
    local attempt = self.attempt
    if not attempt then return end

    local function current()
        if self.attempt ~= attempt then return false end
        if self.nowMs() >= attempt.deadline or not self.eligible() then
            self:cancel()
            return false
        end
        return true
    end

    if not current() or attempt.pending or self.nowMs() < attempt.nextCheck then return end
    attempt.pending = true
    W.state(self.slot, function(state, _, code)
        if not current() then return end
        if code or not state or not state.loaded or state.orientationMismatch
                or state.presentationReady == nil then
            self:cancel()
            return
        end
        if not state.presentationReady then
            attempt.pending = false
            attempt.nextCheck = self.nowMs() + math.max(50, state.resumeRemainingMs or 0)
            return
        end
        self:cancel()
        W.show(self.slot, self.onShow) -- One dispatch. Handle rejection by continuing the game.
    end)
end

return Resume
