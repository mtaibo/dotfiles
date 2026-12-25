-- IDE-only commands and keymaps (:Getset, :Fold, DAP debugging).
local map = vim.keymap.set

-- :Getset / Space c G: generate Java getters and setters and format.
local function java_accessors()
  if vim.bo.filetype ~= "java" then
    return vim.notify("Getters and setters are for Java files", vim.log.levels.WARN)
  end
  local ok, node = pcall(vim.treesitter.get_node)
  if not ok or not node then
    return vim.notify("No Java syntax tree here", vim.log.levels.WARN)
  end
  local field, class = nil, nil
  while node do
    local t = node:type()
    if t == "field_declaration" and not field then field = node end
    if t == "class_declaration" or t == "enum_declaration" then
      class = node
      break
    end
    node = node:parent()
  end
  if not class then
    return vim.notify("Not inside a class", vim.log.levels.WARN)
  end
  local text = function(n) return vim.treesitter.get_node_text(n, 0) end
  local body = class:field("body")[1]
  local class_name = text(class:field("name")[1])
  local existing, fields = {}, {}
  for child in body:iter_children() do
    if child:type() == "method_declaration" then
      existing[text(child:field("name")[1])] = true
    elseif child:type() == "field_declaration" then
      table.insert(fields, child)
    end
  end
  local lines = {}
  for _, f in ipairs(field and { field } or fields) do
    local mods = ""
    for child in f:iter_children() do
      if child:type() == "modifiers" then mods = text(child) end
    end
    local static = mods:match("%f[%w]static%f[%W]") ~= nil
    local final = mods:match("%f[%w]final%f[%W]") ~= nil
    if field or not (static and final) then
      local type = text(f:field("type")[1])
      for _, decl in ipairs(f:field("declarator")) do
        local name = text(decl:field("name")[1])
        local cap = name:sub(1, 1):upper() .. name:sub(2)
        local prefix = static and "public static " or "public "
        local getter = (type == "boolean" and "is" or "get") .. cap
        if not existing[getter] then
          table.insert(lines, ("%s%s %s () { return %s; }"):format(prefix, type, getter, name))
        end
        if not final and not existing["set" .. cap] then
          table.insert(lines, ("%svoid set%s (%s %s) { %s.%s = %s; }"):format(
            prefix, cap, type, name, static and class_name or "this", name, name))
        end
      end
    end
  end
  if #lines == 0 then
    return vim.notify("The getters and setters already exist", vim.log.levels.INFO)
  end
  local last = body:end_()
  local indent = vim.fn.indent(last + 1) + vim.bo.shiftwidth
  for k, l in ipairs(lines) do lines[k] = string.rep(" ", indent) .. l end
  vim.api.nvim_buf_set_lines(0, last, last, false, lines)
  require("conform").format({ async = false })
end
vim.api.nvim_create_user_command("Getset", java_accessors, { desc = "Generate getters and setters" })
vim.cmd([[cnoreabbrev <expr> getset getcmdtype() ==# ':' && getcmdline() ==# 'getset' ? 'Getset' : 'getset']])
map("n", "<leader>cG", java_accessors, { desc = "Generate getters and setters" })

-- :Fold: toggle folding every C function / Java method & constructor except main.
local fold_nodes = {
  c = { function_definition = true },
  java = { method_declaration = true, constructor_declaration = true },
}
local function fold_name(node)
  local name = node:field("name")[1]
  while not name do
    node = node:field("declarator")[1]
    if not node then return nil end
    if node:type() == "identifier" then name = node end
  end
  return vim.treesitter.get_node_text(name, 0)
end
local function toggle_folds()
  local saved = vim.w.fold_saved
  if saved then
    vim.w.fold_saved = nil
    vim.cmd("normal! zE")
    vim.wo.foldmethod, vim.wo.foldexpr, vim.wo.foldlevel = saved[1], saved[2], saved[3]
    return
  end
  local types = fold_nodes[vim.bo.filetype]
  if not types then
    return vim.notify("Folding functions is for C and Java files", vim.log.levels.WARN)
  end
  local ok, parser = pcall(vim.treesitter.get_parser, 0)
  if not ok or not parser then
    return vim.notify("No syntax tree here", vim.log.levels.WARN)
  end
  local ranges = {}
  local function walk(node)
    for child in node:iter_children() do
      if types[child:type()] then
        local first, _, last = child:range()
        if last > first and fold_name(child) ~= "main" then
          table.insert(ranges, { first + 1, last + 1 })
        end
      else
        walk(child)
      end
    end
  end
  walk(parser:parse()[1]:root())
  if #ranges == 0 then
    return vim.notify("No functions to fold", vim.log.levels.INFO)
  end
  vim.w.fold_saved = { vim.wo.foldmethod, vim.wo.foldexpr, vim.wo.foldlevel }
  vim.wo.foldmethod = "manual"
  vim.cmd("normal! zE")
  for _, r in ipairs(ranges) do vim.cmd(("%d,%dfold"):format(r[1], r[2])) end
end
vim.api.nvim_create_user_command("Fold", toggle_folds, { desc = "Fold every function but main" })
vim.cmd([[cnoreabbrev <expr> fold getcmdtype() ==# ':' && getcmdline() ==# 'fold' ? 'Fold' : 'fold']])

-- Debugging
map("n", "<F5>", function() require("dap").continue() end, { desc = "Start / continue debugging" })
map("n", "<S-F5>", function() require("dap").terminate() end, { desc = "Stop debugging" })
map("n", "<F9>", function() require("dap").toggle_breakpoint() end, { desc = "Toggle breakpoint" })
map("n", "<F10>", function() require("dap").step_over() end, { desc = "Step over" })
map("n", "<F11>", function() require("dap").step_into() end, { desc = "Step into" })
map("n", "<S-F11>", function() require("dap").step_out() end, { desc = "Step out" })
