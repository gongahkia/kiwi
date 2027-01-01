-- Project spaces on disk: one private file per folder in Kiwi's own state
-- directory. Nothing is ever read from, or written to, the project folder.
--
-- A space is a workspace template's tab tree plus one entry per pane:
--   { version = 1, folder = "/path", bookmark = "...", opened_at = N, save_on_close = B,
--     geometry = { x, y, width, height },
--     workspace = { active_tab_id, tabs = { { id, active_pane_id, root }, ... } },
--     panes = { { id, directory, profile, command, pins }, ... },
--     pages = { { tab, url or path, place, device, width }, ... } }
-- `directory` is relative to the folder ("." for the folder itself) unless it is
-- outside it, so a moved folder needs no rewriting. `command` is typed into the
-- pane's shell when the project opens and only ever comes from the user.
--
-- `pages` are the browser previews, at most one per tab. A space that has any is
-- version 2, so that an older Kiwi leaves it alone; all others stay version 1.
-- `path` is relative like `directory`.
--
-- `pins` holds a pinned command (kiwi.app.pin), its folder relative like
-- `directory`: up to 16 objects per pane that this file bounds but does not
-- check. kiwi.app.projects checks the first and runs it in the pane.
local ffi = require("ffi")
local Filesystem = require("kiwi.platform.filesystem")
local Json = require("kiwi.json")
local Launch = require("kiwi.session.launch")
local LayoutStore = require("kiwi.session.layout_store")

local Store = { version = 2, maximum_bytes = 256 * 1024, maximum_projects = 256, maximum_command = 4096,
  maximum_pins = 16, maximum_pin_bytes = 4096, maximum_bookmark = 16384 }
Store.__index = Store

ffi.cdef[[
typedef struct { uint64_t ino, seekoff; uint16_t reclen, namlen; uint8_t type; char name[1024]; } KiwiDirectoryEntry;
void* kiwi_opendir(const char* path) __asm__("opendir$INODE64");
KiwiDirectoryEntry* kiwi_readdir(void* directory) __asm__("readdir$INODE64");
void* kiwi_opendir_arm64(const char* path) __asm__("opendir");
KiwiDirectoryEntry* kiwi_readdir_arm64(void* directory) __asm__("readdir");
int closedir(void* directory);
unsigned char* CC_SHA256(const void* data, uint32_t length, unsigned char* digest);
int flock(int descriptor, int operation);
]]
local opendir = ffi.arch == "x64" and function(path) return ffi.C.kiwi_opendir(path) end or function(path) return ffi.C.kiwi_opendir_arm64(path) end
local readdir = ffi.arch == "x64" and function(directory) return ffi.C.kiwi_readdir(directory) end or function(directory) return ffi.C.kiwi_readdir_arm64(directory) end

local function only(value, allowed)
  if type(value) ~= "table" then return false end
  for key in pairs(value) do if not allowed[key] then return false end end
  return true
end

local function list_of(value, maximum)
  if type(value) ~= "table" or #value > maximum then return false end
  local count = 0
  for _ in pairs(value) do count = count + 1 end
  return count == #value
end

local function absolute(path)
  return Launch.validate({ directory = path }) and path ~= nil
end

local function valid_directory(path)
  if type(path) ~= "string" or path == "" or #path > 2048 or path:find("%c") then return false end
  if path:sub(1, 1) == "/" or path == "." then return true end
  for part in (path .. "/"):gmatch("([^/]*)/") do if part == "" or part == "." or part == ".." then return false end end
  return true
end

function Store.valid_command(command)
  return type(command) == "string" and #command <= Store.maximum_command and command:find("%S") ~= nil and not command:find("%c")
end

local function valid_pins(pins)
  if not list_of(pins, Store.maximum_pins) then return false end
  for _, pin in ipairs(pins) do
    if type(pin) ~= "table" or #pin > 0 or #Json.encode(pin) > Store.maximum_pin_bytes then return false end
  end
  return true
end

local function whole(value, minimum, maximum) return type(value) == "number" and value % 1 == 0 and value >= minimum and value <= maximum end

