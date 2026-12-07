local Assert = require("tests.assert")
local Base64 = require("kiwi.terminal.base64")
local KittyGraphics = require("kiwi.terminal.kitty_graphics")
local Parser = require("kiwi.terminal.parser")
local Snapshot = require("kiwi.terminal.snapshot")
local State = require("kiwi.terminal.state")

local png = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABAQMAAAAl21bKAAAAA1BMVEX/AAAZ4gk3AAAACklEQVQI12NgAAAAAgAB4iG8MwAAAABJRU5ErkJggg=="

local function transfer(id, data, more)
  return string.format("a=t,i=%d,s=1,v=1,f=100,t=d,m=%d;%s", id, more or 0, data)
end

local function frame(payload)
  return "\27_G" .. payload .. "\27\\"
end

local function apply(cache, id)
  local result = cache:apply(transfer(id, png))
  Assert.truthy(result.ok, result.reason)
end

local function snapshot_with_chunks(input, chunks)
  local state = State.new(4, 1)
  local parser = Parser.new(state)
  local offset = 1
  for _, count in ipairs(chunks) do
    parser:feed(input:sub(offset, offset + count - 1))
    offset = offset + count
  end
  if offset <= #input then parser:feed(input:sub(offset)) end
  parser:finish()
  return Snapshot.encode(state)
end

