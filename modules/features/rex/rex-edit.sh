# rex-edit [+LINE] [--] FILE...
#
# opens files from a Rex popup (lazygit, the pi review picker) in the session's
# nvim, through the editor_open action (config/rizesql/editor.lua), which puts
# the popup away until the file's nvim tab closes. Outside Rex, or when the
# action fails, it runs nvim here instead.
line=1
while [ $# -gt 0 ]; do
  case $1 in
  +*) line=${1#+} ;;
  --)
    shift
    break
    ;;
  *) break ;;
  esac
  shift
done
[ $# -gt 0 ] || {
  echo "usage: rex-edit [+LINE] [--] FILE..." >&2
  exit 2
}

rex=${REX_BIN_DIR:+$REX_BIN_DIR/rex}
if [ -n "${REX_BLOCK:-}" ] && [ -x "${rex:-}" ]; then
  ok=1
  for f in "$@"; do
    # nvim's cwd isn't ours, so it gets an absolute path.
    case $f in /*) abs=$f ;; *) abs=$PWD/$f ;; esac
    "$rex" "do" -b "$REX_BLOCK" editor_open file="$abs" line="$line" >/dev/null || ok=0
  done
  [ "$ok" = 1 ] && exit 0
fi
exec nvim "+$line" -- "$@"
