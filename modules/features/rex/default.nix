{
  flake.modules.rex =
    { config, lib, ... }:
    let
      repoConfig = "${config.dotfiles.checkout}/modules/features/rex/config";
    in
    {
      homebrew.casks = lib.optionals config.isDarwin [ "rex-app" ];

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
