local Base64 = require("kiwi.terminal.base64")

local KittyGraphics = {}
KittyGraphics.__index = KittyGraphics

-- Stock icat uses 128 KiB Base64 chunks for direct transfers.
local max_controls_bytes, max_chunk_bytes = 256, 128 * 1024
KittyGraphics.default_max_apc_bytes = max_controls_bytes + 1 + max_chunk_bytes
KittyGraphics.default_max_encoded_bytes = 1024 * 1024
KittyGraphics.default_max_raw_encoded_bytes = 6 * 1024 * 1024
KittyGraphics.default_max_images = 64
KittyGraphics.default_max_transfer_chunks = 2048
KittyGraphics.default_max_width = 8192
KittyGraphics.default_max_height = 8192
KittyGraphics.default_max_pixels = 16 * 1024 * 1024
KittyGraphics.default_max_decoded_bytes = 64 * 1024 * 1024
KittyGraphics.default_max_cpu_bytes = 64 * 1024 * 1024
KittyGraphics.default_max_gpu_bytes = 64 * 1024 * 1024
-- Keep the terminal core loadable without libpng or giflib. The concrete
-- decoder is loaded only for a completed image transfer.
KittyGraphics.default_max_animation_bytes = 32 * 1024 * 1024
KittyGraphics.default_max_animation_frames = 256
KittyGraphics.minimum_animation_delay = 1 / 60
-- Placements with these image IDs are widgets (kiwi.terminal.widgets), which keep
-- their own pictures and memory limit. Programs cannot name an ID above 32 bits.
KittyGraphics.widget_image_ids = 0x200000000

local function positive_integer(value, name)
  assert(type(value) == "number" and value >= 1 and value % 1 == 0, name .. " must be a positive integer")
  return value
end

local function copy_stats(stats)
  return {
    accepted = stats.accepted,
    cpu_bytes = stats.cpu_bytes,
    decoded = stats.decoded,
    evicted = stats.evicted,
    gpu_bytes = stats.gpu_bytes,
    gpu_evicted = stats.gpu_evicted,
    gpu_released = stats.gpu_released,
    last_error = stats.last_error,
    rejected = stats.rejected,
    released = stats.released,
    frames_advanced = stats.frames_advanced,
    transfers_completed = stats.transfers_completed,
    transfers_interrupted = stats.transfers_interrupted,
  }
end

