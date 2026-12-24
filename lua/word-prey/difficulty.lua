-- 难度档位：把 :Prey scan 的 1–5 星映射成一局的目标数。
-- 星级来自文件本身（规模、密度、CJK、标点、长行）；`code` / `en` 档会在评级上加减一星。
local M = {}

M.presets = {
  [1] = { targets = 20 },
  [2] = { targets = 30 },
  [3] = { targets = 40 },
  [4] = { targets = 50 },
  [5] = { targets = 60 },
}

---@param stars integer
---@return { stars: integer, targets: integer }
function M.for_stars(stars)
  stars = math.max(1, math.min(5, tonumber(stars) or 1))
  local out = vim.deepcopy(M.presets[stars])
  out.stars = stars
  return out
end

return M