return {
  kitty_graphics_streams_large_raw_previews_and_rejects_incomplete_replacements = function()
    local cache = KittyGraphics.new()
    local chunk = ("/wAA"):rep(1024)
    Assert.truthy(cache:apply("a=t,i=9,f=24,s=512,v=768,m=1;" .. chunk).ok)
    for _ = 2, 384 do Assert.truthy(cache:apply("m=1;" .. chunk).ok) end
    Assert.equal(cache:image_count(), 0)
    Assert.truthy(cache:apply("m=0").ok)
    local preview = assert(cache:upload_descriptor(9))
    Assert.equal(preview.pixels, ("\255\0\0\255"):rep(512 * 768))
    Assert.truthy(cache:apply("a=t,i=9,f=32,s=1,v=1,m=1;AAE").ok)
    Assert.equal(cache:apply("m=0;CPw=A").reason, "invalid-base64")
    Assert.equal(assert(cache:upload_descriptor(9)).generation, preview.generation)
  end,
  kitty_graphics_feature_queries_leave_chunked_transfers_untouched = function()
    local state = State.new(4, 2, { cell_width = 1, cell_height = 1 })
    local parser = Parser.new(state)
    parser:feed(frame("a=T,U=1,i=9,q=2,f=24,s=1,v=1,m=1;/wAA"))
    parser:feed(frame("a=q,i=10,e=T,U=1,C=1") .. frame("a=q,i=11,e=f,U=1") .. "\27[c")
    Assert.truthy(state.kitty_graphics:view().transfer_open)
    local replies = state:pop_responses()
    Assert.equal(replies[1], frame("i=10,e=T,C=1,U=1;OK"))
    Assert.equal(replies[2], frame("i=11;OK"))
    Assert.truthy(replies[3]:match("^\27%[%?"))
    parser:feed(frame("m=0"))
    Assert.equal(state.kitty_placements.virtual_count, 1)
    Assert.equal(#state:kitty_placements_view().placements, 0)
    Assert.equal(#state:pop_responses(), 0)

    local disabled = State.new(4, 2, { kitty_graphics = { unicode_placeholders = false } })
    Parser.new(disabled):feed(frame("a=q,i=12,e=T,U=1"))
    Assert.equal(disabled:pop_responses()[1], frame("i=12,e=T;OK"))
  end,
  kitty_graphics_displays_anonymous_chafa_stream_at_the_final_chunk_cursor = function()
    local state = State.new(8, 4, { cell_width = 10, cell_height = 20 })
    local parser = Parser.new(state)
    parser:feed("history" .. frame("a=T,f=24,s=300,v=1,c=2,r=2,m=1,q=2"))
    parser:feed(frame("m=1;/wAA"):rep(300) .. "\27[4;3H")
    Assert.equal(#state:kitty_placements_view().placements, 0)
    parser:feed(frame("m=0"))
    local placement = state:kitty_placements_view().placements[1]
    Assert.equal(placement.column, 2)
    Assert.equal(placement.rows[1].row, 2)
    Assert.equal(placement.rows[2].row, 3)
    Assert.equal(state.cursor.column, 4)
    Assert.equal(state.cursor.row, 3)
    Assert.equal(state.scrollback:size(), 1)
    Assert.equal(#state:pop_responses(), 0)
    parser:feed(frame("a=d,d=a,q=2"))
    Assert.equal(#state:kitty_placements_view().placements, 0)
    parser:feed(frame("a=T,f=32,s=1,v=1,C=1,q=2;/wAA/w=="))
    Assert.equal(state.kitty_graphics:view().image_count, 2)
    parser:feed(frame("a=d,d=A"))
    Assert.equal(state.kitty_graphics:view().image_count, 1)
  end,
  kitty_graphics_displays_icat_chunks_and_unpadded_png_without_moving_the_cursor = function()
    local state = State.new(8, 4, { cell_width = 10, cell_height = 20 })
    local parser = Parser.new(state)
    local chunk = ("AQID"):rep(32 * 1024)
    local first = frame("a=T,q=2,i=41,C=1,s=128,v=192,m=1;" .. chunk)
    for index = 1, #first, 4096 do parser:feed(first:sub(index, index + 4095)) end
    Assert.equal(state.kitty_graphics:view().image_count, 0)
    parser:feed(frame("a=T,q=2") .. "\27[2;3H" .. frame("a=T,q=2,f=100,C=1,X=3,Y=5;" .. png:gsub("=+$", "")))
    Assert.equal(state.kitty_graphics:view().image_count, 2)
    Assert.equal(assert(state.kitty_graphics:upload_descriptor(41)).frame_bytes, 128 * 192 * 4)
    Assert.equal(#state:kitty_placements_view().placements, 2)
    Assert.equal(state:kitty_placements_view().placements[2].draw.x, 0.3)
    Assert.equal(state:kitty_placements_view().placements[2].draw.y, 0.25)
    Assert.equal(state.cursor.column, 2)
    Assert.equal(state.cursor.row, 1)
    Assert.equal(#state:pop_responses(), 0)
    parser:feed(frame("a=T,q=1,i=41,s=1,v=1,m=1;/wAA/w=="))
    parser:feed(frame("m=1;" .. chunk .. ("A"):rep(300)) .. frame("m=0"))
    Assert.equal(state.kitty_graphics:view().transfer_open, false)
    Assert.equal(assert(state.kitty_graphics:upload_descriptor(41)).frame_bytes, 128 * 192 * 4)
    Assert.equal(state:pop_responses()[1], frame("i=41;EINVAL:apc-limit"))
  end,
  kitty_graphics_quiet_display_keeps_named_image_on_invalid_replacement = function()
    local state = State.new(8, 4, { cell_width = 10, cell_height = 20 })
    local parser = Parser.new(state)
    parser:feed(frame("a=T,i=10,p=3,C=1,q=1,s=1,v=1;/wAA/w==")
      .. frame("a=T,i=10,p=3,C=8,q=1,s=1,v=1;AAEA/w==")
      .. frame("a=p,i=12,p=3,C=1,c=1,r=1,q=2"))
    local replies = state:pop_responses()
    Assert.equal(#replies, 1)
    Assert.equal(replies[1], frame("i=10,p=3;EINVAL:unsupported-cursor-policy"))
    Assert.equal(assert(state.kitty_graphics:upload_descriptor(10)).pixels, "\255\0\0\255")
    Assert.equal(#state:kitty_placements_view().placements, 1)
  end,
  kitty_graphics_decodes_a_real_bounded_png_without_mutating_text = function()
    local state = State.new(4, 1)
    local parser = Parser.new(state)
    parser:feed("A" .. frame(transfer(7, png)) .. "B")
    parser:finish()

    Assert.equal(state:get(0, 0).glyph, "A")
    Assert.equal(state:get(1, 0).glyph, "B")
    local view = state.kitty_graphics:view()
    Assert.equal(view.image_count, 1)
    Assert.equal(view.images[1].id, 7)
    Assert.equal(view.images[1].width, 1)
    Assert.equal(view.images[1].height, 1)
    Assert.equal(view.images[1].bytes, 4)
    Assert.equal(view.images[1].gpu, "unallocated")
    Assert.equal(view.stats.decoded, 1)

    local snapshot = Snapshot.encode(state)
    Assert.equal(snapshot:find(png, 1, true), nil)
    Assert.equal(Snapshot.value(state).kitty_graphics.images[1].pixels, nil)
  end,
  kitty_graphics_transfer_is_chunk_boundary_invariant = function()
    local input = frame(transfer(1, png))
    local whole = snapshot_with_chunks(input, { #input })
    for split = 1, #input - 1 do
      Assert.equal(snapshot_with_chunks(input, { split, #input - split }), whole, "split " .. split)
    end
  end,
  kitty_graphics_accumulates_continuations_before_decode = function()
    local cache = KittyGraphics.new()
    local split = 23
    Assert.truthy(cache:apply(transfer(4, png:sub(1, split), 1)).ok)
    Assert.equal(cache:view().image_count, 0)
    Assert.truthy(cache:apply("m=0;" .. png:sub(split + 1)).ok)
    local view = cache:view()
    Assert.equal(view.image_count, 1)
    Assert.equal(view.images[1].id, 4)
    Assert.equal(view.stats.transfers_completed, 1)
  end,
  kitty_graphics_rejects_malformed_and_over_limit_payloads_before_cache_mutation = function()
    local cache = KittyGraphics.new({ max_encoded_bytes = 8 })
    local oversized = cache:apply(transfer(1, png))
    Assert.equal(oversized.ok, false)
    Assert.equal(oversized.reason, "encoded-limit")
    Assert.equal(cache:view().image_count, 0)

    local malformed = KittyGraphics.new()
    local result = malformed:apply(transfer(2, "!!!!"))
    Assert.equal(result.ok, false)
    Assert.equal(result.reason, "invalid-base64")
    Assert.equal(malformed:view().image_count, 0)

    local corrupt_bytes = Base64.decode(png)
    corrupt_bytes = corrupt_bytes:sub(1, 56) .. string.char(0) .. corrupt_bytes:sub(58)
    result = malformed:apply(transfer(2, Base64.encode(corrupt_bytes)))
    Assert.equal(result.ok, false)
    Assert.equal(result.reason, "png-decode")
    Assert.equal(malformed:view().image_count, 0)

    local dimensions = malformed:apply("a=t,i=2,s=9000,v=1,f=100,t=d,m=0;" .. png)
    Assert.equal(dimensions.ok, false)
    Assert.equal(dimensions.reason, "invalid-dimensions")
    Assert.equal(malformed:view().image_count, 0)

    local chunked = KittyGraphics.new({ max_transfer_chunks = 1 })
    Assert.truthy(chunked:apply(transfer(3, "AAAA", 1)).ok)
    result = chunked:apply("m=0;AAAA")
    Assert.equal(result.ok, false)
    Assert.equal(result.reason, "chunk-limit")
    Assert.equal(chunked:view().transfer_open, false)
  end,
  kitty_graphics_evicts_and_releases_cpu_and_gpu_entries_deterministically = function()
    local cache = KittyGraphics.new({
      max_cpu_bytes = 8,
      max_decoded_bytes = 4,
      max_gpu_bytes = 4,
      max_images = 2,
    })
    apply(cache, 1)
    apply(cache, 2)
    local first = assert(cache:upload_descriptor(1))
    Assert.truthy(cache:register_gpu_upload(first.id, first.generation, first.bytes))
    local second = assert(cache:upload_descriptor(2))
    Assert.truthy(cache:register_gpu_upload(second.id, second.generation, second.bytes))
    local releases = cache:take_gpu_releases()
    Assert.equal(#releases, 1)
    Assert.equal(releases[1].id, 1)
    Assert.equal(releases[1].reason, "gpu-evicted")

    apply(cache, 3)
    local view = cache:view()
    Assert.equal(view.image_count, 2)
    Assert.equal(view.images[1].id, 2)
    Assert.equal(view.images[2].id, 3)
    Assert.equal(view.stats.evicted, 1)
    Assert.equal(view.stats.cpu_bytes, 8)

    cache:clear()
    view = cache:view()
    Assert.equal(view.image_count, 0)
    Assert.equal(view.stats.cpu_bytes, 0)
    Assert.equal(view.stats.gpu_bytes, 0)
    releases = cache:take_gpu_releases()
    Assert.equal(#releases, 1)
    Assert.equal(releases[1].id, 2)
    Assert.equal(releases[1].reason, "reset")
  end,
  kitty_graphics_query_reports_a_bounded_status_without_storing_an_image = function()
    local state = State.new(4, 1)
    local parser = Parser.new(state)
    parser:feed(frame("a=q,i=9,s=1,v=1,f=100,t=d,m=0;" .. png))
    parser:finish()
    Assert.equal(state.kitty_graphics:view().image_count, 0)
    Assert.equal(state:pop_responses()[1], "\27_Gi=9;OK\27\\")
  end,
  kitty_graphics_answers_the_standard_rgb_probe_before_device_attributes = function()
    local state = State.new(4, 1)
    Parser.new(state):feed(frame("i=31,s=1,v=1,a=q,t=d,f=24,S=3;AAAA") .. "\27[c")
    local responses = state:pop_responses()
    Assert.equal(#responses, 2)
    Assert.equal(responses[1], "\27_Gi=31;OK\27\\")
    Assert.truthy(responses[2]:match("^\27%[%?"))
    Assert.equal(state.kitty_graphics:view().image_count, 0)
  end,
  kitty_graphics_stores_chunked_rgb_and_default_rgba_with_exact_channels = function()
    local cache = KittyGraphics.new()
    Assert.truthy(cache:apply("a=t,i=1,s=2,v=1,f=24,m=1;AAEC").ok)
    Assert.equal(cache:view().image_count, 0)
    Assert.truthy(cache:apply("m=0;AwQF").ok)
    local rgb = assert(cache:upload_descriptor(1))
    Assert.equal(rgb.pixels, string.char(0, 1, 2, 255, 3, 4, 5, 255))
    Assert.equal(rgb.frame_bytes, 8)

    Assert.truthy(cache:apply("a=t,i=2,s=1,v=1;AAECPw==").ok)
    Assert.equal(assert(cache:upload_descriptor(2)).pixels, string.char(0, 1, 2, 63))
    Assert.equal(cache:view().stats.cpu_bytes, 12)
    local result = cache:apply("a=t,i=2,s=2,v=1,f=32;AAECPw==")
    Assert.equal(result.reason, "raw-pixel-length")
    Assert.equal(assert(cache:upload_descriptor(2)).pixels, string.char(0, 1, 2, 63))
  end,
  kitty_graphics_rejects_invalid_raw_queries_with_a_bounded_reply = function()
    local cache = KittyGraphics.new({ max_pixels = 1 })
    for _, case in ipairs({
      { "a=q,i=17,s=1,v=1,f=24;AAECPw==", "raw-pixel-length" },
      { "a=q,i=17,s=2,v=1,f=24;AAECAwQF", "decoded-limit" },
      { "a=q,i=17,s=1,v=1,f=24,t=s;AAAA", "unsupported-format" },
    }) do
      local result = cache:apply(case[1])
      Assert.equal(result.reason, case[2])
      Assert.equal(result.response, "\27_Gi=17;ERR:" .. case[2] .. "\27\\")
    end
    Assert.equal(cache:view().image_count, 0)
  end,
}
