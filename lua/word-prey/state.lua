local M = {}

-- bufnr -> session。一个 Buffer 同时只跑一局。
M.sessions = {}

function M.get(bufnr)
  return M.sessions[bufnr]
end

function M.set(bufnr, session)
  M.sessions[bufnr] = session
  return session
end

function M.remove(bufnr)
  local session = M.sessions[bufnr]
  M.sessions[bufnr] = nil
  return session
end

function M.count()
  local n = 0
  for _ in pairs(M.sessions) do
    n = n + 1
  end
  return n
end

return M
