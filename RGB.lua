local RGB = {}
RGB.__index = RGB

-- palette.png is a 4096x4096 grid of 256x256 tiles: red runs across a tile,
-- green runs down it, and blue picks the tile (16 tiles per row)

-- keep a channel a whole number in 0..255, so math results (like a color
-- multiplied by a shade) are always a valid palette entry
local function channel(v)
    v = math.floor(v + 0.5)
    if v < 0 then return 0 end
    if v > 255 then return 255 end
    return v
end

-- r, g, b (0..255) -> palette index
function RGB.color(r, g, b)
    r, g, b = channel(r), channel(g), channel(b)
    local x = r + (b % 16) * 256
    local y = g + (b // 16) * 256
    return y * 4096 + x + 1
end

-- palette index -> r, g, b (the reverse of RGB.color)
function RGB.toRGB(index)
    local i = index - 1
    local x = i % 4096
    local y = i // 4096
    local r = x % 256
    local g = y % 256
    local b = (y // 256) * 16 + (x // 256)
    return r, g, b
end

-- palette index -> { r, g, b } as 0..1 floats, for lighting math.
-- Memoized: a scene only uses a few dozen colors, so each is converted once.
-- A table passed in is assumed to already be { r, g, b } floats and is
-- returned as-is (lights can give their color either way).
local floatsCache = {}
function RGB.toFloats(color)
    if type(color) == "table" then
        return color
    end
    local f = floatsCache[color]
    if f == nil then
        local r, g, b = RGB.toRGB(color)
        f = { r / 255, g / 255, b / 255 }
        floatsCache[color] = f
    end
    return f
end

-- apply op to each channel pair of colors a and b; the result is clamped
-- to 0..255 by RGB.color
local function combine(a, b, op)
    local ar, ag, ab = RGB.toRGB(a)
    local br, bg, bb = RGB.toRGB(b)
    return RGB.color(op(ar, br), op(ag, bg), op(ab, bb))
end

local function mul(x, y) return x * y / 255 end
local function add(x, y) return x + y end
local function sub(x, y) return x - y end
local function div(x, y)
    if y == 0 then return x > 0 and 255 or 0 end
    return x / y * 255
end

-- each takes two palette colors and returns a palette color.
-- multiply/divide treat channels as 0..1 (255 = 1.0), so multiplying by
-- white leaves a color unchanged and multiplying by gray darkens it
function RGB.multiply(a, b) return combine(a, b, mul) end
function RGB.add(a, b)      return combine(a, b, add) end
function RGB.subtract(a, b) return combine(a, b, sub) end
function RGB.divide(a, b)   return combine(a, b, div) end
-- blend from a (t = 0) to b (t = 1), per channel
function RGB.mix(a, b, t)
    return combine(a, b, function(x, y) return x + (y - x) * t end)
end
-- per channel, the larger / smaller of the two
function RGB.lighter(a, b)  return combine(a, b, math.max) end
function RGB.darker(a, b)   return combine(a, b, math.min) end

-- the standard usagi palette (PICO-8's 16 colors), as RGB palette entries
RGB.COLOR_BLACK       = RGB.color(0, 0, 0)
RGB.COLOR_DARK_BLUE   = RGB.color(29, 43, 83)
RGB.COLOR_DARK_PURPLE = RGB.color(126, 37, 83)
RGB.COLOR_DARK_GREEN  = RGB.color(0, 135, 81)
RGB.COLOR_BROWN       = RGB.color(171, 82, 54)
RGB.COLOR_DARK_GRAY   = RGB.color(95, 87, 79)
RGB.COLOR_LIGHT_GRAY  = RGB.color(194, 195, 199)
RGB.COLOR_WHITE       = RGB.color(255, 241, 232)
RGB.COLOR_RED         = RGB.color(255, 0, 77)
RGB.COLOR_ORANGE      = RGB.color(255, 163, 0)
RGB.COLOR_YELLOW      = RGB.color(255, 236, 39)
RGB.COLOR_GREEN       = RGB.color(0, 228, 54)
RGB.COLOR_BLUE        = RGB.color(41, 173, 255)
RGB.COLOR_INDIGO      = RGB.color(131, 118, 156)
RGB.COLOR_PINK        = RGB.color(255, 119, 168)
RGB.COLOR_PEACH       = RGB.color(255, 204, 170)

-- pure white (gfx.COLOR_TRUE_WHITE in usagi)
RGB.COLOR_TRUE_WHITE  = RGB.color(255, 255, 255)


return RGB
