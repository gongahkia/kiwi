local Assert = require("tests.assert")
local Ambient = require("kiwi.app.ambient")
local Color = require("kiwi.terminal.color")
local Config = require("kiwi.config")
local Parser = require("kiwi.terminal.parser")
local State = require("kiwi.terminal.state")

local function near(value, wanted, slack, what) Assert.truthy(math.abs(value - wanted) <= slack, (what or "") .. " " .. tostring(value) .. " is not near " .. tostring(wanted)) end
local function local_time(hour, minute) return os.time({ year = 2027, month = 3, day = 10, hour = hour, min = minute or 0, sec = 0 }) end
local function utc(text) -- the seconds since 1970 of a UTC time
  local year, month, day, hour, minute = text:match("(%d+)-(%d+)-(%d+) (%d+):(%d+)")
  year, month = tonumber(year), tonumber(month)
  local y = month <= 2 and year - 1 or year
  local m = (month + 9) % 12
  local days = 365 * y + math.floor(y / 4) - math.floor(y / 100) + math.floor(y / 400) + math.floor((m * 306 + 5) / 10) + tonumber(day) - 1 - 719468
  return days * 86400 + tonumber(hour) * 3600 + tonumber(minute) * 60
end
local function channels(color) local value = Color.unpack(color); return { value.red, value.green, value.blue } end
local function times(extra) return Config.parse("ambient-mode = true\nambient-schedule = times\nambient-day-theme = light\nambient-night-theme = nord\n" .. (extra or ""), "test") end

