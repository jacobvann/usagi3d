-- vec3.lua
-- handle 3d vector math

local Vec3 = {}
Vec3.__index = Vec3

-- new vector
function Vec3.new (x, y, z)
    local instance = {
        x = x or 0,
        y = y or 0,
        z = z or 0
    }
    return setmetatable(instance, Vec3)
end

-- vector addition
function Vec3.add(a, b)
    return Vec3.new(a.x + b.x, a.y + b.y, a.z + b.z)
end

-- vector subtraction
function Vec3.sub(a, b)
    return Vec3.new(a.x - b.x, a.y - b.y, a.z - b.z)
end

-- vector mult
function Vec3.mult(a, b)
    return Vec3.new(a.x * b.x, a.y * b.y, a.z * b.z)
end

-- vector negate
function Vec3.negate(v)
    return Vec3.new(v.x * -1, v.y * -1, v.z * -1)
end

-- vector scale
function Vec3.scale(v, s)
    return Vec3.new(v.x * s, v.y * s, v.z * s)
end

-- vector dot product
function Vec3.dot(a, b)
    return a.x*b.x + a.y*b.y + a.z*b.z
end

-- vector cross product
function Vec3.cross(a, b)
    return Vec3.new(
        a.y * b.z - a.z * b.y,
        a.z * b.x - a.x * b.z,
        a.x * b.y - a.y * b.x
    )
end

-- vector length
function Vec3.length(v)
    return math.sqrt(Vec3.dot(v, v))
end

-- vector normalize
function Vec3.normalize(v)
    local len = Vec3.length(v)
    if len == 0 then
        return Vec3.new(0,0,0)
    else
        return Vec3.new(v.x / len, v.y / len, v.z / len)
    end
end


-- vector rotation
function Vec3.rotateX(v, theta)
    local c, s = math.cos(theta), math.sin(theta)
    return Vec3.new (
        v.x,
        v.y * c - v.z * s,
        v.y * s + v.z * c
    )
end

function Vec3.rotateY(v, theta)
    local c, s = math.cos(theta), math.sin(theta)
    return Vec3.new (
        v.x * c + v.z * s,
        v.y,
        -v.x * s + v.z * c
    )
end

function Vec3.rotateZ(v, theta)
    local c, s = math.cos(theta), math.sin(theta)
    return Vec3.new (
        v.x * c - v.y * s,
        v.x * s + v.y * c,
        v.z
    )
end

-- utility functions

-- point t of the way from a to b (t = 0 gives a, t = 1 gives b)
function Vec3.lerp(a, b, t)
    return Vec3.new(
        a.x + (b.x - a.x) * t,
        a.y + (b.y - a.y) * t,
        a.z + (b.z - a.z) * t
    )
end

function Vec3.min(a, b)
    return Vec3.new(
        math.min(a.x, b.x),
        math.min(a.y, b.y),
        math.min(a.z, b.z)
    )
end

function Vec3.max(a, b)
    return Vec3.new(
        math.max(a.x, b.x),
        math.max(a.y, b.y),
        math.max(a.z, b.z)
    )
end

function Vec3.toString(v)
    return string.format("%.2f, %.2f, %.2f", v.x, v.y, v.z)
end

function Vec3.print(v)
    print(Vec3.toString(v))
end

-- operator metamethods: these must come after the functions are defined,
-- since assigning copies the function value as it is at this point
Vec3.__tostring = Vec3.toString
Vec3.__add = Vec3.add
Vec3.__sub = Vec3.sub
Vec3.__unm = Vec3.negate

-- v * 2, 2 * v, or v * w (component-wise)
Vec3.__mul = function(a, b)
    if type(a) == "number" then return Vec3.scale(b, a) end
    if type(b) == "number" then return Vec3.scale(a, b) end
    return Vec3.mult(a, b)
end


return Vec3