# Copies a profile's .obsidian, built by modules/features/obsidian, into a vault. They are
# copies, not links into the store: the iPad only sees what the vault repo commits, and
# Obsidian rewrites its config whenever a setting changes in the GUI.
#
# apply records the profile and the fingerprint of every file it writes in
# .obsidian/.managed.json, and won't overwrite a file that changed since, so a GUI tweak
# isn't lost before it reaches dotfiles. JSON is fingerprinted after `jq -S`, so Obsidian
# reordering keys or reindenting a file doesn't count as a change.

profiles=@profiles@

usage() {
  cat <<EOF
usage: obsidian-config profiles
       obsidian-config diff [--profile <name>] [vault]
       obsidian-config apply [--profile <name>] [--force] [vault]

vault defaults to the current directory. A vault keeps the profile of its first apply,
so --profile is only needed then, or to switch.

diff   shows how the vault's managed files differ from what dotfiles would write.
apply  writes them, unless a managed file changed in the vault since the last apply.
       --force overwrites those too.
EOF
}

fingerprint() {
  if [[ $1 == *.json ]]; then
    { jq -S -c . "$1" 2>/dev/null || cat "$1"; } | sha256sum | cut -d' ' -f1
  else
    sha256sum "$1" | cut -d' ' -f1
  fi
}

normalized() {
  if [[ $1 == *.json ]]; then
    jq -S . "$1" 2>/dev/null || cat "$1"
  else
    cat "$1"
  fi
}

bundle_files() {
  (cd "$1" && find . -type f -printf '%P\n' | sort)
}

# Removes empty directories from $1 up to, but not including, $2.
prune() {
  local dir=$1
  while [[ $dir != "$2" ]] && rmdir "$dir" 2>/dev/null; do
    dir=$(dirname "$dir")
  done
}

diff_vault() {
  local vault=$1 bundle=$2 dir=$1/.obsidian file status=0

  while IFS= read -r file; do
    if [[ ! -e $dir/$file ]]; then
      echo "missing $file"
      status=1
    elif [[ $(fingerprint "$dir/$file") != "$(fingerprint "$bundle/$file")" ]]; then
      status=1
      # Plugin bundles and the embedded fonts are single huge lines; a diff of them
      # says nothing a version bump doesn't.
      if (($(stat -c %s "$bundle/$file") > 65536)); then
        echo "$file differs"
      else
        diff -u --label "vault/.obsidian/$file" --label "dotfiles/$file" \
          <(normalized "$dir/$file") <(normalized "$bundle/$file") || true
      fi
    fi
  done < <(bundle_files "$bundle")

  return "$status"
}

apply_vault() {
  local vault=$1 profile=$2 bundle=$3 force=$4 dir=$1/.obsidian state file hash have
  state=$dir/.managed.json

  local -A recorded=() wanted=()
  if [[ -f $state ]]; then
    while IFS=$'\t' read -r file hash; do
      recorded[$file]=$hash
    done < <(jq -r '.files // {} | to_entries[] | "\(.key)\t\(.value)"' "$state")
  fi

  local -a files=() changed=()
  mapfile -t files < <(bundle_files "$bundle")

  for file in "${files[@]}"; do
    wanted[$file]=$(fingerprint "$bundle/$file")
    if [[ -e $dir/$file ]]; then
      have=$(fingerprint "$dir/$file")
      if [[ $have != "${wanted[$file]}" && $have != "${recorded[$file]:-}" ]]; then
        changed+=("$file")
      fi
    fi
  done
  for file in "${!recorded[@]}"; do
    if [[ -z ${wanted[$file]:-} && -e $dir/$file && $(fingerprint "$dir/$file") != "${recorded[$file]}" ]]; then
      changed+=("$file")
    fi
  done

  if ((${#changed[@]} > 0)) && [[ $force != true ]]; then
    echo "these files changed in $vault since the last apply:" >&2
    printf '  %s\n' "${changed[@]}" >&2
    echo "port them to dotfiles (obsidian-config diff), or rerun with --force to drop them" >&2
    return 1
  fi

  for file in "${files[@]}"; do
    mkdir -p "$(dirname "$dir/$file")"
    install -m 644 "$bundle/$file" "$dir/$file"
  done
  for file in "${!recorded[@]}"; do
    if [[ -z ${wanted[$file]:-} && -e $dir/$file ]]; then
      rm "$dir/$file"
      prune "$(dirname "$dir/$file")" "$dir"
    fi
  done

  for file in "${files[@]}"; do
    printf '%s\t%s\n' "$file" "${wanted[$file]}"
  done | jq -R -n --arg profile "$profile" \
    '{profile: $profile, files: ([inputs | split("\t") | {key: .[0], value: .[1]}] | from_entries)}' \
    > "$state"

  echo "applied profile $profile (${#files[@]} files) to $dir"
}

cmd=${1:-}
shift || true

case $cmd in
  profiles)
    jq -r 'to_entries[] | "\(.key)\t\(.value.layers | join(" + "))"' "$profiles"
    ;;
  diff | apply)
    profile="" force=false vault=.
    while (($# > 0)); do
      case $1 in
        --profile)
          profile=${2:?--profile needs a name}
          shift 2
          ;;
        --force)
          force=true
          shift
          ;;
        -*)
          usage >&2
          exit 1
          ;;
        *)
          vault=$1
          shift
          ;;
      esac
    done

    if [[ ! -d $vault ]]; then
      echo "not a directory: $vault" >&2
      exit 1
    fi
    vault=$(realpath "$vault")

    if [[ -z $profile && -f $vault/.obsidian/.managed.json ]]; then
      profile=$(jq -r '.profile // empty' "$vault/.obsidian/.managed.json")
    fi
    if [[ -z $profile ]]; then
      echo "$vault has no profile yet; pass --profile (see obsidian-config profiles)" >&2
      exit 1
    fi

    bundle=$(jq -r --arg profile "$profile" '.[$profile].bundle // empty' "$profiles")
    if [[ -z $bundle ]]; then
      echo "unknown profile: $profile (see obsidian-config profiles)" >&2
      exit 1
    fi

    if [[ $cmd == diff ]]; then
      diff_vault "$vault" "$bundle"
    else
      apply_vault "$vault" "$profile" "$bundle" "$force"
    fi
    ;;
  -h | --help)
    usage
    ;;
  *)
    usage >&2
    exit 1
    ;;
esac
