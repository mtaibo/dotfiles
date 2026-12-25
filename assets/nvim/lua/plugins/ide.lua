-- Nix-provided LSPs (clangd, jdtls, ocamllsp), code-style formatter, jdtls
-- Lombok agent and progress noise filter.
return {
  {
    "neovim/nvim-lspconfig",
    opts = function(_, opts)
      local db = require("config.clangd_db")
      opts.servers.clangd = vim.tbl_extend("force", opts.servers.clangd or {}, {
        mason = false,
        before_init = function(params, config)
          local root = config.root_dir and db.make_root(config.root_dir .. "/x")
          if root ~= config.root_dir then return end
          params.initializationOptions = vim.tbl_extend("force",
            params.initializationOptions or {}, { compilationDatabasePath = db.dir(root) })
        end,
      })
      opts.servers.jdtls = vim.tbl_extend("force", opts.servers.jdtls or {}, { mason = false })
      opts.servers.ocamllsp = vim.tbl_extend("force", opts.servers.ocamllsp or {}, { mason = false })

      opts.inlay_hints.exclude = opts.inlay_hints.exclude or {}
      table.insert(opts.inlay_hints.exclude, "c")
      table.insert(opts.inlay_hints.exclude, "java")

      vim.api.nvim_create_autocmd("LspAttach", {
        callback = function(ev)
          local client = vim.lsp.get_client_by_id(ev.data.client_id)
          local file = vim.api.nvim_buf_get_name(ev.buf)
          if not client or client.name ~= "clangd" or not file:match("%.h$")
            or db.has(file) then return end
          client:notify("workspace/didChangeConfiguration", { settings = {
            compilationDatabaseChanges = { [file] = {
              workingDirectory = vim.fs.dirname(file),
              compilationCommand = { "clang", "-xc-header", file },
            } },
          } })
        end,
      })

      local making = {}
      vim.api.nvim_create_autocmd("LspAttach", {
        callback = function(ev)
          local client = vim.lsp.get_client_by_id(ev.data.client_id)
          if not client or client.name ~= "clangd" then return end
          local dir = db.make_root(vim.api.nvim_buf_get_name(ev.buf))
          if not dir or making[dir] then return end
          local mk
          for _, n in ipairs(db.makefiles) do
            mk = mk or vim.uv.fs_stat(dir .. "/" .. n)
          end
          local out = db.dir(dir) .. "/compile_commands.json"
          local cur = vim.uv.fs_stat(out)
          if cur and cur.mtime.sec >= mk.mtime.sec then return end
          making[dir] = true
          vim.fn.mkdir(db.dir(dir), "p")
          vim.system({ "compiledb", "-n", "-f", "-o", out, "make" }, { cwd = dir }, function(res)
            vim.schedule(function()
              making[dir] = nil
              if res.code ~= 0 then
                vim.notify("compiledb: " .. (res.stderr or ""), vim.log.levels.WARN)
                return
              end
              vim.cmd("LspRestart clangd")
            end)
          end)
        end,
      })

      local all = opts.servers["*"]
      all.keys = all.keys or {}
      vim.list_extend(all.keys, {
        { "gd", function() require("config.code_nav").definition() end, desc = "Goto Definition", has = "definition" },
        { "gn", function() require("config.code_nav").use(1) end, desc = "Next use of the function", has = "references" },
        { "gN", function() require("config.code_nav").use(-1) end, desc = "Previous use of the function", has = "references" },
      })
    end,
  },
  {
    "stevearc/conform.nvim",
    opts = {
      formatters_by_ft = {
        c = { "c_style" },
        java = { "java_style" },
        ocaml = { "ocamlformat" },
      },
      formatters = {
        c_style = { command = "code-style", args = { "c" } },
        java_style = { command = "code-style", args = { "java" } },
        ocamlformat = {
          condition = function(_, ctx)
            return vim.fs.find(".ocamlformat", { path = ctx.dirname, upward = true })[1] ~= nil
          end,
        },
      },
    },
  },
  {
    "folke/noice.nvim",
    opts = function(_, opts)
      opts.routes = opts.routes or {}
      table.insert(opts.routes, {
        filter = {
          event = "lsp",
          kind = "progress",
          cond = function(message)
            local p = message.opts.progress or {}
            local title = (p.title or "") .. " " .. (p.message or "")
            return p.client == "jdtls"
              and (title:find("Building") or title:find("Validate documents")
                or title:find("Publish Diagnostics")) ~= nil
          end,
        },
        opts = { skip = true },
      })
    end,
  },
  {
    "mfussenegger/nvim-jdtls",
    opts = function(_, opts)
      opts.cmd = {
        vim.fn.exepath("jdtls"),
        "--jvm-arg=-javaagent:" .. vim.g.dotfiles_lombok_jar,
      }
      return opts
    end,
  },
}
