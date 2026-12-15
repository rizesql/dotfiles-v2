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

- done: nvim's pi sidebar, snacks lazygit and the `<leader>gp` pi hunk
  picker are gone.
- done: popups edit in the session's nvim. lazygit's `os.edit*` and the hunk
  picker's `enter` run `rex-edit`, which hides the popup and opens the file in
  a new tab of a running nvim (`config/rizesql/editor.lua`,
  `nvim/lua/rex_editor.lua`). Closing that tab brings the popup back. Left:
  - commit messages and rebase todos still open nested: git waits for the
    editor to exit, so they can't be handed off.
  - nvims started before `rex_editor.lua` have no socket and are skipped
    until restarted.
  - an nvim nested inside another's pane takes over the pane's socket and
    doesn't hand it back.
- keep in nvim: oil (edits the filesystem as a buffer), fff and the snacks
  pickers, mini.diff and pi_review inline hunks, smart-splits (bridges both
  sides), nvim tabs (buffer layouts, not process layouts), mini.sessions.
