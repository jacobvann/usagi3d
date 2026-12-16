-- usagi3d/scene3d.lua
-- A Scene3d owns everything for one level: its objects, camera, light,
-- background (later: sky) and music. main.lua keeps one in State.scene and
-- calls scene:update(dt) and scene:draw().
-- Spec and design notes: dev/scene3d-spec.md
--
--   Scene3d.new(options)          -> scene      (build in code)
--   Scene3d.load(path)            -> scene/nil  (data/<path>, JSON)
--   scene:spawn(model, pos, opts) -> obj/nil    (new Object3d from a model)
--   scene:add(obj) / scene:remove(obj) / scene:clear()
--   scene:find(name) / scene:findAll(tag) / scene:count()
--   scene:update(dt) / scene:draw()
--   scene:enter() / scene:exit()  (start / stop music)
--   scene:addLight(def) / scene:removeLight(light)
--   scene:setAmbient(sky, ground) / scene:setRim(def or nil)
--   scene:addSystem(system)       (game logic not tied to an object)
--   scene:notify(event, ...)      tell every system something happened
--   scene:viewBounds(z)           -> visible rectangle on the plane at z
--   Scene3d.register(name, B)     make a behavior or system nameable in
--   Scene3d.registerAll(table)    scene JSON ({ name = B, ... }); usagi3d
--                                 registers its own (move, rotate, ...),
--                                 a game registers its own at the top of
--                                 main.lua
--
-- Objects are added and removed safely during update: adds wait in a
-- pending list and removals are flagged, both applied after the loop.

local RGB = require("usagi3d.RGB")
local Vec3 = require("usagi3d.vec3")
local Camera = require("usagi3d.camera")
local Object3d = require("usagi3d.object3d")
local Renderer = require("usagi3d.renderer")
local Models = require("usagi3d.models")
local Particles = require("usagi3d.particles")
local Timing = require("usagi3d.timing")

local Scene3d = {}
Scene3d.__index = Scene3d

local JSON_VERSION = 1

-- call a hook on obj.behavior and on each of obj.behaviors (in order),
-- for every one that has it:
--   start(obj, scene)            once, when obj joins scene.objects
--   update(obj, dt, scene)       every frame
--   collide(obj, other, scene)   obj's sphere overlaps other's this frame
--   removed(obj, scene)          once, when obj leaves the scene
local function call(obj, hook, ...)
    local b = obj.behavior
    if b and b[hook] then
        b[hook](b, obj, ...)
    end
    local list = obj.behaviors
    if list then
        for i = 1, #list do
            b = list[i]
            if b[hook] then
                b[hook](b, obj, ...)
            end
        end
    end
end

-- does obj have any behavior with this hook?
local function has(obj, hook)
    if obj.behavior and obj.behavior[hook] then
        return true
    end
    for _, b in ipairs(obj.behaviors or {}) do
        if b[hook] then
            return true
        end
    end
    return false
end

-- most point lights that light one object (the nearest win); directional
-- lights always apply. See dev/lights-spec.md section 4
local MAX_POINT_LIGHTS = 4

-- default lighting (a scene with no lights given): the old single sun
local DEFAULT_AMBIENT = RGB.COLOR_DARK_BLUE
local function defaultSun()
    return { type = "directional", direction = Vec3.new(1, 2, 3),
             color = RGB.COLOR_WHITE, intensity = 1.5 }
end

---------------------------------------------------------------------------
-- creating
---------------------------------------------------------------------------

