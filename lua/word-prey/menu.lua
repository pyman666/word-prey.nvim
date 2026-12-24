-- :Prey menu 的三个预设。只覆盖单局参数，不改持久配置。
local M = {}

M.presets = {
  {
    label = "Easy",
    targets = 20,
    reward_ratio = 0,
    bomb_ratio = 0,
    visibility = "always",
  },
  {
    label = "Normal",
    targets = 40,
    reward_ratio = 0,
    bomb_ratio = 0,
    visibility = "always",
  },
  {
    label = "Intense",
    targets = 60,
    reward_ratio = 0,
    bomb_ratio = 0,
    visibility = "near",
    visibility_range = 80,
  },
}

---@param preset table
---@return string
function M.describe(preset)
  return ("%s — %d targets (%s)"):format(preset.label, preset.targets, preset.visibility)
end

return M
