local M = {}

-- 罗盘：目标在屏幕外时，这是你唯一的方向情报。
-- 形态尽量短：`↑ 268L ←`（上 268 行、在左边）。

---@param cursor { row: integer, dcol: integer }|nil
---@param target { row: integer, dcol: integer }
---@return string
function M.compass(cursor, target)
  if not cursor or not target then
    return ""
  end
  local dr = target.row - cursor.row
  local dc = target.dcol - cursor.dcol
  local parts = {}
  if dr ~= 0 then
    parts[#parts + 1] = (dr < 0 and "↑" or "↓") .. math.abs(dr) .. "L"
  end
  if dc ~= 0 then
    parts[#parts + 1] = dc < 0 and "←" or "→"
  end
  if #parts == 0 then
    return "◎"
  end
  return table.concat(parts, " ")
end

return M
