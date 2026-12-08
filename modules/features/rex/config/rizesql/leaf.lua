-- `leaf rex install` writes its plugin to ~/.config/rex/plugins/leaf, which
-- stays outside the dotfiles, and appends a loader to init.lua. init.lua is a
-- link into the checkout now, so the loader lives here and skips a machine
-- where leaf was never installed.
local plugin = os.getenv("HOME") .. "/.config/rex/plugins/leaf/init.lua"
local ok, leaf = pcall(dofile, plugin)
if ok then
	leaf.setup({ bin = { "/opt/homebrew/bin/leaf" } })
end
