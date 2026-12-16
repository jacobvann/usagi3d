-- usagi3d/timing.lua
-- Cheap frame timers for finding where the milliseconds go. Scene3d
-- times the phases of update and draw with these, and the stats overlay
-- (~) shows them.
--
--   local t = Timing.new()
--   local t0 = Timing.now()
--   ... work ...
--   Timing.add(t, "objects", Timing.now() - t0)   -- seconds; stored as ms
--   Timing.tick(t, dt)                            -- once a frame
--
--   t.last[key]   this frame's ms
--   t.avg[key]    smoothed ms (moving average, ~10 frames)
--   t.max[key]    worst frame's ms over the last WINDOW seconds
--
-- The clock is os.clock: CPU seconds for the whole process, the only
-- clock fine enough for this (usagi.elapsed only changes once a frame).
-- It counts every thread, so treat the numbers as close, not exact.
-- Without os.clock everything reads 0.

local Timing = {}

local clock = os and os.clock
local SMOOTH = 0.1          -- moving average weight of the newest frame
local WINDOW = 0.5          -- seconds the worst frame is kept for

function Timing.now()
    return clock and clock() or 0
end

Timing.available = clock ~= nil

function Timing.new()
    return { last = {}, avg = {}, max = {}, windowMax = {}, windowTime = 0 }
end

-- record a duration (seconds) under key for this frame. Adding the same
-- key twice in a frame keeps the sum (for timing something in pieces).
function Timing.add(t, key, seconds)
    local ms = seconds * 1000
    t.last[key] = ms
    local a = t.avg[key]
    t.avg[key] = a and (a + (ms - a) * SMOOTH) or ms
    if ms > (t.windowMax[key] or 0) then
        t.windowMax[key] = ms
    end
end

-- once a frame: every WINDOW seconds the worst frames seen become t.max
function Timing.tick(t, dt)
    t.windowTime = t.windowTime + dt
    if t.windowTime >= WINDOW then
        t.windowTime = 0
        t.max, t.windowMax = t.windowMax, t.max
        for k in pairs(t.windowMax) do
            t.windowMax[k] = nil
        end
    end
end

return Timing
