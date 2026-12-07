-- usagi3d/models.lua
-- Loads models by name from data/<modelDir> (config.lua, default
-- "models/") and caches them: every object spawned from a model shares
-- the one loaded copy.
--   Models.get(name)        -> model, or nil if it didn't load
--   Models.preload(names)   / Models.all() / Models.clear()
local Models = {}
local cache = {}

local ObjParser = require("usagi3d.objparser")
local Config = require("usagi3d.config")

-- name may be given with or without ".obj" ("cloud-color" or
-- "cloud-color.obj"); both mean the same cache entry
function Models.get(name)
    name = name:gsub("%.obj$", "")
    local model = cache[name]

    if model == nil then -- no cache hits
        local filename = string.format("%s%s.obj", Config.modelDir, name)
        print ("loading model from file: " .. filename)
        local ok, result = pcall(ObjParser.load, filename)
        if not ok then
            print("models: WARNING: " .. filename ..": " .. tostring(result))
            model = false
        elseif result.stats.triangles == 0 then
            -- loaded, but nothing to draw (empty or badly exported file)
            print("models: WARNING: " .. filename .. ": no faces found")
            model = false
        else
            model = result
            local s = model.stats
            print(string.format("loaded %s: %d vertices, %d faces -> %d triangles (%d textured), %d skipped, %d materials",
                filename, s.vertices, s.faces, s.triangles, s.texturedTriangles,
                s.skippedFaces, s.materials))
        end
        cache[name] = model
    else
        print ("cache hit for ".. name)
    end

    return model or nil
end

function Models.preload(names)
    for _, name in ipairs(names) do
        Models.get(name)
    end
end

function Models.all()
    local list = {}
    for name, model in pairs(cache) do
        if model then -- skip failed loads
            list[#list + 1] = model
        end
    end
    return list
end

function Models.clear()
    cache = {}
end

return Models