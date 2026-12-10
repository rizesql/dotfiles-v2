-- claude.ai's usage page in a float: claude-usage
-- (modules/features/claude/usage.mjs) draws each account's session and weekly
-- limits, live. The key opens it, or focuses it when it's open elsewhere, and
-- pressing it in the float closes it, as q and esc do. No capsule: closed is
-- closed.
local SHELL = "com.superlogical.terminal.shell"
local LABEL = "claude usage"
local BOUNDS = { 0.2, 0.25, 0.6, 0.5 }
-- modules/features/claude/default.nix installs it; Rex.app's PATH lacks the
-- system profile, so it's called by full path.
local USAGE = "/run/current-system/sw/bin/claude-usage"

local function check(res, err)
	if err ~= nil then
		error(err, 0)
	end
	return res
end

local function find()
	local view = rex.session.view({})
	for _, window in ipairs((view and view.windows) or {}) do
		for _, layer in ipairs(window.layers or {}) do
			for _, block in ipairs(layer.blocks or {}) do
				if block.label == LABEL then
					return block.block_id
				end
			end
		end
	end
	return nil
end

rex.action({
	name = "usage_toggle",
	title = "Claude Usage",
	category = "pi",
	keywords = "claude usage limits session weekly",
	run = function(ctx)
		local open = find()
		if open == ctx.block_id then
			return check(rex.call("block.close", { session_id = ctx.session_id, block_id = open }))
		end
		if open ~= nil then
			-- another tab's float: drop it, so the new one opens where you are.
			check(rex.call("block.close", { session_id = ctx.session_id, block_id = open }))
		end
		check(rex.session.new_layer({
			bounds = BOUNDS,
			focus = true,
			layout = { block = { flavor = SHELL, label = LABEL, options = { command = { USAGE } } } },
		}))
	end,
})
