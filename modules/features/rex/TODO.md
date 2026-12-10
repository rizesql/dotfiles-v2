# TODO

- review capsule: done in `config/rizesql/review.lua` (`review_sync`, pushed from
  pi-review.ts at `agent_end`). Left:
  - the capsule only updates when pi finishes a run or the picker acts. Edits
    you make to pending files in nvim change the count without a relabel, until
    the next of either. Opening the capsule reloads the list, so only the label
    lags.
  - placement: Rex places minimized layers. Unknown whether a minimized layer's
    `bounds` (set with `session.resize_layer`) moves it.
  - a capsule per window pi ran in. Two pi sessions in one repo, in different
    tabs, give each tab its own capsule for the same inbox. Both stay in sync.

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
