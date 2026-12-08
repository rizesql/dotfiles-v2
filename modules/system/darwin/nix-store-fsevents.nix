{ lib, ... }:
{
  # once Finder has followed a symlink into /nix/store (a `result` link, a
  # home.file), every store change makes it re-list the whole store, burning a
  # core during builds and gc. fseventsd skips volumes with an undocumented
  # `.fseventsd/ignore` marker, but only when `no_log` is absent, since `no_log`
  # takes precedence. kqueue watchers still see store changes.
  # https://sandydoo.me/writing/2026-12-finder-on-macos-is-slowing-down-your-nix-builds/
  flake.darwinModules.nixStoreFsevents = {
    system.activationScripts.postActivation.text = lib.mkAfter ''
      if [ ! -e /nix/.fseventsd/ignore ] || [ -e /nix/.fseventsd/no_log ]; then
        mkdir -p /nix/.fseventsd
        rm -f /nix/.fseventsd/no_log
        touch /nix/.fseventsd/ignore
        echo "added /nix/.fseventsd/ignore; reboot for fseventsd to pick it up" >&2
      fi
    '';
  };
}