local function parse_controls(value)
  if value == "" then return nil, "empty-controls" end
  if value:sub(-1) == "," then return nil, "empty-control" end
  local controls = {}
  local start = 1
  while start <= #value do
    local comma = value:find(",", start, true)
    local token = value:sub(start, comma and comma - 1 or #value)
    if token == "" then return nil, "empty-control" end
    local key, field = token:match("^([a-zA-Z])=(.*)$")
    if key == nil or controls[key] ~= nil then return nil, "invalid-controls" end
    for index = 1, #field do
      local byte = field:byte(index)
      if byte < 0x20 or byte > 0x7e then return nil, "invalid-controls" end
    end
    controls[key] = field
    if comma == nil then break end
    start = comma + 1
  end
  return controls
end

local function unsigned_integer(value, maximum)
  if value == nil or not value:match("^%d+$") then return nil end
  local number = tonumber(value)
  if number == nil or number > maximum then return nil end
  return number
end

local function strict_base64(value)
  if #value == 0 or #value % 4 ~= 0 then return false end
  local padding = 0
  for index = #value, 1, -1 do
    if value:byte(index) == 0x3d then padding = padding + 1 else break end
  end
  if padding > 2 then return false end
  for index = 1, #value - padding do
    local byte = value:byte(index)
    if not ((byte >= 0x41 and byte <= 0x5a)
      or (byte >= 0x61 and byte <= 0x7a)
      or (byte >= 0x30 and byte <= 0x39)
      or byte == 0x2b
      or byte == 0x2f) then
      return false
    end
  end
  return true
end

local function media_header(bytes)
  if bytes:sub(1, 8) == "\137PNG\r\n\26\n" then
    if #bytes < 24 or bytes:sub(13, 16) ~= "IHDR" then return nil, "png-header" end
    local length = ((bytes:byte(9) * 0x100 + bytes:byte(10)) * 0x100 + bytes:byte(11)) * 0x100 + bytes:byte(12)
    if length ~= 13 then return nil, "png-header" end
    local width = ((bytes:byte(17) * 0x100 + bytes:byte(18)) * 0x100 + bytes:byte(19)) * 0x100 + bytes:byte(20)
    local height = ((bytes:byte(21) * 0x100 + bytes:byte(22)) * 0x100 + bytes:byte(23)) * 0x100 + bytes:byte(24)
    return width, height, "png"
  end
  if #bytes < 10 or (bytes:sub(1, 6) ~= "GIF87a" and bytes:sub(1, 6) ~= "GIF89a") then return nil, "unsupported-media" end
  return bytes:byte(7) + bytes:byte(8) * 0x100, bytes:byte(9) + bytes:byte(10) * 0x100, "gif"
end

function KittyGraphics.quiet(value)
  return value == nil and 0 or unsigned_integer(value, 2)
end

function KittyGraphics.response(id, status, quiet, placement)
  if quiet == 2 or quiet == 1 and status == "OK" then return nil end
  local suffix = placement and ",p=" .. placement or ""
  return string.format("\27_Gi=%d%s;%s\27\\", id or 0, suffix, status)
end

function KittyGraphics.new(options)
  options = options or {}
  assert(options.decoder == nil or (type(options.decoder) == "table" and type(options.decoder.decode) == "function"), "kitty graphics decoder must provide decode")
  local max_cpu_bytes = positive_integer(options.max_cpu_bytes or KittyGraphics.default_max_cpu_bytes, "kitty graphics CPU cache limit")
  local max_animation_bytes = positive_integer(options.max_animation_bytes or math.min(KittyGraphics.default_max_animation_bytes, max_cpu_bytes), "kitty graphics animation byte limit")
  local self = setmetatable({
    images = {},
    max_apc_bytes = positive_integer(options.max_apc_bytes or KittyGraphics.default_max_apc_bytes, "kitty graphics APC limit"),
    max_animation_bytes = max_animation_bytes,
    max_animation_frames = positive_integer(options.max_animation_frames or KittyGraphics.default_max_animation_frames, "kitty graphics animation frame limit"),
    max_cpu_bytes = max_cpu_bytes,
    max_decoded_bytes = positive_integer(options.max_decoded_bytes or KittyGraphics.default_max_decoded_bytes, "kitty graphics decoded-image limit"),
    max_encoded_bytes = positive_integer(options.max_encoded_bytes or KittyGraphics.default_max_encoded_bytes, "kitty graphics encoded transfer limit"),
    max_raw_encoded_bytes = positive_integer(options.max_encoded_bytes or KittyGraphics.default_max_raw_encoded_bytes,
      "kitty graphics raw transfer limit"),
    max_gpu_bytes = positive_integer(options.max_gpu_bytes or KittyGraphics.default_max_gpu_bytes, "kitty graphics GPU cache limit"),
    max_height = positive_integer(options.max_height or KittyGraphics.default_max_height, "kitty graphics height limit"),
    max_images = positive_integer(options.max_images or KittyGraphics.default_max_images, "kitty graphics image limit"),
    max_pixels = positive_integer(options.max_pixels or KittyGraphics.default_max_pixels, "kitty graphics pixel limit"),
    max_transfer_chunks = positive_integer(options.max_transfer_chunks or KittyGraphics.default_max_transfer_chunks, "kitty graphics transfer chunk limit"),
    max_width = positive_integer(options.max_width or KittyGraphics.default_max_width, "kitty graphics width limit"),
    next_generation = 0,
    next_use = 0,
    unicode_placeholders = options.unicode_placeholders ~= false,
    decoder = options.decoder,
    pending_gpu_releases = {},
    stats = {
      accepted = 0,
      cpu_bytes = 0,
      decoded = 0,
      evicted = 0,
      frames_advanced = 0,
      gpu_bytes = 0,
      gpu_evicted = 0,
      gpu_released = 0,
      last_error = nil,
      rejected = 0,
      released = 0,
      transfers_completed = 0,
      transfers_interrupted = 0,
    },
    transfer = nil,
  }, KittyGraphics)
  assert(self.max_decoded_bytes <= self.max_cpu_bytes, "kitty graphics decoded-image limit must not exceed CPU cache limit")
  assert(self.max_animation_bytes <= self.max_cpu_bytes, "kitty graphics animation byte limit must not exceed CPU cache limit")
  return self
end

function KittyGraphics:decoder_for_transfer()
  if self.decoder ~= nil then return self.decoder end
  local loaded, decoder = pcall(require, "kiwi.terminal.image_decoder")
  if not loaded or type(decoder) ~= "table" or type(decoder.decode) ~= "function" then return nil end
  self.decoder = decoder
  return decoder
end

function KittyGraphics:touch(image, gpu)
  self.next_use = self.next_use + 1
  image[gpu and "gpu_last_used" or "cpu_last_used"] = self.next_use
end

function KittyGraphics:reject(reason)
  self.stats.rejected = self.stats.rejected + 1
  self.stats.last_error = reason
  return { ok = false, reason = reason }
end

function KittyGraphics:queue_gpu_release(image, reason, evicted)
  if image.gpu_bytes == 0 then return end
  self.pending_gpu_releases[#self.pending_gpu_releases + 1] = { generation = image.generation, id = image.id, reason = reason }
  self.stats.gpu_bytes = self.stats.gpu_bytes - image.gpu_bytes
  self.stats.gpu_released = self.stats.gpu_released + 1
  if evicted then self.stats.gpu_evicted = self.stats.gpu_evicted + 1 end
  image.gpu_bytes = 0
  image.gpu_last_used = nil
end

function KittyGraphics:release_image(image, reason, evicted)
  if self.on_image_release then self.on_image_release(image.id, reason) end
  self:queue_gpu_release(image, reason, evicted)
  self.images[image.id] = nil
  self.stats.cpu_bytes = self.stats.cpu_bytes - image.bytes
  self.stats.released = self.stats.released + 1
  if evicted then self.stats.evicted = self.stats.evicted + 1 end
end

function KittyGraphics:cpu_victim(protected)
  local victim
  for _, image in pairs(self.images) do
    if (not protected or not protected[image.id]) and (victim == nil or image.cpu_last_used < victim.cpu_last_used
      or (image.cpu_last_used == victim.cpu_last_used and image.id < victim.id)) then
      victim = image
    end
  end
  return victim
end

function KittyGraphics:gpu_victim(excluded)
  local victim
  for _, image in pairs(self.images) do
    if image.id ~= excluded and image.gpu_bytes > 0 and (victim == nil or image.gpu_last_used < victim.gpu_last_used
      or (image.gpu_last_used == victim.gpu_last_used and image.id < victim.id)) then
      victim = image
    end
  end
  return victim
end

function KittyGraphics:discard_transfer(reason)
  if self.transfer == nil then return end
  self.transfer = nil
  self.stats.transfers_interrupted = self.stats.transfers_interrupted + 1
end

function KittyGraphics:validate_transfer_controls(controls, continuation)
  local quiet = KittyGraphics.quiet(controls.q)
  if quiet == nil then return nil, "invalid-quiet" end
  if continuation then
    if controls.a and controls.a ~= continuation.action then return nil, "continuation-controls" end
    if controls.m == nil and controls.a == nil then return nil, "continuation-missing" end
    for key in pairs(controls) do
      if key ~= "a" and key ~= "m" and key ~= "q" then return nil, "continuation-controls" end
    end
    local more = controls.m == nil and 0 or unsigned_integer(controls.m, 1)
    if more == nil then return nil, "invalid-continuation" end
    return { more = more, quiet = controls.q and quiet }
  end

  local inline = controls.a == "T"
  local placement = inline and {} or nil
  for key, value in pairs(controls) do
    if inline and (key == "C" or key == "U" or key == "X" or key == "Y" or key == "c" or key == "p" or key == "r" or key == "z"
      or key == "P" or key == "Q" or key == "H" or key == "V") then
      placement[key] = value
    elseif key ~= "a" and key ~= "f" and key ~= "i" and key ~= "m" and key ~= "q" and key ~= "s"
      and key ~= "S" and key ~= "t" and key ~= "v" then
      return nil, "unsupported-controls"
    end
  end
  if not inline and controls.a ~= "t" and controls.a ~= "q" then return nil, "unsupported-action" end
  if controls.U and controls.U ~= "0" and (controls.U ~= "1" or not self.unicode_placeholders) then
    return nil, "unsupported-placeholder-mode"
  end
  local format = controls.f or "32"
  if (format ~= "24" and format ~= "32" and format ~= "100") or (controls.t ~= nil and controls.t ~= "d") then
    return nil, "unsupported-format"
  end
  local id = unsigned_integer(controls.i, 0xffffffff)
  local width = unsigned_integer(controls.s, self.max_width)
  local height = unsigned_integer(controls.v, self.max_height)
  local byte_limit = format == "100" and self.max_encoded_bytes or self.max_raw_encoded_bytes
  local size = unsigned_integer(controls.S, byte_limit)
  local more = controls.m == nil and 0 or unsigned_integer(controls.m, 1)
  if (controls.i ~= nil and id == nil) or (not inline and (id == nil or id == 0)) then return nil, "invalid-image-id" end
  if id == 0 then id = nil end
  if controls.U == "1" and not id then return nil, "invalid-image-id" end
  if not self:valid_dimensions(width, height, format == "100", controls.s, controls.v) then return nil, "invalid-dimensions" end
  if more == nil then return nil, "invalid-continuation" end
  if controls.S and (size == nil or size == 0) then return nil, "invalid-size" end
  if width and height and not self:fits_decoded_limit(width, height) then return nil, "decoded-limit" end
  return { action = controls.a, format = format, height = height, id = id, more = more,
    placement = placement, quiet = quiet, size = size, width = width, byte_limit = byte_limit }
end

function KittyGraphics:valid_dimensions(width, height, optional, declared_width, declared_height)
  return (width and width > 0 and width <= self.max_width or optional and declared_width == nil)
    and (height and height > 0 and height <= self.max_height or optional and declared_height == nil)
end

function KittyGraphics:fits_decoded_limit(width, height)
  return width * height <= self.max_pixels and width * height * 4 <= self.max_decoded_bytes
end

function KittyGraphics:store(image, protected)
  if protected then
    local bytes, count = image.bytes, 1
    for id in pairs(protected) do
      local parent = self.images[id]
      if parent then bytes, count = bytes + parent.bytes, count + 1 end
    end
    if bytes > self.max_cpu_bytes or count > self.max_images then return false end
  end
  local existing = self.images[image.id]
  if existing then self:release_image(existing, "replaced", false) end
  while self.stats.cpu_bytes + image.bytes > self.max_cpu_bytes or self:image_count() >= self.max_images do
    local victim = self:cpu_victim(protected)
    if victim == nil then return false end
    self:release_image(victim, "cpu-evicted", true)
  end
  self.images[image.id] = image
  self.stats.cpu_bytes = self.stats.cpu_bytes + image.bytes
  self:touch(image, false)
  return true
end

function KittyGraphics:image_count()
  local count = 0
  for _ in pairs(self.images) do count = count + 1 end
  return count
end

function KittyGraphics:decode_media(transfer, bytes)
  local width, height, format = media_header(bytes)
  if width == nil then return nil, height end
  if not self:valid_dimensions(width, height) or (transfer.width and width ~= transfer.width)
    or (transfer.height and height ~= transfer.height) then return nil, format == "gif" and "gif-dimensions" or "png-dimensions" end
  if not self:fits_decoded_limit(width, height) then return nil, "decoded-limit" end
  local decoder = self:decoder_for_transfer()
  if decoder == nil then return nil, "decoder-unavailable" end
  local decoded, media, reason = pcall(decoder.decode, bytes, width, height, {
    max_animation_bytes = self.max_animation_bytes,
    max_frames = self.max_animation_frames,
  })
  if not decoded then return nil, format == "gif" and "gif-decode" or "png-decode" end
  return media, reason
end

local function decode_base64(encoded)
  -- icat omits trailing Base64 padding in its direct stream.
  local remainder = #encoded % 4
  if remainder >= 2 and encoded:sub(-1) ~= "=" then encoded = encoded .. string.rep("=", 4 - remainder) end
  if not strict_base64(encoded) then return nil end
  local decoded, bytes = pcall(Base64.decode, encoded)
  if decoded then return bytes end
end

local function append_transfer_data(transfer, data, final)
  transfer.encoded_bytes = transfer.encoded_bytes + #data
  if transfer.encoded_bytes > transfer.byte_limit then return "encoded-limit" end
  if transfer.format == "100" then
    transfer.chunks[#transfer.chunks + 1] = data
    return
  end
  -- Decode raw pixels as packets arrive, retaining at most one partial Base64 group.
  local encoded = (transfer.tail or "") .. data
  local remainder = final and 0 or #encoded % 4
  transfer.tail = remainder > 0 and encoded:sub(-remainder) or nil
  if remainder > 0 then encoded = encoded:sub(1, #encoded - remainder) end
  if transfer.padded and (#encoded > 0 or transfer.tail) then return "invalid-base64" end
  if encoded == "" then return end
  local pixels = decode_base64(encoded)
  if not pixels then return "invalid-base64" end
  transfer.padded = encoded:sub(-1) == "="
  if transfer.padded and transfer.tail then return "invalid-base64" end
  local rgb = transfer.format == "24"
  transfer.raw_bytes = transfer.raw_bytes + #pixels
  if transfer.raw_bytes > transfer.width * transfer.height * (rgb and 3 or 4) or rgb and #pixels % 3 ~= 0 then
    return "raw-pixel-length"
  end
  transfer.chunks[#transfer.chunks + 1] = rgb and pixels:gsub("(...)", "%1\255") or pixels
end

function KittyGraphics:transfer_media(transfer)
  local data = table.concat(transfer.chunks)
  transfer.chunks = nil
  if transfer.format == "100" then
    local bytes = decode_base64(data)
    if not bytes then return nil, "invalid-base64" end
    if transfer.size and transfer.size ~= #bytes then return nil, "invalid-size" end
    return self:decode_media(transfer, bytes)
  end
  if transfer.encoded_bytes == 0 then return nil, "invalid-base64" end
  if transfer.size and transfer.size ~= transfer.raw_bytes then return nil, "invalid-size" end
  if #data ~= transfer.width * transfer.height * 4 then return nil, "raw-pixel-length" end
  return { bytes = #data, format = transfer.format == "24" and "rgb" or "rgba", frame_bytes = #data,
    frames = { { pixels = data } }, height = transfer.height, plays = 1, width = transfer.width }
end

function KittyGraphics:complete_transfer(transfer, prepare_placement)
  local media, reason = self:transfer_media(transfer)
  if media == nil then return self:reject(reason) end

  local image_id = transfer.id or 0x100000001 + self.next_generation
  local placement
  if transfer.placement then
    if not prepare_placement then return self:reject("display-unavailable") end
    placement, reason = prepare_placement(transfer.placement, media, image_id)
    if not placement then return self:reject(reason) end
  end

  self.stats.decoded = self.stats.decoded + 1
  self.stats.transfers_completed = self.stats.transfers_completed + 1
  self.stats.accepted = self.stats.accepted + 1
  self.stats.last_error = nil
  if transfer.action == "q" then return { ok = true } end

  self.next_generation = self.next_generation + 1
  local image = {
    active = false,
    bytes = media.bytes,
    cycles = 1,
    finished = false,
    format = media.format,
    frame_bytes = media.frame_bytes,
    frame_index = 1,
    frame_revision = 1,
    frames = media.frames,
    generation = self.next_generation,
    gpu_bytes = 0,
    height = media.height,
    id = image_id,
    pixels = media.frames[1].pixels,
    plays = media.plays,
    width = media.width,
  }
  if not self:store(image, placement and placement.protected_images) then return self:reject("cpu-cache-limit") end
  return { ok = true, placement = placement }
end

local placement_errors = {
  ["unknown-image"] = "ENOENT",
  ["relative-cycle"] = "ECYCLE",
  ["relative-parent-missing"] = "ENOPARENT",
  ["relative-too-deep"] = "ETOODEEP",
}

function KittyGraphics.placement_status(ok, reason)
  return ok and "OK" or (placement_errors[reason] or "EINVAL") .. ":" .. reason
end

local function transfer_response(transfer, result)
  if transfer.id and (transfer.action == "q" or transfer.action == "T") then
    local status = transfer.action == "q" and (result.ok and "OK" or "ERR:" .. result.reason)
      or KittyGraphics.placement_status(result.ok, result.reason)
    local placement = transfer.placement and unsigned_integer(transfer.placement.p, 0xffffffff)
    result.response = KittyGraphics.response(transfer.id, status, transfer.quiet, placement ~= 0 and placement or nil)
  end
  return result
end

function KittyGraphics:abort_transfer(reason)
  local transfer = self.transfer
  self:discard_transfer(reason)
  local result = self:reject(reason)
  return transfer and transfer_response(transfer, result) or result
end

function KittyGraphics:feature_query(controls)
  local id, quiet = unsigned_integer(controls.i, 0xffffffff), KittyGraphics.quiet(controls.q)
  if not id or id == 0 or quiet == nil then return self:reject("invalid-feature-query") end
  if quiet ~= 0 then return { ok = true } end
  local feature = ""
  if controls.e == "T" or controls.e == "p" then
    feature = ",e=" .. controls.e
    if controls.C == "1" then feature = feature .. ",C=1" end
    if controls.U == "1" and self.unicode_placeholders then feature = feature .. ",U=1" end
  end
  return { ok = true, response = string.format("\27_Gi=%d%s;OK\27\\", id, feature) }
end

function KittyGraphics:apply(payload, prepare_placement)
  if type(payload) ~= "string" or #payload > self.max_apc_bytes then
    return self:abort_transfer("apc-limit")
  end
  local separator = payload:find(";", 1, true)
  local header = separator and separator - 1 or #payload
  if header > max_controls_bytes or #payload - header - (separator and 1 or 0) > max_chunk_bytes then
    return self:abort_transfer("apc-limit")
  end
  local controls, reason = parse_controls(separator and payload:sub(1, separator - 1) or payload)
  if controls == nil then
    return self:abort_transfer(reason)
  end
  if controls.a == "q" and controls.e then return self:feature_query(controls) end
  local data = separator and payload:sub(separator + 1) or ""

  if self.transfer then
    if controls.a == "d" and (separator == nil or data == "") then
      self:discard_transfer("deleted")
      return { controls = controls, ok = true, placement_action = "d" }
    end
    local continuation, continuation_reason = self:validate_transfer_controls(controls, self.transfer)
    if continuation == nil then
      return self:abort_transfer(continuation_reason)
    end
    if continuation.quiet ~= nil then self.transfer.quiet = continuation.quiet end
    if self.transfer.chunk_count >= self.max_transfer_chunks then
      return self:abort_transfer("chunk-limit")
    end
    local failure = append_transfer_data(self.transfer, data, continuation.more == 0)
    if failure then return self:abort_transfer(failure) end
    self.transfer.chunk_count = self.transfer.chunk_count + 1
    if continuation.more == 1 then return { ok = true } end
    local transfer = self.transfer
    self.transfer = nil
    return transfer_response(transfer, self:complete_transfer(transfer, prepare_placement))
  end

  if controls.a == "p" or controls.a == "d" then
    if separator and data ~= "" then return self:reject("unexpected-payload") end
    return { controls = controls, ok = true, placement_action = controls.a }
  end

  local transfer, transfer_reason = self:validate_transfer_controls(controls, false)
  local error_reason = separator == nil and controls.m ~= "1" and "missing-payload" or transfer_reason
  if not error_reason and #data > transfer.byte_limit then error_reason = "encoded-limit" end
  if error_reason then
    local result = self:reject(error_reason)
    local id = unsigned_integer(controls.i, 0xffffffff)
    if id and id > 0 and (controls.a == "q" or controls.a == "T") then
      result.response = KittyGraphics.response(id, (controls.a == "q" and "ERR:" or "EINVAL:") .. error_reason,
        KittyGraphics.quiet(controls.q))
    end
    return result
  end
  transfer.chunks = {}
  transfer.chunk_count = 1
  transfer.encoded_bytes, transfer.raw_bytes = 0, 0
  if transfer.action == "q" and transfer.more ~= 0 then
    return transfer_response(transfer, self:reject("query-continuation"))
  end
  local failure = append_transfer_data(transfer, data, transfer.more == 0)
  if failure then return transfer_response(transfer, self:reject(failure)) end
  if transfer.more == 1 then
    self.transfer = transfer
    return { ok = true }
  end
  return transfer_response(transfer, self:complete_transfer(transfer, prepare_placement))
end

function KittyGraphics:has_image(id)
  return self.images[id] ~= nil
end

function KittyGraphics:delete_image(id)
  if self.transfer and self.transfer.id == id then self:discard_transfer("deleted") end
  local image = self.images[id]
  if image == nil then return false end
  self:release_image(image, "deleted", false)
  return true
end

function KittyGraphics:upload_descriptor(id)
  local image = self.images[id]
  if image == nil then return nil, "unknown-image" end
  self:touch(image, false)
  local frame = image.frames[image.frame_index]
  return {
    bytes = image.bytes,
    frame_bytes = image.frame_bytes,
    frame_revision = image.frame_revision,
    generation = image.generation,
    height = image.height,
    id = image.id,
    pixels = frame.pixels,
    width = image.width,
  }
end

function KittyGraphics:register_gpu_upload(id, generation, bytes)
  if id > KittyGraphics.widget_image_ids then return true end
  local image = self.images[id]
  if image == nil or image.generation ~= generation then return nil, "stale-image" end
  if image.gpu_bytes ~= 0 then return nil, "gpu-already-registered" end
  if bytes ~= image.frame_bytes or bytes > self.max_gpu_bytes then return nil, "gpu-limit" end
  while self.stats.gpu_bytes + bytes > self.max_gpu_bytes do
    local victim = self:gpu_victim(id)
    if victim == nil then return nil, "gpu-limit" end
    self:queue_gpu_release(victim, "gpu-evicted", true)
  end
  image.gpu_bytes = bytes
  self.stats.gpu_bytes = self.stats.gpu_bytes + bytes
  self:touch(image, true)
  return true
end

function KittyGraphics:set_active_images(ids)
  for id, image in pairs(self.images) do
    local active = ids[id] == true
    if image.active and not active then image.next_frame_at = nil end
    image.active = active
  end
end

function KittyGraphics:animation_delay(now)
  local delay
  for _, image in pairs(self.images) do
    if image.active and not image.finished and #image.frames > 1 then
      local frame = image.frames[image.frame_index]
      if image.next_frame_at == nil then image.next_frame_at = now + frame.duration end
      local candidate = math.max(KittyGraphics.minimum_animation_delay, image.next_frame_at - now)
      if delay == nil or candidate < delay then delay = candidate end
    end
  end
  return delay
end

function KittyGraphics:advance(now)
  local changed = false
  for _, image in pairs(self.images) do
    if image.active and not image.finished and #image.frames > 1 and image.next_frame_at and now >= image.next_frame_at then
      local advances = 0
      while now >= image.next_frame_at and advances < #image.frames do
        if image.frame_index < #image.frames then
          image.frame_index = image.frame_index + 1
        elseif image.plays == 0 or image.cycles < image.plays then
          image.cycles = image.cycles + 1
          image.frame_index = 1
        else
          image.finished = true
          image.next_frame_at = nil
          break
        end
        image.pixels = image.frames[image.frame_index].pixels
        image.frame_revision = image.frame_revision + 1
        image.next_frame_at = image.next_frame_at + image.frames[image.frame_index].duration
        self.stats.frames_advanced = self.stats.frames_advanced + 1
        advances = advances + 1
        changed = true
      end
      if not image.finished and advances == #image.frames and now >= image.next_frame_at then
        image.next_frame_at = now + image.frames[image.frame_index].duration
      end
    end
  end
  return changed
end

function KittyGraphics:release_gpu_upload(id, generation, reason)
  local image = self.images[id]
  if image == nil or image.generation ~= generation then return false, "stale-image" end
  self:queue_gpu_release(image, reason or "renderer-release", false)
  return true
end

function KittyGraphics:touch_gpu_upload(id, generation)
  local image = self.images[id]
  if image == nil or image.generation ~= generation or image.gpu_bytes == 0 then return false end
  self:touch(image, true)
  return true
end

function KittyGraphics:take_gpu_releases()
  local releases = self.pending_gpu_releases
  self.pending_gpu_releases = {}
  return releases
end

function KittyGraphics:clear()
  local images = {}
  for _, image in pairs(self.images) do images[#images + 1] = image end
  for _, image in ipairs(images) do self:release_image(image, "reset", false) end
  self.transfer = nil
end

function KittyGraphics:view()
  local images = {}
  for _, image in pairs(self.images) do
    images[#images + 1] = {
      bytes = image.bytes,
      animated = #image.frames > 1,
      format = image.format,
      frame = image.frame_index,
      frames = #image.frames,
      generation = image.generation,
      gpu = image.gpu_bytes == 0 and "unallocated" or "uploaded",
      height = image.height,
      id = image.id,
      plays = image.plays,
      width = image.width,
    }
  end
  table.sort(images, function(left, right) return left.id < right.id end)
  return {
    image_count = #images,
    images = images,
    limits = {
      cpu_bytes = self.max_cpu_bytes,
      decoded_bytes = self.max_decoded_bytes,
      encoded_bytes = self.max_encoded_bytes,
      gpu_bytes = self.max_gpu_bytes,
      images = self.max_images,
      pixels = self.max_pixels,
      transfer_chunks = self.max_transfer_chunks,
    },
    stats = copy_stats(self.stats),
    transfer_open = self.transfer ~= nil,
  }
end

function KittyGraphics:snapshot()
  return self:view()
end

return KittyGraphics