-- options (all optional):
--   name        string
--   camera      Camera (default Camera.new())
--   lights      list of light definitions (see addLight); default: one
--               white directional sun from (1, 2, 3)
--   ambient     palette color, or { sky = color, ground = color }
--               (default dark blue)
--   rim         rim light definition (see setRim), default none
--   light       old single-light form { direction, color, shadow,
--               intensity }: becomes one directional light, with
--               shadow as the ambient
--   background  palette color for gfx.clear (default dark purple)
--   renderer    Renderer to share between scenes (default: a new one)
--   music       music name for music.play_ex (played by enter())
function Scene3d.new(options)
    options = options or {}
    local scene = setmetatable({}, Scene3d)

    scene.name = options.name or "scene"
    scene.camera = options.camera or Camera.new()
    scene.renderer = options.renderer or Renderer.new()
    scene.background = options.background or RGB.COLOR_DARK_PURPLE
    scene.music = options.music

    -- lighting (dev/lights-spec.md)
    scene.lights = {}
    scene.rim = nil
    local ambient = options.ambient
    local lightDefs = options.lights
    if lightDefs == nil and options.light then
        -- old single-light form
        local old = options.light
        lightDefs = { { type = "directional", direction = old.direction,
                        color = old.color, intensity = old.intensity } }
        ambient = ambient or old.shadow
    end
    for _, def in ipairs(lightDefs or { defaultSun() }) do
        scene:addLight(def)
    end
    if type(ambient) == "table" then
        scene:setAmbient(ambient.sky, ambient.ground)
    else
        scene:setAmbient(ambient or DEFAULT_AMBIENT)
    end
    if options.rim then
        scene:setRim(options.rim)
    end

    scene.objects = {}       -- treat as read-only outside this file
    scene.pendingAdds = {}   -- objects added while updating
    scene.updating = false
    scene.systems = {}       -- see addSystem
    scene.particles = Particles.new()   -- scene.particles:emit({ ... })
    scene.colliders = {}     -- reused by the collision pass
    scene.tris = {}          -- triangle list, reused every frame
    scene.timing = Timing.new()   -- phase times for the stats overlay (timing.lua)
    scene.frameStats = { culled = 0, clipped = 0,    -- filled by draw()
                         lights = 0, objects = 0, objectLights = 0 }

    -- reused every frame by draw()
    scene.frameLights = {}   -- static lights + every object's obj.light
    scene.candidates = {}    -- point lights near the current object
    scene.lighting = { lights = {}, count = 0 }   -- passed to getTriangles

    return scene
end

-- add a light; returns it (keep it to change or remove it later).
--   { type = "directional", direction = Vec3 toward the light,
--     color = palette color or { r, g, b } 0..1, intensity = 1 }
--   { type = "point", position = Vec3, color, intensity = 1, range = 4 }
-- type defaults to "point" when a position is given. Fields can be changed
-- later; direction doesn't need to be normalized (draw() does it).
function Scene3d:addLight(def)
    local light = def
    light.type = light.type or (light.position and "point" or "directional")
    light.color = light.color or RGB.COLOR_WHITE
    light.intensity = light.intensity or 1
    if light.type == "point" then
        light.position = light.position or Vec3.new(0, 0, 0)
        light.range = light.range or 4
    else
        light.direction = light.direction or Vec3.new(1, 2, 3)
    end
    table.insert(self.lights, light)
    return light
end

function Scene3d:removeLight(light)
    for i, l in ipairs(self.lights) do
        if l == light then
            table.remove(self.lights, i)
            return
        end
    end
end

-- ambient light: one color, or sky (faces pointing up) and ground (faces
-- pointing down) blended by the face's normal.y. Palette colors.
function Scene3d:setAmbient(sky, ground)
    self.ambientSky = RGB.toFloats(sky or DEFAULT_AMBIENT)
    self.ambientGround = RGB.toFloats(ground or sky or DEFAULT_AMBIENT)
end

-- rim light: glow added on silhouette faces that point toward `direction`.
--   { direction = Vec3, color = palette color, power = 3, intensity = 1 }
-- nil turns it off. power ~2 = soft and wide, ~4-6 = a thin edge line.
function Scene3d:setRim(def)
    if def == nil then
        self.rim = nil
        return
    end
    self.rim = {
        direction = def.direction or Vec3.new(1, -1, 0),
        color = def.color or RGB.COLOR_WHITE,
        power = def.power or 3,
        intensity = def.intensity or 1,
    }
end

---------------------------------------------------------------------------
-- adding and removing
---------------------------------------------------------------------------

-- add an existing Object3d; returns it.
-- Adding an object that's already in this scene does nothing; an object in
-- another scene is removed from that one first.
function Scene3d:add(obj)
    if obj == nil then
        return nil
    end
    if obj.scene == self and not obj.removed then
        return obj
    end
    if obj.scene and obj.scene ~= self then
        obj.scene:remove(obj)
        obj.scene:flushRemovals()
    end

    obj.scene = self
    obj.removed = false
    if self.updating then
        -- joins after this update's loop, so it isn't updated in the same
        -- frame it was created in
        table.insert(self.pendingAdds, obj)
    else
        table.insert(self.objects, obj)
        call(obj, "start", self)
    end
    return obj
