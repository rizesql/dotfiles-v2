{
  flake.modules.rex =
    { config, lib, pkgs, ... }:
    let
      repoConfig = "${config.dotfiles.checkout}/modules/features/rex/config";
    in
    {
      homebrew.casks = lib.optionals config.isDarwin [ "rex-app" ];

      # popups (lazygit, pi-review-pick) edit through this; see config/rizesql/editor.lua.
      # nvim comes from PATH, like the panes it falls back to.
      environment.systemPackages = [
        (pkgs.writeShellApplication {
          name = "rex-edit";
          text = builtins.readFile ./rex-edit.sh;
        })
      ];

      # app settings live in the defaults domain, not init.lua. key names come
      # from `strings` on the app binary, so a Rex update can rename them; Rex
      # reads them at launch.
      system.defaults.CustomUserPreferences."com.superlogical.rex" = lib.optionalAttrs config.isDarwin {
        # without this Rex draws colors 16-255 from xterm's palette and ignores
        # the theme's, unlike Ghostty with palette-generate. the theme itself
        # also needs "Automatically regenerate palette" on, which is stored
        # inside the Workspace.customThemes blob the app rewrites, so it's set
        # in the theme editor rather than here.
        "Workspace.darkUsesExtendedThemePalette" = true;
      };

      xdg.configFile = {
        "rex/init.lua".source = "${repoConfig}/init.lua";
        "rex/rizesql".source = "${repoConfig}/rizesql";
      };

      # nix-darwin resets PATH in every shell; Rex terminals set REX_BIN_DIR so
      # their own CLI wins over any other rex on PATH.
      programs.fish.interactiveShellInit = ''
        if set -q REX_BIN_DIR
            fish_add_path --path --prepend --move $REX_BIN_DIR
        end
      '';
    };
}
