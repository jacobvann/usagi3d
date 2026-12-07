local Vec3 = require("usagi3d.vec3")
local RGB = require("usagi3d.RGB")

local Object3d = {}
Object3d.__index = Object3d

-- model: a model from Models.get, or nil for a point object, which needs
-- options.point = { color = paletteColor, size = world radius } and draws
-- as one glowing dot (bullets, sparks that need behaviors or collisions).
function Object3d.new(model, options)
    local options = options or {}
    if not model and not options.point then
        print ("Invalid model")
        return nil
    end

    local instance = {}

    setmetatable(instance, Object3d)

    instance.model = model
    instance.point = options.point

    instance.position = options.position or Vec3.new(0, 0, 0)
    instance.angleX = options.angleX or 0
    instance.angleY = options.angleY or 0
    instance.angleZ = options.angleZ or 0

    instance.scale = options.scale or 1

    --instance.drawWireframe = options.drawWireframe or false
    instance.vertexColor = options.vertexColor or nil
    instance.edgeColor = options.edgeColor or nil
    -- used for faces whose material has no color (or that have no material)
    instance.faceColor = options.faceColor or RGB.color(160, 160, 160)

    -- scene bookkeeping
    instance.name = options.name                -- for scene:find(name)
    instance.tags = options.tags or {}          -- set: { enemy = true }
    instance.update = options.update            -- function(obj, dt, scene) or nil
    instance.behavior = options.behavior        -- component with optional hooks
                                                -- start/update/collide/removed (see scene3d)
    instance.behaviors = options.behaviors      -- or a list of them (rotate + move + ...)
    -- collision sphere = bounding radius x this; < 1 for lumpy models whose
    -- farthest vertex makes the bounding sphere look too big
    instance.collisionScale = options.collisionScale or 1
    instance.scene = nil                        -- set by scene:add
    instance.removed = false                    -- set by scene:remove
    instance.hidden = false                     -- true: still updated, not drawn
    -- opacity of flat faces, 0..1 (nil = solid). Back faces are still
    -- culled, so a see-through object shows only its front shell
    -- (the shield bubble). Textured faces ignore it.
    instance.alpha = options.alpha

    -- lighting: the lights themselves belong to the scene (passed to
    -- getTriangles); these are per object. See dev/lights-spec.md
    instance.emissive = options.emissive        -- palette color added to every face
    instance.unlit = options.unlit or false     -- true: skip lighting (base + emissive)
    instance.light = options.light              -- point light that follows this object:
                                                -- { color, intensity, range }

    return instance
end

function Object3d:rotateY(theta)
    self.angleY = self.angleY + theta
end

function Object3d:rotateX(theta)
    self.angleX = self.angleX + theta
end

function Object3d:rotateZ(theta)
    self.angleZ = self.angleZ + theta
end

function Object3d:move(v)
    self.position = self.position + v
end

function Object3d:setPosition(v)
    self.position = v
end

function Object3d:setScale(s)
    self.scale = s
end

-- a point in this object's model space -> world space (same transform
-- as the vertices: scale, rotate Y, X, Z, then move). For things attached
-- to the object: the engine's light and exhaust, the gun's muzzle.
function Object3d:localToWorld(v)
    local p = Vec3.scale(v, self.scale)
    p = Vec3.rotateY(p, self.angleY)
    p = Vec3.rotateX(p, self.angleX)
    p = Vec3.rotateZ(p, self.angleZ)
    return p + self.position
end

-- bounding radius: the farthest vertex from the model's origin, times
-- scale. Covers any rotation. Worked out once per model and kept on it.
-- Point objects: their point size.
function Object3d:getRadius()
    local model = self.model
    if model == nil then
        return (self.point and self.point.size or 0) * self.scale
    end
    if model.radius == nil then
        local r = 0
        for _, v in ipairs(model.vertices) do
            local len = Vec3.length(v)
            if len > r then r = len end
        end
        model.radius = r
    end
    return model.radius * self.scale
end

-- radius of the sphere used for collisions (smaller than getRadius when
-- collisionScale < 1). getRadius stays the full size for culling.
function Object3d:getCollisionRadius()
    return self:getRadius() * self.collisionScale
end

-- one channel of base (0..1) lit by l (0 and up):
--   l <= 1   base * l
--   l > 1    blow out from base toward full (1) - the brightest faces go
--            hot in the light's color instead of stopping at base
local function litChannel(base, l)
    if l <= 1 then
        return base * l
    end
    local over = l - 1
    if over > 1 then over = 1 end
    return base + (1 - base) * over
