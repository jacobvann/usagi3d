-- bounce.lua
-- Behavior: when its object hits another, the two bounce apart like
-- billiard balls (an elastic collision between spheres).
-- Needs obj.velocity (from the move behavior). Heavier objects push
-- lighter ones more: mass = radius^3, so a big asteroid barely slows
-- when a small one hits it.
-- Only bounces off objects that are solid (also have bounce). If the
-- other has no velocity it's treated as a fixed wall.
--
-- The scene calls collide on both objects of a pair. The first call
-- changes both velocities; by the second call they're already moving
-- apart, so it does nothing. That way the pair is never handled twice.
--
-- JSON: "behaviors": [ "move", "bounce" ]

local Vec3 = require("usagi3d.vec3")

local Bounce = {}
Bounce.__index = Bounce

function Bounce.new(params)
    params = params or {}
    local self = setmetatable({}, Bounce)
    -- 1 = no energy lost; below 1 = objects slow down with each hit
    self.restitution = params.restitution or 1
    return self
end

function Bounce:start(obj, scene)
    obj.solid = true   -- other bounce behaviors only bounce off solid objects
end

function Bounce:collide(obj, other, scene)
    local va = obj.velocity
    -- only bounce off other solid things (not bullets passing through)
    if va == nil or not other.solid then
        return
    end
    local vb = other.velocity or Vec3.new(0, 0, 0)

    -- n: unit vector from obj to other
    local d = other.position - obj.position
    local dist = Vec3.length(d)
    if dist == 0 then
        return
    end
    local n = Vec3.scale(d, 1 / dist)

    local ra, rb = obj:getCollisionRadius(), other:getCollisionRadius()
    local invA = 1 / (ra * ra * ra)
    local invB = other.velocity and 1 / (rb * rb * rb) or 0   -- wall: infinite mass

    -- push them apart so they don't stay overlapped and stick together;
    -- each moves by its share (lighter moves more)
    local overlap = ra + rb - dist
    if overlap > 0 then
        local share = overlap / (invA + invB)
        obj.position = obj.position - n * (share * invA)
        if invB > 0 then
            other.position = other.position + n * (share * invB)
        end
    end

    -- how fast they're closing along n; <= 0 means already separating
    local closing = Vec3.dot(va - vb, n)
    if closing <= 0 then
        return
    end

    local j = (1 + self.restitution) * closing / (invA + invB)
    obj.velocity = va - n * (j * invA)
    if invB > 0 then
        other.velocity = vb + n * (j * invB)
    end
end

return Bounce
