-- usagi3d/config.lua
-- Settings for usagi3d, with defaults that fit a standard project.
-- Change them with usagi3d.configure({ ... }) at the top of main.lua
-- (outside _init, so the values come back after a hot reload, which
-- re-runs module files and resets them).
--
--   modelDir      folder under data/ that model names are looked up in
--                 ("ship" -> data/models/ship.obj)
--   sheet         the sprite sheet textured triangles sample from:
--                   path   file name, relative to the project (for the
--                          .mtl map_Kd check and the dev change hash)
--                   w, h   its size in pixels; usagi can't read it, so
--                          keep it in sync with the png
--   textureCache  file under data/ the sampled sheet pixels are saved
--                 to, so release builds never read the sheet (texture.lua)

local Config = {
    modelDir = "models/",
    sheet = { path = "sprites.png", w = 512, h = 512 },
    textureCache = "texcache.json",
}

-- merge options into the settings (nested tables like sheet are merged
-- key by key, so { sheet = { w = 256 } } keeps the path)
function Config.set(options)
    for k, v in pairs(options or {}) do
        if type(v) == "table" and type(Config[k]) == "table" then
            for k2, v2 in pairs(v) do
                Config[k][k2] = v2
            end
        elseif type(Config[k]) ~= "function" then
            Config[k] = v
        end
    end
end

return Config
