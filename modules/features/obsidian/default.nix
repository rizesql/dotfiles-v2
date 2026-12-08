{
  flake.modules.obsidian =
    {
      pkgs,
      config,
      lib,
      ...
    }:
    let
      lock = lib.importJSON ./plugins.json;

      # A release pinned in plugins.json, as a directory of its assets. Entries that
      # `obsidian-plugins-update` hasn't filled in yet have no tag.
      fetchRelease =
        name: entry:
        assert lib.assertMsg (entry ? tag) "obsidian: ${name} is not pinned; run obsidian-plugins-update";
        pkgs.linkFarm "obsidian-${lib.strings.sanitizeDerivationName name}-${entry.tag}" (
          lib.mapAttrsToList (asset: hash: {
            name = asset;
            path = pkgs.fetchurl {
              url = "https://github.com/${entry.repo}/releases/download/${entry.tag}/${asset}";
              inherit hash;
            };
          }) entry.assets
        );

      plugins = lib.mapAttrs fetchRelease lock.plugins;
      themes = lib.mapAttrs fetchRelease lock.themes;

      # Fonts embedded as base64 @font-face, because Obsidian on iOS can't see fonts
      # installed on the device. Family names match the installed fonts, so the Mac
      # renders the same files. Subset to Latin, Romanian, Greek, arrows and math
      # operators to keep the snippet small. Berkeley Mono is licensed per machine and
      # never goes in here; the monospace stack in look.css only names it.
      fontsCss =
        pkgs.runCommand "obsidian-fonts.css"
          {
            nativeBuildInputs = [
              (pkgs.python3.withPackages (ps: [
                ps.fonttools
                ps.brotli
              ]))
            ];
          }
          ''
            unicodes="U+0000-024F,U+0300-036F,U+0370-03FF,U+2000-206F,U+20AC,U+2100-214F,U+2190-21FF,U+2200-22FF,U+2300-23FF,U+25A0-25FF,U+27E8-27EF"
            face() {
              pyftsubset "$4" --unicodes="$unicodes" --layout-features='*' --flavor=woff2 --output-file=face.woff2
              printf '@font-face {\n  font-family: "%s";\n  font-weight: %s;\n  font-style: %s;\n  font-display: block;\n  src: url(data:font/woff2;base64,%s) format("woff2");\n}\n\n' \
                "$1" "$2" "$3" "$(base64 -w0 face.woff2)" >> $out
            }
            quattro=${pkgs.ia-writer-quattro}/share/fonts/truetype
            face "iA Writer Quattro V" "400 700" normal "$quattro/iAWriterQuattroV.ttf"
            face "iA Writer Quattro V" "400 700" italic "$quattro/iAWriterQuattroV-Italic.ttf"
            face "IBM Plex Serif" 600 normal ${pkgs.ibm-plex}/share/fonts/opentype/IBMPlexSerif-SemiBold.otf
            face "Geist" "100 900" normal "${pkgs.geist-font}/share/fonts/truetype/Geist[wght].ttf"
            commit=${../../../shared/commit-mono-rizesql}
            face "CommitMono-rizesql" 500 normal "$commit/CommitMono-rizesql-500-Regular.otf"
            face "CommitMono-rizesql" 500 italic "$commit/CommitMono-rizesql-500-Italic.otf"
            face "CommitMono-rizesql" 700 normal "$commit/CommitMono-rizesql-700-Regular.otf"
          '';

      # What a layer adds to a vault. Settings live in ./config/<layer>, laid out like
      # .obsidian; JSON files that several layers write are merged, later layers winning.
      layers = {
        base = {
          plugins = [ "table-editor-obsidian" ];
        };
        look = {
          plugins = [
            "obsidian-minimal-settings"
            "obsidian-hider"
          ];
          theme = "Minimal";
          snippets = {
            fonts = fontsCss;
            look = ./snippets/look.css;
          };
        };
        study = {
          plugins = [
            "obsidian-excalidraw-plugin"
            "ink"
            "omnisearch"
            "text-extractor"
            "pdf-plus"
          ];
        };
      };

      # What `obsidian-config apply --profile <name>` puts in a vault. Which vaults exist
      # and where is the machine's business, so nix only knows profiles; each vault
      # records its profile on the first apply.
      profiles = {
        course = [
          "base"
          "look"
          "study"
        ];
        writing = [
          "base"
          "look"
        ];
      };

      # The managed part of a profile's .obsidian, as plain files. Everything else in
      # .obsidian (workspace.json, graph.json, plugin caches) belongs to Obsidian.
      # Every vault may be opened on the iPad, so desktop-only plugins fail the build.
      mkBundle =
        name: profile:
        let
          used = map (layer: layers.${layer}) profile;
          pluginIds = lib.unique (lib.concatMap (layer: layer.plugins or [ ]) used);
          theme = lib.findFirst (t: t != null) null (map (layer: layer.theme or null) (lib.reverseList used));
          snippets = lib.foldl' (acc: layer: acc // (layer.snippets or { })) { } used;
          configDirs = map (dir: "${dir}") (
            lib.filter builtins.pathExists (map (layer: ./config + "/${layer}") profile)
          );
        in
        pkgs.runCommand "obsidian-profile-${name}" { nativeBuildInputs = [ pkgs.jq ]; } ''
          mkdir -p $out
          cd $out

          for dir in ${lib.escapeShellArgs configDirs}; do
            (cd "$dir" && find . -type f) | while IFS= read -r file; do
              mkdir -p "$(dirname "$file")"
              if [[ $file == *.json && -e $file ]]; then
                jq -s '.[0] * .[1]' "$file" "$dir/$file" > merged.json
                mv merged.json "$file"
              else
                cp "$dir/$file" "$file"
              fi
            done
          done

          ${lib.concatMapStrings (id: ''
            mkdir -p plugins/${id}
            cp -L ${plugins.${id}}/* plugins/${id}/
            if jq -e '.isDesktopOnly == true' plugins/${id}/manifest.json > /dev/null; then
              echo "obsidian: ${id} is desktop-only, so profile ${name} can't be used on the iPad" >&2
              exit 1
            fi
          '') pluginIds}
          jq -n '$ARGS.positional' --args ${lib.escapeShellArgs pluginIds} > community-plugins.json

          mkdir -p snippets
          ${lib.concatStrings (
            lib.mapAttrsToList (snippet: source: ''
              cp ${source} snippets/${snippet}.css
            '') snippets
          )}

          ${lib.optionalString (theme != null) ''
            mkdir -p "themes/${theme}"
            cp -L ${themes.${theme}}/* "themes/${theme}/"
          ''}

          [ -e appearance.json ] || echo '{}' > appearance.json
          jq --arg theme ${lib.escapeShellArg (if theme == null then "" else theme)} \
            '. + { cssTheme: $theme, enabledCssSnippets: $ARGS.positional }' \
            appearance.json --args ${lib.escapeShellArgs (lib.attrNames snippets)} > merged.json
          mv merged.json appearance.json

          chmod -R u+w $out
        '';

      bundles = lib.mapAttrs mkBundle profiles;

      profilesJson = pkgs.writeText "obsidian-profiles.json" (
        builtins.toJSON (
          lib.mapAttrs (name: profile: {
            layers = profile;
            bundle = bundles.${name};
          }) profiles
        )
      );

      obsidian-config = pkgs.writeShellApplication {
        name = "obsidian-config";
        runtimeInputs = [
          pkgs.jq
          pkgs.coreutils
          pkgs.diffutils
          pkgs.findutils
        ];
        text = builtins.replaceStrings [ "@profiles@" ] [ "${profilesJson}" ] (
          builtins.readFile ./obsidian-config.sh
        );
      };

      obsidian-plugins-update = pkgs.writeShellApplication {
        name = "obsidian-plugins-update";
        runtimeInputs = [
          pkgs.jq
          pkgs.gh
          pkgs.coreutils
        ];
        text =
          builtins.replaceStrings
            [ "@lock@" ]
            [ "${config.dotfiles.checkout}/modules/features/obsidian/plugins.json" ]
            (builtins.readFile ./obsidian-plugins-update.sh);
      };
    in
    {
      environment.systemPackages = [
        obsidian-config
        obsidian-plugins-update
      ];

      system.build.obsidian = {
        inherit
          bundles
          fontsCss
          obsidian-config
          obsidian-plugins-update
          ;
      };
    };
}
