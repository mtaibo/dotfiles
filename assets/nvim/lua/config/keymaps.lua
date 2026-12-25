-- VS Code-style shortcuts on top of LazyVim, plus :Make, :Terminal, :Test and :Help.
local map = vim.keymap.set

map({ "n", "i", "v" }, "<C-p>", function() Snacks.picker.files() end, { desc = "Go to file" })
map({ "n", "i", "v" }, "<C-S-p>", function() Snacks.picker.commands() end, { desc = "Command palette" })
map({ "n", "i", "v" }, "<C-S-f>", function() Snacks.picker.grep() end, { desc = "Search in files" })
map({ "n", "i", "v" }, "<C-b>", "<cmd>Neotree toggle<cr>", { desc = "Explorer" })
map({ "n", "i", "t" }, "<C-`>", function() Snacks.terminal() end, { desc = "Terminal" })
map("n", "<C-Tab>", "<cmd>bnext<cr>", { desc = "Next tab" })
map("n", "<C-S-Tab>", "<cmd>bprevious<cr>", { desc = "Previous tab" })

-- Ctrl+/ comments, as in VS Code (terminals send it as Ctrl+_).
for _, key in ipairs({ "<C-/>", "<C-_>" }) do
  pcall(vim.keymap.del, { "n", "t" }, key)
  map("n", key, "gcc", { remap = true, desc = "Toggle comment" })
  map("v", key, "gc", { remap = true, desc = "Toggle comment" })
  map("i", key, "<C-o>gcc", { remap = true, desc = "Toggle comment" })
end

-- Move lines with Alt+arrows (LazyVim already has Alt+j/k).
map({ "n", "i", "v" }, "<A-Up>", "<A-k>", { remap = true, desc = "Move up" })
map({ "n", "i", "v" }, "<A-Down>", "<A-j>", { remap = true, desc = "Move down" })

-- Code
map("n", "<F12>", function() Snacks.picker.lsp_definitions() end, { desc = "Go to definition" })
map("n", "<S-F12>", function() Snacks.picker.lsp_references() end, { desc = "Go to references" })
map("n", "<F2>", vim.lsp.buf.rename, { desc = "Rename symbol" })
map({ "n", "i", "v" }, "<C-.>", vim.lsp.buf.code_action, { desc = "Quick fix" })

-- Terminals that open in the editor window like a file tab; q closes in normal mode.
local term_bufs = {}
local function focus_editor()
  local function editor(win)
    local buf = vim.api.nvim_win_get_buf(win)
    return vim.api.nvim_win_get_config(win).relative == ""
      and (vim.bo[buf].buftype == "" or term_bufs[buf])
  end
  if editor(0) then return end
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if editor(win) then return vim.api.nvim_set_current_win(win) end
  end
end

local function stop_on_exit(buf)
  vim.api.nvim_create_autocmd("TermClose", {
    buffer = buf,
    callback = function()
      vim.schedule(function()
        if vim.api.nvim_get_current_buf() == buf then vim.cmd("stopinsert") end
      end)
    end,
  })
end

local function open_term(cmd, dir)
  focus_editor()
  vim.cmd("enew")
  local buf = vim.api.nvim_get_current_buf()
  term_bufs[buf] = true
  vim.fn.jobstart(cmd, { cwd = dir, term = true })
  vim.opt_local.statuscolumn = ""
  vim.opt_local.signcolumn = "yes:1"
  vim.api.nvim_create_autocmd("BufWipeout", { buffer = buf, callback = function() term_bufs[buf] = nil end })
  vim.keymap.set("n", "q", function() Snacks.bufdelete({ buf = buf, force = true }) end, { buffer = buf, desc = "Close terminal" })
  vim.cmd("startinsert")
  return buf
end

-- :Make saves everything and runs make from the nearest Makefile.
local make_buf
local function run_make(args)
  vim.cmd("silent! wall")
  local file = vim.api.nvim_buf_get_name(0)
  local start = file ~= "" and vim.fs.dirname(file) or vim.uv.cwd()
  local makefile = vim.fs.find({ "GNUmakefile", "makefile", "Makefile" }, { upward = true, path = start })[1]
  local old = make_buf
  make_buf = open_term(vim.list_extend({ "make" }, args), makefile and vim.fs.dirname(makefile) or vim.uv.cwd())
  if old and vim.api.nvim_buf_is_valid(old) then
    vim.api.nvim_buf_delete(old, { force = true })
  end
  stop_on_exit(make_buf)