end

-- create an Object3d from a model and add it; returns it, or nil if the
-- model couldn't be loaded.
--   modelName  "cloud-color" or "cloud-color.obj" (see models.lua)
--   position   Vec3 (default origin)
--   options    same as Object3d.new (scale, angleX/Y/Z, faceColor, name,
--              tags, update), plus rotation = Vec3 of radians for all three
function Scene3d:spawn(modelName, position, options)
    local model = Models.get(modelName)
    if model == nil then
        print("scene: WARNING: can't spawn " .. tostring(modelName) .. ": model didn't load")
        return nil
    end

    options = options or {}
    local objOptions = {}
    for k, v in pairs(options) do
        objOptions[k] = v
    end
    objOptions.position = position or Vec3.new(0, 0, 0)
    if options.rotation then
        objOptions.angleX = options.rotation.x
        objOptions.angleY = options.rotation.y
        objOptions.angleZ = options.rotation.z
    end

    return self:add(Object3d.new(model, objOptions))
end

-- request removal; the object stops being updated and drawn right away and
-- leaves scene.objects after the current (or next) update
function Scene3d:remove(obj)
    if obj == nil or obj.scene ~= self then
        return
    end
    obj.removed = true
    if not self.updating then
        self:flushRemovals()
    end
end

-- remove every object
function Scene3d:clear()
    for _, obj in ipairs(self.objects) do
        obj.removed = true
    end
    for _, obj in ipairs(self.pendingAdds) do
        obj.removed = true
    end
    if not self.updating then
        self:flushRemovals()
    end
end

-- move pending adds into the object list
function Scene3d:flushAdds()
    if #self.pendingAdds == 0 then
        return
    end
    for _, obj in ipairs(self.pendingAdds) do
        if not obj.removed then
            table.insert(self.objects, obj)
            call(obj, "start", self)
        end
    end
    self.pendingAdds = {}
end

