-- The zellij keys (modules/features/zellij/zellij/config.kdl), so both work the
-- same while zellij is still around. zellij's tmux mode is a Rex key sequence:
-- the prefix starts it, the next key finishes it, Escape cancels.
local P = "ctrl+space>"

-- zellij's prefix twice toggled the last tab. Rex has no last-used-tab action,
-- so it sends a literal ctrl+space instead, which the prefix otherwise eats.
rex.bind(P .. "ctrl+space", "pane.send_key", { key = "ctrl+space" })

-- Tabs. ctrl+b and ctrl+f work without the prefix, as in zellij.
rex.bind("ctrl+b", "client.tab.previous")
rex.bind("ctrl+f", "client.tab.next")
rex.bind(P .. "t", "client.tab.new")
rex.bind(P .. "r", "client.tab.rename")
for i = 1, 9 do
	rex.bind(P .. i, "client.tab.goto", { index = i })
end

rex.bind(P .. "s", "session.switch")

-- Panes
rex.bind(P .. "v", "pane.split", { direction = "right" })
rex.bind(P .. "x", "pane.split", { direction = "down" })
for key, direction in pairs({ h = "left", j = "down", k = "up", l = "right" }) do
	rex.bind(P .. key, "pane.focus", { direction = direction })
	rex.bind(P .. "shift+" .. key, "pane.move", { direction = direction })
end
rex.bind(P .. "z", "pane.zoom")
rex.bind(P .. "w", "close_pane_or_tab")

-- zellij's ToggleFloatingPanes hid and showed every float at once.
rex.bind(P .. "e", "pane.minimize_all_floating")
-- zellij opened the scrollback in nvim; Rex has a keyboard copy mode instead.
rex.bind(P .. "b", "pane.copy_mode.enter")

rex.bind(P .. "g", "lazygit_toggle")
-- "diff": pi's pending hunks, see rizesql/review.lua.
rex.bind(P .. "d", "review_toggle")
-- claude.ai's usage page, see rizesql/usage.lua.
rex.bind(P .. "u", "usage_toggle")
-- "pop out": the focused float into a tab of its own, or back. Each pop
-- action checks the focused pane's label and does nothing on a pane that
-- isn't its own, so trying both in turn picks the right one.
rex.action({
	name = "pane_pop",
	title = "Pane: Tab / Float",
	category = "Pane",
	keywords = "pane tab float pop pi lazygit",
	run = function()
		for _, action in ipairs({ "pi_pop", "lazygit_pop" }) do
			local popped, err = rex.invoke(action)
			if err ~= nil then
				error(err, 0)
			end
			if popped then
				return
			end
		end
	end,
})
rex.bind(P .. "o", "pane_pop")

-- pi keys work the same in any pane, nvim included.
-- Rex takes them before the program does: <C-]> no longer reaches nvim, and
-- alt+s no longer reaches fish's prepend-sudo.
rex.bind("ctrl+]", "pi_toggle")
rex.bind("alt+n", "pi_new")
rex.bind("alt+s", "pi_sessions")
rex.bind(P .. "p", "pi_toggle")

rex.bind(P .. "shift+/", "client.palette.toggle")
rex.bind(P .. "shift+r", "client.config.reload")
