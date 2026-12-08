-- cssls only knows standard at-rules. lightningcss adds @custom-media, Tailwind 4 adds
-- @theme, @utility and @apply; without this each one is a warning.
local lint = { unknownAtRules = "ignore" }

---@type vim.lsp.Config
return {
  settings = {
    css = { lint = lint },
    scss = { lint = lint },
    less = { lint = lint },
  },
}
