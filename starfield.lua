-- starfield.lua
-- System: a fixed field of single-pixel stars drawn behind everything
-- (system drawBackground hook, right after the screen is cleared).
-- Each star has a random position, color and brightness, made once when
-- the scene loads, so drawing is just one gfx.px per star.
--
--   Starfield.new(params)
--     count    number of stars (default 160)
--     minBrightness / maxBrightness   0..1 multiplier on the color
--              (default 0.25 / 1)
--
-- JSON: "systems": [ { "name": "starfield", "params": { "count": 160 } } ]

local RGB = require("usagi3d.RGB")

local Starfield = {}
Starfield.__index = Starfield

-- star colors, picked at random; white is listed twice so it's the most
-- common, like a real sky
local COLORS = {
    { 255, 255, 255 },   -- white
    { 255, 255, 255 },
    { 255, 90, 208 },    -- pink
    { 60, 255, 120 },    -- green
    { 0, 230, 255 },     -- cyan
    { 255, 236, 80 },    -- yellow
    { 170, 120, 255 },   -- violet
    { 255, 160, 60 },    -- orange
}

function Starfield.new(params)
    params = params or {}
    local self = setmetatable({}, Starfield)
    local count = params.count or 160
    local lo = params.minBrightness or 0.25
    local hi = params.maxBrightness or 1

    self.stars = {}
    for i = 1, count do
        local c = COLORS[math.random(#COLORS)]
        -- most stars dim, a few bright: squaring the random number skews it low
        local r = math.random()
        local b = lo + (hi - lo) * r * r
        self.stars[i] = {
            x = math.random(0, usagi.GAME_W - 1),
            y = math.random(0, usagi.GAME_H - 1),
            color = RGB.color(c[1] * b, c[2] * b, c[3] * b),
        }
    end
    return self
end

function Starfield:drawBackground(scene)
    for _, s in ipairs(self.stars) do
        gfx.px(s.x, s.y, s.color)
    end
end

return Starfield
