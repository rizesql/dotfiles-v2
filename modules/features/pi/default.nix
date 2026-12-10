{
  flake.modules.pi =
    {
      pkgs,
      config,
      lib,
      ...
    }:
    let
      repoAgent = "${config.dotfiles.checkout}/modules/features/pi/config/agent";

      # extensions are symlinked into ~/.pi/agent, but node resolves their imports
      # from the real path, so node_modules has to live in the checkout.
      # the stamp skips `npm ci` until package-lock.json changes.
      installAgentDeps = pkgs.writeShellApplication {
        name = "pi-agent-npm-ci";
        runtimeInputs = [
          pkgs.nodejs
          pkgs.coreutils
        ];
        text = ''
          agent=${lib.escapeShellArg repoAgent}
          [ -f "$agent/package-lock.json" ] || exit 0
          stamp="$agent/node_modules/.package-lock.sha256"
          want=$(sha256sum "$agent/package-lock.json" | cut -d' ' -f1)
          [ "$(cat "$stamp" 2>/dev/null)" = "$want" ] && exit 0
          echo "installing pi agent npm dependencies"
          npm ci --prefix "$agent" --no-audit --no-fund
          printf '%s\n' "$want" > "$stamp"
        '';
      };

      installAgentDepsScript = ''
        sudo -H -u ${lib.escapeShellArg config.user} ${lib.getExe installAgentDeps} \
          || echo "warning: npm ci failed in ${repoAgent}; pi extensions with npm imports won't load" >&2
      '';

      # the session list `pi --resume` shows, for Rex's pi picker. runs from the
      # checkout so node resolves pi from its node_modules.
      piSessions = pkgs.writeShellApplication {
        name = "pi-sessions";
        runtimeInputs = [ pkgs.nodejs ];
        text = ''
          exec node ${lib.escapeShellArg "${repoAgent}/scripts/list-sessions.mjs"} "$@"
        '';
      };

      # what's pending in pi's review inbox, and accept/reject; see scripts/review.mjs.
      piReview = pkgs.writeShellApplication {
        name = "pi-review";
        runtimeInputs = [
          pkgs.nodejs
          pkgs.git
          pkgs.delta
        ];
        text = ''
          exec node ${lib.escapeShellArg "${repoAgent}/scripts/review.mjs"} "$@"
        '';
      };
    in
    {
      environment.systemPackages = [
        pkgs.pi-coding-agent
        (pkgs.writeShellApplication {
          name = "pi-acp";
          runtimeInputs = [ pkgs.nodejs ];
          text = ''
            export PI_ACP_PI_COMMAND="pi"
            export PI_CODING_AGENT_DIR="$HOME/.pi/agent"
            exec npx -y pi-acp@latest "$@"
          '';
        })
        piSessions
        # Rex's pi session picker; runs in a float, see scripts/pick-session.sh.
        (pkgs.writeShellApplication {
          name = "pi-pick";
          runtimeInputs = [
            piSessions
            pkgs.fzf
            pkgs.coreutils
          ];
          text = builtins.readFile ./config/agent/scripts/pick-session.sh;
        })
        piReview
        # Rex's pi review picker; runs in a float, see scripts/review-pick.sh.
        (pkgs.writeShellApplication {
          name = "pi-review-pick";
          runtimeInputs = [
            piReview
            pkgs.fzf
            pkgs.git
          ];
          text = builtins.readFile ./config/agent/scripts/review-pick.sh;
        })
      ];

      home.file = {
        ".pi/agent/package.json".source = "${repoAgent}/package.json";
        ".pi/agent/settings.json".source = "${repoAgent}/settings.json";
        ".pi/agent/claude-bridge.json".source = "${repoAgent}/claude-bridge.json";
        ".pi/agent/APPEND_SYSTEM.md".source = "${repoAgent}/APPEND_SYSTEM.md";
        ".pi/agent/tool-policy.json".source = "${repoAgent}/tool-policy.json";
        ".pi/agent/themes".source = "${repoAgent}/themes";
        ".pi/agent/core".source = "${repoAgent}/core";
        ".pi/agent/extensions".source = "${repoAgent}/extensions";
      };

      system.activationScripts = lib.mkMerge [
        (lib.mkIf config.isLinux {
          piAgentDeps = {
            deps = [ "users" ];
            text = installAgentDepsScript;
          };
        })
        (lib.mkIf config.isDarwin {
          postActivation.text = lib.mkAfter installAgentDepsScript;
        })
      ];
    };
}
