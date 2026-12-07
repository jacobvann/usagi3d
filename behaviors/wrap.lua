-- wrap.lua
-- Behavior: when its object leaves the view off one edge, it comes back
-- in from the opposite edge (left <-> right, top <-> bottom), like the
-- classic asteroids screen.
-- The edges are the visible area on the object's z plane
-- (scene:viewBounds), pushed out by the object's radius, so it's fully
-- off screen before it jumps and comes back in fully hidden too.
-- How far it went past the edge is kept, so the speed looks steady.
--
-- JSON: "behaviors": [ "move", "wrap" ]

local Vec3 = require("usagi3d.vec3")

local Wrap = {}
Wrap.__index = Wrap

function Wrap.new(params)
    return setmetatable({}, Wrap)
end

function Wrap:update(obj, dt, scene)
    local p = obj.position
    local b = scene:viewBounds(p.z)
    if b == nil then
        return   -- camera can't see this plane; nothing to wrap to
    end

    local r = obj:getRadius()
    local minX, maxX = b.minX - r, b.maxX + r
    local minY, maxY = b.minY - r, b.maxY + r
    local w, h = maxX - minX, maxY - minY

    local x, y = p.x, p.y
    if x < minX then x = x + w elseif x > maxX then x = x - w end
    if y < minY then y = y + h elseif y > maxY then y = y - h end

    if x ~= p.x or y ~= p.y then
        obj.position = Vec3.new(x, y, p.z)
    end
end

return Wrap