end
vim.api.nvim_create_user_command("Make", function(o) run_make(o.fargs) end, { nargs = "*", desc = "make in a terminal" })
vim.cmd([[cnoreabbrev <expr> make getcmdtype() ==# ':' && getcmdline() ==# 'make' ? 'Make' : 'make']])
map("n", "<leader>m", "<cmd>Make<cr>", { desc = "Make" })

-- :Terminal opens (or returns to) a shell tab in the editor window.
local shell_buf
local function run_terminal(args)
  if #args == 0 and shell_buf and vim.api.nvim_buf_is_valid(shell_buf) then
    focus_editor()
    vim.api.nvim_win_set_buf(0, shell_buf)
    return vim.cmd("startinsert")
  end
  local buf = open_term(#args > 0 and table.concat(args, " ") or { vim.o.shell }, vim.uv.cwd())
  vim.keymap.set("t", "<Esc><Esc>", [[<C-\><C-n>]], { buffer = buf, desc = "Normal mode" })
  if #args > 0 then return stop_on_exit(buf) end
  shell_buf = buf
  vim.api.nvim_create_autocmd("TermClose", {
    buffer = buf,
    callback = function()
      vim.schedule(function()
        if vim.api.nvim_buf_is_valid(buf) then Snacks.bufdelete({ buf = buf, force = true }) end
      end)
    end,
  })
end
vim.api.nvim_create_user_command("Terminal", function(o) run_terminal(o.fargs) end, { nargs = "*", complete = "shellcmd", desc = "Terminal in the editor" })
for _, abbr in ipairs({ "terminal", "term" }) do
  vim.cmd(("cnoreabbrev <expr> %s getcmdtype() ==# ':' && getcmdline() ==# '%s' ? 'Terminal' : '%s'"):format(abbr, abbr, abbr))
end

-- :Test saves everything and runs mvn/gradle/make tests in a terminal tab.
local test_buf
local function run_test(args)
  vim.cmd("silent! wall")
  local file = vim.api.nvim_buf_get_name(0)
  local start = file ~= "" and vim.fs.dirname(file) or vim.uv.cwd()
  local root = vim.fs.find({ "pom.xml", "build.gradle", "build.gradle.kts", "GNUmakefile", "makefile", "Makefile" },
    { upward = true, path = start })[1]
  if not root then
    return vim.notify("No pom.xml, Gradle build or Makefile above this file", vim.log.levels.WARN)
  end
  local dir, name = vim.fs.dirname(root), vim.fs.basename(root)
  local cmd
  if name == "pom.xml" then
    cmd = { "mvn", "test" }
    if args[1] then table.insert(cmd, "-Dtest=" .. table.concat(args, ",")) end
  elseif name:match("^build%.gradle") then
    local gradlew = dir .. "/gradlew"
    cmd = { vim.uv.fs_stat(gradlew) and gradlew or "gradle", "test" }
    for _, a in ipairs(args) do vim.list_extend(cmd, { "--tests", a }) end
  else
    cmd = vim.list_extend({ "make", "test" }, args)
  end
  local old = test_buf
  test_buf = open_term(cmd, dir)
  if old and vim.api.nvim_buf_is_valid(old) then
    vim.api.nvim_buf_delete(old, { force = true })
  end
  stop_on_exit(test_buf)
end
vim.api.nvim_create_user_command("Test", function(o) run_test(o.fargs) end, { nargs = "*", desc = "Run the tests in a terminal" })
vim.cmd([[cnoreabbrev <expr> test getcmdtype() ==# ':' && getcmdline() ==# 'test' ? 'Test' : 'test']])

-- :Help opens the HTML guide on GUI hosts (always available, even with ide = false).
if vim.g.dotfiles_help_cmd then
  vim.api.nvim_create_user_command("Help", function()
    vim.fn.jobstart(vim.g.dotfiles_help_cmd, { detach = true })
  end, { desc = "Vim guide in the browser" })
  vim.cmd([[cnoreabbrev <expr> help getcmdtype() ==# ':' && getcmdline() ==# 'help' ? 'Help' : 'help']])
end

if vim.g.dotfiles_ide then
  require("config.ide_keymaps")
end
