-- objparser.lua
-- Turns Wavefront .obj text into a model: read-only mesh data (vertices,
-- triangle faces, materials, uvs) shared by every Object3d spawned from it.
--
-- Supported:
--   v x y z [w]      vertex position (w is ignored)
--   vt u v [w]       texture coordinate (0..1, v points up; w is ignored)
--   f a b c ...      face with 3 or more vertices, split into triangles
--                    entries may be `7`, `7/2`, `7//3` or `7/2/3`:
--                    vertex index, then uv index (the normal is ignored)
--                    negative indices count back from the last one
--   mtllib name.mtl  load materials from data/<name.mtl>
--   usemtl name      faces that follow use this material
-- Everything else (vn, o, g, s, l, p, comments) is skipped.
--
-- From .mtl files `newmtl`, `Kd` (diffuse color) and `map_Kd` (texture)
-- are read. Usagi can only sample sprites.png, so any map_Kd means
-- "this material is textured from the sprite sheet".

local Vec3 = require("usagi3d.vec3")
local RGB = require("usagi3d.RGB")
local Config = require("usagi3d.config")

local ObjParser = {}

-- the rest of a line after its keyword, e.g. "usemtl Red Paint" -> "Red Paint";
-- names may contain spaces, so this doesn't use the whitespace tokens
local function restOfLine(line)
    return line:match("^%s*%S+%s+(.-)%s*$")
end

-- parse .mtl text into { [name] = material }
--   material = { name = "...", diffuse = paletteColor or nil,
--                emissive = paletteColor or nil (Ke), unlit = true or nil
--                (illum 0), texture = true or nil }
-- Kd is 0..1 floats; Blender writes it in linear color, so each channel
-- is raised to 1/gamma to get sRGB (gamma 1 = use the values as-is)
local function parseMtl(text, gamma)
    local materials = {}
    local current = nil

    for rawLine in text:gmatch("[^\r\n]+") do
        local line = (rawLine:gsub("#.*", ""))
        local kind = line:match("^%s*(%S+)")

        if kind == "newmtl" then
            local name = restOfLine(line)
            if name then
                current = { name = name }
                materials[name] = current
            end

        elseif kind == "Kd" and current then
            local r, g, b = line:match("^%s*Kd%s+(%S+)%s+(%S+)%s+(%S+)")
            r, g, b = tonumber(r), tonumber(g), tonumber(b)
            if r and g and b then
                local inv = 1 / gamma
                current.diffuse = RGB.color(
                    (r ^ inv) * 255, (g ^ inv) * 255, (b ^ inv) * 255)
            end

        elseif kind == "Ke" and current then
            -- emissive: added after lighting, so it shows in full shadow.
            -- Blender writes "Ke 0 0 0" for most materials: all zero = none
            local r, g, b = line:match("^%s*Ke%s+(%S+)%s+(%S+)%s+(%S+)")
            r, g, b = tonumber(r), tonumber(g), tonumber(b)
            if r and g and b and (r > 0 or g > 0 or b > 0) then
                local inv = 1 / gamma
                current.emissive = RGB.color(
                    (r ^ inv) * 255, (g ^ inv) * 255, (b ^ inv) * 255)
            end

        elseif kind == "illum" and current then
            -- illum 0 = color only, no lighting
            local mode = tonumber(line:match("^%s*illum%s+(%S+)"))
            if mode == 0 then
                current.unlit = true
            end

        elseif kind == "map_Kd" and current then
            -- the path may be absolute (Blender writes the full path);
            -- only the file name matters, and it should be the sprite
            -- sheet (config.lua sheet.path)
            local path = restOfLine(line) or ""
            local file = path:match("([^/\\]+)$") or path
            local sheet = Config.sheet.path:match("([^/\\]+)$") or Config.sheet.path
            if file ~= sheet then
                print("objparser: WARNING: material " .. current.name .. " uses "
                    .. file .. "; only " .. sheet .. " can be sampled, using it instead")
            end
            current.texture = true
        end
    end

    return materials
