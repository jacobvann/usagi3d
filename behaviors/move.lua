-- move.lua
-- Behavior: moves its object in a straight line at a constant velocity.
-- The velocity lives on the object (obj.velocity, a Vec3 in units per
-- second) so other behaviors - bounce, a ship's thrust - can change it.
--
--   Move.new(params)
--     velocity   { x, y, z } units per second - fixed (no random)
--     minSpeed   units per second (default 1)
--     maxSpeed   units per second (default 3)
--   Without velocity: a random speed in a random direction on the x/y
--   plane (z = 0, the asteroids play plane). If obj.velocity is already
--   set when the object starts (a spawner aimed it), that one is kept.
--
-- JSON: "behaviors": [ { "name": "move", "params": { "velocity": [1, 0, 0] } } ]

local Vec3 = require("usagi3d.vec3")

local Move = {}
Move.__index = Move

function Move.new(params)
    params = params or {}
    local self = setmetatable({}, Move)
    local v = params.velocity
    if type(v) == "table" then
        self.velocity = Vec3.new(v.x or v[1] or 0, v.y or v[2] or 0, v.z or v[3] or 0)
    end
    self.minSpeed = params.minSpeed or 1
    self.maxSpeed = params.maxSpeed or 3
    return self
end

function Move:start(obj, scene)
    if obj.velocity then
        return
    end
    if self.velocity then
        obj.velocity = self.velocity
    else
        local angle = math.random() * math.pi * 2
        local speed = self.minSpeed + math.random() * (self.maxSpeed - self.minSpeed)
        obj.velocity = Vec3.new(math.cos(angle) * speed, math.sin(angle) * speed, 0)
    end
end

function Move:update(obj, dt, scene)
    local v = obj.velocity
    obj.position = Vec3.new(
        obj.position.x + v.x * dt,
        obj.position.y + v.y * dt,
        obj.position.z + v.z * dt)
end

return Move
