-- Out-of-tree compile_commands.json cache for make projects.
local M = {}

M.makefiles = { "GNUmakefile", "makefile", "Makefile" }

function M.dir(root)
  return vim.fn.stdpath("cache") .. "/clangd" .. root
end

function M.make_root(path)
  local root = vim.fs.root(path, M.makefiles)
  if root and not vim.uv.fs_stat(root .. "/CMakeLists.txt") then return root end
end

function M.has(file)
  if vim.fs.root(file, "compile_commands.json") then return true end
  local root = M.make_root(file)
  return root ~= nil and vim.uv.fs_stat(M.dir(root) .. "/compile_commands.json") ~= nil
end

return M
