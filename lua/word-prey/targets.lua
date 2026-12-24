-- 目标序列：从文档网格里抽样出 N 个可踩的格，决定顺序与类型。
-- 纯函数：同一个 grid + 同一个 seed 必须得到同一条序列（回放与复现的地基）。
local rng = require("word-prey.rng")

local M = {}

---@class wp.Target
---@field row integer
---@field dcol integer 显示列
---@field kind "goal"|"reward"|"bomb"

---抽一个还没用过的可踩格。行是懒构建的，所以只碰抽到的那一行。
---`rows` 限定行范围（开局第一个目标尽量落在视口内，别让人一上来就对着屏幕外发呆）。
---@param g wp.Grid
---@param gen fun(): integer
---@param used table<string, boolean>
---@param rows? { lo: integer, hi: integer }
---@return { row: integer, dcol: integer }|nil
local function sample(g, gen, used, rows)
  local lo = rows and math.max(1, rows.lo) or 1
  local hi = rows and math.min(g:count(), rows.hi) or g:count()
  if hi < lo then
    return nil
  end
  for _ = 1, 80 do
    local row = rng.range(gen, lo, hi)
    local width = g:width(row)
    if width > 0 then
      local dcol = rng.range(gen, 1, width)
      local key = row .. ":" .. dcol
      if not used[key] and g:targetable(row, dcol) then
        used[key] = true
        return { row = row, dcol = dcol }
      end
    end
  end
  -- 稀疏区域（缩进多、空行多）80 次随机可能全踩空白；确定性遍历兜底，保证当前视口必出目标。
  local total_rows = hi - lo + 1
  local row_off = rng.range(gen, 0, total_rows - 1)
  for dr = 0, total_rows - 1 do
    local row = lo + ((row_off + dr) % total_rows)
    local width = g:width(row)
    if width > 0 then
      local col_off = rng.range(gen, 0, width - 1)
      for dc = 0, width - 1 do
        local dcol = 1 + ((col_off + dc) % width)
        local key = row .. ":" .. dcol
        if not used[key] and g:targetable(row, dcol) then
          used[key] = true
          return { row = row, dcol = dcol }
        end
      end
    end
  end
  return nil
end

---确保一局里至少出现一个某类特殊目标：纯随机的话短局可能一个都没有，
---玩家整局都看不到奖励/炸弹。只在对应比例 > 0 时生效。
local function ensure_kind(out, gen, ratio, kind)
  if ratio <= 0 or #out < 3 then
    return
  end
  for _, t in ipairs(out) do
    if t.kind == kind then
      return
    end
  end
  local idx = rng.range(gen, 2, #out)
  local tries = 0
  while out[idx].kind ~= "goal" and tries < #out do
    idx = (idx % #out) + 1
    if idx == 1 then
      idx = 2
    end
    tries = tries + 1
  end
  out[idx].kind = kind
end

---生成一局的目标序列。第一个一定是普通目标，避免开局就是个炸弹。
---文档里可踩的格不够时返回实际抽到的数量（可能少于 count），一个都没有则报错。
---@param g wp.Grid
---@param gen fun(): integer rng.new 的生成器
---@param opts { count: integer, reward_ratio?: number, bomb_ratio?: number, first_rows?: { lo: integer, hi: integer }, spawn_range?: integer }
---@return wp.Target[] targets
---@return string|nil err
function M.build(g, gen, opts)
  local count = math.max(1, math.floor(tonumber(opts.count) or 1))
  local reward_ratio = tonumber(opts.reward_ratio) or 0
  local bomb_ratio = tonumber(opts.bomb_ratio) or 0
  -- 下一个目标生成在上一个附近：玩家踩中时就在那里，等于「始终在眼前找下一个」。
  -- 0 = 允许出现在文件任何位置（只靠罗盘和边缘箭头）。
  local spawn_range = math.max(0, math.floor(tonumber(opts.spawn_range) or 0))
  local used, out = {}, {}
  for i = 1, count do
    local cell = i == 1 and opts.first_rows and sample(g, gen, used, opts.first_rows) or nil
    if not cell and i > 1 and spawn_range > 0 and out[i - 1] then
      local prev = out[i - 1]
      cell = sample(g, gen, used, { lo = prev.row - spawn_range, hi = prev.row + spawn_range })
    end
    cell = cell or sample(g, gen, used)
    if not cell then
      break
    end
    local kind = "goal"
    if i > 1 then
      local roll = rng.range(gen, 1, 1000) / 1000
      if roll <= reward_ratio then
        kind = "reward"
      elseif roll <= reward_ratio + bomb_ratio then
        kind = "bomb"
      end
    end
    out[#out + 1] = { row = cell.row, dcol = cell.dcol, kind = kind }
  end
  if #out == 0 then
    return {}, "document has no targetable cells (open a file with text in it)"
  end
  ensure_kind(out, gen, reward_ratio, "reward")
  ensure_kind(out, gen, bomb_ratio, "bomb")
  return out
end

return M
