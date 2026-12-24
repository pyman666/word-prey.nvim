-- 输入校验测试（headless）：max_cells 总格预算、ambiwidth 无变化不误停、hl 校验与 setup 不崩、
-- grid.new 宽度预检与 opts 一致、无效 / 未加载 bufnr。
-- Run: nvim --headless -u NONE -l tests/validation.lua

local repo_root = vim.fn.getcwd()
vim.opt.rtp:prepend(repo_root)

local failures = {}
local passed = 0

local function ok(cond, name)
  if cond then
    passed = passed + 1
    print("[PASS] " .. name)
  else
    table.insert(failures, name)
    print("[FAIL] " .. name)
  end
end

local function eq(got, want, name)
  ok(got == want, ("%s (got %s, want %s)"):format(name, vim.inspect(got), vim.inspect(want)))
end

local function finalize()
  if #failures == 0 then
    print(("validation: ALL %d PASSED"):format(passed))
    vim.cmd("qa!")
  else
    print(("validation: %d passed, %d FAILED:"):format(passed, #failures))
    for _, f in ipairs(failures) do
      print("  - " .. f)
    end
    vim.cmd("cq 1")
  end
end

local grid = require("word-prey.grid")
local config = require("word-prey.config")
local prey = require("word-prey")
local state = require("word-prey.state")

local paths = {}
local function write_file(lines, name)
  local p = vim.fn.tempname() .. "-" .. name .. ".md"
  vim.fn.writefile(lines, p)
  paths[#paths + 1] = p
  return p
end

local function open(path)
  vim.cmd("edit! " .. vim.fn.fnameescape(path))
  return vim.api.nvim_get_current_buf()
end

local function scratch(lines)
  local b = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(b, 0, -1, false, lines)
  return b
end

-- 1) max_cells：全文件显示格总数预算 -----------------------------------------
local b1 = scratch({ string.rep("a", 100), string.rep("b", 100), string.rep("c", 100) })
local g_over, e_over = grid.new(b1, { tabstop = 8, max_line_width = 200, max_cells = 299 })
ok(g_over == nil and e_over and e_over:find("max_cells", 1, true) ~= nil,
  "grid.new refuses a document over max_cells")
local g_exact, e_exact = grid.new(b1, { tabstop = 8, max_line_width = 200, max_cells = 300 })
ok(g_exact ~= nil, "grid.new accepts a document exactly at max_cells (" .. tostring(e_exact) .. ")")
vim.api.nvim_buf_delete(b1, { force = true })

-- 预算按显示列，不是字节
local b_cjk = scratch({ string.rep("中", 60) }) -- 180 字节，120 显示格
local g_cjk_ok = grid.new(b_cjk, { tabstop = 8, max_cells = 120 })
ok(g_cjk_ok ~= nil, "max_cells counts display cells, not bytes (CJK fits)")
local g_cjk_over, e_cjk_over = grid.new(b_cjk, { tabstop = 8, max_cells = 119 })
ok(g_cjk_over == nil and e_cjk_over and e_cjk_over:find("max_cells", 1, true) ~= nil,
  "max_cells rejects a CJK document one cell over")
vim.api.nvim_buf_delete(b_cjk, { force = true })

prey.setup({ countdown = 0, max_cells = 1000 })
local p_cells = write_file({
  string.rep("a", 200),
  string.rep("b", 200),
  string.rep("c", 200),
  string.rep("d", 200),
  string.rep("e", 200),
  string.rep("f", 200),
}, "cells")
local buf_cells = open(p_cells)
local start_over, start_over_err = prey.start({ seed = "cells" })
ok(start_over == nil and start_over_err and start_over_err:find("max_cells", 1, true) ~= nil,
  "start() refuses a document over max_cells")
eq(state.get(buf_cells), nil, "no session is left after a max_cells refusal")

local saved_max_cells = config.options.max_cells
config.options.max_cells = 999
local v_ok, v_err = config.validate()
ok(not v_ok and v_err and v_err:find("max_cells", 1, true) ~= nil,
  "config.validate rejects max_cells below 1000")
config.options.max_cells = saved_max_cells
prey.setup({})

-- 2) ambiwidth：值没变不能误停局 ---------------------------------------------
prey.setup({ countdown = 0, visibility = "always" })
local p_amb = write_file({
  "line one has words here",
  "line two has words here",
  "line three has words here",
  "line four has words here",
  "line five has words here",
}, "amb")
local buf_amb = open(p_amb)
vim.o.ambiwidth = "single"
prey.start({ seed = "amb" })
local s_amb = state.get(buf_amb)
eq(s_amb and s_amb.grid.ambiwidth, "single", "grid snapshots the current ambiwidth")
vim.cmd("set ambiwidth=single")
local still = state.get(buf_amb)
ok(still ~= nil and still.phase == "running", "a no-op :set ambiwidth does not stop the run")
vim.o.ambiwidth = "double"
eq(state.get(buf_amb), nil, "actually changing ambiwidth stops the run")
vim.o.ambiwidth = "single"

-- 3) hl 校验：坏值在 setup 不崩、在 validate / start 被拦住 -------------------
prey.setup({})
local setup_ok, setup_err = pcall(prey.setup, { hl = { WordPreyTarget = "oops" } })
ok(setup_ok, "setup() does not throw on a non-table hl value (" .. tostring(setup_err) .. ")")
local hl_ok, hl_err = config.validate()
ok(not hl_ok and hl_err and hl_err:find("hl.WordPreyTarget", 1, true) ~= nil,
  "config.validate names the bad hl entry")
