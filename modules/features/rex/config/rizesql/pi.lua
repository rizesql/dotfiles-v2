-- pi in a floating pane on the right edge, full height. Every pi session is
-- its own floating pane, and a window shows one at a time. Hiding a pi pane
-- detaches it: it keeps running, but unlike a minimized float it leaves no
-- capsule over the content. It comes back at the size it had when hidden.
--
-- pi_pop moves the focused pi float into a tab of its own and back, as
-- lazygit_pop does for lazygit. While it's a tab, pi_toggle inside it goes
-- back to the tab it came from.
local SHELL = "com.superlogical.terminal.shell"
local TERMINAL = "com.superlogical.terminal"
-- pi panes are told apart from other panes by this label prefix.
local PREFIX = "pi · "
-- the share of the window's width a new pi pane takes.
local WIDTH = 0.4
local BOUNDS = { 1 - WIDTH, 0, WIDTH, 1 }
-- the session picker, an fzf over `pi --resume`'s list. modules/features/pi/
-- default.nix installs it; Rex.app's PATH lacks the system profile, so it's
-- called by full path. It reports the choice back through pi_open.
local PICK = "/run/current-system/sw/bin/pi-pick"
local PICK_BOUNDS = { 0.15, 0.2, 0.7, 0.6 }

-- the last pi pane shown, so toggling brings back the one you hid rather than
-- whichever comes first in the view.
local last_shown
-- block id -> the pi session id the pane was started with. Lost on a config
-- reload; session_of falls back to what pi reports to Rex.
local started_with = {}
-- block id -> the bounds a pi pane had when it was hidden. Detaching drops
-- the floating layer and its bounds with it, so they're kept here. Lost on a
-- config reload, and the pane comes back at BOUNDS.
local hidden_bounds = {}
-- block id -> { origin = window id, bounds } for a pi pane in its own tab:
-- where popping it back in floats it, and at what size. Lost on a config
-- reload; it then goes back to the first other tab at BOUNDS.
local popped = {}

math.randomseed(os.time() + math.floor(os.clock() * 1e6))

-- a v4 uuid: pi accepts any id, and a uuid matches Rex's built-in
-- `pi --session <uuid>` resume rule.
local function uuid()
	return (
		("xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx"):gsub("[xy]", function(c)
			local v = c == "x" and math.random(0, 15) or math.random(8, 11)
			return ("%x"):format(v)
		end)
	)
end

-- cut `s` to at most `n` bytes without splitting a UTF-8 character.
local function cut(s, n)
	if #s <= n then
		return s
	end
	s = s:sub(1, n)
	return (s:gsub("[\128-\191]*$", ""):gsub("[\192-\255]$", "")) .. "…"
end

