-- sound.lua
-- Sound effect helpers on top of usagi's sfx.play_ex.
--
--   Sound.play(name, opts)
--   Sound.at(scene, name, position, opts)   panned by screen position
--     opts.pitch      base pitch (default 1)
--     opts.variation  random +/- fraction of pitch, so repeats don't
--                     sound identical (default 0)
--     opts.volume     0..1 (default 1)
-- Names are file stems in sfx/ ("shoot" = sfx/shoot.wav).

local Sound = {}

local PAN_AMOUNT = 0.6   -- how far left/right the screen edges pan (max 1)

function Sound.play(name, opts, pan)
    opts = opts or {}
    local pitch = opts.pitch or 1
    local v = opts.variation or 0
    if v > 0 then
        pitch = pitch * (1 + (math.random() * 2 - 1) * v)
    end
    sfx.play_ex(name, opts.volume or 1, pitch, pan or 0)
end

-- play panned toward where position is on screen (left edge = left)
function Sound.at(scene, name, position, opts)
    local pan = 0
    local sx = scene.camera:project(position)
    if sx then
        pan = (sx / usagi.GAME_W * 2 - 1) * PAN_AMOUNT
        pan = math.max(-1, math.min(1, pan))
    end
    Sound.play(name, opts, pan)
end

return Sound
