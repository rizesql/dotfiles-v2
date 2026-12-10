# TODO

- pi (`config/rizesql/pi.lua`): keep a pi pane's size when it's hidden.
  Hiding detaches the pane, so it currently comes back at the default
  `BOUNDS` and loses any manual resize. Keeping the size in memory, next to
  `started_with`, is enough. Losing it on a config reload is fine.
- a shortcut that moves the focused floating pane into its own tab, and moves
  it back to a floating pane when pressed again.
  - pi: the pane must keep its `pi ·` label and session id so toggling and
    resuming still find it.
  - lazygit (`config/rizesql/lazygit.lua`): same behavior.
  - maybe one keybind for both that acts on whichever pane has focus, keyed
    off the label (`pi ·` prefix vs `lazygit`).
  - no shared helper between pi and lazygit until a third pane needs it.
- the pi-review hunk picker would be another rex float. See
  `modules/features/pi/TODO.md`.
- review capsule: while a repo has pending hunks, keep the picker as a
  minimized float, so its capsule sits in a corner, labelled e.g.
  `review · 12 hunks`. Expanding it opens the picker, and it closes once
  nothing is pending.
  - trigger: push, not watch. At `agent_end`, pi-review.ts runs
    `$REX_BIN_DIR/rex do <action> repo=<toplevel>`. `rex do` runs `rex.action`s
    from init.lua, and pi runs inside a rex terminal (`REX_BLOCK` is set), so
    the action acts on pi's own session. The config file can't watch:
    `rex.on` there is a warning and never fires, and `rex.after`/`rex.every`
    don't exist. Both only work in a long-running `rex do` script.
  - the picker in the capsule keeps its own label current
    (`rex.session.set_block_label`, or `rex do` from the picker) and closes
    its pane once nothing is pending. Nothing else has to poll.
  - placement: `session.set_layer_state` only takes `normal`/`minimized`, no
    position, so Rex places the capsule. Unknown whether a minimized layer's
    `bounds` (set with `session.resize_layer`) moves it.
  - scope: one inbox per repo (`<git dir>/pi-review/`). `~/.dotfiles` never
    shows a work repo's hunks. Worktrees get their own inboxes.
    - session: free with the push trigger, since pi's `rex do` already
      targets its session.
    - tab: also cheap. Put the capsule in the window pi's float is in.
    - focused pane: rex has no focus-changed event. Maybe
      `session_view_changed` fires on focus changes (`focused_block_id` is
      in the view), but that's unchecked, and it needs a long-running
      `rex do` script. Dropped unless the other two fall short.

## split between rex and nvim

Rule of thumb: rex owns processes and layout, nvim owns buffers. A feature
that runs a separate program in a terminal goes to rex. A feature whose
result is a buffer stays in nvim.

- delete nvim's pi sidebar (`nvim/plugin/pi_sidebar.lua`,
  `nvim/lua/pi_sidebar.lua`). `config/rizesql/pi.lua` replaced it, but it's
  still loaded and holds `<C-]>`, `<M-n>`, `<M-s>`.
- delete snacks lazygit (`nvim/plugin/snacks.lua`: `lazygit = { ... }`, the
  `<leader>gg` map, the `TabNewEntered` fold-back). Use the rex float. Files
  are rarely opened from lazygit, and opening one starts a nested nvim in
  the lazygit pane (confirmed). Fine unless it gets annoying.
- keep in nvim: oil (edits the filesystem as a buffer), fff and the snacks
  pickers, mini.diff and pi_review inline hunks, smart-splits (bridges both
  sides), nvim tabs (buffer layouts, not process layouts), mini.sessions.
- only if the nested nvim gets annoying: a rex action that finds the nvim
  pane in the current tab (as `config/rizesql/smart_splits.lua` does), sends
  it `:e +<line> <file>`, and focuses it. Fall back to a new nvim pane.
  Lazygit's `os.edit` and the hunk picker's `enter` would both use it.
  Rex can send text: `rex send` on the CLI, `rex.block(id):write{ data = ... }`
  in Lua.
