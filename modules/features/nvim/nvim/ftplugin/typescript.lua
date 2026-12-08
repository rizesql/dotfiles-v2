-- Whole-file source actions. vtsls offers the `.ts` ones; `source.fixAll` also matches
-- oxlint's `source.fixAll.oxc`, so with both attached <leader>cx asks which to run.

---@param kind string code action kind; servers also return its sub-kinds
local function source_action(kind)
  return function()
    vim.lsp.buf.code_action({
      apply = true,
      context = { only = { kind }, diagnostics = {} },
    })
  end
end

vim.keymap.set(
  "n",
  "<leader>cM",
  source_action("source.addMissingImports.ts"),
  { buffer = true, desc = "Add missing imports" }
)
vim.keymap.set(
  "n",
  "<leader>cu",
  source_action("source.removeUnusedImports"),
  { buffer = true, desc = "Remove unused imports" }
)
vim.keymap.set(
  "n",
  "<leader>cx",
  source_action("source.fixAll"),
  { buffer = true, desc = "Fix all" }
)
