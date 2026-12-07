-- usagi3d/texture.lua
-- Reads pixels from the sprite sheet (config.lua sheet, default
-- sprites.png, 512x512) by sheet position, for textured triangles.
--
-- gfx.get_spr_px reads by sprite cell (index + offset inside the cell), so
-- sample() converts a sheet pixel (x, y) into a cell index and offset.
-- Each pixel is read once and cached as a palette color (or false for a
-- transparent pixel); only the parts of the sheet that get drawn are read.
--
-- get_spr_px is slow with a large palette.png (~2 ms per call), so the
-- cache is also saved to data/<config textureCache> (default texcache.json):
--   - every build loads it at startup (usagi.read_json works everywhere)
--   - dev only (usagi.IS_DEV): the file stores a hash of sprites.png; if
--     the sheet changed, the cache is thrown away and rebuilt. New pixels
--     (e.g. after a uv change) are read live and the file is rewritten.
--     Writing uses plain Lua io, which only works under `usagi dev`.
--   - release: trusts the file; pixels missing from it still work, they
--     just cost a live read the first time
--
-- File format (JSON keys must all be strings, so pixel keys are strings):
--   { version = 1,
--     sheet = { w = 512, h = 512, hash = "89abcdef" },
--     pixels = { ["<y * w + x>"] = r * 65536 + g * 256 + b, or -1 if transparent } }
-- Colors are stored as r, g, b (not palette indices), so the file stays
-- valid if the palette or RGB.color changes.

local RGB = require("usagi3d.RGB")
local Config = require("usagi3d.config")

local Texture = {}