end

-- base { r, g, b } lit by (lr, lg, lb) plus added (er, eg, eb) -> one
-- palette color; RGB.color clamps each channel to 0..255 at the very end
local function finalColor(base, lr, lg, lb, er, eg, eb)
    return RGB.color(
        (litChannel(base[1], lr) + er) * 255,
        (litChannel(base[2], lg) + eg) * 255,
        (litChannel(base[3], lb) + eb) * 255)
end

-- project, cull and light this object, appending triangle entries to out
--   lighting (built per object by Scene3d:draw; see dev/lights-spec.md):
--     ambientSky, ambientGround  { r, g, b } floats; ambient for faces
--                                pointing up / down (equal = flat ambient)
--     lights, count              the lights reaching this object; each has
--                                rgb = { r, g, b } floats, intensity, and
--                                type "directional" (unitDir = unit Vec3
--                                toward the light) or "point" (position,
--                                range)
--     rim                        nil, or { unitDir, rgb, power, intensity }
--   counts (optional): { culled = n, clipped = n } - adds the triangles
--     skipped this call as back faces (culled) or for having a vertex
--     behind the near plane (clipped)
--
-- per face:  light = ambient + sum(lightColor * max(0, n.dir) * intensity * falloff)
--            color = base x light + emissive + rim glow   (clamped at the end)
function Object3d:getTriangles(camera, lighting, out, counts)
    out = out or {}

    if camera == nil then
        return out
    end

    -- point object: one dot, unlit (it's meant to glow)
    if self.model == nil then
        if self.point then
            local sx, sy, depth = camera:project(self.position)
            if sx then
                out[#out + 1] = {
                    point = true, x = sx, y = sy, depth = depth,
                    radius = self.point.size * self.scale * camera.f / depth,
                    color = self.point.color,
                }
            end
        end
        return out
    end

    if lighting == nil then
        return out
    end

    local sqrt = math.sqrt

    -- 1. project every vertex once; screen[i] is the 2D point for vertices[i]
    local screen = {}
    local world = {}
    for i, vertex in ipairs(self.model.vertices) do
        local p = Vec3.scale(vertex, self.scale)
        p = Vec3.rotateY(p, self.angleY)
        p = Vec3.rotateX(p, self.angleX)
        p = Vec3.rotateZ(p, self.angleZ)

        p = p + self.position

        local sx, sy, depth = camera:project(p)
        if sx == nil then
            screen[i] = false
        else
            world[i] = p
            screen[i] = { x = sx, y = sy, z = depth}
        end
    end

    -- 2. lighting inputs, read once per object
    local lights = lighting.lights
    local nLights = lighting.count or #lights
    local sky, ground = lighting.ambientSky, lighting.ambientGround
    local rim = lighting.rim
    local camPos = camera.position

    -- the face center is only needed by point lights and the rim
    local needCenter = rim ~= nil
    for i = 1, nLights do
        if lights[i].type == "point" then
            needCenter = true
        end
    end

    local objEmissive = self.emissive and RGB.toFloats(self.emissive)
    local faceBase = RGB.toFloats(self.faceColor)

    for _, f in ipairs(self.model.faces) do
        if screen[f[1]] ~= false and screen[f[2]] ~= false and screen[f[3]] ~= false then
            local screenA, screenB, screenC = screen[f[1]], screen[f[2]], screen[f[3]]
            local worldA, worldB, worldC = world[f[1]], world[f[2]], world[f[3]]

            local normal = Vec3.normalize(Vec3.cross(worldB - worldA, worldC - worldA))
            local toCamera = camera.position - worldA
            local visible = Vec3.dot(normal, toCamera) > 0

            if visible then
                local nx, ny, nz = normal.x, normal.y, normal.z
                local material = f.material
                local unlit = self.unlit or (material and material.unlit)

                local cx, cy, cz
                if needCenter then
                    cx = (worldA.x + worldB.x + worldC.x) / 3
                    cy = (worldA.y + worldB.y + worldC.y) / 3
                    cz = (worldA.z + worldB.z + worldC.z) / 3
                end

                -- light falling on the face (lr, lg, lb), starting from the
                -- hemisphere ambient: ground color facing down, sky facing up
                local lr, lg, lb = 1, 1, 1
                if not unlit then
                    local t = ny * 0.5 + 0.5
                    lr = ground[1] + (sky[1] - ground[1]) * t
                    lg = ground[2] + (sky[2] - ground[2]) * t
                    lb = ground[3] + (sky[3] - ground[3]) * t

                    for i = 1, nLights do
                        local light = lights[i]
                        local amount = 0
                        if light.type == "point" then
                            local dx = light.position.x - cx
                            local dy = light.position.y - cy
                            local dz = light.position.z - cz
                            local dist = sqrt(dx * dx + dy * dy + dz * dz)
                            -- dist 0: the light sits on the face; skip it
                            if dist > 0 and dist < light.range then
                                local d = (nx * dx + ny * dy + nz * dz) / dist
                                if d > 0 then
                                    local falloff = 1 - dist / light.range
                                    amount = d * falloff * falloff * light.intensity
                                end
                            end
                        else
                            local dir = light.unitDir
                            local d = nx * dir.x + ny * dir.y + nz * dir.z
                            if d > 0 then
                                amount = d * light.intensity
                            end
                        end
                        if amount > 0 then
                            local c = light.rgb
                            lr = lr + c[1] * amount
                            lg = lg + c[2] * amount
                            lb = lb + c[3] * amount
                        end
                    end
                end

                -- added on top of the lit color: emissive (object and
                -- material) and the rim glow; shows even in full shadow
                local er, eg, eb = 0, 0, 0
                if objEmissive then
                    er, eg, eb = objEmissive[1], objEmissive[2], objEmissive[3]
                end
                if material and material.emissive then
                    local m = RGB.toFloats(material.emissive)
                    er, eg, eb = er + m[1], eg + m[2], eb + m[3]
                end
                if rim and not unlit then
                    -- brightest where the face is edge-on to the camera
                    -- (the silhouette), and only on edges facing rim.unitDir
                    local vx, vy, vz = camPos.x - cx, camPos.y - cy, camPos.z - cz
                    local len = sqrt(vx * vx + vy * vy + vz * vz)
                    local rd = rim.unitDir
                    local side = nx * rd.x + ny * rd.y + nz * rd.z
                    if len > 0 and side > 0 then
                        local facing = (nx * vx + ny * vy + nz * vz) / len
                        if facing < 0 then facing = 0 end
                        local glow = (1 - facing) ^ rim.power * side * rim.intensity
                        local c = rim.rgb
                        er = er + c[1] * glow
                        eg = eg + c[2] * glow
                        eb = eb + c[3] * glow
                    end
                end

                local tri = {
                    a = screenA, b = screenB, c = screenC,
                    depth = (screenA.z + screenB.z + screenC.z) / 3,
                    normal = normal,
                    alpha = self.alpha,
                }

                if f.uv then
                    -- textured: the renderer multiplies each texel by tint
                    -- (the light on the face, white base) and adds emissive;
                    -- a material Kd, if any, is filled first as an underlay
                    -- that shows through transparent texels
                    tri.uvA, tri.uvB, tri.uvC = f.uv[1], f.uv[2], f.uv[3]
                    tri.tint = RGB.color(
                        litChannel(1, lr) * 255,
                        litChannel(1, lg) * 255,
                        litChannel(1, lb) * 255)
                    if er > 0 or eg > 0 or eb > 0 then
                        tri.emissive = RGB.color(er * 255, eg * 255, eb * 255)
                    end
                    if material.diffuse then
                        tri.color = finalColor(RGB.toFloats(material.diffuse), lr, lg, lb, er, eg, eb)
                    end
                else
                    local base = (material and material.diffuse)
                        and RGB.toFloats(material.diffuse) or faceBase
                    tri.color = finalColor(base, lr, lg, lb, er, eg, eb)
                end

                table.insert(out, tri)
            elseif counts then
                counts.culled = counts.culled + 1
            end
        elseif counts then
            counts.clipped = counts.clipped + 1
        end
    end

    return out
end

-- -- returns screen x, y from space x, y, z
-- function Object3d.project(x, y, z)
--     local fov = math.pi / 2
--     local f = (usagi.GAME_H / 2) / math.tan(fov / 2)
--     local sx = usagi.GAME_W/2 + x/z * f
--     local sy = usagi.GAME_H/2 - y/z * f

--     return sx, sy
-- end

return Object3d