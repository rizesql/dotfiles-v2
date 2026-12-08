-- ctrl+h/j/k/l moves between nvim windows and Rex panes as one grid. From
-- dmmulroy/.dotfiles (home/.config/rex/dmmulroy/smart_splits.lua).
--
-- When nvim is in the foreground the key falls through to it, and
-- smart-splits.nvim (nvim/plugin/smart_splits.lua) asks Rex to move focus once
-- nvim reaches its edge window. In any other pane Rex moves focus itself. At
-- the outer edge focus can't move, so the key reaches the program: ctrl+l
-- still clears a shell when there is no pane to the right.
local TERMINAL = "com.superlogical.terminal"
local VIM_NAMES = { vi = true, vim = true, nvim = true, view = true, vimdiff = true, nvimdiff = true }

local function foreground_is_vim(ctx)
	local proc = rex.block.call(TERMINAL, "process", { block_id = ctx.block_id })
	local fg = proc and proc.foreground
	if not fg then
		return false
	end
	-- `name` is the file that runs, which for a wrapped nvim isn't `nvim`, so
	-- check argv0 too.
	for _, s in ipairs({ fg.name or "", (fg.argv0 or ""):match("[^/]*$") or "" }) do
		if VIM_NAMES[s:lower()] then
			return true
		end
	end
	return false
end

for key, direction in pairs({ h = "left", j = "down", k = "up", l = "right" }) do
	rex.bind("ctrl+" .. key, function(ctx)
		if foreground_is_vim(ctx) then
			return false
		end
		local before = rex.session.view({})
		local after = rex.session.focus_direction({ direction = direction })
		-- an unchanged revision means focus didn't move: hand the key on.
		return before ~= nil and after ~= nil and after.revision ~= before.revision
	end)
end
