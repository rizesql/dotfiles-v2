# Pins every plugin and theme in plugins.json to its latest GitHub release. To add one,
# add `"<id>": { "repo": "<owner>/<repo>" }` under plugins or themes and run this; the id
# must match the plugin's manifest.json, because Obsidian loads plugins/<id>.
#
# Only the files Obsidian loads are pinned: main.js, manifest.json and styles.css for
# plugins, theme.css and manifest.json for themes.

lock=${1:-@lock@}
next=$(mktemp)
trap 'rm -f "$next"' EXIT
cp "$lock" "$next"

for kind in plugins themes; do
  while IFS=$'\t' read -r name repo current; do
    release=$(gh api "repos/$repo/releases/latest")
    tag=$(jq -r .tag_name <<< "$release")
    if [[ $tag == "$current" ]]; then
      continue
    fi

    assets='{}'
    while IFS= read -r asset; do
      case $asset in
        main.js | manifest.json | styles.css | theme.css) ;;
        *) continue ;;
      esac
      hash=$(nix store prefetch-file --json "https://github.com/$repo/releases/download/$tag/$asset" | jq -r .hash)
      assets=$(jq --arg asset "$asset" --arg hash "$hash" '. + {($asset): $hash}' <<< "$assets")
    done < <(jq -r '.assets[].name' <<< "$release")

    jq --arg kind "$kind" --arg name "$name" --arg tag "$tag" --argjson assets "$assets" \
      '.[$kind][$name] += {tag: $tag, assets: $assets}' "$next" > "$next.tmp"
    mv "$next.tmp" "$next"
    echo "$name: ${current:-unpinned} -> $tag"
  done < <(jq -r --arg kind "$kind" '.[$kind] | to_entries[] | [.key, .value.repo, .value.tag // ""] | @tsv' "$lock")
done

cp "$next" "$lock"
