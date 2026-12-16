# usagi3d

3D for [Usagi](https://usagiengine.com): OBJ models with materials and
textures, flat-shaded lighting (directional, point, rim, hemisphere
ambient, emissive), particles, sphere collisions, and JSON scenes with
behaviors. Everything is drawn with Usagi's 2D triangles.

Version 0.2.0. Built on Usagi 1.3.3 (Lua 5.5).

## Setup

1. Put this folder in your project as `usagi3d/`. The folder name
   matters, because files require each other as `usagi3d.<name>`.
2. Use the 16.7M-color `palette.png` in the project root. `RGB.color`
   converts r, g, b to a palette index with a formula that only works
   with that palette.
3. Put models in `data/models/` (`.obj` + `.mtl`). Put scenes anywhere
   under `data/`.
4. Textured models only: the sprite sheet is `sprites.png`, 512×512
   (change with `configure`, below).

## main.lua

```lua
local usagi3d = require("usagi3d")

-- top level, not in _init: a hot reload re-runs this but not _init
usagi3d.configure({ sheet = { w = 512, h = 512 } })      -- only if not default
usagi3d.Scene3d.registerAll(require("behaviors"))        -- your behaviors, by name

function _init()
  State = {}
  State.renderer = usagi3d.Renderer.new()
  State.scene = usagi3d.Scene3d.load("scenes/level.json", { renderer = State.renderer })
  usagi3d.Boot.start(State)
end

function _update(dt)
  if usagi3d.Boot.update(State, dt) then   -- false while loading
    State.scene:update(dt)
  end
end

function _draw(dt)
  usagi3d.Boot.draw(State, State.scene, State.renderer)
end
```

`Boot` handles the loading screen and the texture prewarm. It also adds
two keys: `~` toggles the stats overlay, and F9 (dev only) rebuilds the
texture cache.

## Settings (`usagi3d.configure`)

| Key | Default | What |
|---|---|---|
| `modelDir` | `"models/"` | folder under `data/` that model names are looked up in |
| `sheet` | `{ path = "sprites.png", w = 512, h = 512 }` | sprite sheet for textured faces; keep `w`/`h` in sync with the png |
| `textureCache` | `"texcache.json"` | file under `data/` that saves sampled sheet pixels, so release builds never read the sheet |

## What's in it

| File | What it does |
|---|---|
| `init.lua` | the API table (`usagi3d.Vec3`, `.Scene3d`, ...) and `configure` |
| `vec3.lua` | 3D vector math |
| `RGB.lua` | colors: r, g, b to palette and back, mix/add/multiply |
| `camera.lua` | orbit camera, projection; optional built-in controls |
| `object3d.lua` | an instance of a model: transform, color, lighting, behaviors |
| `objparser.lua` | `.obj` / `.mtl` loading (Kd, Ke, illum 0, map_Kd), auto-fit |
| `models.lua` | model cache by name |
| `texture.lua` | sprite sheet sampling + saved pixel cache |
| `renderer.lua` | painter's-order drawing of triangles, textured triangles, points |
| `particles.lua` | world-space particles, depth-sorted with the triangles |
| `scene3d.lua` | scene: objects, lights, camera, systems, collisions, events, JSON loading, behavior registry |
| `boot.lua` | start-up / per-frame helper for main.lua |
| `statsoverlay.lua` | debug overlay (fps, update/draw times by phase, triangles, lights, memory) |
| `timing.lua` | frame timers behind the overlay's update/draw times |
| `config.lua` | settings |
| `sound.lua` | sfx panned by on-screen position |
| `starfield.lua` | system: background stars |
| `behaviors/` | `move`, `rotate`, `bounce`, `wrap`, `despawn` |

Registered by name for scene JSON: `move`, `rotate`, `bounce`, `wrap`,
`despawn`, `starfield`.

## Changes

- **0.2.0**:
  - Faster transform: `Object3d:getTriangles` is about 3× faster. It does
    the math inline with no tables per vertex, keeps face normals with the
    model, pools triangle entries, and skips objects that are entirely off
    screen.
  - Triangle entries now carry their screen corners as
    `ax, ay, bx, by, cx, cy` (they used to be point tables `a`, `b`, `c`)
    and are reused every frame. This only matters to code that builds or
    reads draw-list entries itself.
  - Stats overlay: update/draw times split by phase (`timing.lua`), and
    the number of objects skipped as off screen.
- **0.1.0**: first version, split out of Vertex Drift.

## Behaviors and systems

A behavior is a table with `.new(params)`. Its instances can have any of
these hooks: `start(obj, scene)`, `update(obj, dt, scene)`,
`collide(obj, other, scene)` and `removed(obj, scene)`.

A system has `.new(params)` and any of: `start(scene)`,
`update(dt, scene)`, `drawBackground(scene)`, `draw(scene)`, plus a
method for each event name sent with `scene:notify(event, ...)`.

Register them with `usagi3d.Scene3d.register(name, B)` or
`registerAll({ name = B })`. Scene JSON can then name them:

```json
"objects": [ { "model": "rock", "behaviors": ["rotate", { "name": "move", "params": { "velocity": [1, 0, 0] } }] } ],
"systems": [ { "name": "starfield", "params": { "count": 160 } } ]
```
