-- Ambient mode: the colors drift between a day and a night theme as the day goes by. This file works
-- out where in the day it is and what the colors are then; it draws nothing and starts nothing.
--
-- Going from light to dark, text and background have to swap places, and somewhere on the way no color is
-- readable if both drift. So the background drifts all the way, every text color keeps the contrast the two
-- themes give it (up to 4.5:1), and text changes sides once, when white and black read equally well.
local Attributes = require("kiwi.terminal.attributes")
local Color = require("kiwi.terminal.color")

local Ambient = { readable = 4.5, resting = 300, longest_macos = 5 }

local function clock(text)
  local hour, minute = text:match("^(%d%d?):(%d%d)$")
  hour, minute = tonumber(hour), tonumber(minute)
  return hour and hour < 24 and minute < 60 and hour * 60 + minute or nil
end

-- One `ambient-…` line of the settings file, into the configuration.
function Ambient.parse_setting(config, key, raw, line, is_theme)
  local function fail(what) error("configuration line " .. line .. " " .. key .. " " .. what) end
  local value = raw:match('^"([^"\\]*)"$') or raw
  local name = key:gsub("-", "_")
  if key == "ambient-mode" then
    if value ~= "true" and value ~= "false" then fail("must be true or false") end
    config[name] = value == "true"
  elseif key == "ambient-schedule" then
    if value ~= "sun" and value ~= "times" and value ~= "macos" then fail("must be sun, times or macos") end
    config[name] = value
  elseif key == "ambient-day-theme" or key == "ambient-night-theme" or key == "ambient-dawn-theme" or key == "ambient-dusk-theme" then
    local optional = key:find("dawn") or key:find("dusk")
    if value ~= (optional and "none" or "auto") and not is_theme(value) then fail("needs a built-in theme or " .. (optional and "none" or "auto")) end
    config[name] = value
  elseif key == "ambient-day-at" or key == "ambient-night-at" then
    if not clock(value) then fail("needs a time such as 07:00") end
    config[name] = value
  elseif key == "ambient-place" then -- auto is no error on a Mac that is set to UTC, which has no place
    if value ~= "auto" and not Ambient.place(value) then fail("needs auto, a latitude and longitude such as 52.5, 13.4, or a time zone city such as Berlin") end
    config[name] = value
  elseif key == "ambient-transition" then
    local minutes = value:match("^%d+$") and tonumber(value)
    if not minutes or minutes > 240 then fail("must be 0 to 240 minutes") end
    config[name] = minutes
  else error("configuration line " .. line .. " unknown key: " .. key) end
end

-- Where on Earth, roughly. macOS keeps the coordinates of each time zone's main city in a file, so this
-- needs no permission and no network. `text` is "auto", a latitude and longitude, or the name of a city there.
local zones
local function read_zones(path)
  local found, file = {}, io.open(path or "/usr/share/zoneinfo/zone.tab", "rb")
  for line in (file and file:read(256 * 1024) or ""):gmatch("[^\n]+") do
    local latitude, longitude, name = line:match("^%u%u\t([+-]%d+)([+-]%d+)\t([%w_/+-]+)")
    if name then
      local function degrees(digits, whole) -- ±DDMM[SS] or ±DDDMM[SS]
        local sign = digits:sub(1, 1) == "-" and -1 or 1
        return sign * (tonumber(digits:sub(2, whole + 1)) + tonumber(digits:sub(whole + 2, whole + 3)) / 60 + (tonumber(digits:sub(whole + 4)) or 0) / 3600)
      end
      found[name] = { degrees(latitude, 2), degrees(longitude, 3), name }
      found[name:match("[^/]*$"):gsub("_", " "):lower()] = found[name]
    end
  end
  if file then file:close() end
  return found
end

local here
local function own_zone()
  if here then return here end
  local name = os.getenv("TZ")
  if not name or not name:find("/") then
    local ffi = require("ffi")
    pcall(ffi.cdef, "char *realpath(const char *path, char *resolved);")
    local buffer = ffi.new("char[1024]")
    name = ffi.C.realpath("/etc/localtime", buffer) ~= nil and ffi.string(buffer) or ""
  end
  here = name:match("zoneinfo[^/]*/(.*)$") or name
  return here
end

function Ambient.place(text, zone)
  if text == "auto" then text = nil end
  if text then
    local latitude, longitude = text:match("^%s*([+-]?[%d.]+)%s*[,%s]%s*([+-]?[%d.]+)%s*$")
    latitude, longitude = tonumber(latitude), tonumber(longitude)
    if latitude and longitude then
      if math.abs(latitude) > 90 or math.abs(longitude) > 180 then return nil end
      return latitude, longitude, text
    end
  end
  zones = zones or read_zones()
  local found = zones[text or zone or own_zone()] or text and zones[text:lower()]
  if found then return found[1], found[2], found[3] end
end

