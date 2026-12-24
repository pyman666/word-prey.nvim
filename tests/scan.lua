-- :Prey scan 难度评估测试（headless）。
-- Run: nvim --headless -u NONE -l tests/scan.lua

local repo_root = vim.fn.getcwd()
vim.opt.rtp:prepend(repo_root)
vim.cmd("runtime plugin/prey.lua")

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
    print(("scan: ALL %d PASSED"):format(passed))
    vim.cmd("qa!")
  else
    print(("scan: %d passed, %d FAILED:"):format(passed, #failures))
    for _, f in ipairs(failures) do
      print("  - " .. f)
    end
    vim.cmd("cq 1")
  end
end

local scan = require("word-prey.scan")
local prey = require("word-prey")
local state = require("word-prey.state")

-- 1) 空文档 / 稀疏短文档：最低 1 星 -----------------------------------------
local empty = scan.rate({})
eq(empty.stars, 1, "empty document is 1 star")
eq(empty.lines, 0, "empty document reports 0 lines")

local short = scan.rate({ "hello world" })
ok(short.stars >= 1 and short.stars <= 2, "a short plain line is 1-2 stars")
eq(short.lines, 1, "short document reports 1 line")
ok(short.density > 0.8, "short line density is high")

-- 2) 大而密、长行、CJK：难度上升 -------------------------------------------
local hard_lines = {}
for _ = 1, 3000 do
  hard_lines[#hard_lines + 1] = string.rep("中文,abc;", 20)
end
local hard = scan.rate(hard_lines)
eq(hard.lines, 3000, "hard document reports 3000 lines")
ok(hard.stars >= 4, "large dense CJK/punctuation document is 4-5 stars")
ok(hard.cjk > 0.1, "CJK document reports a wide-character ratio")
ok(hard.punct > 0.05, "punctuation ratio is reported")
ok(hard.longline > 0.5, "long-line ratio is reported")

-- 3) profile 修正：code +1，en -1 ------------------------------------------
local base = scan.rate(hard_lines)
local code = scan.rate(hard_lines, { profile = "code" })
local en = scan.rate(hard_lines, { profile = "en" })
ok(code.stars >= base.stars, "profile 'code' does not lower the star rating")
ok(en.stars <= base.stars, "profile 'en' does not raise the star rating")
eq(code.stars, math.min(5, base.stars + 1), "profile 'code' adds one star (capped at 5)")
eq(en.stars, math.max(1, base.stars - 1), "profile 'en' subtracts one star (capped at 1)")

-- 4) scan 只读，不开局 -----------------------------------------------------
local path = vim.fn.tempname() .. "-scan.md"
vim.fn.writefile({ "alpha beta", "gamma delta" }, path)
vim.cmd("edit! " .. vim.fn.fnameescape(path))
local buf = vim.api.nvim_get_current_buf()
local before = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
local result = prey.scan()
ok(type(result.stars) == "number" and result.stars >= 1 and result.stars <= 5, "prey.scan() returns 1..5 stars")
eq(state.get(buf), nil, "scan does not start a run")
ok(vim.deep_equal(vim.api.nvim_buf_get_lines(buf, 0, -1, false), before), "scan does not modify the buffer")

-- 5) :Prey scan / :Prey scan code ------------------------------------------
local echoed = {}
local real_echo = vim.api.nvim_echo
vim.api.nvim_echo = function(chunks, history, opts)
  for _, c in ipairs(chunks) do
    echoed[#echoed + 1] = c[1]
  end
  return real_echo(chunks, history, opts)
end
vim.cmd("Prey scan")
vim.cmd("Prey scan code")
vim.api.nvim_echo = real_echo
local out = table.concat(echoed, "\n")
ok(out:find("★", 1, true) ~= nil, ":Prey scan prints a star rating")
ok(select(2, out:gsub("★", "")) >= 2, ":Prey scan code also works (nargs allows a profile)")

vim.fn.delete(path)
finalize()
