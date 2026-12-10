-- Review pi's edits inline (lua/pi_review.lua). plugin/mini.lua puts its source in
-- front of git for mini.diff.

require("lazyload").on_vim_enter(function()
  require("pi_review").setup()
end)
