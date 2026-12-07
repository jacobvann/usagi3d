-- statsoverlay.lua
-- Debug stats drawn over the scene (toggled with ~ in main.lua).
--
--   StatsOverlay.update(dt)                 every frame (keeps the fps average)
--   StatsOverlay.draw(scene, renderer)      after the scene is drawn
--
-- What the numbers mean:
--   objects    live objects in the scene (and how many distinct models)
--   vertices / faces / triangles / edges
--              totals over every object (a model spawned 15 times counts
--              15 times). faces = polygons in the .obj files; triangles =
--              after splitting them; edges = unique triangle edges
--   drawn      triangles that reached the renderer this frame
--   culled     back faces skipped this frame
--   clipped    skipped for having a vertex behind the near plane
--   tex px     pixels drawn one at a time for textured triangles
--   lights     lights this frame (scene lights + objects carrying one), and
--              how many reach each object on average after range culling
--   mem        Lua memory in use (garbage included until it's collected)

local RGB = require("usagi3d.RGB")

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

function StatsOverlay.draw(scene, renderer)
    local s = scene:stats()
    local frame = scene.frameStats
    local cam = scene.camera

    local lines = {
        string.format("fps       %.0f  (%.1f ms)", fps, frameMs),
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
        string.format("culled    %s  clipped %s", commas(frame.culled), commas(frame.clipped)),
        string.format("tex px    %s", commas(renderer.texturedPixels or 0)),
        string.format("lights    %d  (%.1f per object)", frame.lights or 0,
            (frame.objects or 0) > 0 and frame.objectLights / frame.objects or 0),
        string.format("camera    yaw %.0f  pitch %.0f  dist %.1f",
            math.deg(cam.yaw), math.deg(cam.pitch), cam.distance),
    }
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