-- rebuild the object list without removed objects (one pass, keeps order)
function Scene3d:flushRemovals()
    local kept = {}
    for _, obj in ipairs(self.objects) do
        if obj.removed then
            obj.scene = nil
            call(obj, "removed", self)
        else
            kept[#kept + 1] = obj
        end
    end
    self.objects = kept
end

---------------------------------------------------------------------------
-- finding
---------------------------------------------------------------------------

-- first object with this name, or nil
function Scene3d:find(name)
    for _, obj in ipairs(self.objects) do
        if not obj.removed and obj.name == name then
            return obj
        end
    end
    return nil
end

-- every object with this tag (a new list)
function Scene3d:findAll(tag)
    local list = {}
    for _, obj in ipairs(self.objects) do
        if not obj.removed and obj.tags[tag] then
            list[#list + 1] = obj
        end
    end
    return list
end

-- number of live objects
function Scene3d:count()
    local n = 0
    for _, obj in ipairs(self.objects) do
        if not obj.removed then n = n + 1 end
    end
    return n
end

---------------------------------------------------------------------------
-- per frame
---------------------------------------------------------------------------

-- add a system: game logic that isn't attached to an object (a spawner,
-- score, game rules). Optional hooks: start(scene), update(dt, scene),
-- drawBackground(scene) (after clearing, before the 3D scene: stars),
-- draw(scene) (after the 3D scene: HUD), and any event names passed to
-- scene:notify.
function Scene3d:addSystem(system)
    table.insert(self.systems, system)
    if system.start then
        system:start(self)
    end
    return system
end

-- tell every system that has a method named `event`:
--   scene:notify("asteroidDestroyed", obj, size)
--   -> system:asteroidDestroyed(scene, obj, size)
function Scene3d:notify(event, ...)
    for _, system in ipairs(self.systems) do
        local f = system[event]
        if f then
            f(system, self, ...)
        end
    end
end

-- order: systems, objects, collisions, then adds/removals are applied.
-- Spawns and removals during any of these are deferred to the end.
-- Each phase is timed into self.timing (timing.lua): update, and its
-- parts systems, objects, collide, particles.
function Scene3d:update(dt)
    local timing = self.timing
    local t0 = Timing.now()
    self.camera:update(dt)

    self.updating = true

    for _, system in ipairs(self.systems) do
        if system.update then
            system:update(dt, self)
        end
    end
    local t1 = Timing.now()

    -- # is read once: objects added during the loop wait in pendingAdds
    local objects = self.objects
    for i = 1, #objects do
        local obj = objects[i]
        if not obj.removed then
            call(obj, "update", dt, self)
            if obj.update then
                obj:update(dt, self)
            end
        end
    end

    local t2 = Timing.now()

    self:collide()
    local t3 = Timing.now()

    self.updating = false

    self.particles:update(dt)

    self:flushAdds()
    self:flushRemovals()
    local t4 = Timing.now()

    Timing.add(timing, "update", t4 - t0)
    Timing.add(timing, "systems", t1 - t0)
    Timing.add(timing, "objects", t2 - t1)
    Timing.add(timing, "collide", t3 - t2)
    Timing.add(timing, "particles", t4 - t3)   -- includes adding / removing objects
    Timing.tick(timing, dt)
end

-- collision pass: every pair of live objects with a collide hook whose
-- bounding spheres overlap gets collide called on both (a, then b).
-- n objects = n*(n-1)/2 pair checks; fine for a few dozen.
function Scene3d:collide()
    local list = self.colliders
    local n = 0
    for _, obj in ipairs(self.objects) do
        if not obj.removed and has(obj, "collide") then
            n = n + 1
            list[n] = obj
        end
    end
    for i = #list, n + 1, -1 do
        list[i] = nil
    end

    for i = 1, n - 1 do
        local a = list[i]
        for j = i + 1, n do
            local b = list[j]
            if not a.removed and not b.removed then
                local d = b.position - a.position
                local r = a:getCollisionRadius() + b:getCollisionRadius()
                if Vec3.dot(d, d) < r * r then
                    call(a, "collide", b, self)
                    call(b, "collide", a, self)
                end
            end
        end
    end
end

-- the part of the plane at height z (world z = const) the camera sees:
-- { minX, maxX, minY, maxY }, found by casting rays through the screen
-- corners. nil if a corner's ray never reaches the plane (camera tilted
-- too far). Exact for the asteroids camera (yaw 0, pitch 0, facing -z).
function Scene3d:viewBounds(z)
    local cam = self.camera
    local p = cam.position
    local hw, hh = usagi.GAME_W / 2 / cam.f, usagi.GAME_H / 2 / cam.f
    local b = { minX = math.huge, maxX = -math.huge, minY = math.huge, maxY = -math.huge }
    for _, corner in ipairs({ { -1, -1 }, { 1, -1 }, { -1, 1 }, { 1, 1 } }) do
        local dir = cam.forward + cam.right * (corner[1] * hw) + cam.up * (corner[2] * hh)
        if math.abs(dir.z) < 1e-6 then
            return nil
        end
        local t = (z - p.z) / dir.z
        if t <= 0 then
            return nil
        end
        local x, y = p.x + dir.x * t, p.y + dir.y * t
        b.minX, b.maxX = math.min(b.minX, x), math.max(b.maxX, x)
        b.minY, b.maxY = math.min(b.minY, y), math.max(b.maxY, y)
    end
    return b
end