eq(vim.api.nvim_get_hl(0, { name = "WordPreyTarget" }).link, "Search",
  "a bad hl value falls back to the semantic link")
local p_hl = write_file({ "hello world", "another line", "third line" }, "hl")
local buf_hl = open(p_hl)
local hl_start, hl_start_err = prey.start({ seed = "hlbad" })
ok(hl_start == nil and hl_start_err and hl_start_err:find("hl.WordPreyTarget", 1, true) ~= nil,
  "start() refuses a non-table hl value with a reason")
eq(state.get(buf_hl), nil, "bad hl config leaves no session")

prey.setup({ hl = { WordPreyTarget = { link = 123 } } })
local link_ok, link_err = config.validate()
ok(not link_ok and link_err and link_err:find("link", 1, true) ~= nil,
  "config.validate checks hl.link type")

local inner_ok, inner_err = pcall(prey.setup, { hl = { WordPreyTarget = { fg = {} } } })
ok(inner_ok, "setup() does not throw on malformed hl attributes (" .. tostring(inner_err) .. ")")
prey.setup({})
eq(vim.api.nvim_get_hl(0, { name = "WordPreyTarget" }).link, "Search",
  "setup({}) restores the semantic link after bad hl values")

local bad_opts_ok, bad_opts_err = pcall(prey.setup, "bad")
ok(not bad_opts_ok and tostring(bad_opts_err):find("setup() expects a table", 1, true) ~= nil,
  "setup() rejects a non-table argument with a readable message")
prey.setup({})

-- 4) grid.new 宽度预检必须和 opts 一致 ---------------------------------------
local b_tab = scratch({ "\t\t" })
local g_tab_over, e_tab_over = grid.new(b_tab, { tabstop = 8, vartabstop = "4,100", max_line_width = 100 })
ok(g_tab_over == nil and e_tab_over and e_tab_over:find("too wide", 1, true) ~= nil,
  "grid.new width precheck honors opts.vartabstop")
local g_tab_ok, e_tab_ok = grid.new(b_tab, { tabstop = 8, vartabstop = "4,100", max_line_width = 104 })
ok(g_tab_ok ~= nil and g_tab_ok:width(1) == 104,
  "grid.new accepts a line exactly at max_line_width (" .. tostring(e_tab_ok) .. ")")
local g_tab_cells, e_tab_cells = grid.new(b_tab, { tabstop = 8, vartabstop = "4,100", max_cells = 100 })
ok(g_tab_cells == nil and e_tab_cells and e_tab_cells:find("max_cells", 1, true) ~= nil,
  "grid.new max_cells precheck honors opts.vartabstop")
vim.api.nvim_buf_delete(b_tab, { force = true })

-- 5) start({bufnr}) 对无效 / 未加载 buffer 给出原因 ---------------------------
prey.setup({ countdown = 0 })
local bad_buf, bad_buf_err = prey.start({ bufnr = 999999 })
ok(bad_buf == nil and bad_buf_err and bad_buf_err:find("invalid buffer", 1, true) ~= nil,
  "start() refuses an invalid bufnr with a reason")
local p_unloaded = write_file({ "first line", "second line" }, "unloaded")
local ub = vim.fn.bufadd(p_unloaded)
ok(not vim.api.nvim_buf_is_loaded(ub), "test buffer is really unloaded")
local ub_res, ub_err = prey.start({ bufnr = ub })
ok(ub_res == nil and ub_err and ub_err:find("not loaded", 1, true) ~= nil,
  "start() refuses an unloaded buffer with a reason")
pcall(vim.api.nvim_buf_delete, ub, { force = true })

for bufnr in pairs(state.sessions) do
  prey.stop({ bufnr = bufnr })
end
prey.setup({})
vim.o.ambiwidth = "single"
for _, p in ipairs(paths) do
  vim.fn.delete(p)
end
finalize()
