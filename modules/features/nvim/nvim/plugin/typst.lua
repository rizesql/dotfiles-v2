require("lazyload").on_vim_enter(function()
  vim.pack.add({
    {
      src = "https://github.com/chomosuke/typst-preview.nvim",
      version = vim.version.range("1.*"),
    },
  })

  require("typst-preview").setup({
    -- Both come from nix (modules/features/nvim/default.nix); without these the plugin
    -- downloads its own copies.
    dependencies_bin = { tinymist = "tinymist", websocat = "websocat" },
    -- Preview the whole course from any note, like the pinned LSP (after/lsp/tinymist.lua).
    get_main_file = function(path)
      local root = vim.fs.root(path, "main.typ")
      return root and vim.fs.joinpath(root, "main.typ") or path
    end,
  })
end)
