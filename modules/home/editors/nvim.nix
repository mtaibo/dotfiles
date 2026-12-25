# LazyVim IDE configuration. Pure Lua lives in assets/nvim/lua/; this module
# wires Nix store paths (LSPs, code-style, Lombok, Markdown preview & :Help).
{ config, lib, pkgs, ... }@args:
let
  cfg = config.dotfiles.nvim;
  inherit (pkgs.stdenv.hostPlatform) isDarwin isLinux;
  isGui = isDarwin || (args ? osConfig);

  ideExtras = lib.optionals cfg.ide [
    "lang.clangd"
    "lang.cmake"
    "lang.java"
    "lang.ocaml"
    "dap.core"
    "test.core"
  ];
  extras = [ "editor.neo-tree" "lang.markdown" ] ++ ideExtras;
  importExtras = lib.concatMapStrings (e: ''
        { import = "lazyvim.plugins.extras.${e}" },
  '') extras;

  palette = import ../../common/palette.nix;
  c = config.lib.stylix.colors.withHashtag
    or (lib.mapAttrs (_: v: "#${v}") palette);
  paletteVars = ":root {\n"
    + lib.concatMapStrings (n: "  --${n}: ${c.${n}};\n") (lib.attrNames palette)
    + "}\n";
  previewStyle = name: file: pkgs.writeText name (paletteVars + builtins.readFile file);
  previewCss = previewStyle "markdown-preview.css" ../../../assets/nvim/markdown-preview.css;
  previewHighlightCss = previewStyle "markdown-preview-highlight.css" ../../../assets/nvim/markdown-preview-highlight.css;

  previewUserJs = pkgs.writeText "markdown-preview-user.js" ''
    user_pref("toolkit.legacyUserProfileCustomizations.stylesheets", true);
    user_pref("dom.allow_scripts_to_close_windows", true);
    user_pref("browser.shell.checkDefaultBrowser", false);
    user_pref("browser.aboutwelcome.enabled", false);
    user_pref("browser.startup.homepage_override.mstone", "ignore");
    user_pref("datareporting.policy.dataSubmissionPolicyBypassNotification", true);
    user_pref("browser.sessionstore.resume_from_crash", false);
    user_pref("browser.tabs.warnOnClose", false);
    user_pref("layout.css.prefers-color-scheme.content-override", 0);
  '';
  previewUserChrome = pkgs.writeText "markdown-preview-userChrome.css" ''
    #navigator-toolbox { visibility: collapse !important; }
  '';
  previewOpen = pkgs.writeShellApplication {
    name = "markdown-preview-open";
    runtimeInputs = [ pkgs.coreutils ];
    text = ''
      profile=''${XDG_CACHE_HOME:-$HOME/.cache}/''${2:-markdown-preview}-firefox
      mkdir -p "$profile/chrome"
      install -m 644 ${previewUserJs} "$profile/user.js"
      install -m 644 ${previewUserChrome} "$profile/chrome/userChrome.css"
      exec firefox --profile "$profile" --no-remote --new-instance --name markdown-preview "$1"
    '';
  };

  helpPage = pkgs.runCommand "nvim-help" { nativeBuildInputs = [ pkgs.nodejs ]; } ''
    mkdir -p $out
    node ${../../../assets/nvim/help-render.js} \
      ${pkgs.vimPlugins.markdown-preview-nvim}/app $out/index.html \
      ${../../../assets/nvim/guide.md} ${../../../assets/nvim/help.md} \
      ${previewCss} ${previewHighlightCss} ${../../../assets/nvim/help.css}
  '';

  helpCmdLua =
    if !isGui then "nil"
    else if isDarwin then ''{ "open", "${helpPage}/index.html" }''
    else ''{ "${previewOpen}/bin/markdown-preview-open", "file://${helpPage}/index.html", "nvim-help" }'';

  pdfCmdLua =
    if !isGui then "nil"
    else if isDarwin then ''"open"''
    else ''"${previewOpen}/bin/markdown-preview-open"'';

  clangFormat = ../../../assets/nvim/clang-format.yaml;
  codeStyle = pkgs.writeShellScriptBin "code-style" ''
    exec ${pkgs.python3}/bin/python3 ${../../../assets/nvim/code-style.py} \
      "$1" ${pkgs.clang-tools}/bin/clang-format ${clangFormat}
  '';
