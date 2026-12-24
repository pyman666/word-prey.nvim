-- 文档难度评估：给 :Prey scan 用的纯函数。
-- 只读文本，不改 buffer；结果只用于展示，不会写进任何状态。
local M = {}

local grid = require("word-prey.grid")

local function clamp(x)
  if x < 0 then
    return 0
  end
  if x > 1 then
    return 1
  end
  return x
end

---@class wp.Scan
---@field stars integer 1..5
---@field score number 0..1（未叠加 profile）
---@field lines integer
---@field cells integer 总显示列数
---@field density number 非空白字符占比
---@field cjk number 宽字符额外占格占比
---@field punct number ASCII 标点占比
---@field longline number 超过 120 列的行占比

---@param lines string[]
---@param opts? { tabstop?: integer, vartabstop?: string, profile?: string }
---@return wp.Scan
function M.rate(lines, opts)
  opts = opts or {}
  local n = #lines
  local total_cells, total_chars = 0, 0
  local nonblank, punct, wide, long = 0, 0, 0, 0

  for _, line in ipairs(lines) do
    local cells = grid.line_width(line, opts.tabstop, opts.vartabstop)
    local chars = vim.fn.strchars(line)
    total_cells = total_cells + cells
    total_chars = total_chars + chars
    if cells > 120 then
      long = long + 1
    end
    -- 非空白字符：按 codepoint 数（去掉空白后 strchars）
    local nonspace = line:gsub("%s+", "")
    nonblank = nonblank + vim.fn.strchars(nonspace)
    -- ASCII 标点：Lua %p 只认 ASCII，UTF-8 高位字节不会被算进来
    local no_punct = line:gsub("%p", "")
    punct = punct + (#line - #no_punct)
    if cells > chars then
      wide = wide + (cells - chars)
    end
  end

  local size = clamp((n - 100) / 2900)
  local density = total_chars > 0 and (nonblank / total_chars) or 0
  local cjk = total_chars > 0 and (wide / total_chars) or 0
  local punct_ratio = total_chars > 0 and (punct / total_chars) or 0
  local longline = n > 0 and (long / n) or 0

  local score = 0.30 * size
    + 0.25 * clamp(density)
    + 0.20 * clamp(cjk)
    + 0.15 * clamp(punct_ratio)
    + 0.10 * clamp(longline)
  score = clamp(score)

  local stars = 1 + math.floor(4 * score + 1e-9)
  if opts.profile == "code" then
    stars = stars + 1
  elseif opts.profile == "en" then
    stars = stars - 1
  end
  stars = math.max(1, math.min(5, stars))

  return {
    stars = stars,
    score = score,
    lines = n,
    cells = total_cells,
    density = density,
    cjk = cjk,
    punct = punct_ratio,
    longline = longline,
  }
end

return M
