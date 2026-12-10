# TODO

- `ctrl+space o` pops the focused float into its own tab and back. Done for
  lazygit (`lazygit_pop` in `config/rizesql/lazygit.lua`). pi next:
  - same mechanics as lazygit: float -> tab via a placeholder window,
    tab -> float by moving it into the origin tab first. Remember origin
    window and bounds in memory.
  - `ctrl+]` inside a pi tab goes back to the origin tab, as lazygit does.
  - `pi_open`/`pi_sessions`: a session already open anywhere, tab included,
    gets focused, never started twice. Today they only look at floating and
    detached panes.
  - the tab takes the pane's label (`pi · …`).
  - undecided: popping a pi back into a tab that already shows a pi float.
    Hiding the shown one keeps "one pi per window".
  - once pi has `pi_pop`, bind `ctrl+space o` to an action that picks
    `pi_pop` or `lazygit_pop` by the focused pane's label. No shared helper
    between the two.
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

- done: nvim's pi sidebar and snacks lazygit are gone. Opening a file from
  the rex lazygit float starts a nested nvim in that pane.
- keep in nvim: oil (edits the filesystem as a buffer), fff and the snacks
  pickers, mini.diff and pi_review inline hunks, smart-splits (bridges both
  sides), nvim tabs (buffer layouts, not process layouts), mini.sessions.
- only if the nested nvim gets annoying: a rex action that finds the nvim
  pane in the current tab (as `config/rizesql/smart_splits.lua` does), sends
  it `:e +<line> <file>`, and focuses it. Fall back to a new nvim pane.
  Lazygit's `os.edit` and the hunk picker's `enter` would both use it.
  Rex can send text: `rex send` on the CLI, `rex.block(id):write{ data = ... }`
  in Lua.
