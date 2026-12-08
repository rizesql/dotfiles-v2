require("lazyload").on_vim_enter(function()
  vim.g.auto_format = true

  vim.pack.add({
    { src = "https://github.com/stevearc/conform.nvim" },
  })

  -- What `vp fmt` formats. Not astro: it returns .astro files unchanged.
  local vp_fmt_filetypes = {}
  for _, ft in ipairs({
    "javascript",
    "javascriptreact",
    "typescript",
    "typescriptreact",
    "css",
    "scss",
    "less",
    "html",
    "json",
    "jsonc",
    "json5",
    "yaml",
    "mdx",
    "graphql",
  }) do
    vp_fmt_filetypes[ft] = { "vp_fmt" }
  end

  require("conform").setup({
    -- Filetypes without a formatter here fall back to their language server.
    -- Not while a file is under pi review (lua/pi_review.lua): formatting would fold
    -- unrelated changes into pi's hunks. <leader>cf still formats on demand.
    format_on_save = function(buf)
      if not vim.g.auto_format or vim.b[buf].pi_review then
        return
      end
      return { timeout_ms = 5000, lsp_format = "fallback" }
    end,
    formatters_by_ft = vim.tbl_extend("error", {
      lua = { "stylua" },
      -- nixd doesn't format without a configured formatter; nixfmt is the flake's own
      -- `nix fmt` (modules/tools.nix).
      nix = { "nixfmt" },
      -- A Vite+ project's own settings win; elsewhere rumdl reflows prose to the first
      -- guide line (modules/features/nvim/rumdl.toml).
      markdown = { "vp_fmt", "rumdl", stop_after_first = true },
    }, vp_fmt_filetypes),
    formatters = {
      -- Vite+ projects format with the `fmt` block of vite.config.ts, which only `vp fmt`
      -- reads: the oxfmt bundled with it fails to load that file on its own. Elsewhere
      -- the formatter is unavailable and these filetypes fall back to their server.
      vp_fmt = {
        command = require("conform.util").from_node_modules("vp"),
        args = { "fmt", "--stdin-filepath", "$FILENAME" },
        cwd = require("conform.util").root_file({
          "vite.config.ts",
          "vite.config.mts",
          "vite.config.js",
          "vite.config.mjs",
        }),
        require_cwd = true,
        condition = function(_, ctx)
          return require("node_modules").find_root(ctx.filename, ".bin/vp") ~= nil
        end,
      },
    },
  })

  vim.keymap.set({ "n", "x" }, "<leader>cf", function()
    require("conform").format({ lsp_format = "fallback" })
  end, { desc = "Format" })

  Snacks.toggle
    .new({
      name = "Auto-format",
      get = function()
        return vim.g.auto_format == true
      end,
      set = function(state)
        vim.g.auto_format = state
      end,
    })
    :map("<leader>uf")
end)
