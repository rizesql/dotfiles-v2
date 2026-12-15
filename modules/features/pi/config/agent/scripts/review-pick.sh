# runs inside the float Rex's review_toggle action opens
# (modules/features/rex/config/rizesql/review.lua). Lists the files pi changed with
# pi-review (scripts/review.mjs), shows each one's whole diff, and accepts or rejects
# it as a file. Single hunks are nvim's (gh/gH), which enter opens. nvim's buffers
# follow: pi-review touches <git dir>/pi-review, which pi_review.lua watches.
#
# inside Rex, q and esc hand the picker back to review.lua, which minimizes it to a
# `review · <n>` capsule while anything is pending and closes it otherwise. Outside
# Rex they just quit.
#
# the picker keeps itself current, minimized or not: a background loop looks every 2 s
# at <git dir>/pi-review and the pending files themselves. When either changed (a pi
# run, this picker, nvim's gh/gH, an edit in any editor), it reloads the list through
# fzf's socket and calls review_sync for the capsule's label. Through the socket, not
# by typing ctrl-r: with nvim open from enter, a typed key would land in nvim.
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
inbox="$(git rev-parse --absolute-git-dir)/pi-review"

# tests point this at the checkout's script before pi-review is installed.
export PI_REVIEW=${PI_REVIEW:-pi-review}

# fzf runs bindings with bash -c, which sees exported functions. They keep the
# quoting out of the --bind strings.

# the key list, shown in the preview by `?`.
_review_help() {
  cat <<'EOF'
keys

  j, k      next / previous file
  ctrl-d/u  scroll the diff down / up
  enter     open in nvim at the first change; review
            single hunks there with gh / gH, :q returns
  ctrl-y    accept the file: keep all of pi's changes
  ctrl-x    reject the file: undo all of them
  alt-y     accept every file
  alt-x     reject every file, after a [y/N]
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

# act on the row: kind, path. The placeholder row ("nothing pending") has kind -.
_review_act() {
  case $2 in F | D) "$PI_REVIEW" "$1" "$2" "$3" && _review_sync ;; esac
}

_review_all() {
  "$PI_REVIEW" "$1" && _review_sync
}

# rex-edit (modules/features/rex/rex-edit.sh) opens it in the session's nvim and hides
# this picker until that nvim tab closes. Outside Rex it runs nvim here.
_review_open() {
  case $1 in F) rex-edit "+$3" -- "$2" ;; esac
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

# letter keys type into the query while searching, and act otherwise.
_review_key() {
  if [ "$FZF_INPUT_STATE" = enabled ]; then
    echo "put($1)"
    return
  fi
  case $1 in
  q) _review_close ;;
  j) echo down ;;
  k) echo up ;;
  '?')
    if [ "$FZF_PREVIEW_LABEL" = " keys " ]; then
      echo "change-preview(\"\$PI_REVIEW\" preview {1} {2})+change-preview-label( diff )"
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

# fzf listens here; the watcher posts reloads to it.
sock="${TMPDIR:-/tmp}/pi-review-$$.sock"

# what the list depends on: the inbox's files and the pending files, each by mtime
# (sub-second) and size. A pending file that's deleted drops out, which changes it too.
_review_signature() {
  {
    stat -f '%Fm %z %N' "$inbox"/* 2>/dev/null
    GIT_INDEX_FILE="$inbox/index" git ls-files -z 2>/dev/null | xargs -0 stat -f '%Fm %z %N' 2>/dev/null
  } | cksum
}

watch_inbox() {
  local prev next
  prev=$(_review_signature)
  while sleep 2; do
    next=$(_review_signature)
    [ "$next" = "$prev" ] && continue
    prev=$next
    curl -s -m 2 --unix-socket "$sock" -d "$reload" http://localhost >/dev/null 2>&1
    _review_sync
  done
}
mkdir -p "$inbox"
watch_inbox &
watcher=$!
trap 'kill "$watcher" 2>/dev/null; rm -f "$sock"' EXIT
footer=$'\e[2mj/k file · ctrl-d/u scroll · enter open · ctrl-y accept · ctrl-x reject · ? keys · q close\e[0m'

# the list is narrow and the diff wide: delta wraps long lines itself, to the
# preview's width, so fzf doesn't wrap them again.
# shellcheck disable=SC2016
"$PI_REVIEW" list | fzf --ansi --delimiter='\t' --with-nth=4 --no-sort --tiebreak=index \
  --with-shell='bash -c' \
  --listen="$sock" \
  --layout=reverse --info=inline-right --prompt='review › ' \
  --no-input \
  --header="$toplevel" \
  --footer="$footer" \
  --preview='"$PI_REVIEW" preview {1} {2}' --preview-label=' diff ' \
  --preview-window='right,72%' \
  --bind="enter:execute(_review_open {1} {2} {3})+$reload" \
  --bind="ctrl-y:execute-silent(_review_act accept {1} {2})+$reload" \
  --bind="ctrl-x:execute-silent(_review_act reject {1} {2})+$reload" \
  --bind="ctrl-d:preview-half-page-down,ctrl-u:preview-half-page-up" \
  --bind="j:transform(_review_key j),k:transform(_review_key k)" \
  --bind="alt-y:execute-silent(_review_all accept-all)+$reload" \
  --bind="alt-x:execute(_review_reject_all)+$reload" \
  --bind="ctrl-r:$reload" \
  --bind="/:show-input" \
  --bind="esc:transform(_review_esc)" \
  --bind="q:transform(_review_key q)" \
  --bind="?:transform(_review_key '?')" \
  >/dev/null || true
