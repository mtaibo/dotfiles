return {
  {
    "nvim-neo-tree/neo-tree.nvim",
    opts = {
      window = { mappings = { ["<LeftRelease>"] = "open" } },
      filesystem = {
        filtered_items = { hide_dotfiles = false, hide_gitignored = false },
      },
    },
  },
}
