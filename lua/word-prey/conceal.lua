-- 过滤被 conceal 隐藏或被渲染插件（如 render-markdown.nvim）overlay 覆盖的字符格，
-- 避免猎物落在屏幕上看不到原字符的语法标记（如 ```、**、`、[text](url) 的 url、表格线等）上。
local M = {}

local MD_FILETYPES = {
  markdown = true,
  ["markdown.mdx"] = true,
  mdx = true,
  rmd = true,
  quarto = true,
  Avante = true,
  codecompanion = true,
}

local function is_markdown(bufnr)
  local ft = vim.bo[bufnr].filetype or ""
  if MD_FILETYPES[ft] then
    return true
  end
  local ok, lang = pcall(vim.treesitter.language.get_lang, ft)
  return ok and lang == "markdown"
end

local function mark_range(blocked, s, e)
  for b = s, e do
    blocked[b] = true
  end
end

---扫描整篇 Markdown 的围栏代码块与 YAML frontmatter 范围。
local function scan_md_blocks(lines)
  local skip_line = {}
  local in_code = {}
  local i = 1

  if lines[1] and lines[1]:match("^---%s*$") then
    local close_at = nil
    for j = 2, math.min(#lines, 80) do
      if lines[j]:match("^---%s*$") or lines[j]:match("^%.%.%.%s*$") then
        close_at = j
        break
      end
    end
    if close_at then
      for j = 1, close_at do
        skip_line[j] = true
      end
      i = close_at + 1
    end
  end

  local fence_ch, fence_len = nil, 0
  while i <= #lines do
    local line = lines[i]
    local marks = line:match("^%s*([`~]+)")
    if marks and #marks >= 3 and marks:sub(1, 1):rep(#marks) == marks then
      local ch = marks:sub(1, 1)
      if not fence_ch then
        fence_ch, fence_len = ch, #marks
        skip_line[i] = true
      elseif ch == fence_ch and #marks >= fence_len and line:match("^%s*[`~]+%s*$") then
        fence_ch, fence_len = nil, 0
        skip_line[i] = true
      else
        in_code[i] = true
      end
    elseif fence_ch then
      in_code[i] = true
    end
    i = i + 1
  end

  return skip_line, in_code
end

---计算单行 Markdown 正文中不可作为目标的字节位置（true 表示整行跳过）。
---@param line string
---@return boolean|table<integer, boolean>
local function mask_md_prose_line(line)
  if line == "" then
    return true
  end
  -- Setext 标题下划线 / 分割线 / 表格分隔行 / 引用链接定义 / 单行 HTML 注释
  if line:match("^%s*=+%s*$") or line:match("^%s*%-+%s*$") then
    return true
  end
  local stripped = line:gsub("%s+", "")
  if #stripped >= 3 and (stripped:match("^%-+$") or stripped:match("^%*+$") or stripped:match("^_+$")) then
    return true
  end
  if line:find("|", 1, true) and line:find("-", 1, true) and line:match("^[%s|:%-]+$") then
    return true
  end
  if line:match("^%s*%[[^%]]+%]:%s+%S") then
    return true
  end
  if line:match("^%s*<!%-%-.-%-%->%s*$") then
    return true
  end

  local blocked = {}

  -- 行首前缀：引用 >、GitHub Alert [!NOTE]、标题 ###、无序/有序列表、任务复选框 - [x]
  local p = 1
  while p <= #line do
    local _, e = line:find("^%s*>+%s*", p)
    if e then
      p = e + 1
    else
      break
    end
  end
  local _, alert_e = line:find("^%[![%a_]+%]%s*", p)
  if alert_e then
    p = alert_e + 1
  end
  local _, h_e = line:find("^#+%s+", p)
  if not h_e then
    _, h_e = line:find("^#+%s*$", p)
  end
  if h_e then
    p = h_e + 1
  else
    local _, l_e = line:find("^[%-%*%+]%s+%[[^%]]%]%s+", p)
    if not l_e then
      _, l_e = line:find("^[%-%*%+]%s+", p)
    end
    if not l_e then
      _, l_e = line:find("^%d+[%.%)]%s+", p)
    end
    if l_e then
      p = l_e + 1
    end
  end
  if p > 1 then
    mark_range(blocked, 1, p - 1)
  end

  -- 行内链接/图片：[label](url) / ![alt](url)，只保留括号内的可见文字，屏蔽 [ ] ! 与 (url)
  local pos = 1
  while pos <= #line do
    local s, e = line:find("!?%[[^%]]*%]%b()", pos)
    if not s then
      break
    end
    local open_b = line:sub(s, s) == "!" and (s + 1) or s
    local close_b = line:find("%]", open_b + 1)
    mark_range(blocked, s, open_b)
    if close_b then
      mark_range(blocked, close_b, e)
    end
    pos = e + 1
  end

  -- 引用式链接：[label][ref]
  pos = 1
  while pos <= #line do
    local s, e = line:find("!?%[[^%]]*%]%[[^%]]*%]", pos)
    if not s then
      break
    end
    local open_b = line:sub(s, s) == "!" and (s + 1) or s
    local close_b = line:find("%]", open_b + 1)
    mark_range(blocked, s, open_b)
    if close_b then
      mark_range(blocked, close_b, e)
    end
    pos = e + 1
  end

  -- HTML 注释、HTML 标签与尖括号链接
  for _, pat in ipairs({ "<!%-%-.-%-%->", "<[%a/!][^>]*>", "<%a[%w%+%.%-]*:[^>]+>" }) do
    pos = 1
    while pos <= #line do
      local s, e = line:find(pat, pos)
      if not s then
        break
      end
      mark_range(blocked, s, e)
      pos = e + 1
    end
  end

  -- 行内格式定界符与表格竖线：` * _ ~ | $
  for b = 1, #line do
    local ch = line:sub(b, b)
    if ch == "`" or ch == "*" or ch == "_" or ch == "~" or ch == "|" or ch == "$" then
      blocked[b] = true
    end
  end

  return blocked
end

---构建针对指定 buffer/window 的可见性过滤函数 `allow(row, cell)`。
---@param bufnr integer
---@param lines string[]
---@param win? integer
---@return fun(row: integer, cell: wp.Cell): boolean
function M.build_filter(bufnr, lines, win)
  local md = is_markdown(bufnr)
  local conceallevel = 0
  if win and vim.api.nvim_win_is_valid(win) then
    conceallevel = vim.wo[win].conceallevel or 0
  else
    conceallevel = vim.o.conceallevel or 0
  end

  local skip_line, in_code
  local md_cache = {}
  if md then
    skip_line, in_code = scan_md_blocks(lines)
  end

  local ext_cache = {}
  local function row_extmarks(row)
    local cached = ext_cache[row]
    if cached ~= nil then
      return cached
    end
    local ok, marks = pcall(
      vim.api.nvim_buf_get_extmarks,
      bufnr,
      -1,
      { row - 1, 0 },
      { row - 1, -1 },
      { details = true }
    )
    cached = (ok and type(marks) == "table") and marks or {}
    ext_cache[row] = cached
    return cached
  end

  return function(row, cell)
    if md then
      if skip_line[row] then
        return false
      end
      if not in_code[row] then
        local mask = md_cache[row]
        if mask == nil then
          mask = mask_md_prose_line(lines[row] or "")
          md_cache[row] = mask
        end
        if mask == true or mask[cell.bcol] then
          return false
        end
      end
    end

    local bcol0 = cell.bcol - 1

    -- 检查当前已挂载的 extmark（如 render-markdown 在视口内生成的 overlay / conceal）
    for _, m in ipairs(row_extmarks(row)) do
      local erow, ecol, d = m[2], m[3], m[4]
      if type(d) == "table" then
        if conceallevel > 0 and d.conceal ~= nil then
          local end_row = d.end_row or erow
          local end_col = d.end_col or (ecol + 1)
          if (erow < row - 1 or ecol <= bcol0) and (end_row > row - 1 or end_col > bcol0) then
            return false
          end
        end
        if d.virt_text_pos == "overlay" and type(d.virt_text) == "table" and erow == row - 1 then
          local ov_bytes = 0
          for _, chunk in ipairs(d.virt_text) do
            if type(chunk) == "table" and type(chunk[1]) == "string" then
              ov_bytes = ov_bytes + #chunk[1]
            end
          end
          if bcol0 >= ecol and bcol0 < ecol + math.max(1, ov_bytes) then
            return false
          end
        end
      end
    end

    -- 开启 conceal 时，检查 Treesitter 是否给该字节打了 conceal 标记
    if conceallevel > 0 then
      local ok, caps = pcall(vim.treesitter.get_captures_at_pos, bufnr, row - 1, bcol0)
      if ok and type(caps) == "table" then
        for _, cap in ipairs(caps) do
          if cap.capture == "conceal" or (type(cap.metadata) == "table" and cap.metadata.conceal ~= nil) then
            return false
          end
        end
      end
    end

    return true
  end
end

return M