in {
  options.dotfiles.nvim.ide = lib.mkOption {
    type = lib.types.bool;
    default = true;
    description = "C/C++, Java and OCaml tooling (LSPs, debugger, tests) in Neovim.";
  };

  config = {
    programs.neovim = {
      enable = true;
      defaultEditor = true;
      vimAlias = true;

      extraPackages = with pkgs; [
        ripgrep
        fd
        git
        lazygit
        gcc
        gnumake
        tree-sitter
        unzip
        curl
        wget
        python3
        nodejs_22
      ] ++ lib.optionals cfg.ide [
        clang-tools
        compiledb
        jdt-language-server
        cmake
        jdk21
        maven
        gradle
        codeStyle
        ocamlPackages.ocaml-lsp
        ocamlformat
        dune_3
      ];

      extraLuaConfig = ''
        vim.g.dotfiles_ide = ${lib.boolToString cfg.ide}
        vim.g.dotfiles_lombok_jar = "${pkgs.lombok}/share/java/lombok.jar"
        vim.g.dotfiles_help_cmd = ${helpCmdLua}
        vim.g.dotfiles_pdf_cmd = ${pdfCmdLua}
        require("config.lazy")
      '';
    };

    home.file = lib.mkIf cfg.ide { ".clang-format".source = clangFormat; };

    # Clear vim.loader's bytecode cache on every switch (Nix store mtimes are constant).
    home.activation.nvimLuaCacheReset = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      run rm -rf "''${XDG_CACHE_HOME:-$HOME/.cache}/nvim/luac"
    '';

    xdg.configFile = {
      "nvim/lua/config/lazy.lua".text = ''
        local lazypath = vim.fn.stdpath("data") .. "/lazy/lazy.nvim"
        if not (vim.uv or vim.loop).fs_stat(lazypath) then
          local out = vim.fn.system({ "git", "clone", "--filter=blob:none", "--branch=stable",
            "https://github.com/folke/lazy.nvim.git", lazypath })
          if vim.v.shell_error ~= 0 then
            vim.api.nvim_echo({ { "Failed to clone lazy.nvim:\n", "ErrorMsg" }, { out, "WarningMsg" } }, true, {})
            vim.fn.getchar()
            os.exit(1)
          end
        end
        vim.opt.rtp:prepend(lazypath)

        require("lazy").setup({
          spec = {
            { "LazyVim/LazyVim", import = "lazyvim.plugins", opts = { colorscheme = "carbonfox" } },
        ${importExtras}    { import = "plugins" },
          },
          defaults = { lazy = false, version = false },
          install = { colorscheme = { "carbonfox", "habamax" } },
          checker = { enabled = true, notify = false },
          rocks = { enabled = false },
          performance = {
            rtp = {
              disabled_plugins = { "gzip", "tarPlugin", "tohtml", "tutor", "zipPlugin" },
            },
          },
        })
      '';

      "nvim/lua/config/options.lua".source = ../../../assets/nvim/lua/config/options.lua;
      "nvim/lua/config/autocmds.lua".source = ../../../assets/nvim/lua/config/autocmds.lua;
      "nvim/lua/config/keymaps.lua".source = ../../../assets/nvim/lua/config/keymaps.lua;
      "nvim/lua/plugins/theme.lua".source = ../../../assets/nvim/lua/plugins/theme.lua;
      "nvim/lua/plugins/git.lua".source = ../../../assets/nvim/lua/plugins/git.lua;
      "nvim/lua/plugins/explorer.lua".source = ../../../assets/nvim/lua/plugins/explorer.lua;

      "nvim/lua/plugins/markdown.lua".text = ''
        return {
          {
            "MeanderingProgrammer/render-markdown.nvim",
            opts = {
              enabled = false,
              overrides = {
                preview = {
                  enabled = true,
                  render_modes = true,
                  anti_conceal = { enabled = false },
                  checkbox = { enabled = true },
                  heading = { icons = { "󰲡 ", "󰲣 ", "󰲥 ", "󰲧 ", "󰲩 ", "󰲫 " } },
                  win_options = {
                    number = { default = false, rendered = false },
                    relativenumber = { default = false, rendered = false },
                    signcolumn = { default = "no", rendered = "no" },
                    spell = { default = false, rendered = false },
                  },
                },
              },
            },
            keys = {
              { "<leader>cV", function() require("render-markdown").preview() end,
                ft = "markdown", desc = "Markdown Preview (terminal)" },
            },
          },
          ${lib.optionalString isGui ''
          {
            "iamcco/markdown-preview.nvim",
            dir = "${pkgs.vimPlugins.markdown-preview-nvim}",
            build = false,
            init = function()
              vim.g.mkdp_theme = "dark"
              vim.g.mkdp_markdown_css = "${previewCss}"
              vim.g.mkdp_highlight_css = "${previewHighlightCss}"
              vim.g.mkdp_page_title = "''${name}"
              vim.g.mkdp_combine_preview = 1
              vim.g.mkdp_auto_close = 0
              vim.g.mkdp_preview_options = { disable_filename = 1, sync_scroll_type = "middle" }
              vim.api.nvim_create_user_command("Md", "MarkdownPreviewToggle", { desc = "Markdown Preview" })
              vim.cmd([[cnoreabbrev <expr> md getcmdtype() ==# ':' && getcmdline() ==# 'md' ? 'Md' : 'md']])
              ${lib.optionalString isLinux ''
              vim.cmd([[
                function! MkdpOpen(url) abort
                  call jobstart(['${previewOpen}/bin/markdown-preview-open', a:url], { 'detach': v:true })
                endfunction
              ]])
              vim.g.mkdp_browserfunc = "MkdpOpen"
              ''}
            end,
            keys = {
              { "<leader>cv", "<cmd>MarkdownPreviewToggle<cr>", ft = "markdown", desc = "Markdown Preview" },
            },
          },
          ''}
          {
            "mfussenegger/nvim-lint",
            opts = function(_, opts) opts.linters_by_ft.markdown = nil end,
          },
          {
            "stevearc/conform.nvim",
            opts = function(_, opts)
              opts.formatters_by_ft.markdown = nil
              opts.formatters_by_ft["markdown.mdx"] = nil
            end,
          },
        }
      '';
    } // lib.optionalAttrs cfg.ide {
      "nvim/after/ftplugin/c.lua".source = ../../../assets/nvim/after/ftplugin/c_indent.lua;
      "nvim/after/ftplugin/java.lua".source = ../../../assets/nvim/after/ftplugin/c_indent.lua;
      "nvim/after/ftplugin/ocaml.lua".source = ../../../assets/nvim/after/ftplugin/c_indent.lua;
      "nvim/lua/config/ide_keymaps.lua".source = ../../../assets/nvim/lua/config/ide_keymaps.lua;
      "nvim/lua/config/clangd_db.lua".source = ../../../assets/nvim/lua/config/clangd_db.lua;
      "nvim/lua/config/code_nav.lua".source = ../../../assets/nvim/lua/config/code_nav.lua;
      "nvim/lua/plugins/ide.lua".source = ../../../assets/nvim/lua/plugins/ide.lua;
    };
  };
}
