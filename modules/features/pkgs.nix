{
  flake.modules.pkgs =
    {
      pkgs,
      config,
      lib,
      ...
    }:
    {
      environment.systemPackages =
        with pkgs;
        [
          ripgrep
          fd
          fzf
          jq
          eza

          poppler-utils
        ]
        ++ lib.optionals config.isDarwin [
          pam-reattach
        ];
    };
}
