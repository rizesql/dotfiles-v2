-- editing from a popup (lazygit, the review picker) in the session's nvim
-- instead of a nested one. The popup runs `rex-edit [+LINE] PATH`
-- (modules/features/rex/rex-edit.sh), which runs editor_open on the popup's
-- block. editor_open puts the popup away and opens the file in a new tab of an
-- nvim that's already running, preferring one in the popup's own Rex tab. With
-- no nvim around, it starts one in a split. Closing that nvim tab, or quitting
-- that nvim, runs editor_return, which brings the popup back.
--
-- nvim's side is modules/features/nvim/nvim/lua/rex_editor.lua: it listens on
-- SOCKETS/<block uuid>, which is how a pane's nvim is found here, and it calls
-- editor_return. An nvim started before rex_editor.lua existed has no socket
-- and is skipped.
local SHELL = "com.superlogical.terminal.shell"
local TERMINAL = "com.superlogical.terminal"
-- Rex.app's PATH lacks the system profile, so rex.exec calls it by full path.
local NVIM = "/run/current-system/sw/bin/nvim"
-- must match rex_editor.lua. Under HOME rather than TMPDIR: a unix socket path
-- is capped at 104 bytes on macOS, and TMPDIR alone takes 49.
local SOCKETS = os.getenv("HOME") .. "/.cache/rex-nvim/"
local VIM_NAMES = { nvim = true }

local function check(res, err)
	if err ~= nil then
		error(err, 0)
	end
	return res
end

-- as in smart_splits.lua: `name` is the file that runs, which for a wrapped
-- nvim isn't `nvim`, so argv0 counts too.
local function runs_nvim(block_id)
	local proc = rex.block.call(TERMINAL, "process", { block_id = block_id })
	local fg = proc and proc.foreground
	if not fg then
		return false
	end
	for _, s in ipairs({ fg.name or "", (fg.argv0 or ""):match("[^/]*$") or "" }) do
		if VIM_NAMES[s:lower()] then
			return true
		end
	end
	return false
end

local function socket_of(block_id)
	return SOCKETS .. (block_id:gsub("^block:", ""))
end

-- a vimscript string literal: single quotes take everything but ' literally.
local function vimstr(s)
	return "'" .. (tostring(s):gsub("'", "''")) .. "'"
end

-- where `block_id` is: its window, its layer, and whether that layer floats.
local function locate(view, block_id)
	for _, window in ipairs((view and view.windows) or {}) do
		for _, layer in ipairs(window.layers or {}) do
			for _, block in ipairs(layer.blocks or {}) do
				if block.block_id == block_id then
					return { window = window, layer = layer, floating = layer.kind == "floating" }
				end
			end
		end
	end
	return nil
end

-- tiled blocks that could hold nvim, best first: the focused one of
-- `window`, the rest of `window`, then every other window's.
local function candidates(view, window, except)
	local out, seen = {}, { [except] = true }
	local function add(block_id)
		if block_id and not seen[block_id] then
			seen[block_id] = true
			out[#out + 1] = block_id
		end
	end
	local function add_tiled(w)
		for _, layer in ipairs(w.layers or {}) do
			if layer.kind == "tiled" then
				for _, block in ipairs(layer.blocks or {}) do
					add(block.block_id)
				end
			end
		end
	end
	add(window.focused_block_id)
	add_tiled(window)
	for _, w in ipairs(view.windows or {}) do
		if w.window_id ~= window.window_id then
			add(w.focused_block_id)
			add_tiled(w)
		end
	end
	return out
end

-- ask the nvim in `block_id` to open the file. False when it isn't nvim, has
-- no socket, or doesn't answer: a suspended nvim would hang without the
-- timeout.
local function open_in(block_id, args, back)
	if not runs_nvim(block_id) then
		return false
	end
	local expr = ("luaeval('require(\"rex_editor\").open(_A)', {'file': %s, 'line': %d, 'back': %s})"):format(
		vimstr(args.file),
		args.line or 1,
		vimstr(back)
	)
	local r = rex.exec({ NVIM, "--server", socket_of(block_id), "--remote-expr", expr }, { timeout = 3 })
	return r ~= nil and r.ok
end

-- show `window_id` in the client. As in pi.lua: from `rex do` the queue raises
-- unless Rex.app has Remote Control on, and the session's active window has
-- changed by then anyway.
local function show_tab(ctx, window_id)
	pcall(rex.client.queue, "session.select", { session_id = ctx.session_id, window_id = window_id })
end

local function dir_of(path)
	return path:match("^(.*)/[^/]*$") or path
end

rex.action({
	name = "editor_open",
	title = "Edit in nvim",
	category = "Editor",
	args = { file = "string", line = "number" },
	run = function(ctx, args)
		local view = rex.session.view({})
		local popup = locate(view, ctx.block_id)
		if popup == nil then
			error("editor_open: run it on a popup's block (rex do -b)", 0)
		end

		local nvim
		for _, block_id in ipairs(candidates(view, popup.window, ctx.block_id)) do
			if open_in(block_id, args, ctx.block_id) then
				nvim = block_id
				break
			end
		end

		if nvim == nil then
			-- no nvim: start one beside the popup's tab content, or in a tab of
			-- its own when the popup is a tab (lazygit_pop). rex_editor.lua
			-- sees REX_EDIT_BACK and returns to the popup when it quits.
			local options = {
				command = { "nvim", "+" .. (args.line or 1), "--", args.file },
				cwd = dir_of(args.file),
				env = { REX_EDIT_BACK = ctx.block_id },
			}
			local layout = { block = { flavor = SHELL, options = options } }
			local anchor = popup.floating and candidates(view, popup.window, ctx.block_id)[1]
			if anchor and locate(view, anchor).window.window_id == popup.window.window_id then
				local res = check(rex.session.new_split({
					anchor_id = anchor,
					direction = "horizontal",
					side = "after",
					focus = true,
					layout = layout,
				}))
				nvim = res.block_ids[1]
			else
				local res = check(rex.session.new_window({ layout = layout }))
				nvim = res.block_ids[1]
			end
		end

		if popup.floating then
			check(rex.session.set_layer_state({ layer_id = popup.layer.layer_id, state = "minimized", focus = false }))
		end
		check(rex.session.focus_block({ block_id = nvim }))
		show_tab(ctx, locate(rex.session.view({}), nvim).window.window_id)
	end,
})

-- bring the popup editor_open put away back. Run by nvim on the popup's block;
-- does nothing if the popup has quit since.
rex.action({
	name = "editor_return",
	title = "Return from nvim",
	category = "Editor",
	run = function(ctx)
		local popup = locate(rex.session.view({}), ctx.block_id)
		if popup == nil then
			return
		end
		if popup.floating then
			check(rex.session.set_layer_state({ layer_id = popup.layer.layer_id, state = "normal", focus = true }))
		else
			check(rex.session.focus_block({ block_id = ctx.block_id }))
		end
		show_tab(ctx, popup.window.window_id)
	end,
})
