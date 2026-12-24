local M = {}

-- 光标 → 格子。
-- 玩家按什么键到达的不重要（12j / } / f / G 都行），只关心最后落在哪一格。

---当前 tab 里显示 bufnr 的窗口；当前窗口优先。
---tick 用 session.bufnr 取窗口，statusline 用 statusline_winid：
---两者都不能假设「当前窗口就是游戏窗口」，否则 split / 后台 buffer 会读错光标。
---@param bufnr integer
---@return integer|nil
function M.window_for(bufnr)
  local cur = vim.api.nvim_get_current_win()
  if vim.api.nvim_win_is_valid(cur) and vim.api.nvim_win_get_buf(cur) == bufnr then
    return cur
  end
  local win = vim.fn.bufwinid(bufnr)
  if win and win > 0 and vim.api.nvim_win_is_valid(win) then
    return win
  end
  return nil
end

---@param grid wp.Grid
---@param win? integer 缺省当前窗口
---@return { row: integer, dcol: integer }|nil
function M.cursor_cell(grid, win)
  win = win or vim.api.nvim_get_current_win()
  if not vim.api.nvim_win_is_valid(win) then
    return nil
  end
  local pos = vim.api.nvim_win_get_cursor(win)
  local row, col0 = pos[1], pos[2] -- col0 是 0 起字节列
  local d = grid:dcol(row, col0 + 1)
  if not d then
    return nil
  end
  return { row = row, dcol = d }
end

return M
