-- pi's pending hunks in a floating pane: pi-review-pick, an fzf list with
-- accept/reject keys (modules/features/pi/config/agent/scripts/review-pick.sh).
--
-- While a repo has something pending, its picker stays around: closing it (q,
-- esc, the key) minimizes it to a capsule labelled `review · <n>`, and it only
-- quits once nothing is left. pi keeps the capsule current: at agent_end,
-- extensions/pi-review.ts runs `rex do review_sync repo=<toplevel>` from pi's
-- pane, which creates the capsule in pi's window if there's none, relabels it,
-- and reloads its list. The picker runs review_sync after each accept/reject
-- too, so it relabels itself and closes once the inbox is empty.
--
-- Nothing here is kept in memory: a picker is a floating block labelled
-- `review…`, and its repo is the cwd of the picker's process, which starts in
-- the repo's top level. A config reload loses nothing.
local SHELL = "com.superlogical.terminal.shell"
local TERMINAL = "com.superlogical.terminal"
local PREFIX = "review"
local BOUNDS = { 0.05, 0.05, 0.9, 0.9 }
-- modules/features/pi/default.nix installs these; Rex.app's PATH lacks the
-- system profile, so they're called by full path.
local BIN = "/run/current-system/sw/bin/"
local PICK = BIN .. "pi-review-pick"
local COUNT = { BIN .. "pi-review", "count" }
local GIT = BIN .. "git"
-- fzf's reload key in the picker (ctrl-r), typed into its terminal.
local RELOAD = "\x12"

local function check(res, err)
	if err ~= nil then
		error(err, 0)
	end
	return res
end

local function proc_of(block_id)
	return rex.block.call(TERMINAL, "process", { block_id = block_id }) or {}
end

-- the repo `block_id`'s foreground program is in, or nil outside one.
local function repo_of_pane(block_id)
	local fg = proc_of(block_id).foreground
	if not (fg and fg.cwd) then
		return nil
	end
	local r = rex.exec({ GIT, "rev-parse", "--show-toplevel" }, { cwd = fg.cwd, timeout = 5 })
	return r and r.ok and (r.stdout:gsub("%s+$", "")) or nil
end

-- every picker in the session, as { block_id, layer_id, window_id, minimized,
-- repo }. The repo is the cwd of the picker's own process, not its foreground:
-- nvim opened from it can cd elsewhere.
local function pickers()
	local out = {}
	local view = rex.session.view({})
	for _, window in ipairs((view and view.windows) or {}) do
		for _, layer in ipairs(window.layers or {}) do
			for _, block in ipairs(layer.blocks or {}) do
				local label = block.label or ""
				if layer.kind == "floating" and label:sub(1, #PREFIX) == PREFIX then
					local child = proc_of(block.block_id).child
					out[#out + 1] = {
						block_id = block.block_id,
						layer_id = layer.layer_id,
						window_id = window.window_id,
						minimized = layer.state == "minimized",
						repo = child and child.cwd,
					}
				end
			end
		end
	end
	return out
end

local function window_of(block_id)
	local view = rex.session.view({})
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

-- how many hunks, deleted files and binary files wait in `repo`'s inbox. 0 when
-- pi-review fails, so a broken inbox doesn't leave a capsule stuck open.
local function pending(repo)
	local r = rex.exec(COUNT, { cwd = repo, timeout = 10 })
	return (r and r.ok and tonumber(r.stdout:match("%d+"))) or 0
end

local function label(n)
	return n > 0 and ("%s · %d"):format(PREFIX, n) or PREFIX
end

local function close(ctx, p)
	check(rex.call("block.close", { session_id = ctx.session_id, block_id = p.block_id }))
end

local function reload(p)
	rex.block.call(TERMINAL, "write", { block_id = p.block_id, data = RELOAD })
end

local function open(window_id, repo, n, minimized)
	local res = check(rex.session.new_layer({
		window_id = window_id,
		bounds = BOUNDS,
		focus = not minimized,
		layout = {
			block = {
				flavor = SHELL,
				label = label(n),
				options = { command = { PICK, repo }, cwd = repo },
			},
		},
	}))
	if minimized then
		check(rex.session.set_layer_state({ layer_id = res.layer_id, state = "minimized", focus = false }))
	end
end

-- minimize the picker while there's something to come back to, quit otherwise.
local function put_away(ctx, p)
	if pending(p.repo) > 0 then
		check(rex.session.set_layer_state({ layer_id = p.layer_id, state = "minimized", focus = false }))
	else
		close(ctx, p)
	end
end

local function picker_of(block_id)
	for _, p in ipairs(pickers()) do
		if p.block_id == block_id then
			return p
		end
	end
	return nil
end

rex.action({
	name = "review_toggle",
	title = "pi Review",
	category = "pi",
	keywords = "pi review hunks accept reject diff",
	run = function(ctx)
		local self = picker_of(ctx.block_id)
		if self ~= nil then
			return put_away(ctx, self)
		end
		local repo = repo_of_pane(ctx.block_id)
		if repo == nil then
			error("pi review: this pane isn't in a git repo", 0)
		end
		local window = window_of(ctx.block_id)
		for _, p in ipairs(pickers()) do
			if p.repo == repo and p.window_id == window then
				check(rex.session.set_layer_state({ layer_id = p.layer_id, state = "normal", focus = true }))
				-- it may have sat minimized through your own edits.
				return reload(p)
			end
		end
		open(window, repo, pending(repo), false)
	end,
})

-- the picker's q and esc: minimize or quit, as review_toggle does in it.
rex.action({
	name = "review_close",
	title = "pi Review: Close",
	category = "pi",
	run = function(ctx)
		local self = picker_of(ctx.block_id)
		if self ~= nil then
			put_away(ctx, self)
		end
	end,
})

-- bring `repo`'s pickers in line with its inbox: relabel and reload them, close
-- them once it's empty, and start a minimized one in the caller's window if
-- there's something pending and no picker there. Called from pi's pane at
-- agent_end, and from the picker after each action.
rex.action({
	name = "review_sync",
	title = "pi Review: Sync",
	category = "pi",
	args = { repo = "string" },
	run = function(ctx, args)
		local n = pending(args.repo)
		local window = ctx.block_id and window_of(ctx.block_id)
		local here = false
		for _, p in ipairs(pickers()) do
			if p.repo == args.repo then
				if n == 0 then
					close(ctx, p)
				else
					check(rex.session.set_block_label({ block_id = p.block_id, label = label(n) }))
					-- the picker reloads itself after its own actions.
					if p.block_id ~= ctx.block_id then
						reload(p)
					end
					here = here or p.window_id == window
				end
			end
		end
		if n > 0 and not here and window ~= nil then
			open(window, args.repo, n, true)
		end
	end,
})
