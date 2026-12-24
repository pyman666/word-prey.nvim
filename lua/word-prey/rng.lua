local M = {}

-- xorshift32：同一个 seed 必须得到同一条路线（回放和路线分享都依赖它），
-- 所以不用 math.random（它的实现随 Lua 版本变）。
local bit = require("bit")
local bxor, band, lshift, rshift = bit.bxor, bit.band, bit.lshift, bit.rshift

---@param seed integer
---@return fun(): integer  返回 0 ~ 2^32-1
function M.new(seed)
  local x = band(seed or 1, 0xffffffff)
  if x == 0 then
    x = 0x9e3779b9
  end
  return function()
    x = band(bxor(x, lshift(x, 13)), 0xffffffff)
    x = bxor(x, rshift(x, 17))
    x = band(bxor(x, lshift(x, 5)), 0xffffffff)
    return x
  end
end

---闭区间 [lo, hi]
---@param gen fun(): integer
---@param lo integer
---@param hi integer
---@return integer
function M.range(gen, lo, hi)
  if hi <= lo then
    return lo
  end
  return lo + gen() % (hi - lo + 1)
end

---从数组里随机取一个元素
---@param gen fun(): integer
---@param list table
---@return any
function M.pick(gen, list)
  if #list == 0 then
    return nil
  end
  return list[M.range(gen, 1, #list)]
end

return M