return {
  ambient_sun_times_match_published_ones = function()
    for _, known in ipairs({
      { 51.48, 0, "2026-06-21 12:00", "2026-06-21 03:43", "2026-06-21 20:21" }, -- Greenwich
      { 51.48, 0, "2026-12-21 12:00", "2026-12-21 08:04", "2026-12-21 15:53" },
      { 40.71, -74.01, "2026-06-21 17:00", "2026-06-21 09:25", "2026-06-22 00:31" }, -- New York
      { -33.87, 151.21, "2026-12-21 02:00", "2026-12-20 18:41", "2026-12-21 09:05" }, -- Sydney
    }) do
      local rise, set = Ambient.sun(known[1], known[2], utc(known[3]))
      near(rise, utc(known[4]), 240, "sunrise"); near(set, utc(known[5]), 240, "sunset")
    end
    local rise, up = Ambient.sun(69.65, 18.96, utc("2026-06-21 11:00")); Assert.equal(rise, nil); Assert.equal(up, true) -- Tromso
    rise, up = Ambient.sun(69.65, 18.96, utc("2026-12-21 11:00")); Assert.equal(rise, nil); Assert.equal(up, false)
  end,

  ambient_places_need_no_permission = function()
    local latitude, longitude = Ambient.place("52.5, 13.4"); Assert.equal(latitude, 52.5); Assert.equal(longitude, 13.4)
    latitude, longitude = Ambient.place("new york"); near(latitude, 40.7, 0.1); near(longitude, -74, 0.1)
    latitude = Ambient.place("auto", "Asia/Singapore"); near(latitude, 1.3, 0.1)
    Assert.equal(Ambient.place("91, 0"), nil); Assert.equal(Ambient.place("Atlantis"), nil); Assert.equal(Ambient.place("auto", "Nowhere/Here"), nil)
  end,

  ambient_settings_are_checked = function()
    local config = Config.parse("", "test"); Assert.equal(config.ambient_mode, false); Assert.equal(config.ambient_transition, 60)
    for _, line in ipairs({ "ambient-mode = maybe", "ambient-schedule = moon", "ambient-day-theme = none", "ambient-dawn-theme = auto", "ambient-day-at = 25:00", "ambient-place = Atlantis", "ambient-transition = 241", "ambient-tea = true" }) do
      Assert.equal(pcall(Config.parse, line, "test"), false, line)
    end
    config = Config.parse('ambient-place = "Tokyo"\nambient-dusk-theme = dracula\nambient-night-at = 9:30', "test")
    Assert.equal(config.ambient_place, "Tokyo"); Assert.equal(config.ambient_dusk_theme, "dracula"); Assert.equal(config.ambient_night_at, "9:30")
  end,

  ambient_goes_through_the_day = function()
    local config = times()
    local from, to, t, due = Ambient.phase(config, local_time(3)); Assert.equal(from, "nord"); Assert.equal(to, "nord"); Assert.equal(due, Ambient.resting)
    from, to, t, due = Ambient.phase(config, local_time(6, 29)); Assert.equal(to, "nord"); Assert.equal(due, 60)
    from, to, t, due = Ambient.phase(config, local_time(7)); Assert.equal(from, "nord"); Assert.equal(to, "light"); near(t, 0.5, 1e-6); Assert.equal(due, 3)
    from, to = Ambient.phase(config, local_time(12)); Assert.equal(from, "light"); Assert.equal(to, "light")
    from, to, t = Ambient.phase(config, local_time(19, 15)); Assert.equal(from, "light"); Assert.equal(to, "nord"); near(t, 0.75, 1e-6)
    from, to = Ambient.phase(config, local_time(23)); Assert.equal(to, "nord")
    config = times("ambient-dawn-theme = solarized-light\nambient-dusk-theme = dracula\n")
    from, to, t = Ambient.phase(config, local_time(6, 45)); Assert.equal(from, "nord"); Assert.equal(to, "solarized-light"); near(t, 0.5, 1e-6)
    from, to, t = Ambient.phase(config, local_time(19, 15)); Assert.equal(from, "dracula"); Assert.equal(to, "nord"); near(t, 0.5, 1e-6)
    config = times("ambient-transition = 0\n"); Assert.equal((Ambient.phase(config, local_time(6, 59))), "nord"); Assert.equal((Ambient.phase(config, local_time(7))), "light")
    config = times("ambient-day-at = 20:00\nambient-night-at = 04:00\n"); Assert.equal((Ambient.phase(config, local_time(23))), "light"); Assert.equal((Ambient.phase(config, local_time(12))), "nord") -- works at night
    config = Config.parse("ambient-mode = true\nambient-place = 69.65, 18.96", "test") -- no sunrise and no sunset
    Assert.equal((Ambient.phase(config, utc("2026-06-21 22:00"))), "light"); Assert.equal((Ambient.phase(config, utc("2026-12-21 11:00"))), "kiwi")
  end,

  ambient_follows_macos_gradually = function()
    Ambient.reset()
    local config, now = Config.parse("ambient-mode = true\nambient-schedule = macos\ntheme = system\ntheme-light = solarized-light", "test"), 1e9
    local from, to, t, due = Ambient.phase(config, now, "dark"); Assert.equal(from, "kiwi"); Assert.equal(to, "kiwi") -- no drift at launch
    from, to, t = Ambient.phase(config, now + 10, "light"); Assert.equal(from, "kiwi"); Assert.equal(to, "solarized-light"); Assert.equal(t, 0)
    from, to, t, due = Ambient.phase(config, now + 160, "light"); near(t, 0.5, 1e-6); Assert.equal(due, 1)
    from, to = Ambient.phase(config, now + 400, "light"); Assert.equal(from, "solarized-light")
    Ambient.reset()
  end,

  ambient_text_stays_readable_all_the_way = function()
    local names = Config.theme_names()
    for _, from in ipairs(names) do for _, to in ipairs(names) do
      local left, right = Ambient.blend(from, from, 0), Ambient.blend(to, to, 0)
      for step = 0, 40 do
        local colors = Ambient.blend(from, to, step / 40)
        local function check(one, two, now, what)
          local floor = math.min(4.5, Ambient.contrast(one, left.background), Ambient.contrast(two, right.background))
          local real = Ambient.contrast(now, colors.background)
          Assert.truthy(floor < 1.5 or real >= floor - 0.12, ("%s to %s at %d/40: %s has %.2f:1, wanted %.2f:1"):format(from, to, step, what, real, floor))
        end
        check(left.foreground, right.foreground, colors.foreground, "text")
        for index = 0, 15 do check(left.palette[index], right.palette[index], colors.palette[index], "color " .. index) end
      end
      local first, last = Ambient.blend(from, to, 0), Ambient.blend(from, to, 1)
      Assert.equal(first.background, left.background); Assert.equal(last.background, right.background)
      if from ~= to then Assert.equal(first.foreground, left.foreground); Assert.equal(last.foreground, right.foreground) end
    end end
  end,

  ambient_background_never_jumps = function()
    for _, pair in ipairs({ { "kiwi", "light" }, { "dracula", "nord" }, { "light", "solarized-dark" } }) do
      local before
      for step = 0, 1200 do
        local now = channels(Ambient.blend(pair[1], pair[2], step / 1200).background)
        for part = 1, before and 3 or 0 do Assert.truthy(math.abs(now[part] - before[part]) <= 2, pair[1] .. " to " .. pair[2] .. " jumps at " .. step) end
        before = now
      end
    end
  end,

  ambient_keeps_colors_set_in_the_file = function()
    local config = times("foreground = #123456\npalette-1 = #ff0000\n")
    Ambient.apply(config, local_time(12)); Assert.equal(config.foreground, Config.parse_color("#123456")); Assert.equal(config.palette[1], Config.parse_color("#ff0000"))
    Assert.equal(config.background, Config.parse("theme = light", "test").background)
    local changed = Ambient.apply(config, local_time(12, 1)); Assert.equal(changed, false)
    Assert.equal(Config.window_appearance(config), "light"); Ambient.apply(config, local_time(23)); Assert.equal(Config.window_appearance(config), "dark")
  end,

  ambient_steps_leave_programs_alone = function()
    local state = State.new(20, 3)
    local said, parser = {}, Parser.new(function(action) state:apply(action) end)
    state.respond = function(_, text) said[#said + 1] = text end
    local night, day = Ambient.blend("nord", "nord", 0), Ambient.blend("light", "light", 0)
    state:configure_palette(night)
    parser:feed("\27[?2031h\27]10;#010203\7\27]4;1;#040506\7\27[32mok\27[0m x")
    said = {}
    for step = 0, 50 do state:drift_palette(Ambient.blend("nord", "light", step / 50)) end
    Assert.equal(#said, 1); Assert.equal(said[1], "\27[?997;2n") -- once, when it turned light
    Assert.equal(state.colors.foreground, Color.pack(1, 2, 3, 255)); Assert.equal(state.colors:indexed(1), Color.pack(4, 5, 6, 255))
    Assert.equal(state.colors.background, day.background)
    Assert.equal(state.primary.rows[0].cells[0].fg, day.palette[2]); Assert.equal(state.primary.rows[0].cells[3].bg, day.background)
    Assert.equal(state:drift_palette(Ambient.blend("nord", "light", 1)), false) -- nothing to do, nothing drawn
    parser:feed("\27]110\7"); Assert.equal(state.colors.foreground, day.foreground) -- a reset finds the color of this moment
  end,
}
