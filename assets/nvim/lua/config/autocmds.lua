-- LazyVim turns on English spell checking in Markdown and text, which
-- underlines everything written in Spanish; Space u s toggles it.
pcall(vim.api.nvim_del_augroup_by_name, "lazyvim_wrap_spell")
vim.api.nvim_create_autocmd("FileType", {
  pattern = { "text", "plaintex", "typst", "gitcommit", "markdown" },
  callback = function() vim.opt_local.wrap = true end,
})

-- `nvim .` leaves an empty [No Name] tab behind when neo-tree takes over the
-- directory buffer: drop such buffers once a file is open.
vim.api.nvim_create_autocmd("BufEnter", {
  callback = function(ev)
    if vim.api.nvim_buf_get_name(ev.buf) == "" or vim.bo[ev.buf].buftype ~= "" then return end
    vim.schedule(function()
      for _, b in ipairs(vim.api.nvim_list_bufs()) do
        if b ~= ev.buf and vim.bo[b].buflisted and vim.bo[b].buftype == ""
          and vim.api.nvim_buf_get_name(b) == "" and not vim.bo[b].modified
          and vim.api.nvim_buf_line_count(b) == 1
          and vim.api.nvim_buf_get_lines(b, 0, 1, false)[1] == ""
          and #vim.fn.win_findbuf(b) == 0 then
          pcall(vim.api.nvim_buf_delete, b, {})
        end
      end
    end)
  end,
})

-- A .pdf opens in the browser instead of as raw bytes (when a GUI is present).
local pdf_cmd = vim.g.dotfiles_pdf_cmd
if pdf_cmd then
  local pdf_jobs = {}
  vim.api.nvim_create_autocmd("BufReadCmd", {
    pattern = "*.pdf",
    callback = function(ev)
      local buf, path = ev.buf, vim.fn.fnamemodify(ev.file, ":p")
      vim.bo[buf].buftype = "nofile"
      vim.bo[buf].swapfile = false
      vim.bo[buf].modifiable = true
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "PDF abierto en el navegador: " .. path })
      vim.bo[buf].modifiable = false
      if pdf_jobs[buf] then return end
      local used = {}
      for _, j in pairs(pdf_jobs) do used[j.name] = true end
      local name, n = "pdf-preview", 1
      while used[name] do n = n + 1; name = "pdf-preview-" .. n end
      local args = pdf_cmd == "open" and { "open", path } or { pdf_cmd, path, name }
      local id = vim.fn.jobstart(args, {
        detach = true,
        on_exit = function() pdf_jobs[buf] = nil end,
      })
      if id > 0 then pdf_jobs[buf] = { id = id, name = name } end
    end,
  })
  vim.api.nvim_create_autocmd({ "BufDelete", "BufWipeout" }, {
    pattern = "*.pdf",
    callback = function(ev)
      local job = pdf_jobs[ev.buf]
      pdf_jobs[ev.buf] = nil
      if job then pcall(vim.fn.jobstop, job.id) end
    end,
  })
end
