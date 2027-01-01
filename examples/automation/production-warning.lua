-- For `script = ` in the configuration: says PRODUCTION in the title while the active pane is in a folder with
-- "prod" in its name.
kiwi.on("cwd-changed", function(event)
  local folder = (event.cwd or ""):lower()
  kiwi.status(folder:find("prod", 1, true) and "⚠ PRODUCTION" or nil, { name = "production", pane_id = event.pane_id })
end)
