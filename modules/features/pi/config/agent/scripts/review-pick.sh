# runs inside the float Rex's review_toggle action opens
# (modules/features/rex/config/rizesql/review.lua). Lists pi's pending hunks with
# pi-review (scripts/review.mjs) and accepts or rejects them, so reviewing doesn't
# need nvim open. nvim's buffers follow: pi-review touches <git dir>/pi-review, which
# pi_review.lua watches.
#
# inside Rex, q and esc hand the picker back to review.lua, which minimizes it to a
# `review · <n>` capsule while anything is pending and closes it otherwise. Every
# action calls review_sync, which relabels the capsule. Outside Rex they just quit.
#
# usage: pi-review-pick <dir in the repo>
cd "${1:-.}" || exit 1
toplevel=$(git rev-parse --show-toplevel 2>/dev/null) || {
  echo "not in a git repo: $PWD"
  read -r -n 1
  exit 0
}
# review.lua tells pickers apart by their process's cwd: the repo's top level.
cd "$toplevel" || exit 1
export PI_REVIEW_REPO=$toplevel

# tests point this at the checkout's script before pi-review is installed.
export PI_REVIEW=${PI_REVIEW:-pi-review}

# fzf runs bindings with bash -c, which sees exported functions. They keep the
# quoting out of the --bind strings.

# the key list, shown in the preview by `?`.
_review_help() {
  cat <<'EOF'
keys

  enter     open in nvim at the hunk, back here on :q
  ctrl-y    accept: keep the change (on a file row, all of it)
  ctrl-x    reject: undo the change (on a file row, all of it)
  alt-y     accept everything
  alt-x     reject everything, after a [y/N]
  /         search, esc to stop
  ?         this list, or back to the diff
  ctrl-r    reload
  q, esc    close; while something's pending, it
            waits minimized as a capsule

A "deleted" row is a file pi deleted: accept keeps it gone,
reject brings it back. Rejecting all of a new file trashes it.
EOF
}

# a review.lua action, run on this picker's block, if this runs in a Rex terminal.
# -b: without it the action gets the focused block, which needn't be this one.
_review_rex() {
  [ -n "${REX_BLOCK:-}" ] && [ -x "${REX_BIN_DIR:-}/rex" ] && "$REX_BIN_DIR/rex" "do" -b "$REX_BLOCK" "$@"
}

# tell review.lua the count changed, for the capsule's label. In the background:
# it doesn't change what this list shows, and fzf waits for execute-silent.
_review_sync() {
  _review_rex review_sync repo="$PI_REVIEW_REPO" >/dev/null 2>&1 &
}

# act on the row: kind, path, key. The placeholder row ("nothing pending") has kind -.
_review_act() {
  case $2 in F | H | D) "$PI_REVIEW" "$1" "$2" "$3" "$4" && _review_sync ;; esac
}

_review_all() {
  "$PI_REVIEW" "$1" && _review_sync
}

_review_open() {
  case $1 in F | H) nvim -n "+$3" -- "$2" ;; esac
}

_review_reject_all() {
  printf 'reject every pending change? [y/N] '
  read -r -n 1 answer
  [ "$answer" = y ] && _review_all reject-all
}

# close: Rex minimizes or quits the picker. Without Rex, fzf quits.
_review_close() {
  if _review_rex review_close >/dev/null 2>&1; then
    echo ignore
  else
    echo abort
  fi
}

# q and ? type into the query while searching, and act otherwise.
_review_key() {
  if [ "$FZF_INPUT_STATE" = enabled ]; then
    echo "put($1)"
    return
  fi
  case $1 in
  q) _review_close ;;
  '?')
    if [ "$FZF_PREVIEW_LABEL" = " keys " ]; then
      echo "change-preview(\"\$PI_REVIEW\" preview {1} {2} {3})+change-preview-label( diff )"
    else
      echo "change-preview(_review_help)+change-preview-label( keys )"
    fi
    ;;
  esac
}

# with the input hidden, fzf doesn't search on its own, so clearing the query has to
# re-run it or the list stays filtered.
_review_esc() {
  if [ "$FZF_INPUT_STATE" = enabled ]; then
    echo "clear-query+search()+hide-input"
  else
    _review_close
  fi
}

export -f _review_help _review_rex _review_sync _review_act _review_all _review_open \
  _review_reject_all _review_close _review_key _review_esc

# single quotes on purpose here and in --preview: fzf's shell expands $PI_REVIEW.
# shellcheck disable=SC2016
reload='reload("$PI_REVIEW" list)'
footer=$'\e[2menter open · ctrl-y accept · ctrl-x reject · / search · ? keys · q close\e[0m'

# shellcheck disable=SC2016
"$PI_REVIEW" list | fzf --ansi --delimiter='\t' --with-nth=5 --no-sort --tiebreak=index \
  --with-shell='bash -c' \
  --layout=reverse --info=inline-right --prompt='review › ' \
  --no-input \
  --header="$toplevel" \
  --footer="$footer" \
  --preview='"$PI_REVIEW" preview {1} {2} {3}' --preview-label=' diff ' \
  --preview-window='right,60%,wrap' \
  --bind="enter:execute(_review_open {1} {2} {4})+$reload" \
  --bind="ctrl-y:execute-silent(_review_act accept {1} {2} {3})+$reload" \
  --bind="ctrl-x:execute-silent(_review_act reject {1} {2} {3})+$reload" \
  --bind="alt-y:execute-silent(_review_all accept-all)+$reload" \
  --bind="alt-x:execute(_review_reject_all)+$reload" \
  --bind="ctrl-r:$reload" \
  --bind="/:show-input" \
  --bind="esc:transform(_review_esc)" \
  --bind="q:transform(_review_key q)" \
  --bind="?:transform(_review_key '?')" \
  >/dev/null || true
