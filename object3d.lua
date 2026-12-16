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

---------------------------------------------------------------------------
-- per-frame scratch space, shared by every object (they're drawn one at a
-- time), so the hot loop below makes no tables: the transformed vertices
-- go in flat arrays, and triangle entries come from a pool that's reused
-- every frame (Scene3d:draw calls Object3d.beginFrame first).
---------------------------------------------------------------------------

local wx, wy, wz = {}, {}, {}        -- world position per vertex
local sxs, sys, szs = {}, {}, {}     -- screen x, y and depth (false = behind near)

local triPool = {}
local triUsed = 0

-- start a new frame: every pooled triangle entry is free again. The
-- entries handed out last frame must no longer be in use (the renderer
-- has drawn them).
function Object3d.beginFrame()
    triUsed = 0
end

-- a triangle entry from the pool, with the optional fields cleared
local function newTri()
    triUsed = triUsed + 1
    local t = triPool[triUsed]
    if t == nil then
        t = {}
        triPool[triUsed] = t
    else
        t.color, t.tint, t.emissive = nil, nil, nil
        t.uvA, t.uvB, t.uvC = nil, nil, nil
    end
    return t
end

-- each face's outward unit normal in model space, worked out once per
-- model and kept on the face (f.nx, f.ny, f.nz). Each frame only rotates
-- it: rotation keeps lengths, so it stays a unit vector. A degenerate
-- face gets 0, 0, 0 and is always culled.
local function faceNormals(model)
    if model.hasNormals then
        return
    end
    local v = model.vertices
    for _, f in ipairs(model.faces) do
        local a, b, c = v[f[1]], v[f[2]], v[f[3]]
        local ux, uy, uz = b.x - a.x, b.y - a.y, b.z - a.z
        local qx, qy, qz = c.x - a.x, c.y - a.y, c.z - a.z
        local nx = uy * qz - uz * qy
        local ny = uz * qx - ux * qz
        local nz = ux * qy - uy * qx
        local len = math.sqrt(nx * nx + ny * ny + nz * nz)
        if len > 0 then
            f.nx, f.ny, f.nz = nx / len, ny / len, nz / len
        else
            f.nx, f.ny, f.nz = 0, 0, 0
        end
    end
    model.hasNormals = true
end

