-- rotate.lua
-- Behavior: spins its object around x, y and z at a constant rate.
-- By default each axis gets a random speed and direction, so a field of
-- asteroids all tumble differently.
--
--   Rotate.new(params)
--     spin       { x, y, z } degrees per second - fixed speeds (no random)
--     minSpeed   degrees per second, per axis (default 10)
--     maxSpeed   degrees per second, per axis (default 60)
--     randomStart  start at a random orientation (default true)
--
-- JSON: "behavior": "rotate", "params": { "minSpeed": 20, "maxSpeed": 90 }
--       "behavior": "rotate", "params": { "spin": [0, 45, 0] }

local Rotate = {}
Rotate.__index = Rotate

-- a random speed between min and max, randomly positive or negative
local function randomSpeed(min, max)
    local speed = min + math.random() * (max - min)
    if math.random() < 0.5 then
        speed = -speed
    end
    return math.rad(speed)
end

function Rotate.new(params)
    params = params or {}
    local self = setmetatable({}, Rotate)

    if type(params.spin) == "table" then
        -- fixed: JSON gives an array [x, y, z], Lua may give a Vec3
        local s = params.spin
        self.speedX = math.rad(s.x or s[1] or 0)
        self.speedY = math.rad(s.y or s[2] or 0)
        self.speedZ = math.rad(s.z or s[3] or 0)
    else
        local min = params.minSpeed or 10
        local max = params.maxSpeed or 60
        self.speedX = randomSpeed(min, max)
        self.speedY = randomSpeed(min, max)
        self.speedZ = randomSpeed(min, max)
    end
    self.randomStart = params.randomStart ~= false

    return self
end

function Rotate:start(obj, scene)
    if self.randomStart then
        local tau = math.pi * 2
        obj.angleX = math.random() * tau
        obj.angleY = math.random() * tau
        obj.angleZ = math.random() * tau
    end
end

function Rotate:update(obj, dt, scene)
    obj.angleX = obj.angleX + self.speedX * dt
    obj.angleY = obj.angleY + self.speedY * dt
    obj.angleZ = obj.angleZ + self.speedZ * dt
end

return Rotate