local page_places, page_devices = { sidebar = true, window = true }, { fit = true, phone = true, tablet = true, laptop = true, desktop = true }
local function valid_pages(pages, tabs)
  if not list_of(pages, 64) or #pages == 0 then return false end
  local seen = {}
  for _, page in ipairs(pages) do
    if not only(page, { tab = true, url = true, path = true, place = true, device = true, width = true }) or not whole(page.tab, 1, #tabs) or seen[page.tab]
      or (page.url == nil) == (page.path == nil) or not page_places[page.place] or not page_devices[page.device] or not whole(page.width, 1, 16384) then return false end
    if page.url ~= nil and (type(page.url) ~= "string" or #page.url > 4096 or not page.url:find("^https?://[^/@?#]") or page.url:find("[%c%s]") or page.url:find("^https?://[^/?#]*@")) then return false end
    if page.path ~= nil and (not valid_directory(page.path) or page.path == ".") then return false end
    seen[page.tab] = true
  end
  return true
end

function Store.validate(space)
  if not only(space, { version = true, folder = true, bookmark = true, opened_at = true, save_on_close = true, geometry = true, workspace = true, panes = true, pages = true })
    or space.version ~= (space.pages and 2 or 1) or not absolute(space.folder) or type(space.save_on_close) ~= "boolean"
    or not whole(space.opened_at, 0, 2 ^ 53) then return false end
  if space.bookmark ~= nil and (type(space.bookmark) ~= "string" or #space.bookmark > Store.maximum_bookmark
    or not space.bookmark:match("^[A-Za-z0-9+/=]+$")) then return false end
  local geometry = space.geometry
  if geometry ~= nil and (not only(geometry, { x = true, y = true, width = true, height = true })
    or not whole(geometry.x, -32768, 32768) or not whole(geometry.y, -32768, 32768)
    or not whole(geometry.width, 320, 16384) or not whole(geometry.height, 240, 16384)) then return false end
  local expected = type(space.workspace) == "table" and LayoutStore.validate_workspace(space.workspace)
  if not expected or not list_of(space.panes, 64) then return false end
  local known = false
  for _, tab in ipairs(space.workspace.tabs) do known = known or tab.id == space.workspace.active_tab_id end
  if not known then return false end
  if space.pages ~= nil and not valid_pages(space.pages, space.workspace.tabs) then return false end
  for _, pane in ipairs(space.panes) do
    if not only(pane, { id = true, directory = true, profile = true, command = true, pins = true })
      or not expected[pane.id] or not valid_directory(pane.directory)
      or (pane.profile ~= nil and not Launch.valid_profile_name(pane.profile))
      or (pane.command ~= nil and not Store.valid_command(pane.command))
      or (pane.pins ~= nil and not valid_pins(pane.pins)) then return false end
    expected[pane.id] = nil
  end
  return next(expected) == nil
end

function Store.new(directory)
  return setmetatable({ directory = directory or assert(LayoutStore.path():match("^(.+)/[^/]+$")) .. "/projects" }, Store)
end

function Store:path(folder)
  local digest, hex = ffi.new("unsigned char[32]"), {}
  ffi.C.CC_SHA256(folder, #folder, digest)
  for index = 0, 15 do hex[index + 1] = string.format("%02x", digest[index]) end
  return self.directory .. "/" .. table.concat(hex) .. ".json"
end

-- The space in a file, or nil and "missing", "unavailable", "newer" or "damaged".
function Store.read(path)
  local file = io.open(path, "rb")
  if not file then return nil, ffi.errno() == 2 and "missing" or "unavailable" end
  local text = file:read(Store.maximum_bytes + 1)
  file:close()
  if not text or #text > Store.maximum_bytes then return nil, "damaged" end
  local ok, space = pcall(Json.decode, text, true)
  if not ok or type(space) ~= "table" then return nil, "damaged" end
  if whole(space.version, Store.version + 1, 2 ^ 31) then return nil, "newer" end
  local checked, valid = pcall(Store.validate, space)
  if not checked or not valid then return nil, "damaged" end
  return space
end

-- Keep a file that cannot be read out of the way instead of deleting it.
function Store.set_aside(path)
  return os.rename(path, path:gsub("%.json$", "") .. ".damaged-" .. os.time())
end

function Store:load(folder)
  local path = self:path(folder)
  local space, reason = Store.read(path)
  if space and space.folder ~= folder then space, reason = nil, "damaged" end
  if reason == "damaged" then Store.set_aside(path) end
  return space, reason
end

-- Every space, the last opened first, and how many damaged files were set aside.
function Store:list()
  local spaces, damaged = {}, 0
  local directory = opendir(self.directory)
  if directory == nil then return spaces, damaged end
  local names = {}
  while #names < Store.maximum_projects do
    local entry = readdir(directory)
    if entry == nil then break end
    local name = ffi.string(entry.name, entry.namlen)
    if name:match("^%x+%.json$") and #name == 37 then names[#names + 1] = name end
  end
  ffi.C.closedir(directory)
  for _, name in ipairs(names) do
    local path = self.directory .. "/" .. name
    local space, reason = Store.read(path)
    if space and self:path(space.folder) ~= path then space, reason = nil, "damaged" end
    if space then spaces[#spaces + 1] = space
    elseif reason == "damaged" then damaged = damaged + 1; Store.set_aside(path) end
  end
  table.sort(spaces, function(a, b)
    if a.opened_at ~= b.opened_at then return a.opened_at > b.opened_at end
    return a.folder < b.folder
  end)
  return spaces, damaged
end

function Store:save(space)
  if not Store.validate(space) then return nil, "the project could not be described" end
  local path = self:path(space.folder)
  local _, reason = Store.read(path)
  if reason == "newer" then return nil, "a newer version of Kiwi saved this project" end
  if reason == "unavailable" then return nil, "its saved tabs cannot be read, so they were left alone" end
  if reason == "damaged" then Store.set_aside(path) end
  local text = Json.encode(space) .. "\n"
  if #text > Store.maximum_bytes then return nil, "the project is too large to save" end
  return LayoutStore.replace_file(path, text)
end

function Store:forget(folder) return os.remove(self:path(folder)) end

local lock_flags = 0x0200 + 0x1000000 + 2 -- O_CREAT | O_CLOEXEC | O_RDWR
-- Held while a window has the project open. The kernel drops it if Kiwi crashes.
-- Returns nil when another Kiwi holds it.
function Store:lock(folder)
  local path = self:path(folder):gsub("%.json$", ".lock")
  local descriptor = ffi.C.open(path, lock_flags, ffi.new("int", 0x180))
  if descriptor < 0 and ffi.errno() == 2 then
    ffi.C.mkdir(self.directory:match("^(.+)/[^/]+$"), 0x1c0)
    ffi.C.mkdir(self.directory, 0x1c0)
    descriptor = ffi.C.open(path, lock_flags, ffi.new("int", 0x180))
  end
  if descriptor < 0 then return -1 end -- a project still opens when the state directory cannot be written
  if ffi.C.flock(descriptor, 2 + 4) == 0 then return descriptor end -- LOCK_EX | LOCK_NB
  local held = ffi.errno() == 35 -- EWOULDBLOCK
  ffi.C.close(descriptor)
  if held then return nil end
  return -1
end

function Store.unlock(descriptor) if descriptor >= 0 then ffi.C.close(descriptor) end end

return Store
