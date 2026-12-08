local inlay_hints = {
  parameterNames = { enabled = "literals" },
  functionLikeReturnTypes = { enabled = true },
  propertyDeclarationTypes = { enabled = true },
  enumMemberValues = { enabled = true },
}

---@type vim.lsp.Config
return {
  settings = {
    vtsls = {
      -- vtsls bundles its own TypeScript. Use the project's, so diagnostics match
      -- `astro check` / `tsc` and tsconfig plugins (@astrojs/ts-plugin) load.
      autoUseWorkspaceTsdk = true,
    },
    typescript = {
      inlayHints = inlay_hints,
      -- Snacks.rename.rename_file (<leader>cR) asks the server to fix imports.
      updateImportsOnFileMove = { enabled = "always" },
    },
    javascript = {
      inlayHints = inlay_hints,
      updateImportsOnFileMove = { enabled = "always" },
    },
  },
}
