return {
  {
    "lewis6991/gitsigns.nvim",
    opts = {
      current_line_blame = false,
    },
  },

  {
    "tpope/vim-fugitive",
    cmd = {
      "Git",
      "G",
      "Gdiffsplit",
      "Gvdiffsplit",
      "Gread",
      "Gwrite",
      "Ggrep",
      "Gclog",
    },
    keys = {
      {
        "<leader>gs",
        "<cmd>Git<cr>",
        desc = "Git Status (Fugitive)",
      },
      {
        "<leader>gA",
        "<cmd>Git blame<cr>",
        desc = "Git Annotate (Fugitive)",
      },
    },
  },

  {
    "dlyongemallo/diffview-plus.nvim",
    version = "*",
    cmd = {
      "DiffviewOpen",
      "DiffviewClose",
      "DiffviewFileHistory",
    },
    keys = {
      {
        "<leader>gd",
        "<cmd>DiffviewOpen<cr>",
        desc = "Git Diff (Diffview)",
      },
      {
        "<leader>gH",
        "<cmd>DiffviewFileHistory %<cr>",
        desc = "Git File History (Diffview)",
      },
    },
  },
}
