-- particles.lua
-- Lightweight particles: world-space points that move, fade and die.
-- Not objects (no behaviors, no lighting, no collisions), so hundreds are
-- cheap. Drawn as screen-space dots/circles that go through the same
-- painter's sort as the triangles, so they appear behind or in front of
-- models correctly.
--
--   local p = Particles.new()
--   p:emit({ position = Vec3, velocity = Vec3, life = 0.4, size = 0.1,
--            color = paletteColor, endColor = paletteColor, drag = 0 })
--   p:update(dt)                 (Scene3d does this)
--   p:appendTo(drawList, camera) (Scene3d:draw does this)
--
-- size is a world-space radius; it's projected, so near particles draw
-- bigger. color blends to endColor over the particle's life while its
-- alpha fades from 1 to 0.

local RGB = require("usagi3d.RGB")

local Particles = {}
Particles.__index = Particles

function Particles.new()
    local self = setmetatable({}, Particles)
    self.list = {}    -- live particles
    self.pool = {}    -- dead ones, reused by emit
    return self
end

function Particles:emit(def)
    local p = table.remove(self.pool) or {}
    local pos, vel = def.position, def.velocity
    p.x, p.y, p.z = pos.x, pos.y, pos.z
    if vel then
        p.vx, p.vy, p.vz = vel.x, vel.y, vel.z
    else
        p.vx, p.vy, p.vz = 0, 0, 0
    end
    p.life = def.life or 0.5
    p.age = 0
    p.size = def.size or 0.1
    p.color = def.color or RGB.COLOR_WHITE
    p.endColor = def.endColor or p.color
    p.drag = def.drag or 0
    self.list[#self.list + 1] = p
end

function Particles:update(dt)
    local list = self.list
    local i = 1
    while i <= #list do
        local p = list[i]
        p.age = p.age + dt
        if p.age >= p.life then
            -- swap-remove: order doesn't matter, the renderer sorts
            list[i] = list[#list]
            list[#list] = nil
            self.pool[#self.pool + 1] = p
        else
            if p.drag > 0 then
                local k = math.max(0, 1 - p.drag * dt)
                p.vx, p.vy, p.vz = p.vx * k, p.vy * k, p.vz * k
            end
            p.x = p.x + p.vx * dt
            p.y = p.y + p.vy * dt
            p.z = p.z + p.vz * dt
            i = i + 1
        end
    end
end

function Particles:count()
    return #self.list
end

function Particles:clear()
    for i = #self.list, 1, -1 do
        self.pool[#self.pool + 1] = self.list[i]
        self.list[i] = nil
    end
end

-- add a point entry per visible particle to the frame's draw list:
--   { point = true, x, y, radius (pixels), depth, color, alpha }
function Particles:appendTo(out, camera)
    local cam = camera.position
    local r, u, f = camera.right, camera.up, camera.forward
    local halfW, halfH, focal = usagi.GAME_W / 2, usagi.GAME_H / 2, camera.f
    for _, p in ipairs(self.list) do
        -- into camera space (same math as Camera:toCamera, without Vec3s)
        local dx, dy, dz = p.x - cam.x, p.y - cam.y, p.z - cam.z
        local cz = dx * f.x + dy * f.y + dz * f.z
        if cz >= camera.near then
            local cx = dx * r.x + dy * r.y + dz * r.z
            local cy = dx * u.x + dy * u.y + dz * u.z
            local t = p.age / p.life
            local color = p.color
            if p.endColor ~= p.color then
                color = RGB.mix(p.color, p.endColor, t)
            end
            out[#out + 1] = {
                point = true,
                x = halfW + cx / cz * focal,
                y = halfH - cy / cz * focal,
                radius = p.size * focal / cz,
                depth = cz,
                color = color,
                alpha = 1 - t,
            }
        end
    end
end

return Particles
