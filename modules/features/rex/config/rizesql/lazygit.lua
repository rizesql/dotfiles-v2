-- lazygit in a floating pane, started in the directory of the pane it was
-- opened from. Pressing the key again in lazygit hides the pane without
-- quitting, so the next press brings it back as it was. Quitting lazygit
-- closes the pane, and the next press starts a fresh one in the current cwd.
local SHELL = "com.superlogical.terminal.shell"
local LABEL = "lazygit"
local BOUNDS = { 0.04, 0.04, 0.92, 0.92 }

-- the lazygit pane in this session, found by its label.
local function find_lazygit(ctx)
	local res = rex.call("target.resolve", {
		kinds = { "block" },
		queries = { LABEL },
		context = { block_id = ctx.block_id },
	})
	local hit = res and res.results and res.results[1]
	if hit == nil or hit.status ~= "found" then
		return nil
	end
	return hit.match or hit
end

-- the working directory of the program in `block_id`, which a shell's own
-- $PWD wouldn't give for a pane running nvim or pi.
local function cwd_of(block_id)
	local r = rex.exec.session({ "pwd" }, { block = block_id })
	if r == nil or not r.ok then
		return nil
	end
	return (r.output:gsub("%s+$", ""))
end

rex.action({
	name = "lazygit_toggle",
	title = "Toggle Lazygit",
	category = "Git",
	keywords = "git lazygit float",
	run = function(ctx)
		local lg = find_lazygit(ctx)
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