end

-- turn an index string like "7" or "-1" into a 1-based index into a list
-- of `count` items, or nil; -1 is the most recently defined item
local function resolveIndex(str, count)
    local idx = tonumber(str)
    if idx == nil or idx == 0 then
        return nil
    end
    if idx < 0 then
        idx = count + 1 + idx
    end
    if idx < 1 or idx > count then
        return nil
    end
    return idx
end

-- face entry "7/2/3" -> vertex index 7, or nil
local function vertexIndex(token, vertexCount)
    return resolveIndex(token:match("^(-?%d+)"), vertexCount)
end

-- face entry "7/2/3" or "7/2" -> uv index 2; nil for "7" or "7//3"
local function uvIndex(token, uvCount)
    return resolveIndex(token:match("^-?%d+/(-?%d+)"), uvCount)
end

-- move the model's center to the origin and scale it so its largest
-- dimension is `size` units; changes the vertices in place
local function fit(model, size)
    local verts = model.vertices
    if #verts == 0 then
        return
    end

    -- bounding box
    local lo, hi = verts[1], verts[1]
    for _, v in ipairs(verts) do
        lo = Vec3.min(lo, v)
        hi = Vec3.max(hi, v)
    end

    local center = Vec3.scale(lo + hi, 0.5)
    local extent = hi - lo
    local largest = math.max(extent.x, extent.y, extent.z)
    local s = largest > 0 and size / largest or 1

    for i, v in ipairs(verts) do
        verts[i] = Vec3.scale(v - center, s)
    end
end

