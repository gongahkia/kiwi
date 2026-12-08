local Display = {}

function Display.qualify(requested, first, settled, final)
  if not (first and settled and final) then return nil, "Cocoa display mode could not be sampled at every checkpoint" end
  for _, sample in ipairs({ first, final }) do
    for _, field in ipairs({ "display", "mode_hz", "scale", "pixel_width", "pixel_height", "maximum_hz" }) do
      if sample[field] ~= settled[field] then return nil, "Cocoa display or mode changed during the trial" end
    end
  end
  if settled.mode_hz > 0 and math.abs(settled.mode_hz - requested) > 0.75 then
    return nil, string.format("Cocoa display mode is %.3f Hz, requested %.3f Hz", settled.mode_hz, requested)
  end
  return {
    mode_hz = settled.mode_hz > 0 and settled.mode_hz or nil,
    maximum_hz = settled.maximum_hz > 0 and settled.maximum_hz or nil,
    pixel_width = settled.pixel_width > 0 and settled.pixel_width or nil,
    pixel_height = settled.pixel_height > 0 and settled.pixel_height or nil,
    backing_scale = settled.scale,
    rate_source = settled.mode_hz > 0 and "coregraphics-mode" or "requested-mode-unreported",
  }
end

return Display
