-- despawn.lua
-- Behavior: removes its object once it's off screen and moving away from
-- the view. Objects that start off screen but head in (from a spawner)
-- are kept until they've crossed and left again.
-- Works for any camera angle: it projects the object to the screen.
--
--   Despawn.new(params)
--     margin   extra pixels past the screen edge (default 4)

local Despawn = {}
Despawn.__index = Despawn

function Despawn.new(params)
    params = params or {}
    local self = setmetatable({}, Despawn)
    self.margin = params.margin or 4
    return self
end

function Despawn:update(obj, dt, scene)
    local camera = scene.camera
    local sx, sy, depth = camera:project(obj.position)
    if sx == nil then
        -- behind the camera
        scene:remove(obj)
        return
    end

    -- the object's radius in pixels at this depth
    local r = obj:getRadius() * camera.f / depth + self.margin
    local w, h = usagi.GAME_W, usagi.GAME_H
    local offscreen = sx < -r or sx > w + r or sy < -r or sy > h + r
    if not offscreen then
        return
    end

    -- moving away = its distance from the screen center is growing
    local v = obj.velocity
    if v == nil then
        return
    end
    local nx, ny = camera:project(obj.position + v * 0.1)
    if nx == nil then
        scene:remove(obj)
        return
    end
    local cx, cy = w / 2, h / 2
    local before = (sx - cx) ^ 2 + (sy - cy) ^ 2
    local after = (nx - cx) ^ 2 + (ny - cy) ^ 2
    if after > before then
        scene:remove(obj)
    end
end

return Despawn
