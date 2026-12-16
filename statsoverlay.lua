-- usagi3d/statsoverlay.lua
-- Debug stats drawn over the scene (toggled with ~, see boot.lua).
--
--   StatsOverlay.update(dt)                 every frame (keeps the fps average)
--   StatsOverlay.draw(scene, renderer)      after the scene is drawn
--
-- What the numbers mean:
--   fps        frames per second, and ms per frame, averaged over 0.5 s
--   update     ms in Scene3d:update (moving average; max = worst frame in
--              the last 0.5 s), split into: systems (camera + every
--              system's update: game rules, spawners), objects (every
--              behavior's update), collide (sphere pair checks + collide
--              hooks), particles (particles + adding/removing objects)
--   draw       ms in Scene3d:draw, split into: prep (clear, background,
--              lights), transform (project, cull and light every object's
--              triangles, plus particles), sort (painter's order), raster
--              (the gfx calls + textured pixels), hud (systems' draw)
--   other      the rest of the frame: usagi itself (presenting the
--              frame, shaders), anything main.lua does outside the scene,
--              and waiting for vsync. At 60 fps a big "other" is idle time
--   (times use os.clock, CPU time for the whole process: close, not exact)
--   objects    live objects in the scene (and how many distinct models)
--   vertices / faces / triangles / edges
--              totals over every object (a model spawned 15 times counts
--              15 times). faces = polygons in the .obj files; triangles =
--              after splitting them; edges = unique triangle edges
--   drawn      triangles that reached the renderer this frame
--   culled     back faces skipped this frame
--   clipped    skipped for having a vertex behind the near plane
--   offscreen  objects skipped whole: their bounding sphere is off screen
--   tex px     pixels drawn one at a time for textured triangles
--   lights     lights this frame (scene lights + objects carrying one), and
--              how many reach each object on average after range culling
--   mem        Lua memory in use (garbage included until it's collected)

local RGB = require("usagi3d.RGB")
local Timing = require("usagi3d.timing")

local StatsOverlay = {}

local LINE_H = 10                 -- font is 5x7; 10 px keeps 12+ lines on a 180 px screen
local PAD = 4
local FPS_WINDOW = 0.5            -- seconds averaged per fps reading

local fpsTime, fpsFrames = 0, 0
local fps, frameMs = 0, 0

-- average the frame time over FPS_WINDOW seconds, so the number is readable
-- instead of flickering every frame
function StatsOverlay.update(dt)
    fpsTime = fpsTime + dt
    fpsFrames = fpsFrames + 1
    if fpsTime >= FPS_WINDOW then
        fps = fpsFrames / fpsTime
        frameMs = fpsTime / fpsFrames * 1000
        fpsTime, fpsFrames = 0, 0
    end
end

-- 1234567 -> "1,234,567"
local function commas(n)
    local s = tostring(math.floor(n))
    local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
    return (out:gsub("^,", ""))
end

-- the timing lines: totals with their worst frame, then the parts
local function timingLines(t)
    if not Timing.available then
        return { "timers    unavailable (no os.clock)" }
    end
    local a, m = t.avg, t.max
    local function v(k) return a[k] or 0 end
    local other = frameMs - v("update") - v("draw")
    return {
        string.format("update    %.2f ms  (max %.2f)", v("update"), m.update or 0),
        string.format("  sys %.2f  obj %.2f  coll %.2f  part %.2f",
            v("systems"), v("objects"), v("collide"), v("particles")),
        string.format("draw      %.2f ms  (max %.2f)", v("draw"), m.draw or 0),
        string.format("  prep %.2f  xform %.2f  sort %.2f  rast %.2f  hud %.2f",
            v("prep"), v("transform"), v("sort"), v("raster"), v("hud")),
        string.format("other     %.2f ms  (engine, vsync wait)", math.max(0, other)),
    }
end

function StatsOverlay.draw(scene, renderer)
    local s = scene:stats()
    local frame = scene.frameStats
    local cam = scene.camera

    local lines = {
        string.format("fps       %.0f  (%.1f ms)", fps, frameMs),
    }
    if scene.timing then
        for _, line in ipairs(timingLines(scene.timing)) do
            lines[#lines + 1] = line
        end
    end
    for _, line in ipairs({
        string.format("screen    %d x %d", usagi.GAME_W, usagi.GAME_H),
        string.format("scene     %s", scene.name),
        string.format("objects   %s  (%d model%s)", commas(s.objects), s.models, s.models == 1 and "" or "s"),
        string.format("vertices  %s", commas(s.vertices)),
        string.format("faces     %s", commas(s.faces)),
        string.format("triangles %s  (%s textured)", commas(s.triangles), commas(s.textured)),
        string.format("edges     %s", commas(s.edges)),
        string.format("drawn     %s  (%s points)", commas(renderer.drawnTriangles or 0),
            commas(renderer.drawnPoints or 0)),
        string.format("particles %s", commas(scene.particles and scene.particles:count() or 0)),
        string.format("culled    %s  clipped %s  offscreen %d obj", commas(frame.culled),
            commas(frame.clipped), frame.offscreen or 0),
        string.format("tex px    %s", commas(renderer.texturedPixels or 0)),
        string.format("lights    %d  (%.1f per object)", frame.lights or 0,
            (frame.objects or 0) > 0 and frame.objectLights / frame.objects or 0),
        string.format("camera    yaw %.0f  pitch %.0f  dist %.1f",
            math.deg(cam.yaw), math.deg(cam.pitch), cam.distance),
    }) do
        lines[#lines + 1] = line
    end
    if collectgarbage then
        table.insert(lines, string.format("mem       %s KB", commas(collectgarbage("count"))))
    end

    -- background box sized to the widest line
    local width = 0
    for _, line in ipairs(lines) do
        local w = usagi.measure_text(line)
        if w > width then width = w end
    end
    gfx.rect_fill(0, 0, width + PAD * 2, #lines * LINE_H + PAD * 2, RGB.COLOR_BLACK, 0.7)

    for i, line in ipairs(lines) do
        gfx.text(line, PAD, PAD + (i - 1) * LINE_H, RGB.COLOR_WHITE)
    end
end

return StatsOverlay