local function is_pi(block)
	return type(block.label) == "string" and block.label:sub(1, #PREFIX) == PREFIX
end

local function check(res, err)
	if err ~= nil then
		error(err, 0)
	end
	return res
end

-- the session a pi pane holds now. pi reports it to Rex for resume once the
-- session has a message, and that follows /new and /resume inside pi, so it
-- wins over the id the pane was started with.
local function session_of(block_id)
	local res = rex.block.call(TERMINAL, "program_resume_records", { block_id = block_id })
	for _, record in ipairs((res and res.records) or {}) do
		local cmd = record.command or {}
		if record.program == "pi" and cmd[#cmd - 1] == "--session" then
			return cmd[#cmd]
		end
	end
	return started_with[block_id]
end

local function cwd_of(block_id)
	local proc = rex.block.call(TERMINAL, "process", { block_id = block_id })
	local fg = proc and proc.foreground
	return fg and fg.cwd or nil
end

-- what the window holding `block_id` has: its tiled panes, and its pi panes
-- as { block_id, layer_id, label, hidden, bounds }.
local function scan(block_id)
	local view = rex.session.view({})
	for _, window in ipairs((view and view.windows) or {}) do
		local tiled, pis, found = {}, {}, false
		for _, layer in ipairs(window.layers or {}) do
			for _, block in ipairs(layer.blocks or {}) do
				found = found or block.block_id == block_id
				if layer.kind == "tiled" then
					tiled[#tiled + 1] = block
				elseif is_pi(block) then
					pis[#pis + 1] = {
						block_id = block.block_id,
						layer_id = layer.layer_id,
						label = block.label,
						hidden = layer.state == "minimized",
						bounds = layer.bounds,
					}
				end
			end
		end
		if found then
			return { window_id = window.window_id, tiled = tiled, pis = pis }
		end
	end
	return { tiled = {}, pis = {} }
end

-- pi panes in a tab of their own, in any window, as { block_id, window_id,
-- label, tabbed }. A pi block in a tiled layer is one that pi_pop moved there.
local function tabbed_pis(view)
	local out = {}
	for _, window in ipairs((view and view.windows) or {}) do
		for _, layer in ipairs(window.layers or {}) do
			for _, block in ipairs(layer.blocks or {}) do
				if layer.kind == "tiled" and is_pi(block) then
					out[#out + 1] = {
						block_id = block.block_id,
						window_id = window.window_id,
						label = block.label,
						tabbed = true,
					}
				end
			end
		end
	end
	return out
end

-- the tabbed pi pane `block_id`, or nil when it isn't one.
local function tabbed_of(view, block_id)
	for _, p in ipairs(tabbed_pis(view)) do
		if p.block_id == block_id then
			return p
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
-- before it can float, so this is where a pi tab lands when popped back in.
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

-- show `window_id` in the client that ran the action. focus_block and
-- focus_window only change the session's active window; the app keeps its
-- own current tab and doesn't follow it. Queued, so it runs after `run`
-- returns. pi_open runs from pi-pick through `rex do`, and there the queue
-- raises unless Rex.app has Remote Control on; the session's active window
-- has changed by then, so that's not worth failing the action over.
local function show_tab(ctx, window_id)
	pcall(rex.client.queue, "session.select", { session_id = ctx.session_id, window_id = window_id })
end

-- go to the tab of tabbed pi `p`.
local function show_tabbed(ctx, p)
	check(rex.session.focus_block({ block_id = p.block_id }))
	show_tab(ctx, p.window_id)
	last_shown = p.block_id
end

-- pi panes hidden by the split version of this file: detached, not floating.
local function detached_pis()
	local res = rex.session.list_blocks({})
	local out = {}
	for _, block in ipairs((res and res.blocks) or {}) do
		if is_pi(block) and block.placement == "detached" then
			out[#out + 1] = { block_id = block.block_id, label = block.label, detached = true, hidden = true }
		end
	end
	return out
end

-- every pi pane: this window's floats, then detached panes, then pi tabs.
local function all_pis(w)
	local out = {}
	for _, p in ipairs(w.pis) do
		out[#out + 1] = p
	end
	for _, p in ipairs(detached_pis()) do
		out[#out + 1] = p
	end
	for _, p in ipairs(tabbed_pis(rex.session.view({}))) do
		out[#out + 1] = p
	end
	return out
end

local function shown_of(w)
	for _, p in ipairs(w.pis) do
		if not p.hidden then
			return p
		end
	end
	return nil
end

-- the pane whose cwd a new pi starts in: the one you're in, unless that's pi.
local function source_for(ctx, w)
	for _, block in ipairs(w.tiled) do
		if block.block_id == ctx.block_id then
			return block.block_id
		end
	end
	return w.tiled[1] and w.tiled[1].block_id or ctx.block_id
end

local function hide(p)
	hidden_bounds[p.block_id] = p.bounds
	check(rex.session.detach_block({ block_id = p.block_id }))
end

-- show `p` in place of whatever pi pane `w` shows.
local function show(w, p)
	local current = shown_of(w)
	if current ~= nil and current.block_id ~= p.block_id then
		hide(current)
	end
	if p.detached then
		-- a detached block has to be placed before it can float.
		check(rex.session.move_block({ block_id = p.block_id, anchor_block_id = w.tiled[1].block_id }))
		check(rex.session.float_block({ block_id = p.block_id, bounds = hidden_bounds[p.block_id] or BOUNDS }))
		check(rex.session.focus_block({ block_id = p.block_id }))
	else
		-- a pi float minimized before hiding switched to detaching.
		check(rex.session.set_layer_state({ layer_id = p.layer_id, state = "normal", focus = true }))
	end
	last_shown = p.block_id
end

-- leave pi tab `block_id` for the tab it came from, to the pane last focused
-- there, or for the first other tab when that one is gone. This is what
-- "hiding" a pi tab means.
local function leave_tab(ctx, view, block_id)
	local origin = (popped[block_id] or {}).origin
	for _, window in ipairs(view.windows or {}) do
		if window.window_id == origin then
			check(rex.session.focus_window({ window_id = origin }))
			return show_tab(ctx, origin)
		end
	end
	local anchor = anchor_in(view, nil, window_of(view, block_id))
	if anchor ~= nil then
		check(rex.session.focus_block({ block_id = anchor }))
		show_tab(ctx, window_of(view, anchor))
	end
end

-- float -> tab. new_window only starts new blocks, so the tab opens on a
-- placeholder, pi moves in beside it, and the placeholder closes. The tab
-- takes the pane's label.
local function pop_out(ctx, w, p)
	local tab = check(rex.session.new_window({
		window_label = p.label,
		layout = { block = { flavor = SHELL, options = { command = { "/bin/sleep", "60" } } } },
	}))
	local placeholder = tab.block_ids[1]
	check(rex.session.move_block({ block_id = p.block_id, anchor_block_id = placeholder }))
	check(rex.call("block.close", { session_id = ctx.session_id, block_id = placeholder }))
	check(rex.session.focus_block({ block_id = p.block_id }))
	show_tab(ctx, tab.window_id)
	popped[p.block_id] = { origin = w.window_id, bounds = p.bounds }
	last_shown = p.block_id
end

-- tab -> float. float_block on a tab's only block floats it inside that tab
-- and leaves the tab empty, so it moves to the origin tab first. Moving out
-- a tab's last block closes the tab. A pi float the origin tab already shows
-- gets hidden, so a window still shows one pi at a time.
local function pop_in(ctx, view, p)
	local from = popped[p.block_id] or {}
	local anchor = anchor_in(view, from.origin, p.window_id)
	if anchor == nil then
		error("pi is in the only tab; there's no tab to float it over", 0)
	end
	check(rex.session.move_block({ block_id = p.block_id, anchor_block_id = anchor }))
	local current = shown_of(scan(p.block_id))
	if current ~= nil then
		hide(current)
	end
	check(rex.session.float_block({ block_id = p.block_id, bounds = from.bounds or BOUNDS }))
	check(rex.session.focus_block({ block_id = p.block_id }))
	show_tab(ctx, window_of(rex.session.view({}), p.block_id))
	popped[p.block_id] = nil
	last_shown = p.block_id
end

-- pop the focused pi pane into a tab or back. Returns false when the focused
-- pane isn't pi, so pane_pop can try lazygit instead.
local function pop(ctx)
	local view = rex.session.view({})
	local tabbed = tabbed_of(view, ctx.block_id)
	if tabbed ~= nil then
		pop_in(ctx, view, tabbed)
		return true
	end
	local w = scan(ctx.block_id)
	local current = shown_of(w)
	if current ~= nil and current.block_id == ctx.block_id then
		pop_out(ctx, w, current)
		return true
	end
	return false
end

-- start pi in a new floating pane, in the cwd of `source`. With a `session`,
-- resume it; otherwise start a new one under an id chosen here, so the picker
-- knows what the pane holds before pi writes anything.
local function start(w, source, session)
	local current = shown_of(w)
	if current ~= nil then
		hide(current)
	end
	local id, args, title
	if session ~= nil then
		id, args, title = session.id, { "--session", session.id }, session.title
	else
		id = uuid()
		args, title = { "--session-id", id }, "new " .. os.date("%H:%M")
	end
	local res, err = rex.session.new_layer({
		window_id = w.window_id,
		bounds = BOUNDS,
		focus = true,
		layout = {
			block = {
				flavor = SHELL,
				-- labels are at most 64 bytes.
				label = PREFIX .. cut(title, 40),
				options = { command = { "pi", unpack(args) }, cwd = cwd_of(source) },
			},
		},
	})
	check(res, err)
	last_shown = res and res.block_ids and res.block_ids[1]
	if last_shown ~= nil then
		started_with[last_shown] = id
	end
end

rex.action({
	name = "pi_toggle",
	title = "Toggle pi",
	category = "pi",
	keywords = "pi agent sidebar toggle",
	run = function(ctx)
		local view = rex.session.view({})
		if tabbed_of(view, ctx.block_id) ~= nil then
			return leave_tab(ctx, view, ctx.block_id)
		end

		local w = scan(ctx.block_id)
		local current = shown_of(w)
		if current ~= nil then
			if current.block_id == ctx.block_id then
				hide(current)
			else
				show(w, current)
			end
			return
		end

		-- hidden floats first, then pi tabs, which the toggle goes to rather
		-- than pulls in.
		local hidden = all_pis(w)
		local function reveal(p)
			if p.tabbed then
				return show_tabbed(ctx, p)
			end
			return show(w, p)
		end
		for _, p in ipairs(hidden) do
			if p.block_id == last_shown then
				return reveal(p)
			end
		end
		if hidden[1] ~= nil then
			return reveal(hidden[1])
		end
		start(w, source_for(ctx, w))
	end,
})

rex.action({
	name = "pi_pop",
	title = "pi: Tab / Float",
	category = "pi",
	keywords = "pi agent tab float pop",
	-- true when the focused pane was pi and moved; pane_pop reads it.
	run = function(ctx)
		return pop(ctx)
	end,
})

rex.action({
	name = "pi_new",
	title = "New pi Session",
	category = "pi",
	keywords = "pi agent new session",
	run = function(ctx)
		local w = scan(ctx.block_id)
		start(w, source_for(ctx, w))
	end,
})

rex.action({
	name = "pi_sessions",
	title = "pi Sessions…",
	category = "pi",
	keywords = "pi agent sessions resume switch",
	run = function(ctx)
		local w = scan(ctx.block_id)
		local source = source_for(ctx, w)
		-- sessions already open in a pane, so the picker can mark them.
		local open = {}
		for _, p in ipairs(all_pis(w)) do
			open[#open + 1] = session_of(p.block_id)
		end
		check(rex.session.new_layer({
			window_id = w.window_id,
			bounds = PICK_BOUNDS,
			focus = true,
			layout = {
				block = {
					flavor = SHELL,
					label = "pi sessions",
					options = {
						command = { PICK, cwd_of(source) or os.getenv("HOME"), source, table.concat(open, ",") },
					},
				},
			},
		}))
	end,
})

-- what pi-pick runs once you choose: show the pane that already holds the
-- session, or start pi on it. `source` is the pane the picker was opened from.
rex.action({
	name = "pi_open",
	title = "Open pi Session",
	category = "pi",
	args = { session = "string", source = "string", title = "string?" },
	run = function(ctx, args)
		local w = scan(args.source)
		if args.session == "new" then
			return start(w, args.source)
		end
		-- a session open anywhere, a tab included, gets focused: starting it
		-- again would have two pi processes writing one session file.
		for _, p in ipairs(all_pis(w)) do
			if session_of(p.block_id) == args.session then
				if p.tabbed then
					return show_tabbed(ctx, p)
				end
				return show(w, p)
			end
		end
		local title = args.title ~= nil and args.title ~= "" and args.title or args.session
		start(w, args.source, { id = args.session, title = title })
	end,
})
