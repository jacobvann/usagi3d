-- usagi3d/init.lua
-- usagi3d: 3D models, lighting, particles and scenes for Usagi, drawn
-- with 2D triangles. `local usagi3d = require("usagi3d")` gives the whole
-- API; single files also work: require("usagi3d.vec3").
--
-- Needs, in the project:
--   palette.png   the 16.7M-color palette (RGB.color's formula depends on it)
--   data/models/  .obj (+ .mtl) files            (config: modelDir)
--   sprites.png   only for textured models       (config: sheet)
--
-- Typical main.lua (see boot.lua for the full start-up pattern):
--
--   local usagi3d = require("usagi3d")
--   usagi3d.configure({ sheet = { w = 256, h = 256 } })   -- only if not default
--   usagi3d.Scene3d.registerAll(require("behaviors"))      -- your game's behaviors
--
--   function _init() ... usagi3d.Boot.start(State) end
--   function _update(dt) if usagi3d.Boot.update(State, dt) then State.scene:update(dt) end end
--   function _draw(dt) usagi3d.Boot.draw(State, State.scene) end
--
-- configure and registerAll go at the top level of main.lua, not in
-- _init: a hot reload re-runs module files (resetting their settings and
-- registry) and the top of main.lua, but not _init.

local usagi3d = {
    VERSION = "0.2.0",

    -- core
    Vec3 = require("usagi3d.vec3"),
    RGB = require("usagi3d.RGB"),
    Camera = require("usagi3d.camera"),
    Object3d = require("usagi3d.object3d"),
    Renderer = require("usagi3d.renderer"),
    ObjParser = require("usagi3d.objparser"),
    Models = require("usagi3d.models"),
    Texture = require("usagi3d.texture"),
    Particles = require("usagi3d.particles"),
    Scene3d = require("usagi3d.scene3d"),
    StatsOverlay = require("usagi3d.statsoverlay"),
    Boot = require("usagi3d.boot"),
    Config = require("usagi3d.config"),
    Timing = require("usagi3d.timing"),

    -- extras
    Sound = require("usagi3d.sound"),
    Starfield = require("usagi3d.starfield"),

    -- generic behaviors (also registered by name for scene JSON below)
    behaviors = {
        move = require("usagi3d.behaviors.move"),
        rotate = require("usagi3d.behaviors.rotate"),
        bounce = require("usagi3d.behaviors.bounce"),
        wrap = require("usagi3d.behaviors.wrap"),
        despawn = require("usagi3d.behaviors.despawn"),
    },
}

-- change settings (config.lua lists them); call at the top of main.lua
function usagi3d.configure(options)
    usagi3d.Config.set(options)
end

-- the built-in behaviors and systems, by the names scene JSON uses
usagi3d.Scene3d.registerAll(usagi3d.behaviors)
usagi3d.Scene3d.register("starfield", usagi3d.Starfield)

return usagi3d
