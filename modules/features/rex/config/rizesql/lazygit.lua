-- lazygit in a floating pane, started in the directory of the pane it was
-- opened from. Pressing the key again in lazygit hides the pane without
-- quitting, so the next press brings it back as it was. Quitting lazygit
-- closes the pane, and the next press starts a fresh one in the current cwd.
local SHELL = "com.superlogical.terminal.shell"
local TERMINAL = "com.superlogical.terminal"
local LABEL = "lazygit"
local BOUNDS = { 0.04, 0.04, 0.92, 0.92 }

-- the floating lazygit pane in this session, from the view rather than
-- target.resolve: Rex 1.0.0's resolve result has no layer_id, and the layer is
-- what gets hidden and shown.
local function find_lazygit()
	local view = rex.session.view({})
	for _, window in ipairs((view and view.windows) or {}) do
		for _, layer in ipairs(window.layers or {}) do
			if layer.kind == "floating" then
				for _, block in ipairs(layer.blocks or {}) do
					if block.label == LABEL then
						return { block_id = block.block_id, layer_id = layer.layer_id }
					end
				end
			end
		end
	end
	return nil
end

-- the working directory of the foreground program in `block_id`, so a pane
-- running nvim or pi gives its own cwd. rex.exec.session would also do this,
-- but Rex 1.0.0 doesn't have it yet.
local function cwd_of(block_id)
	local proc = rex.block.call(TERMINAL, "process", { block_id = block_id })
	local fg = proc and proc.foreground
	return fg and fg.cwd or nil
end

rex.action({
	name = "lazygit_toggle",
	title = "Toggle Lazygit",
	category = "Git",
	keywords = "git lazygit float",
	run = function(ctx)
		local lg = find_lazygit()
		if lg ~= nil then
			local state = lg.block_id == ctx.block_id and "minimized" or "normal"
			local _, err = rex.session.set_layer_state({
				layer_id = lg.layer_id,
				state = state,
				focus = state == "normal",
			})
			if err ~= nil then
				error(err, 0)
			end
			return
		end

		local _, err = rex.session.new_layer({
			bounds = BOUNDS,
			focus = true,
			layout = {
				block = {
					flavor = SHELL,
					label = LABEL,
					options = { command = { "lazygit" }, cwd = cwd_of(ctx.block_id) },
				},
			},
		})
		if err ~= nil then
			error(err, 0)
		end
	end,
})
