-- docs/CONTROL_API.md, written from kiwi.app.control_schema by script/control-api-docs. test_control_features
-- fails when the file in the repository is not what this returns.
local Schema = require("kiwi.app.control_schema")
local Cli = require("kiwi.app.control_cli")

return function()
  local out = { "# Control API reference", "", "Written by `script/control-api-docs` from `src/kiwi/app/control_schema.lua`; do not edit.",
    "[The User Guide](USER_GUIDE.md#local-workspace-automation) explains how to turn it on and use it.", "", "## Permissions", "" }
  local function add(...) for _, line in ipairs({ ... }) do out[#out + 1] = line end end
  local function cell(text) return (tostring(text):gsub("|", "\\|"):gsub("\n", " ")) end
  add("| Permission | Lets a client |", "| --- | --- |")
  for _, item in ipairs(Schema.permissions) do add("| `" .. item.name .. "` | " .. cell(item.description) .. " |") end
  add("", "## Error codes", "", "| Code | Meaning |", "| --- | --- |")
  for _, item in ipairs(Schema.errors) do add("| `" .. item.name .. "` | " .. cell(item.description) .. " |") end
  add("", "## Actions")
  for _, permission in ipairs(Schema.permissions) do
    add("", "### With `" .. permission.name .. "`")
    for _, action in ipairs(Schema.actions) do
      if action.permission == permission.name then
        add("", "#### `" .. action.name .. "`", "", action.summary, "")
        for _, param in ipairs(action.params) do add("- `" .. param.name .. "` (" .. param.type .. (param.required and ", required" or "") .. "): " .. param.description .. (param.enum and " One of " .. table.concat(param.enum, ", ") .. "." or "")) end
        if #action.params > 0 then add("") end
        add("Returns " .. action.result)
        if not Cli.own_form[action.name] then add("", "```sh", "kiwi ctl NAME " .. Cli.usage(action), "```") end
      end
    end
  end
  add("", "## Events", "", "Every event has `sequence` and `kind`.")
  for _, event in ipairs(Schema.events) do
    add("", "#### `" .. event.name .. "`", "", event.summary)
    if #event.fields > 0 then add("") end
    for _, field in ipairs(event.fields) do add("- `" .. field.name .. "` (" .. field.type .. (field.optional and ", optional" or "") .. "): " .. field.description) end
  end
  return table.concat(out, "\n") .. "\n"
end
