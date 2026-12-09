# runs inside the float Rex's pi_sessions action opens
# (modules/features/rex/config/rizesql/pi.lua). Shows `pi --resume`'s list in
# fzf with a "New session" row, then hands the choice back to Rex, which opens
# or starts pi in the right-hand float. The picker exits after, and its float
# closes with it.
#
# usage: pi-pick <cwd> <source block> [open session ids, comma-separated]
cwd=$1
source_block=$2
open=${3:-}
rex="${REX_BIN_DIR:-/opt/homebrew/bin}/rex"

choice=$(
  {
    printf 'new\t\t%17s  \033[1m+ New session\033[0m\t\n' ''
    pi-sessions --tsv --open "$open" "$cwd"
  } | fzf --ansi --delimiter='\t' --with-nth=3 --tiebreak=index \
    --layout=reverse --info=inline-right --prompt='pi › ' \
    --header="$cwd" \
    --preview='[ -n {2} ] && pi-sessions preview {2} || echo "start a new pi session"' \
    --preview-window='right,55%,wrap,follow'
) || exit 0

# cut, not read: read collapses the new row's empty fields.
id=$(cut -f1 <<<"$choice")
title=$(cut -f4 <<<"$choice")
exec "$rex" "do" pi_open session="$id" source="$source_block" title="$title"
