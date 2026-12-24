local M = {}

-- 文档 -> 显示格网格。
-- 坐标统一写成 { row, dcol }：row 从 1 起，dcol 是「显示列」（1 起），不是字节列。
-- 必须按显示列算，否则 CJK 一个字跳 3 格、tab 跳 8 格，路线在视觉上会断成锯齿。
--
-- 宽字符占 2 格：第 1 格是真的字符，第 2 格是占位格（cont = true，光标进不去，不能当目标）。
-- tab 按 'tabstop' 展开成 n 格，同样只有第 1 格是真的。

---@class wp.Cell
---@field ch string      该格代表的字符（占位格为 ""）
---@field bcol integer   起始字节列（1 起）
---@field bend integer   结束字节列（含）
---@field w integer      该字符占几格
---@field cont boolean   是否为宽字符 / tab 的后续占位格

---解析 `'vartabstop'`：值是逐个 tab 的增量，转成绝对停靠列。
---例："4,8" => 停靠列 4、12、20…（最后一个增量重复）。
---@param spec? string
---@return number[]|nil stops
---@return integer|nil last_step
local function parse_vartabstop(spec)
  if type(spec) ~= "string" or spec == "" then
    return nil
  end
  local stops, acc, last = {}, 0, 0
  for n in spec:gmatch("%d+") do
    local step = tonumber(n)
    if step and step > 0 then
      acc = acc + step
      stops[#stops + 1] = acc
      last = step
    end
  end
  if #stops == 0 then
    return nil
  end
  return stops, last
end

---tab 在当前显示列 width 处要前进几格
local function tab_advance(width, tabstop, stops, last)
  if stops then
    for i = 1, #stops do
      if stops[i] > width then
        return stops[i] - width
      end
    end
    local next_stop = stops[#stops]
    while next_stop <= width do
      next_stop = next_stop + last
    end
    return next_stop - width
  end
  return tabstop - (width % tabstop)
end

---一个字符在当前显示列要占几格（tab 依赖列宽；组合字符为 0）
local function char_width(ch, width, tabstop, stops, last)
  if ch == "\t" then
    return tab_advance(width, tabstop, stops, last)
  end
  local w = vim.fn.strdisplaywidth(ch)
  -- strdisplaywidth() 对单独的组合字符返回 1；和普通字符拼起来才知道它是零宽。
  -- 只对多字节字符做这次判断，ASCII 不付这个开销。
  if w > 0 and #ch > 1 and vim.fn.strdisplaywidth("a" .. ch) == 1 then
    w = 0
  end
  return w
end

---一行文本拆成显示格
---@param line string
---@param tabstop? integer
---@param vartabstop? string
---@return wp.Cell[] cells  下标即 dcol
---@return integer width
function M.line_cells(line, tabstop, vartabstop)
  tabstop = tabstop or 8
  local stops, last = parse_vartabstop(vartabstop)
  local cells, width = {}, 0
  local pos = vim.str_utf_pos(line)
  for k = 1, #pos do
    local b = pos[k]
    local e = (pos[k + 1] or (#line + 1)) - 1
    local ch = line:sub(b, e)
    local w = char_width(ch, width, tabstop, stops, last)
    if w <= 0 then
      -- 组合字符 / 零宽字符：并进前一个真实字符（宽字符的 cont 占位格要跳过），不占列
      local i = #cells
      while i > 1 and cells[i].cont do
        i = i - 1
      end
      if i >= 1 then
        cells[i].bend = e
      end
    else
      for i = 1, w do
        cells[width + i] = {
          ch = i == 1 and ch or "",
          bcol = b,
          bend = e,
          w = w,
          cont = i > 1,
        }
      end
      width = width + w
    end
  end
  return cells, width
end

---只算一行占几格，不建 cell 表（scan / 长行检查用）。
---@param line string
---@param tabstop? integer
---@param vartabstop? string
---@return integer
function M.line_width(line, tabstop, vartabstop)
  tabstop = tabstop or 8
  local stops, last = parse_vartabstop(vartabstop)
  local width = 0
  local pos = vim.str_utf_pos(line)
  for k = 1, #pos do
    local b = pos[k]
    local e = (pos[k + 1] or (#line + 1)) - 1
    local w = char_width(line:sub(b, e), width, tabstop, stops, last)
    if w > 0 then
      width = width + w
    end
  end
  return width
end

---@class wp.Grid
---@field bufnr integer
---@field tabstop integer
---@field vartabstop? string
---@field ambiwidth string
---@field lines string[]
---@field _rows table<integer, { cells: wp.Cell[], width: integer }>
---@field _count integer

---@param bufnr integer
---@param opts? { tabstop?: integer, vartabstop?: string, max_line_width?: integer, max_cells?: integer, allow?: fun(row: integer, cell: wp.Cell): boolean }
---@return wp.Grid|nil grid
---@return string|nil err
function M.new(bufnr, opts)
  opts = opts or {}
  local tabstop = opts.tabstop or vim.bo[bufnr].tabstop or 8
  local vartabstop = opts.vartabstop
  if vartabstop == nil then
    vartabstop = vim.bo[bufnr].vartabstop
  end
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)

  -- 行数是粗限制，单行宽度是内存杀手，但只限单行也拦不住多行叠加：
  -- 路线走过的行会整行建 cell 表。所以同时限制单行宽度与全文件显示格总数。
  -- 宽度必须按 opts 的 tabstop/vartabstop 算，和真正拆格时一致。
  local max_width = opts.max_line_width
  local max_cells = opts.max_cells
  if max_width or max_cells then
    local total = 0
    for i, line in ipairs(lines) do
      local w
      -- 纯可打印 ASCII 的显示宽度就是字节数；tab / 控制字符 / 宽字符按真实列宽算
      if line:find("[^\32-\126]") then
        w = M.line_width(line, tabstop, vartabstop)
      else
        w = #line
      end
      if max_width and w > max_width then
        return nil,
          ("line %d is too wide: %d columns (limit %d); split the line or raise max_line_width"):format(
            i,
            w,
            max_width
          )
      end
      if max_cells then
        total = total + w
        if total > max_cells then
          return nil,
            ("document is too large to map: over %d display cells (limit max_cells = %d); raise max_cells or play a smaller file"):format(
              total,
              max_cells
            )
        end
      end
    end
  end

  local self = setmetatable({
    bufnr = bufnr,
    tabstop = tabstop,
    vartabstop = vartabstop,
    ambiwidth = vim.o.ambiwidth,
    lines = lines,
    _rows = {},
    _allow = opts.allow,
  }, { __index = M })
  self._count = #self.lines
  return self
end

function M:count()
  return self._count
end

-- 行是懒构建的：只有走到过的行才真正拆成格子。
-- 2400 行 × 80 列的网格如果全量展开，光小表就要几十 MB，没必要。
function M:row(r)
  local cached = self._rows[r]
  if cached then
    return cached
  end
  local cells, width = M.line_cells(self.lines[r] or "", self.tabstop, self.vartabstop)
  cached = { cells = cells, width = width }
  self._rows[r] = cached
  return cached
end

function M:width(r)
  return self:row(r).width
end

---@return wp.Cell|nil
function M:cell(r, dcol)
  return self:row(r).cells[dcol]
end

---字节列 -> 显示列（落在宽字符第二格时返回该字符的起始格）
---cells 按 bcol 递增且区间不重叠，所以二分；这个函数在每次 CursorMoved 和每个
---tick 里都会被调用，长行上线性扫整行没必要。
---@return integer|nil
function M:dcol(r, bcol)
  local cells = self:row(r).cells
  local lo, hi = 1, #cells
  while lo <= hi do
    local mid = math.floor((lo + hi) / 2)
    local c = cells[mid]
    if bcol < c.bcol then
      hi = mid - 1
    elseif bcol > c.bend then
      lo = mid + 1
    else
      -- 命中区间。宽字符的占位格与首格共享 bcol/bend，退回首格。
      while mid > 1 and cells[mid].cont do
        mid = mid - 1
      end
      return mid
    end
  end
  return nil
end

---这一格能不能当目标：真实字符、非空白、非占位格、未被 conceal/overlay 遮挡
---@return boolean
function M:targetable(r, dcol)
  local c = self:row(r).cells[dcol]
  if not (c ~= nil and not c.cont and c.ch ~= "" and c.ch:match("%S") ~= nil) then
    return false
  end
  if self._allow and not self._allow(r, c) then
    return false
  end
  return true
end

return M
