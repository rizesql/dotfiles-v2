---@type vim.lsp.Config
return {
  -- lspconfig falls back to `.git` for Tailwind 4, which has no config file, so the
  -- server would start in every repo. Start it only where the project has tailwindcss.
  root_dir = function(bufnr, on_dir)
    local file = vim.api.nvim_buf_get_name(bufnr)
    local root = file ~= "" and require("node_modules").find_root(file, "tailwindcss")
    if root then
      on_dir(root)
    end
  end,
  settings = {
    tailwindCSS = {
      -- The defaults plus uniwind's React Native props
      -- (https://docs.uniwind.dev/quickstart). Harmless where uniwind isn't used.
      classAttributes = {
        "class",
        "className",
        "class:list",
        "classList",
      },
    },
  },
}
