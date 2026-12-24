local M = {}

M.defaults = {
  -- 一局的目标数。"auto" 用 :Prey scan 的星级（1★ 20 … 5★ 60）；给数字则固定。
  targets = "auto",
  -- 目标类型比例：第一个目标永远是普通目标，其余按比例分配。
  -- 奖励格扣减总用时，炸弹格增加总用时（踩中后照常清掉，不会中断本局）。
  reward_ratio = 0,
  bomb_ratio = 0,
  reward_ms = 5000,
  bomb_ms = 10000,
  -- 目标高亮：always / near（光标 ±N 行内才亮）/ pulse（亮灭交替）
  visibility = "always",
  visibility_range = 100,
  -- 目标在视口外时，在可见区域上/下边显示方向 + 距离
  edge_arrows = true,
  -- pulse 档：亮多久 / 灭多久
  pulse_on_ms = 200,
  pulse_off_ms = 400,
  -- 下一个目标生成在上一个的 ±N 行内（踩中时人就在那里，等于始终在眼前）；
  -- 0 = 允许出现在文件任何位置，只靠罗盘和边缘箭头找。
  spawn_range = 25,
  -- 新目标出现时闪烁多久（0 = 不闪）
  flash_ms = 1200,
  -- 开局倒数秒数（0 = 不倒数）
  countdown = 3,
  -- 踩过的目标留一个暗色标记，看得到自己清到了哪
  show_done = true,
  -- 超过这个行数拒绝开局
  max_lines = 20000,
  -- 单行超过这个显示列数拒绝开局（每个显示列都会建一个 cell 表）
  max_line_width = 20000,
  -- 全文件显示格总数上限：抽到的行会整行建 cell 表，单行上限拦不住多行叠加
  max_cells = 1000000,
  -- 星级修正：off 用原始星级，auto 同 off，code / en 在评级上加减一星
  difficulty = "off", -- "off" | "auto" | "code" | "en"
  -- 覆盖内置高亮：hl = { WordPreyTarget = { fg = "#ff0000" } }
  hl = {},
}

M.options = vim.deepcopy(M.defaults)
M.setup_done = false

function M.setup(opts)
  opts = opts or {}
  M.options = vim.tbl_deep_extend("force", vim.deepcopy(M.defaults), opts)
  M.setup_done = true
end

---配置类型/范围校验。`start()` 之前调用，避免字符串配置在 timer 里抛错。
---@return boolean ok
---@return string|nil err
function M.validate()
  local o = M.options

  local function number(key, min, integer)
    local v = o[key]
    if type(v) ~= "number" or v ~= v then
      return nil, ("%s must be a number"):format(key)
    end
    if integer and v % 1 ~= 0 then
      return nil, ("%s must be an integer"):format(key)
    end
    if min ~= nil and v < min then
      return nil, ("%s must be >= %s"):format(key, tostring(min))
    end
    return true
  end

  local checks = {
    { "reward_ratio", 0, false },
    { "bomb_ratio", 0, false },
    { "reward_ms", 0, false },
    { "bomb_ms", 0, false },
    { "visibility_range", 0, true },
    { "pulse_on_ms", 0, false },
    { "pulse_off_ms", 0, false },
    { "spawn_range", 0, true },
    { "flash_ms", 0, false },
    { "countdown", 0, true },
    { "max_lines", 100, true },
    { "max_line_width", 100, true },
    { "max_cells", 1000, true },
  }
  for _, c in ipairs(checks) do
    local ok, err = number(c[1], c[2], c[3])
    if not ok then
      return nil, err
    end
  end

  if type(o.targets) == "string" then
    if o.targets ~= "auto" then
      return nil, "targets must be 'auto' or a positive integer"
    end
  elseif type(o.targets) ~= "number" or o.targets % 1 ~= 0 or o.targets < 1 then
    return nil, "targets must be 'auto' or a positive integer"
  end
  if o.reward_ratio + o.bomb_ratio > 1 then
    return nil, "reward_ratio + bomb_ratio must be <= 1"
  end
  if not ({ always = true, near = true, pulse = true })[o.visibility] then
    return nil, "visibility must be 'always', 'near' or 'pulse'"
  end
  if type(o.edge_arrows) ~= "boolean" then
    return nil, "edge_arrows must be true or false"
  end
  if type(o.show_done) ~= "boolean" then
    return nil, "show_done must be true or false"
  end
  if not ({ off = true, auto = true, code = true, en = true })[o.difficulty] then
    return nil, "difficulty must be 'off', 'auto', 'code' or 'en'"
  end
  if type(o.hl) ~= "table" then
    return nil, "hl must be a table of highlight specs"
  end
  for name, spec in pairs(o.hl) do
    if type(spec) ~= "table" then
      return nil, ("hl.%s must be a table"):format(tostring(name))
    end
    if spec.link ~= nil and type(spec.link) ~= "string" then
      return nil, ("hl.%s.link must be a string"):format(tostring(name))
    end
  end
  return true
end

return M
