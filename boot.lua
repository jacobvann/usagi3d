-- usagi3d/boot.lua
-- The start-up and per-frame chores every usagi3d project needs, so a
-- game's main.lua only has to handle its own scenes:
--   - a "loading..." frame, then the texture prewarm (the sprite sheet
--     can't be read in _init, so this runs in the first frames of _draw)
--   - entering the scene once loading is done (starts its music)
--   - ~ (backtick) toggles the stats overlay
--   - dev: F9 rebuilds the texture cache from the sprite sheet
--
-- All state lives in a table you pass in (keep it in a capitalized
-- global, e.g. State, so it survives hot reloads):
--
--   function _init()
--     State = {}
--     State.renderer = usagi3d.Renderer.new()
--     State.scene = usagi3d.Scene3d.load("scenes/level.json", { renderer = State.renderer })
--     usagi3d.Boot.start(State)
--   end
--   function _update(dt)
--     if usagi3d.Boot.update(State, dt) then   -- false while loading
--       State.scene:update(dt)
--     end
--   end
--   function _draw(dt)
--     usagi3d.Boot.draw(State, State.scene)    -- loading screen or the scene
--   end
--
-- Fields Boot keeps on the state table: prewarmStage (1 = show loading,
-- 2 = prewarm, nil = done), rebuildTextures, sceneEntered, showStats.

local RGB = require("usagi3d.RGB")
local Texture = require("usagi3d.texture")
local Models = require("usagi3d.models")
local Config = require("usagi3d.config")
local StatsOverlay = require("usagi3d.statsoverlay")

local Boot = {}

-- call once in _init, after loading the first scene (its models are what
-- gets prewarmed)
function Boot.start(state)
    state.prewarmStage = 1
    state.sceneEntered = false
end

-- per frame, at the top of _update; returns true when the scene should
-- update (false while the loading screen is up)
function Boot.update(state, dt)
    StatsOverlay.update(dt)
    if input.key_pressed(input.KEY_BACKTICK) then
        state.showStats = not state.showStats
    end

    -- dev only: F9 throws away the texture cache and rebuilds it from the
    -- sheet (behind the loading screen), then rewrites the cache file
    if usagi.IS_DEV and input.key_pressed(input.KEY_F9) then
        state.rebuildTextures = true
        state.prewarmStage = 1
    end

    return state.prewarmStage == nil
end

-- read the sheet pixels every loaded model's uvs cover, so textured
-- triangles never stall on the slow sheet read mid-game
local function prewarmTextures(state)
    -- in dev, throw the cache away if the sheet changed (or F9 asked)
    if state.rebuildTextures then
        print("texcache: rebuild requested")
        Texture.clearCache()
        state.rebuildTextures = false
    end
    if usagi.IS_DEV then
        Texture.checkSheet()
    end

    -- per model, not per object: 50 copies of a model cost the same as one
    Texture.resetStats()
    local clock = os and os.clock
    local t0 = clock and clock()

    for _, model in ipairs(Models.all()) do
        Texture.prewarm(model)
    end

    local s = Texture.stats
    local line = string.format("prewarm: %d samples, %d read from %s",
        s.samples, s.misses, Config.sheet.path)
    if clock then
        line = line .. string.format(" (%.3f s)", clock() - t0)
    end
    print(line)

    if s.misses > 0 and not usagi.IS_DEV then
        -- release with a stale or missing cache file: still works, just slower
        print("texcache: " .. s.misses .. " pixels missing from "
            .. Config.textureCache .. "; regenerate in dev")
    end

    -- dev: save the file if anything new was read
    if usagi.IS_DEV and Texture.saveCache() then
        print(string.format("texcache: wrote %d pixels to data/%s",
            Texture.cacheSize(), Config.textureCache))
    end
end

-- per frame, in _draw: the loading screen and prewarm while starting,
-- then the scene (plus the stats overlay when it's on). Returns true
-- once the scene is being drawn, so a game can draw extra on top.
function Boot.draw(state, scene, renderer)
    if state.prewarmStage == 1 then
        gfx.clear(RGB.COLOR_BLACK)
        gfx.text("loading...", 10, 10, RGB.COLOR_WHITE)
        state.prewarmStage = 2
        return false
    elseif state.prewarmStage == 2 then
        prewarmTextures(state)
        state.prewarmStage = nil
        -- loading done: the scene starts (music etc.); not again on F9 rebuilds
        if not state.sceneEntered and scene then
            scene:enter()
            state.sceneEntered = true
        end
        return false
    end

    if scene then
        scene:draw()
        if state.showStats then
            StatsOverlay.draw(scene, renderer or scene.renderer)
        end
    end
    return true
end

return Boot