-- parse .obj text into a model:
--   model = {
--     name     = "cloud-color.obj"   (set by ObjParser.load)
--     vertices = { Vec3, ... }
--     faces    = { { a, b, c, material = mat or nil,
--                    uv = { uvA, uvB, uvC } or nil }, ... }
--     stats    = { vertices, faces, triangles, skippedFaces, materials,
--                  texturedTriangles }
--   }
-- Nothing may change a model after loading: Object3d instances share it.
--   options:
--     fit   = size to auto-fit the model to (default 2, the size of
--             data/cube.obj); false keeps the file's original coordinates
--     gamma = .mtl color conversion (default 2.2 for Blender's linear
--             colors; 1 = use Kd as-is)
--     dir   = folder the .obj is in, under data/ ("models/"); mtllib
--             files are read from there (set by ObjParser.load)
-- returns the model and its stats table
function ObjParser.parse(text, options)
    options = options or {}
    local model = { vertices = {}, faces = {} }
    local stats = { vertices = 0, faces = 0, triangles = 0, skippedFaces = 0,
                    materials = 0, texturedTriangles = 0 }
    local gamma = options.gamma or 2.2

    local materials = {}      -- name -> material, filled by mtllib
    local currentMaterial = nil  -- nil = the object's faceColor

    -- texture coordinates, already converted to sprite sheet pixels:
    -- x = u * width, y = (1 - v) * height (OBJ v points up, image y down)
    local uvs = {}

    for rawLine in text:gmatch("[^\r\n]+") do
        -- strip comments (into a new local: Lua 5.5 loop variables are
        -- read-only; the parentheses keep only gsub's first return value)
        local line = (rawLine:gsub("#.*", ""))

        -- split the line into whitespace-separated tokens
        local tokens = {}
        for tok in line:gmatch("%S+") do
            tokens[#tokens + 1] = tok
        end

        local kind = tokens[1]
        if kind == "v" then
            local x, y, z = tonumber(tokens[2]), tonumber(tokens[3]), tonumber(tokens[4])
            if x and y and z then
                table.insert(model.vertices, Vec3.new(x, y, z))
                stats.vertices = stats.vertices + 1
            end

        elseif kind == "vt" then
            local u, v = tonumber(tokens[2]), tonumber(tokens[3])
            if u and v then
                uvs[#uvs + 1] = {
                    x = u * Config.sheet.w,
                    y = (1 - v) * Config.sheet.h,
                }
            end

        elseif kind == "f" then
            stats.faces = stats.faces + 1

            -- only textured materials use uvs; every other face in a
            -- Blender export points at a dummy (0, 0) uv
            local textured = currentMaterial ~= nil and currentMaterial.texture

            local idx = {}
            local uvIdx = {}
            local valid = #tokens >= 4   -- "f" plus at least 3 vertices
            for i = 2, #tokens do
                local vi = vertexIndex(tokens[i], #model.vertices)
                if vi == nil then
                    valid = false
                    break
                end
                idx[#idx + 1] = vi
                if textured then
                    local ti = uvIndex(tokens[i], #uvs)
                    if ti == nil then
                        textured = false   -- a corner without a uv: draw untextured
                    else
                        uvIdx[#uvIdx + 1] = ti
                    end
                end
            end

            if valid then
                -- fan triangulation: (1,2,3) (1,3,4) (1,4,5) ...
                -- keeps the winding order, correct for convex faces;
                -- uvs follow the same corners
                for i = 2, #idx - 1 do
                    local faceUV = nil
                    if textured then
                        faceUV = { uvs[uvIdx[1]], uvs[uvIdx[i]], uvs[uvIdx[i + 1]] }
                        stats.texturedTriangles = stats.texturedTriangles + 1
                    end
                    table.insert(model.faces, { idx[1], idx[i], idx[i + 1],
                                                material = currentMaterial, uv = faceUV })
                    stats.triangles = stats.triangles + 1
                end
            else
                stats.skippedFaces = stats.skippedFaces + 1
            end

        elseif kind == "mtllib" then
            -- paths are relative to the .obj (options.dir under data/)
            -- usagi.read_text throws (not returns nil) on a missing file;
            -- a missing .mtl only costs the colors, so catch it
            local name = restOfLine(line)
            local ok, mtlText = false, nil
            if name then
                name = (options.dir or "") .. name
                ok, mtlText = pcall(usagi.read_text, name)
            end
            if ok and mtlText then
                for k, m in pairs(parseMtl(mtlText, gamma)) do
                    materials[k] = m
                    stats.materials = stats.materials + 1
                end
            else
                print("objparser: WARNING: could not read data/" .. tostring(name))
            end

        elseif kind == "usemtl" then
            local name = restOfLine(line)
            currentMaterial = name and materials[name]
            if name and currentMaterial == nil then
                print("objparser: WARNING: unknown material " .. name)
            end
        end
    end

    if options.fit ~= false then
        fit(model, options.fit or 2)
    end

    -- unique edges between the triangles: each triangle has 3, but
    -- neighbors share theirs, so count each vertex pair once (includes the
    -- diagonals added when quads/n-gons were split into triangles)
    local seen = {}
    local edges = 0
    local stride = #model.vertices + 1
    for _, f in ipairs(model.faces) do
        for k = 1, 3 do
            local a, b = f[k], f[k % 3 + 1]
            if a > b then a, b = b, a end
            local key = a * stride + b
            if not seen[key] then
                seen[key] = true
                edges = edges + 1
            end
        end
    end
    stats.edges = edges

    model.stats = stats
    return model, stats
end

-- load data/<path> and parse it; usagi.read_text throws if the file is
-- missing, so callers that want to survive that should use pcall
function ObjParser.load(path, options)
    local text = usagi.read_text(path)
    local parseOptions = {}
    for k, v in pairs(options or {}) do
        parseOptions[k] = v
    end
    if parseOptions.dir == nil then
        parseOptions.dir = path:match("^(.*[/\\])") or ""
    end
    local model, stats = ObjParser.parse(text, parseOptions)
    model.name = path
    return model, stats
end

return ObjParser