-- Sunrise and sunset around local noon of the day `noon` is in, in seconds since 1970. When the sun stays up
-- or down all day: nil, and whether it is up. After NOAA's sunrise equation, good to about two minutes.
function Ambient.sun(latitude, longitude, noon)
  local rad = math.rad
  local day = math.floor(noon / 86400 + longitude / 360) - 10957 -- whole days since 2000-01-01 at that longitude
  local mean = day - longitude / 360
  local anomaly = (357.5291 + 0.98560028 * mean) % 360
  local center = 1.9148 * math.sin(rad(anomaly)) + 0.02 * math.sin(rad(2 * anomaly)) + 0.0003 * math.sin(rad(3 * anomaly))
  local ecliptic = (anomaly + center + 180 + 102.9372) % 360
  local transit = mean + 0.0053 * math.sin(rad(anomaly)) - 0.0069 * math.sin(rad(2 * ecliptic))
  local sine = math.sin(rad(ecliptic)) * math.sin(rad(23.4397))
  local cosine = math.sqrt(1 - sine * sine)
  local angle = (math.sin(rad(-0.833)) - math.sin(rad(latitude)) * sine) / (math.cos(rad(latitude)) * cosine)
  if angle <= -1 then return nil, true elseif angle >= 1 then return nil, false end
  local half = math.deg(math.acos(angle)) / 360
  local function seconds(days) return (days + 10957.5) * 86400 end
  return seconds(transit - half), seconds(transit + half)
end

local function at(now, days, minutes)
  local date = os.date("*t", now)
  return os.time({ year = date.year, month = date.month, day = date.day + days, hour = math.floor(minutes / 60), min = minutes % 60, sec = 0 })
end

local function smooth(t) return t * t * (3 - 2 * t) end
-- Through the grays between a light and a dark theme quickly, and slowly at both ends.
local function steep(t)
  local function curve(x) return 1 / (1 + math.exp(-12 * (x - 0.5))) end
  return (curve(t) - curve(0)) / (curve(1) - curve(0))
end
Ambient.smooth, Ambient.steep = smooth, steep

-- When macOS itself turned light or dark, shared by all windows, so a new one joins the same drift.
local macos = {}
function Ambient.reset() macos = {} end

local function themes(config)
  local function of(name, fallback) local own = config["ambient_" .. name .. "_theme"]; return own ~= "auto" and own or fallback end
  return of("day", config.theme_light), of("night", config.theme_dark), config.ambient_dawn_theme, config.ambient_dusk_theme
end