-- the sheet size in pixels comes from config.lua (sheet.w / sheet.h):
-- usagi has no call to read it, so keep it in sync with the png (it's
-- what Blender's 0..1 uvs are scaled by)

local CACHE_VERSION = 1
-- the cache file: Config.textureCache for usagi.read_json (data/ is
-- implied), "data/" .. it for io (relative to the project)

-- the saved cache is loaded on first use (not when this file loads), so
-- usagi3d.configure can change the file names first; a hot reload resets
-- this and the next use loads the file again
local loaded = false
local function ensureLoaded()
    if loaded then
        return
    end
    loaded = true
    local n = Texture.loadCache()
    if n > 0 and usagi.IS_DEV then
        print(string.format("texcache: loaded %d pixels from data/%s", n, Config.textureCache))
    end
end

-- sheet pixel key (y * sheet width + x) -> palette color, or false if transparent
local cache = {}
-- same keys -> packed r * 65536 + g * 256 + b, or -1; this is what gets saved
local packed = {}

-- hash of sprites.png the cache was built from (nil = unknown)
local cacheHash = nil
-- true when the cache has pixels the file doesn't (or the file is stale)
local dirty = false

-- os.clock is standard Lua (CPU seconds); nil if usagi doesn't provide it
local clock = os and os.clock

-- counters for measuring cost; reset with Texture.resetStats()
--   samples  calls to sample()
--   misses   samples that weren't cached (= gfx.get_spr_px calls)
--   readTime seconds spent inside gfx.get_spr_px (0 without os.clock)
Texture.stats = { samples = 0, misses = 0, readTime = 0 }

function Texture.resetStats()
    Texture.stats = { samples = 0, misses = 0, readTime = 0 }
end

-- palette color of the sheet pixel at whole-pixel (x, y), or false when
-- that pixel is transparent; coordinates are clamped to the sheet
function Texture.sample(x, y)
    ensureLoaded()
    local w, h = Config.sheet.w, Config.sheet.h
    if x < 0 then x = 0 elseif x >= w then x = w - 1 end
    if y < 0 then y = 0 elseif y >= h then y = h - 1 end

    local stats = Texture.stats
    stats.samples = stats.samples + 1

    local key = y * w + x
    local color = cache[key]
    if color == nil then
        stats.misses = stats.misses + 1

        local size = usagi.SPRITE_SIZE
        local cellsPerRow = w // size
        local index = (y // size) * cellsPerRow + (x // size) + 1

        local t0 = clock and clock()
        local r, g, b = gfx.get_spr_px(index, x % size, y % size)
        if clock then
            stats.readTime = stats.readTime + (clock() - t0)
        end

        if r ~= nil then
            color = RGB.color(r, g, b)
            packed[key] = r * 65536 + g * 256 + b
        else
            color = false
            packed[key] = -1
        end
        cache[key] = color
        dirty = true
    end
    return color
end

-- read every sheet pixel inside the uv bounding box of each textured face,
-- so the first frames that show them don't stall filling the cache
function Texture.prewarm(model)
    for _, f in ipairs(model.faces) do
        if f.uv then
            local a, b, c = f.uv[1], f.uv[2], f.uv[3]
            local x0 = math.floor(math.min(a.x, b.x, c.x))
            local x1 = math.floor(math.max(a.x, b.x, c.x))
            local y0 = math.floor(math.min(a.y, b.y, c.y))
            local y1 = math.floor(math.max(a.y, b.y, c.y))
            for y = y0, y1 do
                for x = x0, x1 do
                    Texture.sample(x, y)
                end
            end
        end
    end
end

-- forget every cached pixel (they'll be read again from the sheet, and the
-- file rewritten in dev); use after editing sprites.png
function Texture.clearCache()
    loaded = true   -- don't load the file over the cleared cache
    cache = {}
    packed = {}
    dirty = true
end

-- number of cached pixels (for logging)
function Texture.cacheSize()
    local n = 0
    for _ in pairs(packed) do n = n + 1 end
    return n
end

---------------------------------------------------------------------------
-- cache file
---------------------------------------------------------------------------

-- FNV-1a 32-bit hash of a string, as 8 hex digits; cheap, and any change
-- to the bytes changes it (not for security, just change detection)
local function hash(bytes)
    local h = 2166136261
    for i = 1, #bytes do
        h = ((h ~ bytes:byte(i)) * 16777619) & 0xffffffff
    end
    return string.format("%08x", h)
end

-- hash of sprites.png on disk, or nil if it can't be read (dev only: io)
local function sheetHash()
    if not (usagi.IS_DEV and io and io.open) then
        return nil
    end
    local f = io.open(Config.sheet.path, "rb")
    if f == nil then
        return nil
    end
    local bytes = f:read("a")
    f:close()
    return bytes and hash(bytes)
end

-- fill the cache from the saved file, if it exists and matches this
-- sheet size and format; returns the number of pixels loaded
function Texture.loadCache()
    loaded = true
    local file = Config.textureCache
    local ok, data = pcall(usagi.read_json, file)
    if not ok or type(data) ~= "table" then
        return 0   -- no file yet (or unreadable): everything is read live
    end
    if data.version ~= CACHE_VERSION or type(data.sheet) ~= "table"
        or data.sheet.w ~= Config.sheet.w or data.sheet.h ~= Config.sheet.h then
        print("texcache: " .. file .. " is for a different format or sheet size, ignoring it")
        dirty = true
        return 0
    end

    cache, packed = {}, {}
    local n = 0
    for k, value in pairs(data.pixels or {}) do
        local key = tonumber(k)
        if key and type(value) == "number" then
            if value < 0 then
                cache[key] = false
                packed[key] = -1
            else
                local r = value // 65536
                local g = (value // 256) % 256
                local b = value % 256
                cache[key] = RGB.color(r, g, b)
                packed[key] = value
            end
            n = n + 1
        end
    end
    cacheHash = data.sheet.hash
    dirty = false
    return n
end

-- dev only: if sprites.png changed since the cache was built, throw the
-- cache away so the prewarm reads the new pixels; returns true if it did
function Texture.checkSheet()
    ensureLoaded()
    local current = sheetHash()
    if current == nil then
        return false   -- not in dev, or can't read the png: trust the cache
    end
    if cacheHash ~= current then
        local hadPixels = next(packed) ~= nil
        if hadPixels then
            print("texcache: " .. Config.sheet.path .. " changed, rebuilding")
            Texture.clearCache()
        end
        cacheHash = current
        dirty = true
        return hadPixels
    end
    return false
end

-- dev only: write the cache to data/texcache.json if it has changed;
-- returns true if a file was written.
-- Note: writing under data/ makes `usagi dev` hot reload the scripts once;
-- the reload loads the file it just wrote, so nothing is lost.
function Texture.saveCache()
    if not dirty or not (usagi.IS_DEV and io and io.open) then
        return false
    end

    local pixels = {}
    for key, value in pairs(packed) do
        pixels[tostring(key)] = value
    end
    local data = {
        version = CACHE_VERSION,
        sheet = { w = Config.sheet.w, h = Config.sheet.h, hash = cacheHash or sheetHash() },
        pixels = pixels,
    }

    local path = "data/" .. Config.textureCache
    local f, err = io.open(path, "w")
    if f == nil then
        print("texcache: WARNING: could not write " .. path .. ": " .. tostring(err))
        return false
    end
    f:write(usagi.to_json(data))
    f:close()
    dirty = false
    return true
end

return Texture