-- is this object's bounding sphere entirely off screen? Then none of its
-- triangles can show and the whole object is skipped.
-- Exact test against the view frustum: the screen's four edges are four
-- planes through the camera (in camera space, the right edge is where
-- x / z = halfW / f, i.e. f*x - halfW*z = 0). A sphere is wholly outside
-- if its center is more than r beyond any one of them, or it's entirely
-- behind the near plane. Never skips anything visible; a
-- sphere just off a corner may still be drawn (harmless: its triangles
-- are simply off screen).
local function offScreen(self, camera)
    local r = self:getRadius()
    local d = self.position - camera.position
    local x = Vec3.dot(d, camera.right)
    local y = Vec3.dot(d, camera.up)
    local z = Vec3.dot(d, camera.forward)
    if z + r < camera.near then
        return true                      -- wholly behind the near plane
    end
    local f = camera.f
    local hw, hh = usagi.GAME_W / 2, usagi.GAME_H / 2
    -- signed distance past each edge plane = (f*|x| - hw*z) / |(f, hw)|
    local lenX = math.sqrt(f * f + hw * hw)
    local lenY = math.sqrt(f * f + hh * hh)
    return (f * math.abs(x) - hw * z) / lenX > r
        or (f * math.abs(y) - hh * z) / lenY > r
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
--   counts (optional): { culled = n, clipped = n, offscreen = n } - adds
--     the triangles skipped this call as back faces (culled) or for having
--     a vertex behind the near plane (clipped), and objects skipped for
--     being entirely off screen (offscreen)
--
-- Triangle entries (pooled: valid until the next Object3d.beginFrame):
--   ax, ay, bx, by, cx, cy   screen corners
--   depth                    average camera-space z (painter's sort key)
--   color                    flat fill (nil for a textured face without Kd)
--   uvA, uvB, uvC, tint, emissive   textured faces (see renderer.lua)
--   alpha                    the object's alpha, or nil
--
-- per face:  light = ambient + sum(lightColor * max(0, n.dir) * intensity * falloff)
--            color = base x light + emissive + rim glow   (clamped at the end)
--
-- Written for speed (it's most of a frame's Lua time): the transform is
-- inlined as plain arithmetic, vertices go in scratch arrays, normals are
-- precomputed per model, and triangle entries are pooled.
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

    if offScreen(self, camera) then
        if counts then
            counts.offscreen = (counts.offscreen or 0) + 1
        end
        return out
    end

    local sqrt = math.sqrt
    local model = self.model
    faceNormals(model)

    -- 1. the object's rotation as a matrix: where the model's x, y and z
    -- axes end up after rotateY, rotateX, rotateZ (same order as
    -- localToWorld), times scale. world = position + M * vertex
    local s = self.scale
    local ax = Vec3.rotateZ(Vec3.rotateX(Vec3.rotateY(Vec3.new(s, 0, 0), self.angleY), self.angleX), self.angleZ)
    local ay = Vec3.rotateZ(Vec3.rotateX(Vec3.rotateY(Vec3.new(0, s, 0), self.angleY), self.angleX), self.angleZ)
    local az = Vec3.rotateZ(Vec3.rotateX(Vec3.rotateY(Vec3.new(0, 0, s), self.angleY), self.angleX), self.angleZ)
    local m11, m21, m31 = ax.x, ax.y, ax.z
    local m12, m22, m32 = ay.x, ay.y, ay.z
    local m13, m23, m33 = az.x, az.y, az.z
    local px, py, pz = self.position.x, self.position.y, self.position.z
    local invS = s ~= 0 and 1 / s or 0   -- to take the scale back out of normals

    -- camera basis, for world -> camera space -> screen
    local cam = camera.position
    local camX, camY, camZ = cam.x, cam.y, cam.z
    local rx, ry, rz = camera.right.x, camera.right.y, camera.right.z
    local ux, uy, uz = camera.up.x, camera.up.y, camera.up.z
    local fx, fy, fz = camera.forward.x, camera.forward.y, camera.forward.z
    local focal, near = camera.f, camera.near
    local halfW, halfH = usagi.GAME_W / 2, usagi.GAME_H / 2

    -- 2. transform and project every vertex once
    local verts = model.vertices
    for i = 1, #verts do
        local v = verts[i]
        local x, y, z = v.x, v.y, v.z
        local X = px + m11 * x + m12 * y + m13 * z
        local Y = py + m21 * x + m22 * y + m23 * z
        local Z = pz + m31 * x + m32 * y + m33 * z
        wx[i], wy[i], wz[i] = X, Y, Z
        local dx, dy, dz = X - camX, Y - camY, Z - camZ
        local depth = dx * fx + dy * fy + dz * fz
        if depth < near then
            sxs[i] = false
        else
            sxs[i] = halfW + (dx * rx + dy * ry + dz * rz) / depth * focal
            sys[i] = halfH - (dx * ux + dy * uy + dz * uz) / depth * focal
            szs[i] = depth
        end
    end

    -- 3. lighting inputs, read once per object
    local lights = lighting.lights
    local nLights = lighting.count or #lights
    local sky, ground = lighting.ambientSky, lighting.ambientGround
    local rim = lighting.rim
    local unlitObject = self.unlit
    local alpha = self.alpha

    -- the face center is only needed by point lights and the rim
    local needCenter = rim ~= nil
    for i = 1, nLights do
        if lights[i].type == "point" then
            needCenter = true
        end
    end

    local objEmissive = self.emissive and RGB.toFloats(self.emissive)
    local faceBase = RGB.toFloats(self.faceColor)
    local n = #out

    -- 4. every face: clip, cull, light, emit
    local faces = model.faces
    for fi = 1, #faces do
        local f = faces[fi]
        local ia, ib, ic = f[1], f[2], f[3]
        if sxs[ia] and sxs[ib] and sxs[ic] then
            -- rotate the model-space normal (M has the scale in it, so
            -- take it back out)
            local mx, my, mz = f.nx, f.ny, f.nz
            local nx = (m11 * mx + m12 * my + m13 * mz) * invS
            local ny = (m21 * mx + m22 * my + m23 * mz) * invS
            local nz = (m31 * mx + m32 * my + m33 * mz) * invS

            local wax, way, waz = wx[ia], wy[ia], wz[ia]
            if nx * (camX - wax) + ny * (camY - way) + nz * (camZ - waz) > 0 then
                local material = f.material
                local unlit = unlitObject or (material and material.unlit)

                local cx, cy, cz
                if needCenter then
                    cx = (wax + wx[ib] + wx[ic]) / 3
                    cy = (way + wy[ib] + wy[ic]) / 3
                    cz = (waz + wz[ib] + wz[ic]) / 3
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
                            local lp = light.position
                            local dx = lp.x - cx
                            local dy = lp.y - cy
                            local dz = lp.z - cz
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
                    local vx, vy, vz = camX - cx, camY - cy, camZ - cz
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

                local tri = newTri()
                tri.ax, tri.ay = sxs[ia], sys[ia]
                tri.bx, tri.by = sxs[ib], sys[ib]
                tri.cx, tri.cy = sxs[ic], sys[ic]
                tri.depth = (szs[ia] + szs[ib] + szs[ic]) / 3
                tri.alpha = alpha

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

                n = n + 1
                out[n] = tri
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