-- <C-h/j/k/l> moves between nvim windows, and past the edge window into the
-- neighbouring Rex pane. The Rex side is modules/features/rex/config/rizesql/smart_splits.lua.
-- Outside Rex (zellij, a bare terminal) the backend doesn't detect, and the keys
-- only move between nvim windows, as plain <C-w>h did.
vim.pack.add({
  {
    src = "https://github.com/smart-splits-nvim/smart-splits.nvim",
    version = vim.version.range("3"),
  },
  { src = "https://github.com/rawnly/smart-splits-backend-rex" },
})

require("smart-splits-backend-rex").setup({})

local ss = require("smart-splits")
ss.setup({
  -- at nvim's outer edge with no Rex pane beyond it, stay put.
  move = { at_edge = "stop" },
  mux = {
    backend = "smart-splits-backend-rex",
    -- zellij and bare terminals have no backend on purpose.
    warn_if_unusable = false,
  },
})

vim.keymap.set(
  "n",
  "<C-h>",
  ss.move_cursor_left,
  { desc = "Go to left window or Rex pane" }
)
vim.keymap.set(
  "n",
  "<C-j>",
  ss.move_cursor_down,
  { desc = "Go to lower window or Rex pane" }
)
vim.keymap.set(
  "n",
  "<C-k>",
  ss.move_cursor_up,
  { desc = "Go to upper window or Rex pane" }
)
vim.keymap.set(
  "n",
  "<C-l>",
  ss.move_cursor_right,
  { desc = "Go to right window or Rex pane" }
)
