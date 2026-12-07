-- Renderer: sorts every triangle in the frame and draws them
-- maybe will light them as well
local RGB = require("usagi3d.RGB")
local Texture = require("usagi3d.texture")

local Renderer = {}
Renderer.__index = Renderer

local floor, ceil, min, max = math.floor, math.ceil, math.min, math.max

function Renderer.new()
    local instance = {}
    setmetatable(instance, Renderer)

    instance.drawnTriangles = 0
    instance.drawnPoints = 0
    instance.texturedPixels = 0

    return instance
end

-- twice the signed area of triangle (a, b, p); its sign says which side of
-- the edge a -> b the point p is on
local function edge(ax, ay, bx, by, px, py)
    return (bx - ax) * (py - ay) - (by - ay) * (px - ax)
end

-- draw one textured triangle pixel by pixel:
-- for every pixel center in the triangle's screen bounding box, work out
-- the barycentric weights (w0, w1, w2) from the three edge functions;
-- if all are >= 0 the pixel is inside, and the same weights blend the
-- three corners' uvs into the texel to draw.
-- Affine (no perspective correction): fine for small triangles; large ones
-- seen at an angle will show the texture "swimming" (PS1 look).
function Renderer:drawTextured(t)
    local ax, ay = t.a.x, t.a.y
    local bx, by = t.b.x, t.b.y
    local cx, cy = t.c.x, t.c.y

    local area = edge(ax, ay, bx, by, cx, cy)
    if area == 0 then
        return   -- degenerate: zero-width on screen
    end
    local invArea = 1 / area

    -- screen bounding box, clamped to the screen
    local minX = max(0, floor(min(ax, bx, cx)))
    local maxX = min(usagi.GAME_W - 1, ceil(max(ax, bx, cx)))
    local minY = max(0, floor(min(ay, by, cy)))
    local maxY = min(usagi.GAME_H - 1, ceil(max(ay, by, cy)))

    local uA, vA = t.uvA.x, t.uvA.y
    local uB, vB = t.uvB.x, t.uvB.y
    local uC, vC = t.uvC.x, t.uvC.y

    -- texel color -> texel * tint (+ emissive), for this triangle (a
    -- texture region has only a few distinct colors, so this saves most
    -- RGB.multiply calls)
    local tint = t.tint
    local emissive = t.emissive
    local lit = {}

    local count = 0
    for y = minY, maxY do
        local py = y + 0.5
        for x = minX, maxX do
            local px = x + 0.5
            -- weight of a = how far p is from the opposite edge b -> c, etc.
            local w0 = edge(bx, by, cx, cy, px, py) * invArea
            local w1 = edge(cx, cy, ax, ay, px, py) * invArea
            local w2 = 1 - w0 - w1
            if w0 >= 0 and w1 >= 0 and w2 >= 0 then
                local u = w0 * uA + w1 * uB + w2 * uC
                local v = w0 * vA + w1 * vB + w2 * vC
                local texel = Texture.sample(floor(u), floor(v))
                if texel then
                    local color = lit[texel]
                    if color == nil then
                        color = RGB.multiply(texel, tint)
                        if emissive then
                            color = RGB.add(color, emissive)
                        end
                        lit[texel] = color
                    end
                    gfx.px(x, y, color)
                    count = count + 1
                end
            end
        end
    end

    self.texturedPixels = self.texturedPixels + count
end

-- given a list of triangles, sort and draw them
-- each triangle has a, b, c screen points (x, y, z), a depth (average z),
-- and either
--   color                  flat fill
--   point = true           a dot: x, y (screen), radius (pixels), color,
--                          alpha (optional)
--   uvA, uvB, uvC, tint    textured; color (optional) is filled first as
--                          an underlay for transparent texels; emissive
--                          (optional) is added to every texel
function Renderer:draw(drawList)
    self.drawnTriangles = 0
    self.drawnPoints = 0
    self.texturedPixels = 0

    -- painter's algorithm: farthest first
    table.sort(drawList, function(p, q) return p.depth > q.depth end)

    for _, t in ipairs(drawList) do
        if t.point then
            -- under ~1.5 px across, a single pixel looks cleaner than a circle
            if t.radius < 0.75 then
                gfx.px(floor(t.x), floor(t.y), t.color, t.alpha)
            else
                gfx.circ_fill(t.x, t.y, t.radius, t.color, t.alpha)
            end
            self.drawnPoints = self.drawnPoints + 1
        elseif t.color then
            self.drawnTriangles = self.drawnTriangles + 1
            gfx.tri_fill(t.a.x, t.a.y,
                         t.b.x, t.b.y,
                         t.c.x, t.c.y,
                         t.color, t.alpha)
        end
        if t.uvA then
            if not t.color then
                self.drawnTriangles = self.drawnTriangles + 1
            end
            self:drawTextured(t)
        end
    end
end

return Renderer
