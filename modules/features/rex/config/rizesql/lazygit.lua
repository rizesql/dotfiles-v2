-- lazygit in a floating pane, started in the directory of the pane it was
-- opened from. Pressing the key again in lazygit hides the pane without
-- quitting, so the next press brings it back as it was. Quitting lazygit
-- closes the pane, and the next press starts a fresh one in the current cwd.
--
-- lazygit_pop moves the pane into a tab of its own and back. While it's a
-- tab, the toggle key switches between that tab and the one it came from.
local SHELL = "com.superlogical.terminal.shell"
local TERMINAL = "com.superlogical.terminal"
local LABEL = "lazygit"
local BOUNDS = { 0.04, 0.04, 0.92, 0.92 }

-- block id -> { origin = window id, bounds } for a lazygit pane in its own
-- tab: where popping it back in floats it, and at what size. Lost on a config
-- reload; it then goes back to the first other tab at BOUNDS.
local popped = {}

local function check(res, err)
	if err ~= nil then
		error(err, 0)
	end
	return res
end

-- the lazygit pane in this session, from the view rather than
-- target.resolve: Rex 1.0.0's resolve result has no layer_id, and the layer is
-- what gets hidden and shown. `floating` is false once it's in a tab.
local function find_lazygit(view)
	for _, window in ipairs((view and view.windows) or {}) do
		for _, layer in ipairs(window.layers or {}) do
			for _, block in ipairs(layer.blocks or {}) do
				if block.label == LABEL then
					return {
						block_id = block.block_id,
						layer_id = layer.layer_id,
						window_id = window.window_id,
						floating = layer.kind == "floating",
						bounds = layer.bounds,
					}
				end
			end
		end
	end
	return nil
end

-- the window holding `block_id`.
local function window_of(view, block_id)
	for _, window in ipairs((view and view.windows) or {}) do
		for _, layer in ipairs(window.layers or {}) do
			for _, block in ipairs(layer.blocks or {}) do
				if block.block_id == block_id then
					return window.window_id
				end
			end
		end
	end
	return nil
end

-- the first tiled block of `window_id`, or of the first other window with
-- one when that window is gone. A block has to be placed beside another
-- before it can float, so this is where lazygit lands when popped back in.
local function anchor_in(view, window_id, except)
	local fallback
	for _, window in ipairs((view and view.windows) or {}) do
		if window.window_id ~= except then
			for _, layer in ipairs(window.layers or {}) do
				local block = layer.kind == "tiled" and (layer.blocks or {})[1]
				if block then
					if window.window_id == window_id then
						return block.block_id
					end
					fallback = fallback or block.block_id
				end
			end
		end
	end
	return fallback
end

-- the working directory of the foreground program in `block_id`, so a pane
-- running nvim or pi gives its own cwd. rex.exec.session would also do this,
-- but Rex 1.0.0 doesn't have it yet.
local function cwd_of(block_id)
	local proc = rex.block.call(TERMINAL, "process", { block_id = block_id })
	local fg = proc and proc.foreground
	return fg and fg.cwd or nil
end

-- show `window_id` in the client that ran the action. focus_block and
-- focus_window only change the session's active window; the app keeps its
-- own current tab and doesn't follow it. Queued, so it runs after `run`
-- returns and the moves are done.
local function show_tab(ctx, window_id)
	rex.client.queue("session.select", { session_id = ctx.session_id, window_id = window_id })
end

-- float -> tab. new_window only starts new blocks, so the tab opens on a
-- placeholder, lazygit moves in beside it, and the placeholder closes.
local function pop_out(ctx, lg)
	local w = check(rex.session.new_window({
		window_label = LABEL,
		layout = { block = { flavor = SHELL, options = { command = { "/bin/sleep", "60" } } } },
	}))
	local placeholder = w.block_ids[1]
	check(rex.session.move_block({ block_id = lg.block_id, anchor_block_id = placeholder }))
	check(rex.call("block.close", { session_id = ctx.session_id, block_id = placeholder }))
	check(rex.session.focus_block({ block_id = lg.block_id }))
	show_tab(ctx, w.window_id)
	popped[lg.block_id] = { origin = lg.window_id, bounds = lg.bounds }
end

-- tab -> float. float_block on a tab's only block floats it inside that tab
-- and leaves the tab empty, so it moves to the origin tab first. Moving out
-- a tab's last block closes the tab.
local function pop_in(ctx, view, lg)
	local from = popped[lg.block_id] or {}
	local anchor = anchor_in(view, from.origin, lg.window_id)
	if anchor == nil then
		error("lazygit is in the only tab; there's no tab to float it over", 0)
	end
	check(rex.session.move_block({ block_id = lg.block_id, anchor_block_id = anchor }))
	check(rex.session.float_block({ block_id = lg.block_id, bounds = from.bounds or BOUNDS }))
	check(rex.session.focus_block({ block_id = lg.block_id }))
	show_tab(ctx, window_of(rex.session.view({}), lg.block_id))
	popped[lg.block_id] = nil
end

rex.action({
	name = "lazygit_toggle",
	title = "Toggle Lazygit",
	category = "Git",
	keywords = "git lazygit float",
	run = function(ctx)
		local view = rex.session.view({})
		local lg = find_lazygit(view)
		if lg ~= nil and not lg.floating then
			if lg.block_id ~= ctx.block_id then
				check(rex.session.focus_block({ block_id = lg.block_id }))
				show_tab(ctx, lg.window_id)
				return
			end
			-- "hiding" a lazygit tab goes back to the tab it came from, to the
			-- pane last focused there.
			local origin = (popped[lg.block_id] or {}).origin
			for _, window in ipairs(view.windows or {}) do
				if window.window_id == origin then
					check(rex.session.focus_window({ window_id = origin }))
					show_tab(ctx, origin)
					return
				end
			end
			local anchor = anchor_in(view, nil, lg.window_id)
			if anchor ~= nil then
				check(rex.session.focus_block({ block_id = anchor }))
				show_tab(ctx, window_of(view, anchor))
			end
			return
		end
		if lg ~= nil then
			local state = lg.block_id == ctx.block_id and "minimized" or "normal"
			check(rex.session.set_layer_state({
				layer_id = lg.layer_id,
				state = state,
				focus = state == "normal",
			}))
			return
		end

		check(rex.session.new_layer({
			bounds = BOUNDS,
			focus = true,
			layout = {
				block = {
					flavor = SHELL,
					label = LABEL,
					options = { command = { "lazygit" }, cwd = cwd_of(ctx.block_id) },
				},
			},
		}))
	end,
})

rex.action({
	name = "lazygit_pop",
	title = "Lazygit: Tab / Float",
	category = "Git",
	keywords = "git lazygit tab float pop",
	run = function(ctx)
		local view = rex.session.view({})
		local lg = find_lazygit(view)
		-- only the focused pane pops, so the key does nothing elsewhere.
		if lg == nil or lg.block_id ~= ctx.block_id then
			return false
		end
		if lg.floating then
			pop_out(ctx, lg)
		else
			pop_in(ctx, view, lg)
		end
		return true
	end,
})