-- Each phase is timed into self.timing: draw, and its parts prep
-- (clear, background, lights), transform (project, cull, light every
-- object + particles), sort, raster (gfx calls, textured pixels), hud.
function Scene3d:draw()
    local t0 = Timing.now()
    gfx.clear(self.background)   -- later: sky (plan section H)

    -- 2D behind everything: star fields, backdrops
    for _, system in ipairs(self.systems) do
        if system.drawBackground then
            system:drawBackground(self)
        end
    end

    -- reuse one triangle list instead of making a new table every frame,
    -- and the triangle entries in it (Object3d's pool)
    Object3d.beginFrame()
    local tris = self.tris
    for i = #tris, 1, -1 do
        tris[i] = nil
    end

    -- per-frame counts for the stats overlay (one table, reused)
    local frame = self.frameStats
    frame.culled, frame.clipped, frame.offscreen = 0, 0, 0
    frame.objects, frame.objectLights = 0, 0

    -- this frame's lights: the scene's, plus one per object carrying a light
    local frameLights = self.frameLights
    for i = #frameLights, 1, -1 do
        frameLights[i] = nil
    end
    for _, light in ipairs(self.lights) do
        frameLights[#frameLights + 1] = light
    end
    for _, obj in ipairs(self.objects) do
        local light = obj.light
        if light and not obj.removed then
            light.type = "point"
            -- follows the object; light.offset (model space) moves it to
            -- a spot on the object, like the ship's engine
            if light.offset then
                light.position = obj:localToWorld(light.offset)
            else
                light.position = obj.position
            end
            light.range = light.range or 4
            light.intensity = light.intensity or 1
            frameLights[#frameLights + 1] = light
        end
    end
    frame.lights = #frameLights

    -- per light, once a frame: colors as floats and unit directions
    for _, light in ipairs(frameLights) do
        light.rgb = RGB.toFloats(light.color or RGB.COLOR_WHITE)
        if light.type ~= "point" then
            light.unitDir = Vec3.normalize(light.direction)
        end
    end

    local lighting = self.lighting
    lighting.ambientSky = self.ambientSky
    lighting.ambientGround = self.ambientGround
    local rim = self.rim
    if rim then
        rim.rgb = RGB.toFloats(rim.color)
        rim.unitDir = Vec3.normalize(rim.direction)
    end
    lighting.rim = rim
    local t1 = Timing.now()

    for _, obj in ipairs(self.objects) do
        if not obj.removed and not obj.hidden then
            lighting.count = self:lightsFor(obj, lighting.lights)
            frame.objects = frame.objects + 1
            frame.objectLights = frame.objectLights + lighting.count
            obj:getTriangles(self.camera, lighting, tris, frame)
        end
    end

    self.particles:appendTo(tris, self.camera)
    local t2 = Timing.now()

    self.renderer:draw(tris)
    local t3 = Timing.now()

    -- 2D on top: HUDs
    for _, system in ipairs(self.systems) do
        if system.draw then
            system:draw(self)
        end
    end
    local t4 = Timing.now()

    local timing = self.timing
    Timing.add(timing, "draw", t4 - t0)
    Timing.add(timing, "prep", t1 - t0)
    Timing.add(timing, "transform", t2 - t1)
    Timing.add(timing, "sort", self.renderer.sortTime or 0)
    Timing.add(timing, "raster", self.renderer.rasterTime or 0)
    Timing.add(timing, "hud", t4 - t3)
end

-- fill list with the frame's lights that can reach obj; returns how many.
-- Directional lights always do. Point lights do when they're closer than
-- range + the object's radius (their falloff is 0 beyond range); if more
-- than MAX_POINT_LIGHTS do, the nearest are kept.
function Scene3d:lightsFor(obj, list)
    local n = 0
    local candidates = self.candidates
    local nc = 0
    local pos = obj.position
    local radius = obj:getRadius()

    for _, light in ipairs(self.frameLights) do
        if light.type == "point" then
            local d = Vec3.length(light.position - pos)
            if d < light.range + radius then
                nc = nc + 1
                candidates[nc] = light
                light.sortDist = d
            end
        else
            n = n + 1
            list[n] = light
        end
    end

    if nc > MAX_POINT_LIGHTS then
        for i = #candidates, nc + 1, -1 do
            candidates[i] = nil
        end
        table.sort(candidates, function(a, b) return a.sortDist < b.sortDist end)
        nc = MAX_POINT_LIGHTS
    end
    for i = 1, nc do
        n = n + 1
        list[n] = candidates[i]
    end
    return n
end

-- totals for the stats overlay: what's in the scene, summed over every live
-- object's model (a model spawned 15 times counts 15 times), plus how many
-- distinct models those objects use
function Scene3d:stats()
    local s = { objects = 0, models = 0, vertices = 0, faces = 0,
                triangles = 0, edges = 0, textured = 0 }
    local seen = {}
    for _, obj in ipairs(self.objects) do
        if not obj.removed and obj.model then
            local ms = obj.model.stats
            s.objects = s.objects + 1
            s.vertices = s.vertices + ms.vertices
            s.faces = s.faces + ms.faces
            s.triangles = s.triangles + ms.triangles
            s.edges = s.edges + (ms.edges or 0)
            s.textured = s.textured + ms.texturedTriangles
            if not seen[obj.model] then
                seen[obj.model] = true
                s.models = s.models + 1
            end
        end
    end
    return s
end

---------------------------------------------------------------------------
-- lifecycle
---------------------------------------------------------------------------

-- call when this scene becomes the active one (after loading finishes)
function Scene3d:enter()
    if self.music then
        music.play_ex(self.music, 1, 1, 0, true)   -- volume, pitch, pan, loop
    end
end

-- call before switching to another scene
function Scene3d:exit()
    if self.music then
        music.stop()
    end
end

---------------------------------------------------------------------------
-- loading from JSON (data/<path>)
---------------------------------------------------------------------------

-- "#rrggbb" -> palette color, or nil
local function colorFromHex(hex)
    if type(hex) ~= "string" then
        return nil
    end
    local r, g, b = hex:match("^#?(%x%x)(%x%x)(%x%x)$")
    if r == nil then
        print("scene: WARNING: bad color " .. hex .. " (expected #rrggbb)")
        return nil
    end
    return RGB.color(tonumber(r, 16), tonumber(g, 16), tonumber(b, 16))
end

-- [x, y, z] -> Vec3, or nil
local function vec3FromArray(a)
    if type(a) ~= "table" then
        return nil
    end
    return Vec3.new(a[1] or 0, a[2] or 0, a[3] or 0)
end

-- [x, y, z] in degrees -> Vec3 in radians, or nil
local function radiansFromArray(a)
    local v = vec3FromArray(a)
    if v == nil then
        return nil
    end
    return Vec3.new(math.rad(v.x), math.rad(v.y), math.rad(v.z))
end

-- ["a", "b"] -> { a = true, b = true }
local function setFromList(list)
    local set = {}
    for _, item in ipairs(list or {}) do
        set[item] = true
    end
    return set
end

-- camera block -> Camera; angles in degrees
local function cameraFromTable(c)
    if type(c) ~= "table" then
        return Camera.new()
    end
    return Camera.new({
        target = vec3FromArray(c.target),
        distance = c.distance,
        yaw = c.yaw and math.rad(c.yaw),
        pitch = c.pitch and math.rad(c.pitch),
        fov = c.fov and math.rad(c.fov),
        near = c.near,
        controls = c.controls,
    })
end

---------------------------------------------------------------------------
-- behavior / system registry (names scene JSON can use)
---------------------------------------------------------------------------

-- name -> behavior or system class (anything with .new(params)).
-- Kept on the module table; a hot reload resets it, so register at the
-- top of main.lua (outside _init), which runs again on reload.
Scene3d.registry = {}

function Scene3d.register(name, B)
    if type(B) ~= "table" or type(B.new) ~= "function" then
        print("scene: WARNING: can't register " .. tostring(name) .. ": it has no new()")
        return
    end
    Scene3d.registry[name] = B
end

function Scene3d.registerAll(list)
    for name, B in pairs(list or {}) do
        Scene3d.register(name, B)
    end
end

-- registry[name].new(params), or nil with a warning for an unknown name
local function makeFromRegistry(name, params, where)
    local B = Scene3d.registry[name]
    if B == nil then
        print(string.format("scene: WARNING: %s: unknown behavior/system %s", where, tostring(name)))
        return nil
    end
    return B.new(params or {})
end

-- load a scene from data/<path>; returns the scene, or nil (with a
-- warning) if the file is missing or invalid.
-- Objects whose model fails to load are skipped with a warning.
-- options.renderer: share a renderer between scenes
function Scene3d.load(path, options)
    options = options or {}

    local ok, data = pcall(usagi.read_json, path)
    if not ok then
        print("scene: WARNING: could not load data/" .. path .. ": " .. tostring(data))
        return nil
    end
    if type(data) ~= "table" then
        print("scene: WARNING: data/" .. path .. " is not a JSON object")
        return nil
    end
    if data.version ~= JSON_VERSION then
        print("scene: WARNING: data/" .. path .. " has version " .. tostring(data.version)
            .. ", expected " .. JSON_VERSION)
        return nil
    end

    -- old single "light" block (still accepted)
    local light = nil
    if type(data.light) == "table" then
        light = {
            direction = vec3FromArray(data.light.direction),
            color = colorFromHex(data.light.color),
            shadow = colorFromHex(data.light.shadow),
            intensity = data.light.intensity,
        }
    end

    -- "lights": [ { type, direction | position, color, intensity, range } ]
    local lights = nil
    if type(data.lights) == "table" then
        lights = {}
        for i, def in ipairs(data.lights) do
            if type(def) == "table" then
                lights[#lights + 1] = {
                    type = def.type,
                    direction = vec3FromArray(def.direction),
                    position = vec3FromArray(def.position),
                    color = colorFromHex(def.color),
                    intensity = def.intensity,
                    range = def.range,
                }
            else
                print(string.format("scene: WARNING: %s light %d is not an object, skipping", path, i))
            end
        end
    end

    -- "ambient": "#rrggbb" or { "sky": "#rrggbb", "ground": "#rrggbb" }
    local ambient = nil
    if type(data.ambient) == "table" then
        ambient = { sky = colorFromHex(data.ambient.sky),
                    ground = colorFromHex(data.ambient.ground) }
    elseif data.ambient then
        ambient = colorFromHex(data.ambient)
    end

    -- "rim": { direction, color, power, intensity }
    local rim = nil
    if type(data.rim) == "table" then
        rim = {
            direction = vec3FromArray(data.rim.direction),
            color = colorFromHex(data.rim.color),
            power = data.rim.power,
            intensity = data.rim.intensity,
        }
    end

    local scene = Scene3d.new({
        name = data.name or path,
        camera = cameraFromTable(data.camera),
        light = light,
        lights = lights,
        ambient = ambient,
        rim = rim,
        background = colorFromHex(data.background),
        music = data.music,
        renderer = options.renderer,
    })

    for i, def in ipairs(data.objects or {}) do
        if type(def.model) ~= "string" then
            print(string.format("scene: WARNING: %s object %d has no model, skipping", path, i))
        else
            -- "behavior": "rotate", "params": { ... }  (one), and/or
            -- "behaviors": [ "rotate", { "name": "move", "params": { ... } } ]
            local where = string.format("%s object %d", path, i)
            local behavior = nil
            if def.behavior then
                behavior = makeFromRegistry(def.behavior, def.params, where)
            end
            local behaviors = nil
            if type(def.behaviors) == "table" then
                behaviors = {}
                for _, entry in ipairs(def.behaviors) do
                    local b
                    if type(entry) == "table" then
                        b = makeFromRegistry(entry.name, entry.params, where)
                    else
                        b = makeFromRegistry(entry, nil, where)
                    end
                    behaviors[#behaviors + 1] = b
                end
            end
            scene:spawn(def.model, vec3FromArray(def.position), {
                name = def.name,
                scale = def.scale,
                rotation = radiansFromArray(def.rotation),
                faceColor = colorFromHex(def.color),
                tags = setFromList(def.tags),
                behavior = behavior,
                behaviors = behaviors,
                collisionScale = def.collisionScale,
                emissive = colorFromHex(def.emissive),
                unlit = def.unlit,
                -- "light": { color, intensity, range } - follows the object
                light = type(def.light) == "table" and {
                    color = colorFromHex(def.light.color),
                    intensity = def.light.intensity,
                    range = def.light.range,
                } or nil,
            })
        end
    end

    -- "systems": [ "name" or { "name": ..., "params": { ... } } ]
    for i, entry in ipairs(type(data.systems) == "table" and data.systems or {}) do
        local where = string.format("%s system %d", path, i)
        local system
        if type(entry) == "table" then
            system = makeFromRegistry(entry.name, entry.params, where)
        else
            system = makeFromRegistry(entry, nil, where)
        end
        if system then
            scene:addSystem(system)
        end
    end

    print(string.format("scene: loaded %s (%d objects)", scene.name, scene:count()))
    return scene
end

return Scene3d