-- The two themes to mix at `now` (seconds since 1970), how far along, and the seconds until that may change.
function Ambient.phase(config, now, appearance)
  local day, night, dawn, dusk = themes(config)
  local span = config.ambient_transition * 60
  local function within(from, over, to, start, length)
    local t = (now - start) / length
    if over == "none" then return from, to, t end
    if t < 0.5 then return from, over, t * 2 end
    return over, to, t * 2 - 1
  end
  local function step(length) return math.max(1, math.min(30, length / 1200)) end
  if config.ambient_schedule == "macos" then
    local wanted = appearance == "light" and "light" or "dark"
    if macos.appearance ~= wanted then
      macos.since, macos.appearance = macos.appearance and now or -math.huge, wanted
    end
    span = math.min(span, Ambient.longest_macos * 60)
    local from, over, to = night, dawn, day
    if wanted == "dark" then from, over, to = day, dusk, night end
    if span > 0 and now >= macos.since and now < macos.since + span then
      local first, second, t = within(from, over, to, macos.since, span)
      return first, second, t, step(span)
    end
    return to, to, 0, Ambient.resting
  end
  local latitude, longitude
  if config.ambient_schedule == "sun" then latitude, longitude = Ambient.place(config.ambient_place) end
  local turns, up = {}, nil
  for offset = -1, 1 do
    local rise, set
    if latitude then
      rise, set = Ambient.sun(latitude, longitude, at(now, offset, 720))
      if rise == nil and offset == 0 then up = set end
      if rise == nil then set = nil end
    else
      rise, set = at(now, offset, clock(config.ambient_day_at)), at(now, offset, clock(config.ambient_night_at))
    end
    if rise then turns[#turns + 1] = { time = rise, light = true }; turns[#turns + 1] = { time = set, light = false } end
  end
  table.sort(turns, function(left, right) return left.time < right.time end)
  for index = 2, #turns do span = math.min(span, math.max(0, turns[index].time - turns[index - 1].time)) end
  local light, due = up, Ambient.resting
  for index, turn in ipairs(turns) do
    local start = turn.time - span / 2
    if now >= start and now < start + span then
      local first, second, t
      if turn.light then first, second, t = within(night, dawn, day, start, span) else first, second, t = within(day, dusk, night, start, span) end
      return first, second, t, step(span)
    end
    if now >= start + span then light = turn.light
    else
      if light == nil then light = not turn.light end
      due = math.min(due, math.max(1, start - now)); break
    end
  end
  local resting = light and day or night
  return resting, resting, 0, due
end

local linear = {}
for value = 0, 255 do local part = value / 255; linear[value] = part <= 0.04045 and part / 12.92 or ((part + 0.055) / 1.055) ^ 2.4 end
local function encode(part)
  part = math.max(0, math.min(1, part))
  return math.floor((part <= 0.0031308 and part * 12.92 or 1.055 * part ^ (1 / 2.4) - 0.055) * 255 + 0.5)
end
local function luminance(color)
  local value = Color.unpack(color)
  return 0.2126 * linear[value.red] + 0.7152 * linear[value.green] + 0.0722 * linear[value.blue]
end
local function ratio(left, right)
  if left < right then left, right = right, left end
  return (left + 0.05) / (right + 0.05)
end
function Ambient.contrast(left, right) return ratio(luminance(left), luminance(right)) end

-- Oklab: mixing there keeps colors from turning muddy or too bright on the way.
local function lab(color)
  local value = Color.unpack(color)
  local r, g, b = linear[value.red], linear[value.green], linear[value.blue]
  local l = (0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b) ^ (1 / 3)
  local m = (0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b) ^ (1 / 3)
  local s = (0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b) ^ (1 / 3)
  return 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s, 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
    0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
end
local function rgb(L, a, b)
  local l, m, s = L + 0.3963377774 * a + 0.2158037573 * b, L - 0.1055613458 * a - 0.0638541728 * b, L - 0.0894841775 * a - 1.2914855480 * b
  l, m, s = l * l * l, m * m * m, s * s * s
  return Color.pack(encode(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s), encode(-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s),
    encode(-0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s), 0xff)
end
function Ambient.mix(left, right, amount)
  if amount <= 0 or left == right then return left elseif amount >= 1 then return right end
  local l1, a1, b1 = lab(left)
  local l2, a2, b2 = lab(right)
  return rgb(l1 + (l2 - l1) * amount, a1 + (a2 - a1) * amount, b1 + (b2 - b1) * amount)
end

-- `color` moved toward white or black, no further than it needs to reach `wanted` on this background.
function Ambient.readable_on(color, background, wanted)
  local behind = luminance(background)
  if wanted < 1.5 then return color end -- meant to be close to the background
  local lighter = (behind + 0.05) ^ 2 < 1.05 * 0.05
  local own = luminance(color)
  if ratio(own, behind) >= wanted and (own > behind) == lighter then return color end
  local target, low, high = lighter and 0xffffffff or Color.pack(0, 0, 0, 0xff), 0, 1
  for _ = 1, 9 do
    local middle = (low + high) / 2
    local tried = luminance(Ambient.mix(color, target, middle))
    if ratio(tried, behind) >= wanted and (tried > behind) == lighter then high = middle else low = middle end
  end
  return Ambient.mix(color, target, high)
end

local cached = {}
local function theme_colors(name)
  if not cached[name] then
    local colors = require("kiwi.config").profile_colors(nil, { name = name, theme = name })
    for index = 0, 15 do colors.palette[index] = colors.palette[index] or Attributes.indexed(index) end
    cached[name] = colors
  end
  return cached[name]
end

function Ambient.blend(from, to, t, background)
  local left, right = theme_colors(from), theme_colors(to)
  local flips = (luminance(left.background) > 0.179) ~= (luminance(right.background) > 0.179)
  local amount = (flips and steep or smooth)(t)
  local result = { background = background or Ambient.mix(left.background, right.background, amount), palette = {} }
  local function text(one, two)
    if from == to and not background then return one end
    local before, after = Ambient.contrast(one, left.background), Ambient.contrast(two, right.background)
    return Ambient.readable_on(Ambient.mix(one, two, amount), result.background, math.min(Ambient.readable, before + (after - before) * amount - 1e-6))
  end
  result.foreground = text(left.foreground, right.foreground)
  for index in pairs(left.palette) do result.palette[index] = text(left.palette[index], right.palette[index] or Attributes.indexed(index)) end
  for index in pairs(right.palette) do
    if not left.palette[index] then result.palette[index] = text(Attributes.indexed(index), right.palette[index]) end
  end
  return result
end

-- Put the colors of this moment into the configuration, where new panes and Kiwi's own bars find them too.
-- Colors set by name in the file stay. Returns whether anything changed, and the seconds until it may again.
function Ambient.apply(config, now, appearance)
  local from, to, t, due = Ambient.phase(config, now, appearance)
  local overrides = config.color_overrides or {}
  local colors = Ambient.blend(from, to, t, overrides.background)
  colors.foreground = overrides.foreground or colors.foreground
  for index, color in pairs(overrides.palette or {}) do colors.palette[index] = color end
  local changed = colors.foreground ~= config.foreground or colors.background ~= config.background
  for index = 0, 255 do if colors.palette[index] ~= config.palette[index] then changed = true; break end end
  if changed then config.foreground, config.background, config.palette = colors.foreground, colors.background, colors.palette end
  return changed, due
end

return Ambient
