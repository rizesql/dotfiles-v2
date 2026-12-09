# mpl

`mpl_render`, a codemode-only tool (`extensions/mpl.ts`) that replays a JSON call list
onto [mpl](https://github.com/ivarvong/mpl), a TypeScript port of matplotlib 3.11, and
writes PNG/SVG to `~/.pi/agent/work/charts/<date>/`. The model reads the usage guide with
`describeNamespace("mpl")`.

Vendored from
[dmmulroy/.dotfiles](https://github.com/dmmulroy/.dotfiles/tree/main/home/.pi/agent/extensions/mpl)
at "update mpl extension" (2026-11-23). Changes from his copy:

- mpl pinned to upstream `ivarvong/mpl@324ba31`, the merge of ivarvong/mpl#108, instead of
  his fork head `dmmulroy/mpl@54651f9`. His `PENDING UPSTREAM` table had only that PR, so
  it is gone.
- tabs to two spaces, `./render.ts` imports to `#core/mpl/...`. Logic and styles are
  byte-identical.
- his `test/mpl.test.ts` is not vendored. All 19 of its cases passed against this copy and
  pin.

| File | Owns |
|------|------|
| `extensions/mpl.ts` | tool definition, `mplInstructions` (what the model reads), theme from pi's UI appearance |
| `replay.ts` | spec to Figure: Axes/Figure allow-lists, `$dates` / `$float` / `$transform` / `$ret` / `$rc` |
| `render.ts` | themes (`styles/*.mplstyle`), fonts, colormaps, file output. No pi imports |

## updating mpl

1. Read `git log <pinned>..origin/main` and `docs/api.md` in ivarvong/mpl for new or
   changed methods.
2. Bump the sha in `package.json`, then `npm install` here so `package-lock.json` follows.
3. Typecheck. `replay.ts` classifies every public Axes/Figure method, so a new one fails
   as `Type 'true' is not assignable to type '"<name>"'`. Add it to
   `AXES_ALLOWED`/`FIGURE_ALLOWED` if specs should call it, else to `*_DENIED`.
4. Mention anything the model should use in `mplInstructions`.
5. Render a chart in both Catppuccin themes and look at it. Contrast problems only show
   there.

The two `.mplstyle` files share keys, layout and cycle order (blue, mauve, green, peach,
red, teal, yellow, pink). Change both together, and never put a theme hex in
`mplInstructions`: use `C0..C7` or `{"$rc": key}`.
