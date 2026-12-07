-- camera turns world space into screen space
-- can be moved
local Camera = {}
Camera.__index = Camera

local Vec3 = require("usagi3d.vec3")

Camera.worldUp = Vec3.new(0, 1, 0)

function Camera.new(options)

    local instance = {}
    setmetatable(instance, Camera)
    
    local options = options or {}

    instance.target = options.target or Vec3.new(0, 0, 0)
    instance.distance = options.distance or 5
    instance.yaw = options.yaw or 0
    instance.pitch = options.pitch or math.pi / 4
    instance.fov = options.fov or math.pi / 3
    instance.near = options.near or 0.5
    -- false: keyboard/mouse don't move the camera (games use those keys)
    instance.controls = options.controls ~= false
    
    instance:updateProjection()
    instance:updatePosition()

    return instance
end

function Camera:updateProjection()
    self.f = usagi.GAME_H / 2 / math.tan(self.fov/2)
end

function Camera:updatePosition()
    local offset = Vec3.new(
        self.distance * math.cos(self.pitch) * math.sin(self.yaw),
        self.distance*math.sin(self.pitch),  
        self.distance*math.cos(self.pitch) * math.cos(self.yaw))
    
    self.position = self.target + offset

    self.forward = Vec3.normalize(self.target - self.position)
    self.right = Vec3.normalize(Vec3.cross(self.forward, self.worldUp))
    self.up = Vec3.cross(self.right, self.forward)
end


-- limits so the camera never looks straight up/down (the basis breaks there)
-- and never goes through the target
local MAX_PITCH = math.rad(89)
local MIN_DISTANCE = 1
local MAX_DISTANCE = 50

-- control speeds
local KEY_ORBIT_SPEED = math.pi / 2   -- radians per second
local KEY_ZOOM_SPEED = 5              -- units per second
local MOUSE_ORBIT_SPEED = 0.02        -- radians per game pixel dragged
local SCROLL_ZOOM_FACTOR = 0.9        -- distance multiplier per scroll notch

function Camera:orbit(dYaw, dPitch)
    self.yaw = self.yaw + dYaw
    self.pitch = math.max(-MAX_PITCH, math.min(MAX_PITCH, self.pitch + dPitch))
    self:updatePosition()
end

function Camera:zoom(dDistance)
    self.distance = math.max(MIN_DISTANCE, math.min(MAX_DISTANCE, self.distance + dDistance))
    self:updatePosition()
end

function Camera:toCamera(p)
    --print(string.format("%s - %s", p, self.position))
    local d = p - self.position
    return Vec3.new(Vec3.dot(d, self.right), Vec3.dot(d, self.up), Vec3.dot(d, self.forward))
end

function Camera:project(p)
    local c = self:toCamera(p)
    -- near clipping plane
    if c.z < self.near then 
        return nil
    end

    local sx = usagi.GAME_W/2 + c.x / c.z * self.f
    local sy = usagi.GAME_H/2 - c.y / c.z * self.f
    return sx, sy, c.z
end

-- keyboard + mouse controls
--   arrows / WASD     orbit
--   Q / E             zoom in / out
--   left-drag         orbit
--   scroll wheel      zoom
function Camera:update(dt)
    if not self.controls then
        return
    end

    -- keyboard orbit (input.LEFT etc. are the arrow keys and WASD)
    local dYaw, dPitch = 0, 0
    if input.held(input.LEFT)  then dYaw = dYaw - 1 end
    if input.held(input.RIGHT) then dYaw = dYaw + 1 end
    if input.held(input.UP)    then dPitch = dPitch + 1 end
    if input.held(input.DOWN)  then dPitch = dPitch - 1 end

    -- mouse drag orbit: the change in mouse position since last frame
    local mx, my = input.mouse()
    if input.mouse_pressed(input.MOUSE_LEFT) then
        self.lastMouseX, self.lastMouseY = mx, my
    end
    local dragYaw, dragPitch = 0, 0
    if input.mouse_held(input.MOUSE_LEFT) and self.lastMouseX then
        -- drag right turns the object right, so the camera goes left
        dragYaw = -(mx - self.lastMouseX) * MOUSE_ORBIT_SPEED
        dragPitch = (my - self.lastMouseY) * MOUSE_ORBIT_SPEED
        self.lastMouseX, self.lastMouseY = mx, my
    end

    -- keyboard zoom
    local dDistance = 0
    if input.key_held(input.KEY_Q) then dDistance = dDistance - KEY_ZOOM_SPEED * dt end
    if input.key_held(input.KEY_E) then dDistance = dDistance + KEY_ZOOM_SPEED * dt end

    -- scroll zoom: multiply rather than add, so each notch feels the same
    -- whether the camera is close or far away
    local scroll = input.mouse_scroll()
    if scroll ~= 0 then
        dDistance = dDistance + self.distance * (SCROLL_ZOOM_FACTOR ^ scroll - 1)
    end

    if dYaw ~= 0 or dPitch ~= 0 or dragYaw ~= 0 or dragPitch ~= 0 then
        self:orbit(dYaw * KEY_ORBIT_SPEED * dt + dragYaw,
                   dPitch * KEY_ORBIT_SPEED * dt + dragPitch)
    end
    if dDistance ~= 0 then
        self:zoom(dDistance)
    end
end

return Camera