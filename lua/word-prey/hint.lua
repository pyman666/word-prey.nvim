-- 视口外方向提示与窗口最右侧常驻徽章定位：
-- 只用 extmark，不写入 buffer。
local M = {}

local NS = vim.api.nvim_create_namespace("word-prey-hint")

---在指定行的窗口最右侧放置高亮徽章：
---普通行与空行优先用原生 right_align（空行、折行均稳定）；
---仅当 nowrap 下该行过长或已水平滚动（right_align 会被裁出窗口右边界）时，
---才切换为 virt_text_win_col 锁死在可见右边缘。
---@param bufnr integer
---@param ns integer
---@param id integer|nil
---@param win integer|nil
---@param row integer 1 起行号
---@param text string
---@param hl_group string
---@param priority? integer
---@param line_width? integer 该行显示列宽
---@param avoid_dcol? integer 目标格 1 起显示列（避免锁列时盖住目标字）
---@return integer extmark_id
function M.set_right_mark(bufnr, ns, id, win, row, text, hl_group, priority, line_width, avoid_dcol)
  -- 末尾留 1 列空白余量，避开贴屏幕右沿的 1 列宽 pane 边框浮窗
  local padded = text .. " "
  local opts = {
    id = id,
    virt_text = { { padded, hl_group } },
    priority = priority or 210,
  }
  if type(win) == "number" and win ~= 0 and vim.api.nvim_win_is_valid(win) and not vim.wo[win].wrap then
    local info = vim.fn.getwininfo(win)[1]
    local text_width = info and ((info.width or 0) - (info.textoff or 0)) or 0
    if text_width > 4 then
      local leftcol = 0
      local ok, view = pcall(vim.api.nvim_win_call, win, vim.fn.winsaveview)
      if ok and type(view) == "table" then
        leftcol = view.leftcol or 0
      end
      local w = vim.fn.strdisplaywidth(padded)
      local lw = line_width or 0
      if leftcol > 0 or (lw + w >= text_width) then
        local col = math.max(0, text_width - w)
        if avoid_dcol then
          local tcol = (avoid_dcol - 1) - leftcol
          if tcol >= col - 1 and tcol < text_width then
            col = math.max(0, tcol - w - 1)
          end
        end
        opts.virt_text_win_col = col
      end
    end
  end
  if opts.virt_text_win_col == nil then
    opts.virt_text_pos = "right_align"
  end
  return vim.api.nvim_buf_set_extmark(bufnr, ns, row - 1, 0, opts)
end

---@param session table
function M.clear(session)
  if session.hint_id then
    pcall(vim.api.nvim_buf_del_extmark, session.bufnr, NS, session.hint_id)
    session.hint_id = nil
  end
end

---@param bufnr integer
function M.clear_buf(bufnr)
  if vim.api.nvim_buf_is_valid(bufnr) then
    pcall(vim.api.nvim_buf_clear_namespace, bufnr, NS, 0, -1)
  end
end

---当目标跳出当前可见屏幕时，直接在「当前光标所在行」的最右侧显示方向 + 距光标行数 + 进度：
---既不会被顶部 treesitter-context 或右下角 Noice 消息浮窗遮挡，视线也无需离开当前行，
---且显示的行数差 `NL` 直接对应 `Nj` / `Nk` 跳转。
---@param session table
---@param win integer
---@param hl_group? string
function M.update(session, win, hl_group)
  if not session.target
    or type(win) ~= "number"
    or win == 0
    or not vim.api.nvim_win_is_valid(win)
    or not vim.api.nvim_buf_is_valid(session.bufnr)
  then
    M.clear(session)
    return
  end
  local top = vim.fn.line("w0", win)
  local bottom = vim.fn.line("w$", win)
  if session.target.row >= top and session.target.row <= bottom then
    M.clear(session)
    return
  end
  local cur_row = vim.api.nvim_win_get_cursor(win)[1]
  local inset = (bottom - top >= 2) and 1 or 0
  local row = math.max(top + inset, math.min(bottom - inset, cur_row))
  local dist = math.abs(session.target.row - cur_row)
  local arrow = session.target.row < top and "▲" or "▼"
  local progress = ("%d/%d"):format(session.index or 1, session.total_targets or 0)
  local text = (" %s %dL · %s "):format(arrow, dist, progress)
  local lw = session.grid and session.grid:width(row) or 0
  session.hint_id = M.set_right_mark(
    session.bufnr,
    NS,
    session.hint_id,
    win,
    row,
    text,
    hl_group or "WordPreyHint",
    210,
    lw
  )
end

return M
